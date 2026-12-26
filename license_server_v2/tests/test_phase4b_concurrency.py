"""Phase 4B cross-resource concurrency and authoritative-time tests."""

from __future__ import annotations

import threading
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta

from sqlalchemy import select, text

from app.db import Database
from app.models import (
    AuthorizedDevice,
    DeviceChallenge,
    DeviceEnrollmentToken,
    utcnow,
)
from tests.phase4_helpers import FACTORIES_URL


def _devices(phase4, factory_id: int) -> list[AuthorizedDevice]:
    session = phase4.session()
    try:
        return list(
            session.scalars(
                select(AuthorizedDevice).where(
                    AuthorizedDevice.factory_account_id == factory_id
                )
            )
        )
    finally:
        session.close()


def _token_rows(phase4) -> list[DeviceEnrollmentToken]:
    session = phase4.session()
    try:
        return list(session.scalars(select(DeviceEnrollmentToken)))
    finally:
        session.close()


def _challenge_rows(phase4) -> list[DeviceChallenge]:
    session = phase4.session()
    try:
        return list(session.scalars(select(DeviceChallenge)))
    finally:
        session.close()


def test_same_challenge_can_only_be_consumed_once(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    key, device, _ = phase4.enroll_device(factory["id"])
    challenge = phase4.challenge(device["device_fingerprint"]).json()

    barrier = threading.Barrier(2)

    def _validate():
        barrier.wait(timeout=10)
        return phase4.validate(device["device_fingerprint"], challenge, key)

    with ThreadPoolExecutor(max_workers=2) as pool:
        responses = [
            future.result(timeout=30)
            for future in [pool.submit(_validate) for _ in range(2)]
        ]

    assert sorted(response.status_code for response in responses) == [200, 401]
    rejected = next(r for r in responses if r.status_code == 401)
    assert rejected.json()["detail"]["reason"] == "challenge_reused"

    session = phase4.session()
    try:
        record = session.scalar(
            select(DeviceChallenge).where(
                DeviceChallenge.challenge_id == challenge["challenge_id"]
            )
        )
        assert record is not None
        assert record.consumed_at is not None
    finally:
        session.close()

    outcomes = sorted(record.outcome for record in phase4.validation_records())
    assert outcomes == ["denied", "issued"]
    denied = [r for r in phase4.validation_records() if r.outcome == "denied"][0]
    assert denied.reason == "challenge_reused"


def test_same_enrollment_token_can_only_be_consumed_once(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=5)
    raw, _ = phase4.issue_token(factory["id"])
    key_a = phase4.new_device_key()
    key_b = phase4.new_device_key()
    barrier = threading.Barrier(2)

    def _enroll(key):
        barrier.wait(timeout=10)
        return phase4.enroll(raw, key)

    with ThreadPoolExecutor(max_workers=2) as pool:
        responses = [
            future.result(timeout=30)
            for future in [
                pool.submit(_enroll, key_a),
                pool.submit(_enroll, key_b),
            ]
        ]

    assert sorted(response.status_code for response in responses) == [201, 409]
    rejected = next(r for r in responses if r.status_code == 409)
    assert rejected.json()["detail"]["reason"] == "enrollment_token_used"
    assert len(_devices(phase4, factory["id"])) == 1
    used = [token for token in _token_rows(phase4) if token.used_at is not None]
    assert len(used) == 1


def test_concurrent_enrollments_respect_the_exact_device_limit(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=2)
    tokens = [phase4.issue_token(factory["id"])[0] for _ in range(3)]
    keys = [phase4.new_device_key() for _ in range(3)]
    barrier = threading.Barrier(3)

    def _enroll(index):
        barrier.wait(timeout=10)
        return phase4.enroll(tokens[index], keys[index])

    with ThreadPoolExecutor(max_workers=3) as pool:
        responses = [
            future.result(timeout=30)
            for future in [pool.submit(_enroll, index) for index in range(3)]
        ]

    assert sorted(response.status_code for response in responses) == [201, 201, 409]
    rejected = next(r for r in responses if r.status_code == 409)
    assert rejected.json()["detail"]["reason"] == "device_limit_reached"
    assert len(_devices(phase4, factory["id"])) == 2


def test_enrollment_and_factory_deactivation_commit_in_a_consistent_order(
    phase4,
) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=2)
    token, _ = phase4.issue_token(factory["id"])
    key = phase4.new_device_key()
    barrier = threading.Barrier(2)

    def _enroll():
        barrier.wait(timeout=10)
        return phase4.enroll(token, key)

    def _deactivate():
        barrier.wait(timeout=10)
        return phase4.client.post(
            f"{FACTORIES_URL}/{factory['id']}/deactivate", headers=phase4.headers
        )

    with ThreadPoolExecutor(max_workers=2) as pool:
        enroll_future = pool.submit(_enroll)
        deactivate_future = pool.submit(_deactivate)
        enrollment = enroll_future.result(timeout=30)
        deactivation = deactivate_future.result(timeout=30)

    assert deactivation.status_code == 200
    assert enrollment.status_code in {201, 403}
    if enrollment.status_code == 201:
        # Enrollment committed first; the deactivation that followed must be
        # visible to every later challenge.
        assert enrollment.json()["device_fingerprint"].startswith("sha256:")
        fingerprint = enrollment.json()["device_fingerprint"]
        assert phase4.challenge(fingerprint).json()["detail"]["reason"] == (
            "factory_suspended"
        )
    else:
        # Deactivation committed first; the enrollment transaction observed it.
        assert enrollment.json()["detail"]["reason"] == "factory_suspended"

    stored = phase4.client.get(
        f"{FACTORIES_URL}/{factory['id']}", headers=phase4.headers
    )
    assert stored.json()["status"] == "suspended"


