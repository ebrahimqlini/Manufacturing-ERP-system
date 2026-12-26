"""Device revocation: admin action, signed proof and rejection paths."""

from __future__ import annotations

import json

from cryptography.hazmat.primitives import serialization

from app.services.leases import b64url_decode, verify_payload_signature
from tests.auth_helpers import STRONG_PASSWORD

ADMIN_DEVICES = "/api/v1/admin/factories"


def _public_key(phase4):
    return serialization.load_pem_public_key(
        phase4.signing_key.public_key_pem.encode("ascii")
    )


def _assert_proof(phase4, proof: dict, factory_id: int, fingerprint: str) -> dict:
    payload = json.loads(b64url_decode(proof["canonical_payload_b64"]))
    assert verify_payload_signature(
        payload, proof["signature"], _public_key(phase4)
    ), "revocation proof signature is invalid"
    assert payload["schema"] == "manufacturing-erp-device-revocation"
    assert payload["schema_version"] == 1
    assert payload["algorithm"] == "Ed25519"
    assert payload["issuer"] == phase4.settings.issuer
    assert payload["kid"] == phase4.signing_key.key_id
    assert payload["device_fingerprint"] == fingerprint
    assert payload["factory_account_id"] == factory_id
    assert payload["revoked_at"].endswith("Z")
    return payload


def _revoke(phase4, factory_id: int, device_id: int):
    return phase4.client.post(
        f"{ADMIN_DEVICES}/{factory_id}/devices/{device_id}/revoke",
        headers=phase4.headers,
    )


def test_revoked_device_challenge_returns_a_signed_proof(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=1)
    key, enrolled, _ = phase4.enroll_device(factory["id"])
    fingerprint = enrolled["device_fingerprint"]

    revoked = _revoke(phase4, factory["id"], enrolled["device_id"])
    assert revoked.status_code == 200, revoked.text
    assert revoked.json()["status"] == "revoked"
    assert revoked.json()["revoked_at"]

    challenge = phase4.challenge(fingerprint)
    assert challenge.status_code == 403, challenge.text
    detail = challenge.json()["detail"]
    assert detail["reason"] == "device_revoked"
    _assert_proof(phase4, detail["revocation_proof"], factory["id"], fingerprint)

    # Repeating the action is a controlled conflict, not an inconsistent state.
    again = _revoke(phase4, factory["id"], enrolled["device_id"])
    assert again.status_code == 409

    # A revoked identity cannot enroll again with a fresh token.
    token, _ = phase4.issue_token(factory["id"])
    retry = phase4.enroll(token, key)
    assert retry.status_code == 409


def test_revoked_device_validation_returns_a_signed_proof(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=1)
    key, enrolled, _ = phase4.enroll_device(factory["id"])
    fingerprint = enrolled["device_fingerprint"]
    challenge = phase4.challenge(fingerprint)
    assert challenge.status_code == 201, challenge.text

    assert _revoke(phase4, factory["id"], enrolled["device_id"]).status_code == 200

    validation = phase4.validate(fingerprint, challenge.json(), key)
    assert validation.status_code == 403, validation.text
    detail = validation.json()["detail"]
    assert detail["reason"] == "device_revoked"
    _assert_proof(phase4, detail["revocation_proof"], factory["id"], fingerprint)


def test_revoking_a_token_does_not_revoke_the_device(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=1)
    _, enrolled, _ = phase4.enroll_device(factory["id"])
    _, unused = phase4.issue_token(factory["id"])

    revoked = phase4.client.post(
        f"/api/v1/admin/enrollment-tokens/{unused['id']}/revoke",
        headers=phase4.headers,
    )
    assert revoked.status_code == 200, revoked.text

    device = phase4.client.get(
        f"{ADMIN_DEVICES}/{factory['id']}/devices/{enrolled['device_id']}",
        headers=phase4.headers,
    ).json()
    assert device["status"] == "active"
    assert device["revoked_at"] is None
    assert phase4.challenge(enrolled["device_fingerprint"]).status_code == 201


