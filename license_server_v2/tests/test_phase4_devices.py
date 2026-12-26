"""Phase 4 device enrollment, token, challenge and revocation tests."""

from __future__ import annotations

import threading
from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta

from sqlalchemy import select

from app.models import (
    AuditEvent,
    AuthorizedDevice,
    DeviceChallenge,
    DeviceEnrollmentToken,
    utcnow,
)
from app.security.tokens import hash_token
from tests.phase4_helpers import (
    CHALLENGE_URL,
    ENROLL_URL,
    FACTORIES_URL,
    sign_bytes,
)


def _token_rows(phase4) -> list[DeviceEnrollmentToken]:
    session = phase4.session()
    try:
        return list(
            session.scalars(
                select(DeviceEnrollmentToken).order_by(DeviceEnrollmentToken.id)
            )
        )
    finally:
        session.close()


def test_enrollment_token_is_returned_once_and_never_stored_raw(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    raw, body = phase4.issue_token(factory["id"])

    rows = _token_rows(phase4)
    assert len(rows) == 1
    assert rows[0].token_hash == hash_token(raw)
    assert raw != rows[0].token_hash
    assert body["token"] == raw

    listing = phase4.client.get(
        f"{FACTORIES_URL}/{factory['id']}/enrollment-tokens",
        headers=phase4.headers,
    )
    assert listing.status_code == 200
    item = listing.json()["items"][0]
    assert item["token"] is None
    assert item["status"] == "active"

    events = phase4.audit_events()
    issued = [e for e in events if e.event_type == "device.enrollment_token_issued"]
    assert issued
    assert raw not in (issued[0].details or "")
    assert rows[0].token_hash not in (issued[0].details or "")


def test_valid_enrollment_binds_the_key_fingerprint_to_the_factory(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=2)
    key, body, token_body = phase4.enroll_device(factory["id"])

    assert body["factory_account_id"] == factory["id"]
    assert body["factory_username"] == factory["username"]
    assert body["device_fingerprint"].startswith("sha256:")
    assert body["status"] == "active"

    device = phase4.device(body["device_fingerprint"])
    assert device is not None
    assert device.factory_account_id == factory["id"]
    assert device.public_key_pem is not None
    assert "PRIVATE" not in device.public_key_pem

    token = _token_rows(phase4)[0]
    assert token.used_at is not None

    event_types = [e.event_type for e in phase4.audit_events()]
    assert "device.enrolled" in event_types
    assert "device.enrollment_token_used" in event_types


def test_expired_enrollment_token_is_rejected(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    raw, body = phase4.issue_token(factory["id"])
    phase4.set_token_expiry(body["id"], utcnow() - timedelta(minutes=1))

    key = phase4.new_device_key()
    response = phase4.enroll(raw, key)
    assert response.status_code == 401
    assert response.json()["detail"]["reason"] == "enrollment_token_expired"
    assert _token_rows(phase4)[0].used_at is None

    session = phase4.session()
    try:
        count = len(list(session.scalars(select(AuthorizedDevice))))
    finally:
        session.close()
    assert count == 0


def test_used_enrollment_token_cannot_be_reused(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=3)
    raw, body = phase4.issue_token(factory["id"])
    first_key = phase4.new_device_key()
    assert phase4.enroll(raw, first_key).status_code == 201

    second_key = phase4.new_device_key()
    response = phase4.enroll(raw, second_key)
    assert response.status_code == 409
    assert response.json()["detail"]["reason"] == "enrollment_token_used"


def test_token_is_bound_to_the_issuing_factory(phase4) -> None:
    first = phase4.create_factory(username="token_factory_a")
    second = phase4.create_factory(username="token_factory_b")
    phase4.create_subscription(first["id"], max_devices=2)
    phase4.create_subscription(second["id"], max_devices=2)

    token_a, _ = phase4.issue_token(first["id"])
    key = phase4.new_device_key()
    response = phase4.enroll(token_a, key)
    assert response.status_code == 201
    assert response.json()["factory_account_id"] == first["id"]

    # The same device key cannot claim a different factory.
    token_b, _ = phase4.issue_token(second["id"])
    forged = phase4.enroll(token_b, key)
    assert forged.status_code == 409
    assert forged.json()["detail"]["reason"] == "device_conflict"

    # The enrollment request has no trusted account-id field at all.
    other_key = phase4.new_device_key()
    extra = phase4.enroll(token_b, other_key, factory_account_id=second["id"])
    assert extra.status_code == 422


def test_device_limit_is_enforced_at_enrollment(phase4) -> None:
    factory = phase4.create_factory()
    period = phase4.create_subscription(factory["id"], max_devices=1)

    first_token, _ = phase4.issue_token(factory["id"])
    first_key = phase4.new_device_key()
    assert phase4.enroll(first_token, first_key).status_code == 201

    second_token, _ = phase4.issue_token(factory["id"])
    second_key = phase4.new_device_key()
    response = phase4.enroll(second_token, second_key)
    assert response.status_code == 409
    assert response.json()["detail"]["reason"] == "device_limit_reached"

    session = phase4.session()
    try:
        devices = list(
            session.scalars(
                select(AuthorizedDevice).where(
                    AuthorizedDevice.factory_account_id == factory["id"]
                )
            )
        )
    finally:
        session.close()
    assert len(devices) == 1
    assert period["max_devices"] == 1


def test_duplicate_device_registration_is_rejected(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=3)
    token, _ = phase4.issue_token(factory["id"])
    key = phase4.new_device_key()
    assert phase4.enroll(token, key).status_code == 201

    second_token, _ = phase4.issue_token(factory["id"])
    duplicate = phase4.enroll(second_token, key)
    assert duplicate.status_code == 409
    assert duplicate.json()["detail"]["reason"] == "device_already_registered"

    session = phase4.session()
    try:
        count = len(
            list(
                session.scalars(
                    select(AuthorizedDevice).where(
                        AuthorizedDevice.factory_account_id == factory["id"]
                    )
                )
            )
        )
    finally:
        session.close()
    assert count == 1


def test_suspended_and_closed_factories_cannot_enroll(phase4) -> None:
    suspended = phase4.create_factory(username="suspended_factory")
    phase4.create_subscription(suspended["id"])
    phase4.set_factory_status(suspended["id"], "suspended")
    token, body = phase4.issue_token(suspended["id"])
    response = phase4.enroll(token, phase4.new_device_key())
    assert response.status_code == 403
    assert response.json()["detail"]["reason"] == "factory_suspended"
    assert _token_rows(phase4)[0].used_at is None

    closed = phase4.create_factory(username="closed_factory")
    phase4.create_subscription(closed["id"])
    phase4.set_factory_status(closed["id"], "closed")
    token, _ = phase4.issue_token(closed["id"])
    response = phase4.enroll(token, phase4.new_device_key())
    assert response.status_code == 403
    assert response.json()["detail"]["reason"] == "factory_closed"


def test_future_subscription_allows_pre_enrollment_but_not_a_lease(phase4) -> None:
    from datetime import timedelta

    factory = phase4.create_factory()
    start = utcnow().date() + timedelta(days=5)
    phase4.create_subscription(
        factory["id"], starts_on=start, ends_on=start + timedelta(days=30)
    )
    token, _ = phase4.issue_token(factory["id"])
    key = phase4.new_device_key()
    enrollment = phase4.enroll(token, key)
    assert enrollment.status_code == 201

    fingerprint = enrollment.json()["device_fingerprint"]
    challenge = phase4.challenge(fingerprint)
    assert challenge.status_code == 201
    validation = phase4.validate(fingerprint, challenge.json(), key)
    assert validation.status_code == 403
    assert validation.json()["detail"]["reason"] == "subscription_not_started"


def test_admin_can_list_view_and_revoke_devices_without_deleting_history(
    phase4,
) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    _, device, _ = phase4.enroll_device(factory["id"])
    device_id = device["device_id"]

    listing = phase4.client.get(
        f"{FACTORIES_URL}/{factory['id']}/devices", headers=phase4.headers
    )
    assert listing.status_code == 200
    assert listing.json()["total"] == 1
    assert listing.json()["items"][0]["device_fingerprint"] == device["device_fingerprint"]

    single = phase4.client.get(
        f"{FACTORIES_URL}/{factory['id']}/devices/{device_id}",
        headers=phase4.headers,
    )
    assert single.status_code == 200
    assert single.json()["status"] == "active"
    assert single.json()["last_validated_at"] is None

    revoked = phase4.client.post(
        f"{FACTORIES_URL}/{factory['id']}/devices/{device_id}/revoke",
        headers=phase4.headers,
    )
    assert revoked.status_code == 200
    assert revoked.json()["status"] == "revoked"
    assert revoked.json()["revoked_at"] is not None

    session = phase4.session()
    try:
        row = session.get(AuthorizedDevice, device_id)
        assert row is not None
        assert row.status == "revoked"
    finally:
        session.close()
    event_types = [e.event_type for e in phase4.audit_events()]
    assert "device.revoked" in event_types

    again = phase4.client.post(
        f"{FACTORIES_URL}/{factory['id']}/devices/{device_id}/revoke",
        headers=phase4.headers,
    )
    assert again.status_code == 409


def test_revoked_device_cannot_request_a_challenge_or_lease(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    key, device, _ = phase4.enroll_device(factory["id"])
    fingerprint = device["device_fingerprint"]

    challenge = phase4.challenge(fingerprint)
    assert challenge.status_code == 201
    challenge_body = challenge.json()

    revoke = phase4.client.post(
        f"{FACTORIES_URL}/{factory['id']}/devices/{device['device_id']}/revoke",
        headers=phase4.headers,
    )
    assert revoke.status_code == 200

    assert phase4.challenge(fingerprint).status_code == 403
    validation = phase4.validate(fingerprint, challenge_body, key)
    assert validation.status_code == 403
    assert validation.json()["detail"]["reason"] == "device_revoked"


def test_challenge_is_single_use(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    key, device, _ = phase4.enroll_device(factory["id"])
    fingerprint = device["device_fingerprint"]

    challenge = phase4.challenge(fingerprint)
    assert challenge.status_code == 201
    assert challenge.json()["message_to_sign"].startswith(
        "manufacturing-erp-license-challenge:v1:"
    )
    body = challenge.json()
    first = phase4.validate(fingerprint, body, key)
    assert first.status_code == 200

    reused = phase4.validate(fingerprint, body, key)
    assert reused.status_code == 401
    assert reused.json()["detail"]["reason"] == "challenge_reused"


def test_invalid_signature_is_rejected_and_does_not_consume_challenge(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    key, device, _ = phase4.enroll_device(factory["id"])
    fingerprint = device["device_fingerprint"]

    challenge = phase4.challenge(fingerprint).json()
    wrong_key = phase4.new_device_key()
    invalid = phase4.validate(fingerprint, challenge, wrong_key)
    assert invalid.status_code == 401
    assert invalid.json()["detail"]["reason"] == "invalid_proof"

    record = phase4.challenge_record(challenge["challenge_id"])
    assert record is not None
    assert record.consumed_at is None

    # The same challenge still works with the correct key.
    valid = phase4.validate(fingerprint, challenge, key)
    assert valid.status_code == 200


def test_expired_challenge_is_rejected(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    key, device, _ = phase4.enroll_device(factory["id"])
    fingerprint = device["device_fingerprint"]
    challenge = phase4.challenge(fingerprint).json()
    phase4.set_challenge_expiry(
        challenge["challenge_id"], utcnow() - timedelta(seconds=1)
    )

    response = phase4.validate(fingerprint, challenge, key)
    assert response.status_code == 401
    assert response.json()["detail"]["reason"] == "challenge_expired"


def test_challenge_cannot_be_used_by_a_different_device(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=3)
    first_key, first, _ = phase4.enroll_device(factory["id"])
    second_key, second, _ = phase4.enroll_device(factory["id"])

    challenge = phase4.challenge(first["device_fingerprint"]).json()
    response = phase4.validate(second["device_fingerprint"], challenge, second_key)
    assert response.status_code == 401
    assert response.json()["detail"]["reason"] == "invalid_challenge"


def test_unknown_device_is_rejected_without_leaking_account_data(phase4) -> None:
    unknown = "sha256:" + "0" * 64
    challenge = phase4.client.post(
        CHALLENGE_URL, json={"device_fingerprint": unknown}
    )
    assert challenge.status_code == 401
    assert challenge.json()["detail"]["reason"] == "unknown_device"

    validation = phase4.client.post(
        "/api/v1/devices/validate",
        json={
            "device_fingerprint": unknown,
            "challenge_id": "missing",
            "signature": "missing",
        },
    )
    assert validation.status_code == 401
    assert validation.json()["detail"]["reason"] == "unknown_device"
    assert "owner" not in validation.text.lower()
    event_types = [e.event_type for e in phase4.audit_events()]
    assert "license.validation_denied" in event_types


def test_enrollment_token_can_be_revoked(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    raw, body = phase4.issue_token(factory["id"])

    revoke = phase4.client.post(
        f"/api/v1/admin/enrollment-tokens/{body['id']}/revoke",
        headers=phase4.headers,
    )
    assert revoke.status_code == 200
    assert revoke.json()["status"] == "revoked"
    assert revoke.json()["token"] is None

    response = phase4.enroll(raw, phase4.new_device_key())
    assert response.status_code == 401
    assert response.json()["detail"]["reason"] == "enrollment_token_revoked"

    again = phase4.client.post(
        f"/api/v1/admin/enrollment-tokens/{body['id']}/revoke",
        headers=phase4.headers,
    )
    assert again.status_code == 409


def test_concurrent_enrollment_cannot_exceed_the_device_limit(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=1)
    token_a, _ = phase4.issue_token(factory["id"])
    token_b, _ = phase4.issue_token(factory["id"])
    key_a = phase4.new_device_key()
    key_b = phase4.new_device_key()

    barrier = threading.Barrier(2)

    def enroll(token, key):
        barrier.wait()
        return phase4.enroll(token, key)

    with ThreadPoolExecutor(max_workers=2) as pool:
        futures = [
            pool.submit(enroll, token_a, key_a),
            pool.submit(enroll, token_b, key_b),
        ]
        statuses = sorted(future.result().status_code for future in futures)

    assert statuses == [201, 409]
    session = phase4.session()
    try:
        count = len(
            list(
                session.scalars(
                    select(AuthorizedDevice).where(
                        AuthorizedDevice.factory_account_id == factory["id"]
                    )
                )
            )
        )
    finally:
        session.close()
    assert count == 1


def test_new_admin_device_endpoints_require_authentication(phase4) -> None:
    factory = phase4.create_factory()
    # Log out and clear the session cookie, then retry.
    logout = phase4.client.post(
        "/api/v1/admin/auth/logout", headers=phase4.headers
    )
    assert logout.status_code == 204

    assert phase4.client.get(
        f"{FACTORIES_URL}/{factory['id']}/devices",
        headers=phase4.headers,
    ).status_code == 401
    assert phase4.client.get(
        f"{FACTORIES_URL}/{factory['id']}/enrollment-tokens",
        headers=phase4.headers,
    ).status_code == 401

def test_enrollment_rejects_a_client_supplied_factory_id(phase4) -> None:
    """Factory identity comes only from the token, never from the client."""
    factory = phase4.create_factory()
    token, _ = phase4.issue_token(factory["id"])
    key = phase4.new_device_key()
    response = phase4.enroll(token, key, factory_account_id=999)
    assert response.status_code == 422, response.text
