"""Factory account management: CRUD, validation, lifecycle and protection."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select

from app.models import AuditEvent, FactoryAccount

FACTORIES_URL = "/api/v1/admin/factories"


def _factory_payload(**overrides: object) -> dict[str, object]:
    payload: dict[str, object] = {
        "username": "demo_factory",
        "factory_name": "Demo Factory",
        "email": "demo.factory@example.com",
        "owner_name": "Ahmed Mohamed",
        "owner_phone": "01012345678",
    }
    payload.update(overrides)
    return payload


def _events(client: TestClient) -> list[AuditEvent]:
    session = client.app.state.db.session()
    try:
        return list(session.scalars(select(AuditEvent).order_by(AuditEvent.id)))
    finally:
        session.close()


def _event_types(client: TestClient) -> list[str]:
    return [event.event_type for event in _events(client)]


def test_create_factory_success(client, write_headers) -> None:
    response = client.post(
        FACTORIES_URL,
        json={
            "username": "  Acme_Factory  ",
            "factory_name": "Acme Factory",
            "email": "Owner@Example.com",
            "owner_name": "Owner Name",
            "owner_phone": "01012345678",
            "notes": "First customer",
        },
        headers=write_headers,
    )
    assert response.status_code == 201, response.text
    body = response.json()
    assert body["username"] == "acme_factory"
    assert body["factory_name"] == "Acme Factory"
    assert body["email"] == "owner@example.com"
    assert body["status"] == "pending"
    assert body["created_at"] and body["updated_at"]
    assert "account_code" not in body
    assert "password" not in response.text.lower()
    assert "factory.created" in _event_types(client)


def test_create_accepts_every_existing_status(client, write_headers) -> None:
    for status in ("pending", "active", "suspended", "expired", "closed"):
        response = client.post(
            FACTORIES_URL,
            json=_factory_payload(
                username=f"status_{status}",
                factory_name=f"Status {status}",
                email=f"status_{status}@example.com",
                status=status,
            ),
            headers=write_headers,
        )
        assert response.status_code == 201, response.text
        assert response.json()["status"] == status


@pytest.mark.parametrize(
    "username",
    ["ab", "bad username", "-leading", "bad!", "UPPER SPACE"],
)
def test_invalid_username_is_rejected(client, write_headers, username: str) -> None:
    response = client.post(
        FACTORIES_URL,
        json=_factory_payload(username=username),
        headers=write_headers,
    )
    assert response.status_code == 422


def test_duplicate_username_is_rejected_case_insensitively(
    client, write_headers
) -> None:
    first = client.post(
        FACTORIES_URL,
        json=_factory_payload(
            username="acme_factory",
            factory_name="Acme",
            email="acme1@example.com",
        ),
        headers=write_headers,
    )
    assert first.status_code == 201, first.text
    second = client.post(
        FACTORIES_URL,
        json=_factory_payload(
            username="ACME_Factory",
            factory_name="Acme Two",
            email="acme2@example.com",
        ),
        headers=write_headers,
    )
    assert second.status_code == 409
    assert "username" in second.json()["detail"].lower()


def test_invalid_email_is_rejected(client, write_headers) -> None:
    for email in ("not-an-email", "missing@domain", "two words@example.com"):
        response = client.post(
            FACTORIES_URL,
            json=_factory_payload(email=email),
            headers=write_headers,
        )
        assert response.status_code == 422, email


def test_duplicate_email_is_rejected_case_insensitively(client, write_headers) -> None:
    first = client.post(
        FACTORIES_URL,
        json=_factory_payload(
            username="factory_one",
            factory_name="One",
            email="Owner@Example.com",
        ),
        headers=write_headers,
    )
    assert first.status_code == 201, first.text
    second = client.post(
        FACTORIES_URL,
        json=_factory_payload(
            username="factory_two",
            factory_name="Two",
            email="owner@example.com",
        ),
        headers=write_headers,
    )
    assert second.status_code == 409
    assert "email" in second.json()["detail"].lower()


def test_list_is_paginated_and_filtered(client, create_factory) -> None:
    active = create_factory(username="active_one", factory_name="Active One", status="active")
    create_factory(username="pending_one", factory_name="Pending One")
    create_factory(username="pending_two", factory_name="Pending Two")

    page = client.get(
        FACTORIES_URL, params={"page": 1, "page_size": 2}
    ).json()
    assert page["total"] == 3
    assert len(page["items"]) == 2
    assert page["page"] == 1 and page["page_size"] == 2

    page_two = client.get(
        FACTORIES_URL, params={"page": 2, "page_size": 2}
    ).json()
    assert page_two["total"] == 3
    assert len(page_two["items"]) == 1

    page_three = client.get(
        FACTORIES_URL, params={"page": 3, "page_size": 2}
    ).json()
    assert page_three["total"] == 3
    assert page_three["items"] == []

    filtered = client.get(FACTORIES_URL, params={"status": "active"}).json()
    assert filtered["total"] == 1
    assert filtered["items"][0]["id"] == active["id"]

    searched = client.get(FACTORIES_URL, params={"search": "pending_two"}).json()
    assert searched["total"] == 1
    assert searched["items"][0]["username"] == "pending_two"


def test_pagination_parameters_are_validated(client, csrf_token) -> None:
    assert csrf_token
    assert client.get(FACTORIES_URL, params={"page": 0}).status_code == 422
    assert client.get(FACTORIES_URL, params={"page_size": 101}).status_code == 422
    assert client.get(FACTORIES_URL, params={"status": "bogus"}).status_code == 422


def test_get_existing_and_unknown(client, create_factory) -> None:
    created = create_factory(username="retrieve_me")
    response = client.get(f"{FACTORIES_URL}/{created['id']}")
    assert response.status_code == 200
    assert response.json()["username"] == "retrieve_me"

    missing = client.get(f"{FACTORIES_URL}/999999")
    assert missing.status_code == 404
    assert missing.json()["detail"] == "Factory account not found."


def test_update_permitted_fields(client, create_factory, write_headers) -> None:
    created = create_factory(username="update_me")
    response = client.patch(
        f"{FACTORIES_URL}/{created['id']}",
        json={
            "factory_name": "Updated Factory",
            "email": "NewOwner@Example.com",
            "owner_name": "New Owner",
            "owner_phone": "01112345678",
            "notes": "Updated notes",
        },
        headers=write_headers,
    )
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["factory_name"] == "Updated Factory"
    assert body["email"] == "newowner@example.com"
    assert body["owner_name"] == "New Owner"
    assert body["owner_phone"] == "01112345678"
    assert body["notes"] == "Updated notes"
    assert body["username"] == "update_me"
    assert "factory.updated" in _event_types(client)


def test_username_is_immutable(client, create_factory, write_headers) -> None:
    created = create_factory(username="immutable_me")
    rejected = client.patch(
        f"{FACTORIES_URL}/{created['id']}",
        json={"username": "different_name"},
        headers=write_headers,
    )
    assert rejected.status_code == 409
    assert "username cannot be changed" in rejected.json()["detail"].lower()

    unchanged = client.patch(
        f"{FACTORIES_URL}/{created['id']}",
        json={"username": "immutable_me", "factory_name": "Still Same"},
        headers=write_headers,
    )
    assert unchanged.status_code == 200
    assert unchanged.json()["username"] == "immutable_me"


def test_update_rejects_invalid_email(client, create_factory, write_headers) -> None:
    created = create_factory()
    response = client.patch(
        f"{FACTORIES_URL}/{created['id']}",
        json={"email": "not-an-email"},
        headers=write_headers,
    )
    assert response.status_code == 422


def test_activate_and_deactivate(client, create_factory, write_headers) -> None:
    created = create_factory(username="lifecycle")
    activated = client.post(
        f"{FACTORIES_URL}/{created['id']}/activate", headers=write_headers
    )
    assert activated.status_code == 200
    assert activated.json()["status"] == "active"

    deactivated = client.post(
        f"{FACTORIES_URL}/{created['id']}/deactivate", headers=write_headers
    )
    assert deactivated.status_code == 200
    assert deactivated.json()["status"] == "suspended"

    types = _event_types(client)
    assert "factory.activated" in types
    assert "factory.deactivated" in types


def test_delete_is_blocked_when_history_exists(
    client, create_factory, write_headers
) -> None:
    created = create_factory(username="protected")
    today = datetime.now(timezone.utc).date()
    subscription = client.post(
        "/api/v1/admin/subscriptions",
        json={
            "factory_account_id": created["id"],
            "starts_on": today.isoformat(),
            "ends_on": (today + timedelta(days=30)).isoformat(),
        },
        headers=write_headers,
    )
    assert subscription.status_code == 201, subscription.text

    response = client.delete(
        f"{FACTORIES_URL}/{created['id']}", headers=write_headers
    )
    assert response.status_code == 409
    assert "cannot be deleted" in response.json()["detail"]
    assert client.get(f"{FACTORIES_URL}/{created['id']}").status_code == 200


def test_delete_succeeds_without_related_history(client, write_headers) -> None:
    session = client.app.state.db.session()
    try:
        account = FactoryAccount(
            account_code="LEGACY-ONE",
            factory_name="Legacy Factory",
            status="active",
        )
        session.add(account)
        session.commit()
        account_id = account.id
    finally:
        session.close()

    response = client.delete(f"{FACTORIES_URL}/{account_id}", headers=write_headers)
    assert response.status_code == 204
    assert client.get(f"{FACTORIES_URL}/{account_id}").status_code == 404
    assert "factory.deleted" in _event_types(client)


def test_delete_unknown_returns_404(client, write_headers) -> None:
    response = client.delete(f"{FACTORIES_URL}/999999", headers=write_headers)
    assert response.status_code == 404


def test_factory_response_hides_internal_fields(client, create_factory) -> None:
    created = create_factory(username="safe_response")
    response = client.get(f"{FACTORIES_URL}/{created['id']}")
    text = response.text.lower()
    assert "account_code" not in text
    assert "password" not in text
    assert "token" not in text
    assert "csrf" not in text
