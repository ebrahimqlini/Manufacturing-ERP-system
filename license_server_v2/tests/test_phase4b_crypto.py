"""Phase 4B device cryptography: ECDSA P-256 / SHA-256 and Ed25519 lease split."""

from __future__ import annotations

import base64
import hashlib

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, ed25519, rsa

from app.services.devices import (
    DEVICE_ALGORITHM,
    UNCOMPRESSED_POINT_LENGTH,
    DeviceKeyError,
    challenge_message,
    device_fingerprint,
    parse_device_public_key,
    verify_challenge_signature,
)
from tests.phase4_helpers import (
    ENROLL_URL,
    public_pem,
    raw_public_point,
    sign_bytes,
)


def _pem_for(key) -> str:
    return key.public_key().public_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    ).decode("ascii")


def _enroll_with(phase4, factory_id: int, pem: str):
    token, _ = phase4.issue_token(factory_id)
    return phase4.client.post(
        ENROLL_URL,
        json={"enrollment_token": token, "public_key_pem": pem},
    )


def _active_factory(phase4, *, max_devices: int = 2) -> dict:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=max_devices)
    return factory


def test_device_fingerprint_is_sha256_of_uncompressed_p256_point(phase4) -> None:
    factory = _active_factory(phase4)
    key = phase4.new_device_key()
    point = raw_public_point(key)
    expected = "sha256:" + hashlib.sha256(point).hexdigest()

    token, _ = phase4.issue_token(factory["id"])
    response = phase4.enroll(token, key)
    assert response.status_code == 201, response.text
    assert response.json()["device_fingerprint"] == expected

    stored = phase4.device(expected)
    assert stored is not None
    assert stored.public_key_pem is not None
    assert "PRIVATE KEY" not in stored.public_key_pem
    # The stored PEM re-parses to exactly the same canonical point.
    _, raw = parse_device_public_key(stored.public_key_pem)
    assert raw == point
    assert len(raw) == UNCOMPRESSED_POINT_LENGTH
    assert raw[0] == 0x04


def test_p256_der_signature_is_accepted_end_to_end(phase4) -> None:
    factory = _active_factory(phase4)
    key, device, _ = phase4.enroll_device(factory["id"])

    challenge = phase4.challenge(device["device_fingerprint"])
    assert challenge.status_code == 201, challenge.text
    body = challenge.json()
    assert body["device_algorithm"] == DEVICE_ALGORITHM == "ECDSA-P256-SHA256"
    assert body["signature_encoding"] == "DER"
    # Device algorithm must not be confused with the lease algorithm.
    assert "algorithm" not in body

    response = phase4.validate(device["device_fingerprint"], body, key)
    assert response.status_code == 200, response.text
    assert response.json()["algorithm"] == "Ed25519"


def test_wrong_curve_is_rejected(phase4) -> None:
    factory = _active_factory(phase4)
    response = _enroll_with(
        phase4, factory["id"], _pem_for(ec.generate_private_key(ec.SECP384R1()))
    )
    assert response.status_code == 400
    assert response.json()["detail"]["reason"] == "invalid_public_key"
    assert "P-256" in response.json()["detail"]["message"]


def test_non_ec_algorithms_are_rejected(phase4) -> None:
    factory = _active_factory(phase4)
    for pem in (
        _pem_for(ed25519.Ed25519PrivateKey.generate()),
        _pem_for(rsa.generate_private_key(public_exponent=65537, key_size=2048)),
    ):
        response = _enroll_with(phase4, factory["id"], pem)
        assert response.status_code == 400, response.text
        assert response.json()["detail"]["reason"] == "invalid_public_key"


def test_malformed_and_invalid_point_public_keys_are_rejected(phase4) -> None:
    factory = _active_factory(phase4)
    valid_key = phase4.new_device_key()
    der = valid_key.public_key().public_bytes(
        encoding=serialization.Encoding.DER,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    )
    corrupted = bytearray(der)
    corrupted[-1] ^= 0x01
    body = base64.encodebytes(bytes(corrupted)).decode("ascii").replace("\n", "")
    corrupted_pem = (
        "-----BEGIN PUBLIC KEY-----\n"
        f"{body}\n"
        "-----END PUBLIC KEY-----\n"
    )

    for pem in ("not a pem", corrupted_pem, ""):
        response = _enroll_with(phase4, factory["id"], pem)
        # Empty fails schema validation (min_length=1); the others fail key parsing.
        assert response.status_code in {400, 422}, response.text