def test_validation_and_subscription_cancellation_commit_in_a_consistent_order(
    phase4,
) -> None:
    factory = phase4.create_factory()
    period = phase4.create_subscription(factory["id"])
    key, device, _ = phase4.enroll_device(factory["id"])
    challenge = phase4.challenge(device["device_fingerprint"]).json()
    barrier = threading.Barrier(2)

    def _validate():
        barrier.wait(timeout=10)
        return phase4.validate(device["device_fingerprint"], challenge, key)

    def _cancel():
        barrier.wait(timeout=10)
        return phase4.client.post(
            f"/api/v1/admin/subscriptions/{period['id']}/cancel",
            json={},
            headers=phase4.headers,
        )

    with ThreadPoolExecutor(max_workers=2) as pool:
        validate_future = pool.submit(_validate)
        cancel_future = pool.submit(_cancel)
        validation = validate_future.result(timeout=30)
        cancellation = cancel_future.result(timeout=30)

    assert cancellation.status_code == 200
    assert validation.status_code in {200, 403}
    if validation.status_code == 200:
        # The lease was issued before the cancel committed. Every later
        # validation must observe the cancellation.
        assert phase4.validation_records()[-1].outcome == "issued"
        follow_up = phase4.validate_device(device["device_fingerprint"], key)
        assert follow_up.status_code == 403
        assert follow_up.json()["detail"]["reason"] == "subscription_cancelled"
    else:
        assert validation.json()["detail"]["reason"] == "subscription_cancelled"


def test_validation_and_device_revocation_commit_in_a_consistent_order(
    phase4,
) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    key, device, _ = phase4.enroll_device(factory["id"])
    challenge = phase4.challenge(device["device_fingerprint"]).json()
    barrier = threading.Barrier(2)

    def _validate():
        barrier.wait(timeout=10)
        return phase4.validate(device["device_fingerprint"], challenge, key)

    def _revoke():
        barrier.wait(timeout=10)
        return phase4.client.post(
            f"{FACTORIES_URL}/{factory['id']}/devices/{device['device_id']}/revoke",
            headers=phase4.headers,
        )

    with ThreadPoolExecutor(max_workers=2) as pool:
        validate_future = pool.submit(_validate)
        revoke_future = pool.submit(_revoke)
        validation = validate_future.result(timeout=30)
        revocation = revoke_future.result(timeout=30)

    assert revocation.status_code == 200
    assert validation.status_code in {200, 403}
    if validation.status_code == 403:
        assert validation.json()["detail"]["reason"] == "device_revoked"

    assert phase4.device(device["device_fingerprint"]).status == "revoked"
    follow_up = phase4.challenge(device["device_fingerprint"])
    assert follow_up.status_code == 403


