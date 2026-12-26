"""Subscription period management: dates, history, renewal, cancellation."""

from __future__ import annotations

import json
import threading
from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select

from app.models import AuditEvent, SubscriptionPeriod
from app.services.business_time import business_today

SUBSCRIPTIONS_URL = "/api/v1/admin/subscriptions"


def _today():
    return business_today()


def _create_period(
    client: TestClient,
    headers: dict[str, str],
    factory_id: int,
    **overrides,
) -> dict:
    today = _today()
    payload = {
        "factory_account_id": factory_id,
        "starts_on": today.isoformat(),
        "ends_on": (today + timedelta(days=30)).isoformat(),
    }
    payload.update(overrides)
    response = client.post(SUBSCRIPTIONS_URL, json=payload, headers=headers)
    assert response.status_code == 201, response.text
    return response.json()


def _renew(
    client: TestClient,
    headers: dict[str, str],
    subscription_id: int,
    ends_on,
    **overrides,
):
    payload = {"ends_on": ends_on.isoformat()}
    payload.update(overrides)
    return client.post(
        f"{SUBSCRIPTIONS_URL}/{subscription_id}/renew",
        json=payload,
        headers=headers,
    )


def _cancel(
    client: TestClient,
    headers: dict[str, str],
    subscription_id: int,
    reason: str | None = None,
):
    payload = {} if reason is None else {"reason": reason}
    return client.post(
        f"{SUBSCRIPTIONS_URL}/{subscription_id}/cancel",
        json=payload,
        headers=headers,
    )


def _events(client: TestClient) -> list[AuditEvent]:
    session = client.app.state.db.session()
    try:
        return list(session.scalars(select(AuditEvent).order_by(AuditEvent.id)))
    finally:
        session.close()


def _set_period_dates(
    client: TestClient, period_id: int, starts_on: date, ends_on: date
) -> None:
    """Test-only simulation of time passing; the API has no date-update path."""
    session = client.app.state.db.session()
    try:
        period = session.get(SubscriptionPeriod, period_id)
        assert period is not None
        period.starts_on = starts_on
        period.ends_on = ends_on
        session.commit()
    finally:
        session.close()


def test_create_subscription_success(client, create_factory, write_headers) -> None:
    factory = create_factory(username="sub_factory")
    period = _create_period(client, write_headers, factory["id"])
    assert period["factory_account_id"] == factory["id"]
    assert period["status"] == "active"
    assert period["effective_status"] == "active"
    assert period["plan_code"] == "standard"
    assert period["max_devices"] == 1
    assert "subscription.created" in [event.event_type for event in _events(client)]


def test_future_subscription_is_scheduled(client, create_factory, write_headers) -> None:
    factory = create_factory()
    today = _today()
    period = _create_period(
        client,
        write_headers,
        factory["id"],
        starts_on=(today + timedelta(days=5)).isoformat(),
        ends_on=(today + timedelta(days=35)).isoformat(),
    )
    assert period["status"] == "scheduled"
    assert period["effective_status"] == "scheduled"