def test_private_key_material_is_rejected(phase4) -> None:
    factory = _active_factory(phase4)
    key = phase4.new_device_key()
    private_pem = key.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    ).decode("ascii")
    response = _enroll_with(phase4, factory["id"], private_pem)
    assert response.status_code == 400
    assert "private key" in response.json()["detail"]["message"].lower()


def test_signature_verification_rejects_tampering_and_wrong_key() -> None:
    key = ec.generate_private_key(ec.SECP256R1())
    pem = public_pem(key)
    message = challenge_message("nonce-value")
    signature = sign_bytes(key, message)
    assert verify_challenge_signature(pem, message, signature) is True

    # Tampered message, tampered signature encoding, wrong key.
    assert verify_challenge_signature(pem, message + "x", signature) is False
    assert verify_challenge_signature(pem, message, signature[:-2] + "AA") is False
    other = ec.generate_private_key(ec.SECP256R1())
    assert verify_challenge_signature(pem, message, sign_bytes(other, message)) is False
    # Unsupported key types and missing keys are rejected, never crash.
    assert (
        verify_challenge_signature(
            _pem_for(ed25519.Ed25519PrivateKey.generate()), message, signature
        )
        is False
    )
    assert verify_challenge_signature(None, message, signature) is False


def test_parse_rejects_private_key_and_non_p256() -> None:
    key = ec.generate_private_key(ec.SECP256R1())
    with_private = key.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    ).decode("ascii")
    for pem in (with_private, _pem_for(ec.generate_private_key(ec.SECP384R1()))):
        try:
            parse_device_public_key(pem)
        except DeviceKeyError:
            pass
        else:  # pragma: no cover - defensive
            raise AssertionError("unsupported key material was accepted")


def test_challenge_message_format_is_unchanged() -> None:
    assert challenge_message("abc") == (
        "manufacturing-erp-license-challenge:v1:abc"
    )


def test_compressed_spki_is_canonicalized_to_the_same_65_byte_point() -> None:
    key = ec.generate_private_key(ec.SECP256R1())
    compressed = key.public_key().public_bytes(
        encoding=serialization.Encoding.X962,
        format=serialization.PublicFormat.CompressedPoint,
    )
    compressed_key = ec.EllipticCurvePublicKey.from_encoded_point(
        ec.SECP256R1(), compressed
    )
    compressed_pem = compressed_key.public_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    ).decode("ascii")

    canonical_pem, point = parse_device_public_key(compressed_pem)
    assert point == raw_public_point(key)
    assert len(point) == UNCOMPRESSED_POINT_LENGTH
    assert point[0] == 0x04
    assert canonical_pem == public_pem(key)
    assert device_fingerprint(point) == "sha256:" + hashlib.sha256(
        raw_public_point(key)
    ).hexdigest()


def test_lease_signing_remains_ed25519_and_separate_from_device_keys(phase4) -> None:
    factory = _active_factory(phase4)
    key, device, _ = phase4.enroll_device(factory["id"])
    body = phase4.validate_device(device["device_fingerprint"], key).json()
    assert body["algorithm"] == "Ed25519"
    assert body["payload"]["algorithm"] == "Ed25519"
    # The device key never appears in the lease algorithm field.
    assert body["payload"]["device_fingerprint"] == device["device_fingerprint"]
    assert body["payload"]["algorithm"] != DEVICE_ALGORITHM


def test_signed_challenge_uses_sha256_not_ed25519(phase4) -> None:
    """An Ed25519 signature over the challenge must not verify as device proof."""
    factory = _active_factory(phase4)
    key, device, _ = phase4.enroll_device(factory["id"])
    challenge = phase4.challenge(device["device_fingerprint"]).json()

    ed_key = ed25519.Ed25519PrivateKey.generate()
    ed_signature = base64.urlsafe_b64encode(
        ed_key.sign(challenge["message_to_sign"].encode("utf-8"))
    ).rstrip(b"=").decode("ascii")
    response = phase4.validate(
        device["device_fingerprint"], challenge, key, signature=ed_signature
    )
    assert response.status_code == 401
    assert response.json()["detail"]["reason"] == "invalid_proof"

    # And the correct DER P-256 signature still works.
    assert phase4.validate(device["device_fingerprint"], challenge, key).status_code == 200