def test_expiry_is_evaluated_after_the_write_lock_is_acquired(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    raw, body = phase4.issue_token(factory["id"])
    key = phase4.new_device_key()

    # Expires while the enrollment request is still waiting for the lock.
    phase4.set_token_expiry(body["id"], utcnow() + timedelta(seconds=1))

    holder = Database(phase4.settings.database_url, busy_timeout_ms=5000)
    holder_session = holder.session()
    holder_session.execute(text("BEGIN IMMEDIATE"))
    holder_session.execute(
        text(
            "INSERT INTO public_endpoint_rate_limits "
            "(endpoint, source, window_start, count) "
            "VALUES ('lock', 'lock', '2026-01-01 00:00:00', 1)"
        )
    )
    try:
        with ThreadPoolExecutor(max_workers=1) as pool:
            future = pool.submit(phase4.enroll, raw, key)
            time.sleep(2.0)
            holder_session.commit()
            response = future.result(timeout=30)
    finally:
        holder_session.close()
        holder.dispose()

    # The token was still valid when the request arrived, but not when the
    # write transaction finally acquired the lock. The request must not
    # capture time before waiting.
    assert response.status_code == 401, response.text
    assert response.json()["detail"]["reason"] == "enrollment_token_expired"
    assert _devices(phase4, factory["id"]) == []
    assert all(token.used_at is None for token in _token_rows(phase4))


def test_enrollment_and_token_revocation_commit_in_a_consistent_order(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=2)
    raw, body = phase4.issue_token(factory["id"])
    key = phase4.new_device_key()
    barrier = threading.Barrier(2)

    def _enroll():
        barrier.wait(timeout=10)
        return phase4.enroll(raw, key)

    def _revoke():
        barrier.wait(timeout=10)
        return phase4.client.post(
            f"/api/v1/admin/enrollment-tokens/{body['id']}/revoke",
            headers=phase4.headers,
        )

    with ThreadPoolExecutor(max_workers=2) as pool:
        enroll_future = pool.submit(_enroll)
        revoke_future = pool.submit(_revoke)
        enrollment = enroll_future.result(timeout=30)
        revocation = revoke_future.result(timeout=30)

    assert sorted([enrollment.status_code, revocation.status_code]) in (
        [201, 409],
        [200, 401],
    )
    token = _token_rows(phase4)[0]
    if enrollment.status_code == 201:
        assert revocation.status_code == 409
        assert token.used_at is not None
        assert token.revoked_at is None
        assert len(_devices(phase4, factory["id"])) == 1
    else:
        assert revocation.status_code == 200
        assert enrollment.json()["detail"]["reason"] == "enrollment_token_revoked"
        assert token.used_at is None
        assert token.revoked_at is not None
        assert _devices(phase4, factory["id"]) == []


def test_active_device_count_equal_to_the_limit_still_allows_leases(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=2)
    first_key, first, _ = phase4.enroll_device(factory["id"])
    second_key, second, _ = phase4.enroll_device(factory["id"])

    # The limit is a maximum, not a strict-less-than bound: both enrolled
    # devices may validate when the count equals max_devices.
    for key, device in ((first_key, first), (second_key, second)):
        response = phase4.validate_device(device["device_fingerprint"], key)
        assert response.status_code == 200, response.text
    assert len(_devices(phase4, factory["id"])) == 2


def test_challenges_are_created_inside_the_serialized_write(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"])
    _, device, _ = phase4.enroll_device(factory["id"])

    # Concurrent challenge creation must neither fail nor duplicate ids, and
    # the cleanup pass must not delete a challenge the same request just added.
    barrier = threading.Barrier(4)

    def _challenge():
        barrier.wait(timeout=10)
        return phase4.challenge(device["device_fingerprint"])

    with ThreadPoolExecutor(max_workers=4) as pool:
        responses = [
            future.result(timeout=30)
            for future in [pool.submit(_challenge) for _ in range(4)]
        ]

    assert all(response.status_code == 201 for response in responses), [
        response.text for response in responses
    ]
    ids = {response.json()["challenge_id"] for response in responses}
    assert len(ids) == 4
    assert len(_challenge_rows(phase4)) == 4
