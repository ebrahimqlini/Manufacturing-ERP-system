"""End-to-end admin workflows and write protection on isolated test databases."""

from __future__ import annotations

from datetime import date, datetime, timedelta, timezone

import pytest

from tests.auth_helpers import STRONG_PASSWORD
from tests.phase4_helpers import FACTORIES_URL, SUBSCRIPTIONS_URL

LOGIN_URL = "/api/v1/admin/auth/login"
TOKENS_URL = "/api/v1/admin/enrollment-tokens"


def _relogin(phase4) -> str:
    response = phase4.client.post(
        LOGIN_URL,
        json={"username": "platformadmin", "password": STRONG_PASSWORD},
        headers={"Origin": phase4.headers["Origin"]},
    )
    assert response.status_code == 200, response.text
    return response.json()["csrf_token"]


def test_complete_admin_workflow_on_a_test_database(phase4) -> None:
    factory = phase4.create_factory()
    assert factory["status"] == "active"

    start = date.today()
    period = phase4.create_subscription(
        factory["id"],
        starts_on=start,
        ends_on=start + timedelta(days=30),
        max_devices=1,
    )
    assert period["factory_account_id"] == factory["id"]
    assert period["max_devices"] == 1

    renewal = phase4.client.post(
        f"{SUBSCRIPTIONS_URL}/{period['id']}/renew",
        json={"ends_on": (start + timedelta(days=90)).isoformat()},
        headers=phase4.headers,
    )
    assert renewal.status_code == 201, renewal.text
    renewal_body = renewal.json()
    assert renewal_body["factory_account_id"] == factory["id"]

    cancelled = phase4.client.post(
        f"{SUBSCRIPTIONS_URL}/{renewal_body['id']}/cancel",
        json={"reason": "workflow test"},
        headers=phase4.headers,
    )
    assert cancelled.status_code == 200, cancelled.text
    assert cancelled.json()["status"] == "cancelled"

    token, token_body = phase4.issue_token(factory["id"], expires_in_minutes=5)
    assert token_body["token"] == token
    assert token

    listed = phase4.client.get(
        f"{FACTORIES_URL}/{factory['id']}/enrollment-tokens",
        headers=phase4.headers,
    ).json()
    assert listed["items"]
    assert all(item["token"] is None for item in listed["items"])

    revoked = phase4.client.post(
        f"{TOKENS_URL}/{token_body['id']}/revoke",
        headers=phase4.headers,
    )
    assert revoked.status_code == 200, revoked.text
    assert revoked.json()["token"] is None

    reused = phase4.enroll(token, phase4.new_device_key())
    assert reused.status_code == 401, reused.text
    assert reused.json()["detail"]["reason"] == "enrollment_token_revoked"


def test_consumed_and_expired_tokens_cannot_be_reused(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=2)

    token, _ = phase4.issue_token(factory["id"], expires_in_minutes=5)
    first = phase4.enroll(token, phase4.new_device_key())
    assert first.status_code == 201, first.text

    consumed = phase4.enroll(token, phase4.new_device_key())
    assert consumed.status_code == 409, consumed.text
    assert consumed.json()["detail"]["reason"] == "enrollment_token_used"

    expired_token, expired_body = phase4.issue_token(
        factory["id"], expires_in_minutes=5
    )
    phase4.set_token_expiry(
        expired_body["id"],
        datetime.now(timezone.utc) - timedelta(minutes=1),
    )
    expired = phase4.enroll(expired_token, phase4.new_device_key())
    assert expired.status_code == 401, expired.text
    assert expired.json()["detail"]["reason"] == "enrollment_token_expired"


