"""Audit logging tests: coverage and secret hygiene."""

from __future__ import annotations

from fastapi.testclient import TestClient
from sqlalchemy import select

from app.models import AuditEvent
from tests.auth_helpers import (
    CHANGE_PASSWORD_URL,
    LOGOUT_URL,
    ME_URL,
    NEW_PASSWORD,
    STRONG_PASSWORD,
    csrf_headers,
    login,
    login_csrf,
)


def _events(client: TestClient) -> list[AuditEvent]:
    session = client.app.state.db.session()
    try:
        return list(session.scalars(select(AuditEvent).order_by(AuditEvent.id)))
    finally:
        session.close()


def _event_types(client: TestClient) -> list[str]:
    return [event.event_type for event in _events(client)]


def test_successful_login_is_audited(client, admin, login) -> None:
    assert login().status_code == 200
    events = _events(client)
    successful = [event for event in events if event.event_type == "admin.login.succeeded"]
    assert len(successful) == 1
    assert successful[0].actor_type == "admin"
    assert successful[0].actor_id == admin.id


def test_failed_login_is_audited(client, admin, login) -> None:
    assert login(password="Wr0ngPasswordValue").status_code == 401
    assert login(username="missing-user", password="Wr0ngPasswordValue").status_code == 401
    events = [event for event in _events(client) if event.event_type == "admin.login.failed"]
    assert len(events) == 2
    assert events[0].actor_id == admin.id
    assert events[0].details is not None and "bad_password" in events[0].details
    assert events[1].actor_type == "system"
    assert events[1].details is not None and "unknown_user" in events[1].details


def test_logout_is_audited(client, admin) -> None:
    csrf_token = login_csrf(client, admin.username)
    assert client.post(LOGOUT_URL, headers=csrf_headers(csrf_token)).status_code == 204
    assert "admin.logout" in _event_types(client)


def test_password_change_is_audited(client, admin) -> None:
    csrf_token = login_csrf(client, admin.username)
    response = client.post(
        CHANGE_PASSWORD_URL,
        json={"current_password": STRONG_PASSWORD, "new_password": NEW_PASSWORD},
        headers=csrf_headers(csrf_token),
    )
    assert response.status_code == 204
    assert "admin.password.changed" in _event_types(client)


def test_audit_records_contain_no_secrets(client, admin) -> None:
    first_csrf = login_csrf(client, admin.username)
    second = TestClient(client.app)
    login(second, admin.username)
    raw_first = client.cookies.get("admin_session")
    raw_second = second.cookies.get("admin_session")

    assert (
        client.post(
            CHANGE_PASSWORD_URL,
            json={"current_password": STRONG_PASSWORD, "new_password": NEW_PASSWORD},
            headers=csrf_headers(first_csrf),
        ).status_code
        == 204
    )
    assert client.post(
        LOGOUT_URL, headers=csrf_headers(first_csrf)
    ).status_code in (204, 401)

    forbidden = {STRONG_PASSWORD, NEW_PASSWORD, first_csrf, raw_first, raw_second}
    for event in _events(client):
        blob = " ".join(
            str(value)
            for value in (
                event.event_type,
                event.actor_type,
                event.details,
                event.entity_type,
            )
            if value is not None
        )
        for secret in forbidden:
            if secret:
                assert secret not in blob
        assert "$argon2" not in blob


def test_audit_failure_cannot_turn_failed_login_into_success(
    client, admin, login, monkeypatch
) -> None:
    def boom(*_args, **_kwargs):
        raise RuntimeError("audit backend unavailable")

    monkeypatch.setattr("app.routers.admin_auth.record_audit", boom)
    response = login(password="Wr0ngPasswordValue")
    assert response.status_code == 401


def test_audit_failure_does_not_break_successful_login(
    client, admin, login, monkeypatch
) -> None:
    def boom(*_args, **_kwargs):
        raise RuntimeError("audit backend unavailable")

    monkeypatch.setattr("app.routers.admin_auth.record_audit", boom)
    assert login().status_code == 200
    assert client.get(ME_URL).status_code == 200
