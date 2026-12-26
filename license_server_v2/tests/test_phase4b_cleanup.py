"""Phase 4B bounded retention and cleanup of temporary device records."""

from __future__ import annotations

from datetime import timedelta

from sqlalchemy import select

from app.models import (
    AuthorizedDevice,
    DeviceChallenge,
    DeviceEnrollmentToken,
    utcnow,
)
from app.services.devices import cleanup_temporary_device_records
from app.services.transactions import write_transaction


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


def _challenge_rows(phase4) -> list[DeviceChallenge]:
    session = phase4.session()
    try:
        return list(
            session.scalars(
                select(DeviceChallenge).order_by(DeviceChallenge.id)
            )
        )
    finally:
        session.close()


def _device(phase4, fingerprint: str) -> AuthorizedDevice:
    device = phase4.device(fingerprint)
    assert device is not None
    return device


def test_consumed_challenge_is_deleted_by_the_next_challenge(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    key, device, _ = phase4.enroll_device(factory["id"])
    challenge = phase4.challenge(device["device_fingerprint"]).json()
    assert phase4.validate(device["device_fingerprint"], challenge, key).status_code == 200
    assert phase4.challenge_record(challenge["challenge_id"]).consumed_at is not None

    replacement = phase4.challenge(device["device_fingerprint"])
    assert replacement.status_code == 201, replacement.text
    assert phase4.challenge_record(challenge["challenge_id"]) is None
    rows = _challenge_rows(phase4)
    assert len(rows) == 1
    assert rows[0].challenge_id == replacement.json()["challenge_id"]


def test_expired_challenge_is_deleted_but_active_ones_are_kept(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    _, device, _ = phase4.enroll_device(factory["id"])
    live = phase4.challenge(device["device_fingerprint"]).json()
    expiring = phase4.challenge(device["device_fingerprint"]).json()
    phase4.set_challenge_expiry(
        expiring["challenge_id"], utcnow() - timedelta(seconds=5)
    )

    fresh = phase4.challenge(device["device_fingerprint"])
    assert fresh.status_code == 201, fresh.text
    assert phase4.challenge_record(expiring["challenge_id"]) is None
    # Live challenges are never removed during routine cleanup.
    assert phase4.challenge_record(live["challenge_id"]) is not None


def test_used_token_is_retained_for_the_retention_period(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    _, device, token_body = phase4.enroll_device(factory["id"])
    used = _token_rows(phase4)[0]
    assert used.id == token_body["id"]
    assert used.used_at is not None

    # Cleanup runs on every challenge; a just-used token stays visible.
    assert phase4.challenge(device["device_fingerprint"]).status_code == 201
    assert [token.id for token in _token_rows(phase4)] == [used.id]

    phase4.set_token_used(used.id, utcnow() - timedelta(days=8))
    assert phase4.challenge(device["device_fingerprint"]).status_code == 201
    assert _token_rows(phase4) == []


def test_active_token_is_never_deleted(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    _, device, _ = phase4.enroll_device(factory["id"])
    active_token, _ = phase4.issue_token(factory["id"])

    session = phase4.session()
    try:
        token = session.get(DeviceEnrollmentToken, _token_rows(phase4)[-1].id)
        assert token is not None
        token.expires_at = utcnow() + timedelta(days=30)
        session.commit()
    finally:
        session.close()

    assert phase4.challenge(device["device_fingerprint"]).status_code == 201
    ids = [token.token_hash for token in _token_rows(phase4)]
    from app.security.tokens import hash_token

    assert hash_token(active_token) in ids


def test_revoked_token_is_retained_until_the_retention_cutoff(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    _, device, _ = phase4.enroll_device(factory["id"])
    _, body = phase4.issue_token(factory["id"])
    revoke = phase4.client.post(
        f"/api/v1/admin/enrollment-tokens/{body['id']}/revoke",
        headers=phase4.headers,
    )
    assert revoke.status_code == 200

    # Move the used token out of the way so only the revoked one is visible.
    used = _token_rows(phase4)[0]
    phase4.set_token_used(used.id, utcnow() - timedelta(days=8))
    assert phase4.challenge(device["device_fingerprint"]).status_code == 201
    remaining = [token.id for token in _token_rows(phase4)]
    assert remaining == [body["id"]]

    session = phase4.session()
    try:
        token = session.get(DeviceEnrollmentToken, body["id"])
        assert token is not None
        token.revoked_at = utcnow() - timedelta(days=8)
        session.commit()
    finally:
        session.close()

    assert phase4.challenge(device["device_fingerprint"]).status_code == 201
    assert _token_rows(phase4) == []


def test_cleanup_service_reports_exactly_what_it_deleted(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    key, device, _ = phase4.enroll_device(factory["id"])
    fingerprint = device["device_fingerprint"]
    stored = _device(phase4, fingerprint)
    now = utcnow()

    session = phase4.session()
    try:
        session.add_all(
            [
                DeviceChallenge(
                    authorized_device_id=stored.id,
                    challenge_id="active-challenge",
                    challenge="active-nonce",
                    expires_at=now + timedelta(minutes=5),
                ),
                DeviceChallenge(
                    authorized_device_id=stored.id,
                    challenge_id="used-challenge",
                    challenge="used-nonce",
                    expires_at=now + timedelta(minutes=5),
                    consumed_at=now,
                ),
                DeviceChallenge(
                    authorized_device_id=stored.id,
                    challenge_id="expired-challenge",
                    challenge="expired-nonce",
                    expires_at=now - timedelta(minutes=1),
                ),
            ]
        )
        session.commit()
    finally:
        session.close()

    session = phase4.session()
    try:
        with write_transaction(session):
            deleted_challenges, deleted_tokens = cleanup_temporary_device_records(
                session, now=now, token_retention_days=7
            )
            session.commit()
    finally:
        session.close()

    assert deleted_challenges == 2
    # The enrollment token was used moments ago and is inside retention.
    assert deleted_tokens == 0
    challenge_ids = {row.challenge_id for row in _challenge_rows(phase4)}
    assert challenge_ids == {"active-challenge"}

    session = phase4.session()
    try:
        used = _token_rows(phase4)[0]
        used.used_at = now - timedelta(days=8)
        session.merge(used)
        session.commit()
    finally:
        session.close()

    session = phase4.session()
    try:
        with write_transaction(session):
            deleted_challenges, deleted_tokens = cleanup_temporary_device_records(
                session, now=now, token_retention_days=7
            )
            session.commit()
    finally:
        session.close()

    assert deleted_challenges == 0
    assert deleted_tokens == 1
    assert _token_rows(phase4) == []


def test_cleanup_never_touches_a_valid_unused_token(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=2)
    _, device, _ = phase4.enroll_device(factory["id"])
    raw, body = phase4.issue_token(factory["id"])

    session = phase4.session()
    try:
        token = session.get(DeviceEnrollmentToken, body["id"])
        assert token is not None
        # Old creation time does not matter; expiry governs validity.
        token.expires_at = utcnow() + timedelta(days=1)
        session.commit()
    finally:
        session.close()

    assert phase4.challenge(device["device_fingerprint"]).status_code == 201
    assert body["id"] in [token.id for token in _token_rows(phase4)]
    # And the token still works for enrollment.
    assert phase4.enroll(raw, phase4.new_device_key()).status_code == 201