def test_invalid_admin_requests_are_rejected(phase4) -> None:
    missing_factory = phase4.client.post(
        SUBSCRIPTIONS_URL,
        json={
            "factory_account_id": 9999,
            "starts_on": "2026-01-01",
            "ends_on": "2026-02-01",
            "max_devices": 1,
        },
        headers=phase4.headers,
    )
    assert missing_factory.status_code == 404

    factory = phase4.create_factory()
    invalid_dates = phase4.client.post(
        SUBSCRIPTIONS_URL,
        json={
            "factory_account_id": factory["id"],
            "starts_on": "2026-02-01",
            "ends_on": "2026-01-01",
            "max_devices": 1,
        },
        headers=phase4.headers,
    )
    # Date ordering is a service rule (existing 400 contract).
    assert invalid_dates.status_code == 400

    malformed_date = phase4.client.post(
        SUBSCRIPTIONS_URL,
        json={
            "factory_account_id": factory["id"],
            "starts_on": "not-a-date",
            "ends_on": "2026-01-01",
            "max_devices": 1,
        },
        headers=phase4.headers,
    )
    # Schema-level invalid data is 422.
    assert malformed_date.status_code == 422

    missing_token_factory = phase4.client.post(
        f"{FACTORIES_URL}/9999/enrollment-tokens",
        json={},
        headers=phase4.headers,
    )
    assert missing_token_factory.status_code == 404


WRITE_CASES = [
    ("post", "/api/v1/admin/factories", {
        "username": "guard_factory",
        "factory_name": "Guard Factory",
        "email": "guard@example.com",
        "owner_name": "Guard Owner",
        "owner_phone": "01012345678",
    }),
    ("patch", "/api/v1/admin/factories/1", {"factory_name": "Guard Renamed"}),
    ("delete", "/api/v1/admin/factories/1", None),
    ("post", "/api/v1/admin/factories/1/activate", None),
    ("post", "/api/v1/admin/factories/1/deactivate", None),
    ("post", "/api/v1/admin/subscriptions", {
        "factory_account_id": 1,
        "starts_on": "2026-01-01",
        "ends_on": "2026-02-01",
        "max_devices": 1,
    }),
    ("post", "/api/v1/admin/subscriptions/1/renew", {"ends_on": "2026-03-01"}),
    ("post", "/api/v1/admin/subscriptions/1/cancel", {}),
    ("post", "/api/v1/admin/factories/1/enrollment-tokens", {}),
    ("post", "/api/v1/admin/enrollment-tokens/1/revoke", None),
    ("post", "/api/v1/admin/factories/1/devices/1/revoke", None),
    ("post", "/api/v1/admin/auth/change-password", {
        "current_password": "irrelevant",
        "new_password": "irrelevant",
    }),
    ("post", "/api/v1/admin/auth/logout", None),
]


@pytest.mark.parametrize(("method", "path", "body"), WRITE_CASES)
def test_admin_writes_require_session_csrf_and_origin(
    phase4, method: str, path: str, body
) -> None:
    request = getattr(phase4.client, method)
    origin = phase4.headers["Origin"]

    phase4.client.cookies.clear()
    kwargs = {"headers": {"Origin": origin}}
    if body is not None:
        kwargs["json"] = body
    unauthenticated = request(path, **kwargs)
    assert unauthenticated.status_code == 401, unauthenticated.text

    csrf = _relogin(phase4)
    kwargs = {"headers": {"Origin": origin}}
    if body is not None:
        kwargs["json"] = body
    without_csrf = request(path, **kwargs)
    assert without_csrf.status_code == 403, without_csrf.text

    kwargs = {"headers": {"Origin": "https://evil.invalid", "X-CSRF-Token": csrf}}
    if body is not None:
        kwargs["json"] = body
    wrong_origin = request(path, **kwargs)
    assert wrong_origin.status_code == 403, wrong_origin.text


def test_login_requires_an_allowed_origin(phase4) -> None:
    response = phase4.client.post(
        LOGIN_URL,
        json={"username": "platformadmin", "password": STRONG_PASSWORD},
        headers={"Origin": "https://evil.invalid"},
    )
    assert response.status_code == 403