def test_historical_subscription_is_expired(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    period = _create_period(
        client,
        write_headers,
        factory["id"],
        starts_on=(today - timedelta(days=30)).isoformat(),
        ends_on=(today - timedelta(days=1)).isoformat(),
    )
    assert period["status"] == "expired"
    assert period["effective_status"] == "expired"


@pytest.mark.parametrize(
    "starts_delta,ends_delta",
    [(0, 0), (10, 5), (0, -1)],
)
def test_invalid_date_range_is_rejected(
    client, create_factory, write_headers, starts_delta: int, ends_delta: int
) -> None:
    factory = create_factory()
    today = _today()
    response = client.post(
        SUBSCRIPTIONS_URL,
        json={
            "factory_account_id": factory["id"],
            "starts_on": (today + timedelta(days=starts_delta)).isoformat(),
            "ends_on": (today + timedelta(days=ends_delta)).isoformat(),
        },
        headers=write_headers,
    )
    assert response.status_code == 400
    assert "after the start date" in response.json()["detail"]


def test_unknown_factory_is_rejected(client, write_headers) -> None:
    today = _today()
    response = client.post(
        SUBSCRIPTIONS_URL,
        json={
            "factory_account_id": 999999,
            "starts_on": today.isoformat(),
            "ends_on": (today + timedelta(days=30)).isoformat(),
        },
        headers=write_headers,
    )
    assert response.status_code == 404


@pytest.mark.parametrize(
    "starts_delta,ends_delta,contradictory_status",
    [
        (5, 35, "active"),  # has not started
        (0, 30, "scheduled"),  # already active today
        (-30, -1, "active"),  # already expired
        (-30, -1, "scheduled"),  # already expired
    ],
)
def test_create_rejects_status_contradicting_dates(
    client,
    create_factory,
    write_headers,
    starts_delta: int,
    ends_delta: int,
    contradictory_status: str,
) -> None:
    factory = create_factory()
    today = _today()
    response = client.post(
        SUBSCRIPTIONS_URL,
        json={
            "factory_account_id": factory["id"],
            "starts_on": (today + timedelta(days=starts_delta)).isoformat(),
            "ends_on": (today + timedelta(days=ends_delta)).isoformat(),
            "status": contradictory_status,
        },
        headers=write_headers,
    )
    assert response.status_code == 400
    assert "inconsistent" in response.json()["detail"].lower()
    history = client.get(
        f"/api/v1/admin/factories/{factory['id']}/subscriptions"
    ).json()
    assert history["total"] == 0


@pytest.mark.parametrize(
    "starts_delta,ends_delta,matching_status",
    [
        (0, 30, "active"),
        (5, 35, "scheduled"),
    ],
)
def test_create_accepts_status_matching_dates(
    client,
    create_factory,
    write_headers,
    starts_delta: int,
    ends_delta: int,
    matching_status: str,
) -> None:
    factory = create_factory()
    today = _today()
    period = _create_period(
        client,
        write_headers,
        factory["id"],
        starts_on=(today + timedelta(days=starts_delta)).isoformat(),
        ends_on=(today + timedelta(days=ends_delta)).isoformat(),
        status=matching_status,
    )
    assert period["status"] == matching_status
    assert period["effective_status"] == matching_status


def test_overlapping_period_is_rejected(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    _create_period(client, write_headers, factory["id"])
    response = client.post(
        SUBSCRIPTIONS_URL,
        json={
            "factory_account_id": factory["id"],
            "starts_on": (today + timedelta(days=10)).isoformat(),
            "ends_on": (today + timedelta(days=20)).isoformat(),
        },
        headers=write_headers,
    )
    assert response.status_code == 409
    assert "overlaps" in response.json()["detail"].lower()


def test_adjacent_period_is_allowed(client, create_factory, write_headers) -> None:
    factory = create_factory()
    today = _today()
    first = _create_period(client, write_headers, factory["id"])
    second = _create_period(
        client,
        write_headers,
        factory["id"],
        starts_on=(today + timedelta(days=31)).isoformat(),
        ends_on=(today + timedelta(days=60)).isoformat(),
    )
    assert first["id"] != second["id"]
    assert second["status"] == "scheduled"


def test_history_and_list_filters(client, create_factory, write_headers) -> None:
    factory = create_factory()
    today = _today()
    first = _create_period(client, write_headers, factory["id"])
    second = _create_period(
        client,
        write_headers,
        factory["id"],
        starts_on=(today + timedelta(days=31)).isoformat(),
        ends_on=(today + timedelta(days=60)).isoformat(),
    )

    history = client.get(
        f"/api/v1/admin/factories/{factory['id']}/subscriptions"
    )
    assert history.status_code == 200
    body = history.json()
    assert body["total"] == 2
    assert [item["id"] for item in body["items"]] == [second["id"], first["id"]]

    filtered = client.get(
        SUBSCRIPTIONS_URL, params={"factory_account_id": factory["id"]}
    )
    assert filtered.status_code == 200
    assert filtered.json()["total"] == 2

    active = client.get(SUBSCRIPTIONS_URL, params={"status": "active"})
    assert active.status_code == 200
    assert active.json()["total"] == 1

    unknown_factory = client.get(
        SUBSCRIPTIONS_URL, params={"factory_account_id": 999999}
    )
    assert unknown_factory.status_code == 404


def test_renewal_appends_and_preserves_history(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    original = _create_period(client, write_headers, factory["id"])

    renewed = _renew(
        client,
        write_headers,
        original["id"],
        today + timedelta(days=60),
    )
    assert renewed.status_code == 201, renewed.text
    new_period = renewed.json()
    assert new_period["id"] != original["id"]
    assert new_period["starts_on"] == (today + timedelta(days=31)).isoformat()
    assert new_period["ends_on"] == (today + timedelta(days=60)).isoformat()
    assert new_period["status"] == "scheduled"

    # The original row is untouched.
    reread = client.get(f"{SUBSCRIPTIONS_URL}/{original['id']}").json()
    assert reread == original

    history = client.get(
        f"/api/v1/admin/factories/{factory['id']}/subscriptions"
    ).json()
    assert history["total"] == 2
    assert "subscription.renewed" in [event.event_type for event in _events(client)]


def test_renewal_cannot_shorten_an_existing_subscription(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    original = _create_period(client, write_headers, factory["id"])

    earlier = _renew(
        client,
        write_headers,
        original["id"],
        today + timedelta(days=60),
        starts_on=today.isoformat(),
    )
    assert earlier.status_code == 400
    assert "cannot shorten" in earlier.json()["detail"].lower()

    too_short = _renew(
        client,
        write_headers,
        original["id"],
        today + timedelta(days=10),
    )
    assert too_short.status_code == 400

    history = client.get(
        f"/api/v1/admin/factories/{factory['id']}/subscriptions"
    ).json()
    assert history["total"] == 1


def test_renewal_rejects_non_latest_period(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    first = _create_period(client, write_headers, factory["id"])
    latest = _create_period(
        client,
        write_headers,
        factory["id"],
        starts_on=(today + timedelta(days=31)).isoformat(),
        ends_on=(today + timedelta(days=60)).isoformat(),
    )

    response = _renew(
        client,
        write_headers,
        first["id"],
        today + timedelta(days=90),
    )
    assert response.status_code == 409, response.text
    detail = response.json()["detail"]
    assert "latest renewable" in detail.lower()
    assert str(latest["id"]) in detail

    history = client.get(
        f"/api/v1/admin/factories/{factory['id']}/subscriptions"
    ).json()
    assert history["total"] == 2
    assert "subscription.renewed" not in [
        event.event_type for event in _events(client)
    ]


def test_expired_latest_renewal_is_not_backdated(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    expired = _create_period(
        client,
        write_headers,
        factory["id"],
        starts_on=(today - timedelta(days=30)).isoformat(),
        ends_on=(today - timedelta(days=1)).isoformat(),
    )
    assert expired["status"] == "expired"

    renewed = _renew(
        client,
        write_headers,
        expired["id"],
        today + timedelta(days=30),
    )
    assert renewed.status_code == 201, renewed.text
    new_period = renewed.json()
    assert new_period["starts_on"] == today.isoformat()
    assert new_period["ends_on"] == (today + timedelta(days=30)).isoformat()
    assert new_period["status"] == "active"
    assert new_period["effective_status"] == "active"

    # The historical row remains byte-for-byte unchanged.
    reread = client.get(f"{SUBSCRIPTIONS_URL}/{expired['id']}").json()
    assert reread == expired


def test_expired_latest_renewal_rejects_backdated_explicit_start(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    expired = _create_period(
        client,
        write_headers,
        factory["id"],
        starts_on=(today - timedelta(days=30)).isoformat(),
        ends_on=(today - timedelta(days=1)).isoformat(),
    )

    response = _renew(
        client,
        write_headers,
        expired["id"],
        today + timedelta(days=30),
        starts_on=(today - timedelta(days=5)).isoformat(),
    )
    assert response.status_code == 400
    detail = response.json()["detail"].lower()
    assert "on or after" in detail
    assert "backdated" in detail

    history = client.get(
        f"/api/v1/admin/factories/{factory['id']}/subscriptions"
    ).json()
    assert history["total"] == 1


def test_expired_latest_renewal_accepts_future_explicit_start(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    expired = _create_period(
        client,
        write_headers,
        factory["id"],
        starts_on=(today - timedelta(days=30)).isoformat(),
        ends_on=(today - timedelta(days=1)).isoformat(),
    )
    future_start = today + timedelta(days=7)

    renewed = _renew(
        client,
        write_headers,
        expired["id"],
        today + timedelta(days=37),
        starts_on=future_start.isoformat(),
    )
    assert renewed.status_code == 201, renewed.text
    assert renewed.json()["starts_on"] == future_start.isoformat()
    assert renewed.json()["status"] == "scheduled"


def test_renewal_audit_identifies_the_exact_source(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    original = _create_period(client, write_headers, factory["id"])

    renewed = _renew(
        client,
        write_headers,
        original["id"],
        today + timedelta(days=60),
    )
    assert renewed.status_code == 201, renewed.text

    events = [e for e in _events(client) if e.event_type == "subscription.renewed"]
    assert len(events) == 1
    details = json.loads(events[0].details)
    assert details["renewed_from_id"] == original["id"]
    assert details["previous_ends_on"] == original["ends_on"]


def test_cancelled_period_cannot_be_renewed(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    original = _create_period(client, write_headers, factory["id"])
    assert _cancel(client, write_headers, original["id"]).status_code == 200

    response = _renew(
        client, write_headers, original["id"], today + timedelta(days=60)
    )
    assert response.status_code == 409


def test_cancel_active_and_scheduled_periods(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    active = _create_period(client, write_headers, factory["id"])
    scheduled = _create_period(
        client,
        write_headers,
        factory["id"],
        starts_on=(today + timedelta(days=31)).isoformat(),
        ends_on=(today + timedelta(days=60)).isoformat(),
    )

    cancelled_active = _cancel(client, write_headers, active["id"], "customer request")
    assert cancelled_active.status_code == 200
    assert cancelled_active.json()["status"] == "cancelled"

    cancelled_scheduled = _cancel(client, write_headers, scheduled["id"])
    assert cancelled_scheduled.status_code == 200
    assert cancelled_scheduled.json()["status"] == "cancelled"

    again = _cancel(client, write_headers, active["id"])
    assert again.status_code == 409
    assert "already cancelled" in again.json()["detail"].lower()

    types = [event.event_type for event in _events(client)]
    assert types.count("subscription.cancelled") == 2


def test_cancel_expired_period_is_rejected(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    expired = _create_period(
        client,
        write_headers,
        factory["id"],
        starts_on=(today - timedelta(days=30)).isoformat(),
        ends_on=(today - timedelta(days=1)).isoformat(),
    )
    response = _cancel(client, write_headers, expired["id"])
    assert response.status_code == 409
    assert "historical" in response.json()["detail"].lower()


def test_stale_active_period_is_historical_for_cancellation(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    period = _create_period(client, write_headers, factory["id"])
    _set_period_dates(
        client,
        period["id"],
        today - timedelta(days=30),
        today - timedelta(days=1),
    )

    # Stored status is still ``active``, but the dates make it historical.
    assert client.get(f"{SUBSCRIPTIONS_URL}/{period['id']}").json()["status"] == "active"
    response = _cancel(client, write_headers, period["id"])
    assert response.status_code == 409
    assert "historical" in response.json()["detail"].lower()


def test_cancelled_window_can_be_reused(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    original = _create_period(client, write_headers, factory["id"])
    assert _cancel(client, write_headers, original["id"]).status_code == 200

    replacement = client.post(
        SUBSCRIPTIONS_URL,
        json={
            "factory_account_id": factory["id"],
            "starts_on": today.isoformat(),
            "ends_on": (today + timedelta(days=30)).isoformat(),
        },
        headers=write_headers,
    )
    assert replacement.status_code == 201, replacement.text


def test_stored_status_can_differ_from_effective_status(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    period = _create_period(client, write_headers, factory["id"])
    assert period["status"] == "active"

    # Simulate time passing without changing the stored snapshot.
    _set_period_dates(
        client,
        period["id"],
        today - timedelta(days=30),
        today - timedelta(days=1),
    )

    reread = client.get(f"{SUBSCRIPTIONS_URL}/{period['id']}").json()
    assert reread["status"] == "active"
    assert reread["effective_status"] == "expired"

    history = client.get(
        f"/api/v1/admin/factories/{factory['id']}/subscriptions"
    ).json()
    assert history["items"][0]["status"] == "active"
    assert history["items"][0]["effective_status"] == "expired"


def test_cancelled_period_reports_terminal_effective_status(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    period = _create_period(client, write_headers, factory["id"])

    cancelled = _cancel(client, write_headers, period["id"])
    assert cancelled.status_code == 200
    body = cancelled.json()
    assert body["status"] == "cancelled"
    assert body["effective_status"] == "cancelled"


def test_unknown_subscription_returns_404(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    assert client.get(f"{SUBSCRIPTIONS_URL}/999999").status_code == 404
    assert _renew(
        client, write_headers, 999999, today + timedelta(days=10)
    ).status_code == 404
    assert _cancel(client, write_headers, 999999).status_code == 404


def test_subscription_response_hides_internal_fields(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    period = _create_period(client, write_headers, factory["id"])
    response = client.get(f"{SUBSCRIPTIONS_URL}/{period['id']}")
    text = response.text.lower()
    assert "account_code" not in text
    assert "password" not in text
    assert "token" not in text
    assert "csrf" not in text


def test_subscription_audit_contains_no_secrets(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    original = _create_period(client, write_headers, factory["id"])
    _renew(client, write_headers, original["id"], today + timedelta(days=60))
    _cancel(client, write_headers, original["id"], "no longer needed")

    subscription_events = [
        event for event in _events(client) if event.event_type.startswith("subscription.")
    ]
    assert {event.event_type for event in subscription_events} >= {
        "subscription.created",
        "subscription.renewed",
        "subscription.cancelled",
    }
    for event in subscription_events:
        blob = (event.details or "").lower()
        assert "password" not in blob
        assert "token" not in blob
        assert "csrf" not in blob
        assert "$argon2" not in blob
        assert event.actor_type == "admin"
        assert event.actor_id is not None


def test_concurrent_overlapping_creates_are_serialized(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    payload = {
        "factory_account_id": factory["id"],
        "starts_on": today.isoformat(),
        "ends_on": (today + timedelta(days=30)).isoformat(),
    }
    barrier = threading.Barrier(2)

    def _post():
        barrier.wait(timeout=10)
        return client.post(SUBSCRIPTIONS_URL, json=payload, headers=write_headers)

    with ThreadPoolExecutor(max_workers=2) as pool:
        futures = [pool.submit(_post) for _ in range(2)]
        responses = [future.result(timeout=30) for future in futures]

    assert sorted(response.status_code for response in responses) == [201, 409]
    conflict = next(response for response in responses if response.status_code == 409)
    assert "overlaps" in conflict.json()["detail"].lower()

    history = client.get(
        f"/api/v1/admin/factories/{factory['id']}/subscriptions"
    ).json()
    assert history["total"] == 1


def test_concurrent_renewals_do_not_create_overlapping_periods(
    client, create_factory, write_headers
) -> None:
    factory = create_factory()
    today = _today()
    original = _create_period(client, write_headers, factory["id"])
    barrier = threading.Barrier(2)

    def _post(days: int):
        barrier.wait(timeout=10)
        return _renew(
            client,
            write_headers,
            original["id"],
            today + timedelta(days=days),
        )

    with ThreadPoolExecutor(max_workers=2) as pool:
        futures = [pool.submit(_post, 60), pool.submit(_post, 90)]
        responses = [future.result(timeout=30) for future in futures]

    assert sorted(response.status_code for response in responses) == [201, 409]
    conflict = next(response for response in responses if response.status_code == 409)
    assert "latest renewable" in conflict.json()["detail"].lower()

    history = client.get(
        f"/api/v1/admin/factories/{factory['id']}/subscriptions"
    ).json()
    assert history["total"] == 2
    periods = sorted(history["items"], key=lambda item: item["starts_on"])
    assert periods[0]["ends_on"] < periods[1]["starts_on"]
