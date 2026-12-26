"""Phase 4 subscription validity, lease issuance and signed-contract tests."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

from cryptography.hazmat.primitives import serialization

from app.models import utcnow
from app.services.leases import (
    b64url_decode,
    canonical_json_bytes,
    subscription_grace_ends_at,
    verify_lease,
)
from tests.phase4_helpers import VALIDATE_URL


def _parse(value: str) -> datetime:
    return datetime.strptime(value, "%Y-%m-%dT%H:%M:%SZ").replace(
        tzinfo=timezone.utc
    )


def _public_pem(phase4) -> str:
    body = phase4.client.get("/api/v1/public-key").json()
    assert body["configured"] is True
    return body["public_key_pem"]


def _active_device(phase4, *, max_devices: int = 2, days: int = 30):
    factory = phase4.create_factory()
    period = phase4.create_subscription(
        factory["id"],
        starts_on=utcnow().date(),
        ends_on=utcnow().date() + timedelta(days=days),
        max_devices=max_devices,
    )
    key, device, _ = phase4.enroll_device(factory["id"])
    return factory, period, key, device


def test_active_subscription_issues_a_verifiable_signed_lease(phase4) -> None:
    factory, period, key, device = _active_device(phase4)
    response = phase4.validate_device(device["device_fingerprint"], key)
    assert response.status_code == 200, response.text
    body = response.json()

    assert body["schema_version"] == 1
    assert body["algorithm"] == "Ed25519"
    assert body["key_id"] == phase4.signing_key.key_id
    payload = body["payload"]
    assert payload["schema"] == "manufacturing-erp-license-lease"
    assert payload["schema_version"] == 1
    assert payload["algorithm"] == "Ed25519"
    assert payload["issuer"] == phase4.settings.issuer
    assert payload["kid"] == body["key_id"]
    assert payload["factory_account_id"] == factory["id"]
    assert payload["factory_username"] == factory["username"]
    assert payload["subscription_period_id"] == period["id"]
    assert payload["device_fingerprint"] == device["device_fingerprint"]
    assert payload["subscription_starts_on"] == period["starts_on"]
    assert payload["subscription_ends_on"] == period["ends_on"]

    assert b64url_decode(body["canonical_payload_b64"]) == canonical_json_bytes(payload)
    assert verify_lease(
        payload,
        body["signature"],
        _public_pem(phase4),
        expected_kid=body["key_id"],
    )

    validated_at = _parse(payload["validated_at"])
    expires_at = _parse(payload["lease_expires_at"])
    assert expires_at == validated_at + timedelta(days=14)
    assert expires_at <= _parse(payload["grace_ends_at"])

    stored = phase4.device(device["device_fingerprint"])
    assert stored is not None
    assert stored.last_validated_at is not None
    assert stored.last_seen_at is not None

    records = phase4.validation_records()
    assert len(records) == 1
    assert records[0].outcome == "issued"
    assert records[0].key_id == body["key_id"]
    assert records[0].subscription_period_id == period["id"]
    event_types = [e.event_type for e in phase4.audit_events()]
    assert "license.lease_issued" in event_types


def test_lease_expiration_is_capped_by_grace_end_when_it_is_earlier(phase4) -> None:
    factory = phase4.create_factory()
    end = utcnow().date() + timedelta(days=5)
    period = phase4.create_subscription(
        factory["id"], starts_on=utcnow().date(), ends_on=end
    )
    key, device, _ = phase4.enroll_device(factory["id"])
    body = phase4.validate_device(device["device_fingerprint"], key).json()

    grace_end = subscription_grace_ends_at(end)
    assert _parse(body["payload"]["lease_expires_at"]) == grace_end
    assert _parse(body["payload"]["lease_expires_at"]) < _parse(
        body["payload"]["validated_at"]
    ) + timedelta(days=14)
    assert period["id"] == body["payload"]["subscription_period_id"]


def test_expired_subscription_inside_grace_issues_a_capped_lease(phase4) -> None:
    factory, period, key, device = _active_device(phase4)
    end = utcnow().date() - timedelta(days=1)
    phase4.set_subscription_dates(
        period["id"], utcnow().date() - timedelta(days=30), end
    )

    response = phase4.validate_device(device["device_fingerprint"], key)
    assert response.status_code == 200, response.text
    body = response.json()
    assert _parse(body["payload"]["lease_expires_at"]) == subscription_grace_ends_at(end)

    stored = phase4.device(device["device_fingerprint"])
    assert stored is not None and stored.last_validated_at is not None


def test_expired_subscription_beyond_grace_is_denied(phase4) -> None:
    factory, period, key, device = _active_device(phase4)
    end = utcnow().date() - timedelta(days=5)
    phase4.set_subscription_dates(
        period["id"], utcnow().date() - timedelta(days=30), end
    )

    response = phase4.validate_device(device["device_fingerprint"], key)
    assert response.status_code == 403
    assert response.json()["detail"]["reason"] == "subscription_expired"

    records = phase4.validation_records()
    assert records[-1].outcome == "denied"
    assert records[-1].reason == "subscription_expired"
    assert records[-1].lease_expires_at is None


def test_cancelled_subscription_is_denied_even_inside_the_old_window(phase4) -> None:
    factory, period, key, device = _active_device(phase4)
    cancel = phase4.client.post(
        f"/api/v1/admin/subscriptions/{period['id']}/cancel",
        json={},
        headers=phase4.headers,
    )
    assert cancel.status_code == 200

    response = phase4.validate_device(device["device_fingerprint"], key)
    assert response.status_code == 403
    assert response.json()["detail"]["reason"] == "subscription_cancelled"


def test_no_subscription_is_denied(phase4) -> None:
    factory, period, key, device = _active_device(phase4)
    phase4.delete_subscription(period["id"])

    response = phase4.validate_device(device["device_fingerprint"], key)
    assert response.status_code == 403
    assert response.json()["detail"]["reason"] == "no_subscription"


def test_future_subscription_does_not_issue_a_lease(phase4) -> None:
    factory = phase4.create_factory()
    start = utcnow().date() + timedelta(days=5)
    period = phase4.create_subscription(
        factory["id"], starts_on=start, ends_on=start + timedelta(days=30)
    )
    token, _ = phase4.issue_token(factory["id"])
    device_key = phase4.new_device_key()
    enrolled = phase4.enroll(token, device_key)
    assert enrolled.status_code == 201

    response = phase4.validate_device(
        enrolled.json()["device_fingerprint"], device_key
    )
    assert response.status_code == 403
    assert response.json()["detail"]["reason"] == "subscription_not_started"
    assert period["id"] != 0


def test_factory_status_is_rechecked_on_every_validation(phase4) -> None:
    factory, period, key, device = _active_device(phase4)
    for status, reason in (
        ("suspended", "factory_suspended"),
        ("closed", "factory_closed"),
        ("pending", "factory_pending"),
    ):
        # A challenge is issued while the factory is still active, then the
        # status changes before validation so the endpoint must recheck it.
        phase4.set_factory_status(factory["id"], "active")
        challenge = phase4.challenge(device["device_fingerprint"]).json()
        phase4.set_factory_status(factory["id"], status)
        response = phase4.validate(
            device["device_fingerprint"], challenge, key
        )
        assert response.status_code == 403
        assert response.json()["detail"]["reason"] == reason


def test_device_limit_downgrade_blocks_new_leases(phase4) -> None:
    factory = phase4.create_factory()
    today = utcnow().date()
    period = phase4.create_subscription(
        factory["id"], starts_on=today, ends_on=today + timedelta(days=30),
        max_devices=2,
    )
    key_a, device_a, _ = phase4.enroll_device(factory["id"])
    phase4.enroll_device(factory["id"])

    phase4.set_subscription_max_devices(period["id"], 1)
    response = phase4.validate_device(device_a["device_fingerprint"], key_a)
    assert response.status_code == 409
    assert response.json()["detail"]["reason"] == "device_limit_reached"


def test_active_period_wins_over_a_future_period(phase4) -> None:
    factory = phase4.create_factory()
    today = utcnow().date()
    current = phase4.create_subscription(
        factory["id"], starts_on=today, ends_on=today + timedelta(days=10)
    )
    future = phase4.create_subscription(
        factory["id"],
        starts_on=today + timedelta(days=11),
        ends_on=today + timedelta(days=40),
    )
    key, device, _ = phase4.enroll_device(factory["id"])
    body = phase4.validate_device(device["device_fingerprint"], key).json()
    assert body["payload"]["subscription_period_id"] == current["id"]
    assert body["payload"]["subscription_period_id"] != future["id"]


def test_rejected_validation_is_recorded_with_a_safe_reason(phase4) -> None:
    factory = phase4.create_factory()
    today = utcnow().date()
    phase4.create_subscription(
        factory["id"],
        starts_on=today + timedelta(days=10),
        ends_on=today + timedelta(days=40),
    )
    token, _ = phase4.issue_token(factory["id"])
    key = phase4.new_device_key()
    enrolled = phase4.enroll(token, key)
    assert enrolled.status_code == 201

    response = phase4.validate_device(
        enrolled.json()["device_fingerprint"], key
    )
    assert response.status_code == 403
    assert response.json()["detail"]["reason"] == "subscription_not_started"
    assert "owner" not in response.text.lower()

    records = phase4.validation_records()
    assert records
    assert records[-1].outcome == "denied"
    assert records[-1].reason == "subscription_not_started"


def test_missing_signing_key_returns_a_controlled_503(phase4) -> None:
    factory, period, key, device = _active_device(phase4)
    private_path = phase4.settings.resolved_private_key_path
    assert private_path.is_file()
    private_path.unlink()

    response = phase4.validate_device(device["device_fingerprint"], key)
    assert response.status_code == 503
    assert response.json()["detail"]["reason"] == "signing_not_configured"

    records = phase4.validation_records()
    assert records[-1].outcome == "denied"
    assert records[-1].reason == "signing_not_configured"


def test_client_cannot_supply_authoritative_lease_fields(phase4) -> None:
    factory, period, key, device = _active_device(phase4)
    challenge = phase4.challenge(device["device_fingerprint"]).json()
    from tests.phase4_helpers import sign_bytes

    payload = {
        "device_fingerprint": device["device_fingerprint"],
        "challenge_id": challenge["challenge_id"],
        "signature": sign_bytes(key, challenge["message_to_sign"]),
        "factory_account_id": 999,
        "subscription_status": "active",
        "lease_expires_at": "2099-01-01T00:00:00Z",
    }
    response = phase4.client.post(VALIDATE_URL, json=payload)
    assert response.status_code == 422


def test_tampered_lease_payload_and_wrong_key_are_rejected(phase4) -> None:
    factory, period, key, device = _active_device(phase4)
    body = phase4.validate_device(device["device_fingerprint"], key).json()
    payload = body["payload"]

    tampered = dict(payload)
    tampered["subscription_ends_on"] = "2099-12-31"
    assert verify_lease(tampered, body["signature"], _public_pem(phase4)) is False

    other = phase4.new_device_key()
    other_public = other.public_key().public_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    ).decode("ascii")
    assert verify_lease(payload, body["signature"], other_public) is False
    assert (
        verify_lease(
            payload,
            body["signature"],
            _public_pem(phase4),
            expected_kid="ed25519:unknown",
        )
        is False
    )