def test_revoke_requires_admin_session_and_csrf(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=1)
    _, enrolled, _ = phase4.enroll_device(factory["id"])
    url = f"{ADMIN_DEVICES}/{factory['id']}/devices/{enrolled['device_id']}/revoke"

    phase4.client.cookies.clear()
    no_session = phase4.client.post(
        url, headers={"Origin": phase4.headers["Origin"]}
    )
    assert no_session.status_code == 401

    login = phase4.client.post(
        "/api/v1/admin/auth/login",
        json={"username": "platformadmin", "password": STRONG_PASSWORD},
        headers={"Origin": phase4.headers["Origin"]},
    )
    assert login.status_code == 200, login.text

    no_csrf = phase4.client.post(
        url, headers={"Origin": phase4.headers["Origin"]}
    )
    assert no_csrf.status_code == 403

def test_tokens_for_two_factories_enroll_independent_devices(phase4) -> None:
    """The same server code handles any eligible factory."""
    first = phase4.create_factory()
    second = phase4.create_factory()
    phase4.create_subscription(first["id"], max_devices=1)
    phase4.create_subscription(second["id"], max_devices=1)

    _, device_a, _ = phase4.enroll_device(first["id"])
    _, device_b, _ = phase4.enroll_device(second["id"])

    assert device_a["factory_account_id"] == first["id"]
    assert device_b["factory_account_id"] == second["id"]
    assert device_a["device_fingerprint"] != device_b["device_fingerprint"]


def test_new_key_can_enroll_after_revocation_within_the_limit(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=1)
    _, device, _ = phase4.enroll_device(factory["id"])
    assert _revoke(phase4, factory["id"], device["device_id"]).status_code == 200

    token, _ = phase4.issue_token(factory["id"])
    response = phase4.enroll(token, phase4.new_device_key())

    assert response.status_code == 201, response.text
    assert response.json()["device_id"] != device["device_id"]


def test_pending_factory_is_rejected(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=1)
    phase4.set_factory_status(factory["id"], "pending")
    token, _ = phase4.issue_token(factory["id"])

    response = phase4.enroll(token, phase4.new_device_key())

    assert response.status_code == 403
    assert response.json()["detail"]["reason"] == "factory_pending"

def test_revocation_preserves_factory_subscription_and_other_devices(phase4) -> None:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=2)
    _, first, _ = phase4.enroll_device(factory["id"])
    _, second, _ = phase4.enroll_device(factory["id"])

    factory_before = phase4.client.get(
        f"{ADMIN_DEVICES}/{factory['id']}", headers=phase4.headers
    ).json()
    history_before = phase4.client.get(
        f"{ADMIN_DEVICES}/{factory['id']}/subscriptions", headers=phase4.headers
    ).json()
    tokens_before = phase4.client.get(
        f"{ADMIN_DEVICES}/{factory['id']}/enrollment-tokens",
        headers=phase4.headers,
    ).json()

    assert _revoke(phase4, factory["id"], first["device_id"]).status_code == 200

    assert phase4.client.get(
        f"{ADMIN_DEVICES}/{factory['id']}", headers=phase4.headers
    ).json() == factory_before
    assert phase4.client.get(
        f"{ADMIN_DEVICES}/{factory['id']}/subscriptions", headers=phase4.headers
    ).json() == history_before
    assert phase4.client.get(
        f"{ADMIN_DEVICES}/{factory['id']}/enrollment-tokens",
        headers=phase4.headers,
    ).json() == tokens_before

    other = phase4.client.get(
        f"{ADMIN_DEVICES}/{factory['id']}/devices/{second['device_id']}",
        headers=phase4.headers,
    ).json()
    assert other["status"] == "active"

    revoked = phase4.client.get(
        f"{ADMIN_DEVICES}/{factory['id']}/devices/{first['device_id']}",
        headers=phase4.headers,
    ).json()
    assert revoked["status"] == "revoked"
    assert revoked["revoked_at"]
