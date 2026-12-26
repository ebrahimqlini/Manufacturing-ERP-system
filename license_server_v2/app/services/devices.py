"""Device identity, enrollment-token and challenge-response helpers.

Device identity is the SHA-256 fingerprint of the canonical uncompressed
ECDSA P-256 public point (``0x04 || X || Y``, 65 bytes). A client-supplied
device id is never treated as proof of identity; proof requires signing a
server-generated, single-use challenge with the matching private key.

Server lease signing is a separate concern and stays Ed25519 (see
``app.services.leases``). Device signatures are ECDSA P-256 / SHA-256,
DER-encoded. The two algorithms are never interchangeable.
"""

from __future__ import annotations

import hashlib
import secrets
from datetime import datetime, timedelta

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from sqlalchemy import and_, delete, func, or_, select
from sqlalchemy.orm import Session

from app.models import (
    AuthorizedDevice,
    DeviceChallenge,
    DeviceEnrollmentToken,
    ensure_utc,
    utcnow,
)
from app.schemas import DeviceResponse
from app.services.leases import (
    CHALLENGE_PREFIX,
    b64url_decode,
)

DEVICE_ALGORITHM = "ECDSA-P256-SHA256"
DEVICE_KEY_CURVE = "secp256r1"
DEVICE_SIGNATURE_ENCODING = "DER"
DEVICE_PUBLIC_KEY_ENCODING = "uncompressed-point"
FINGERPRINT_PREFIX = "sha256:"
UNCOMPRESSED_POINT_LENGTH = 65  # 0x04 || 32-byte X || 32-byte Y
UNCOMPRESSED_POINT_TAG = b"\x04"


class DeviceKeyError(ValueError):
    """Raised when a submitted device public key is unusable."""


def _load_device_public_key(pem: str) -> ec.EllipticCurvePublicKey:
    text = (pem or "").replace("\\n", "\n").strip()
    if not text:
        raise DeviceKeyError("A device public key is required.")
    if "PRIVATE KEY" in text:
        raise DeviceKeyError("A device must never submit a private key.")
    try:
        key = serialization.load_pem_public_key(text.encode("utf-8"))
    except Exception as exc:  # noqa: BLE001 - cryptography raises several types
        raise DeviceKeyError("The device public key is not valid PEM.") from exc
    if not isinstance(key, ec.EllipticCurvePublicKey):
        raise DeviceKeyError(
            "The device public key must be an ECDSA P-256 public key."
        )
    if not isinstance(key.curve, ec.SECP256R1):
        raise DeviceKeyError(
            "The device public key must use the P-256 (secp256r1) curve."
        )
    return key


def parse_device_public_key(pem: str) -> tuple[str, bytes]:
    """Return canonical SPKI PEM and the 65-byte uncompressed P-256 point.

    The point is validated to be on the named curve, to carry the required
    uncompressed-point tag, and to use the expected fixed width. Malformed or
    non-canonical encodings are rejected rather than silently re-encoded.
    """
    key = _load_device_public_key(pem)
    point = key.public_bytes(
        encoding=serialization.Encoding.X962,
        format=serialization.PublicFormat.UncompressedPoint,
    )
    if len(point) != UNCOMPRESSED_POINT_LENGTH:
        raise DeviceKeyError(
            "The device public key is not a canonical 65-byte P-256 point."
        )
    if not point.startswith(UNCOMPRESSED_POINT_TAG):
        raise DeviceKeyError(
            "The device public key must use uncompressed point encoding."
        )
    try:
        # Re-parses the point and rejects coordinates that are not on P-256.
        rebuilt = ec.EllipticCurvePublicKey.from_encoded_point(
            ec.SECP256R1(), point
        )
    except ValueError as exc:
        raise DeviceKeyError("The device public key point is invalid.") from exc
    canonical = rebuilt.public_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    ).decode("ascii")
    return canonical, point


def device_fingerprint(raw_public_key: bytes) -> str:
    return FINGERPRINT_PREFIX + hashlib.sha256(raw_public_key).hexdigest()


def fingerprint_from_pem(pem: str) -> str:
    _, raw = parse_device_public_key(pem)
    return device_fingerprint(raw)


def generate_challenge_value() -> str:
    return secrets.token_urlsafe(32)


def generate_challenge_id() -> str:
    return secrets.token_urlsafe(24)


def challenge_message(challenge: str) -> str:
    """The exact UTF-8 string a device must sign for a challenge.

    The client signs ``CHALLENGE_PREFIX + challenge`` bytes with its
    non-exportable ECDSA P-256 device private key (SHA-256, DER signature) and
    sends the detached signature as Base64URL without ``=`` padding.
    """
    return f"{CHALLENGE_PREFIX}{challenge}"


def verify_challenge_signature(
    public_key_pem: str | None, message: str, signature: str
) -> bool:
    if not public_key_pem:
        return False
    try:
        key = _load_device_public_key(public_key_pem)
    except DeviceKeyError:
        return False
    try:
        key.verify(
            b64url_decode(signature),
            message.encode("utf-8"),
            ec.ECDSA(hashes.SHA256()),
        )
    except (InvalidSignature, ValueError, TypeError):
        return False
    return True


def enrollment_token_status(
    token: DeviceEnrollmentToken, *, now: datetime | None = None
) -> str:
    now = ensure_utc(now or utcnow()) or utcnow()
    if token.revoked_at is not None:
        return "revoked"
    if token.used_at is not None:
        return "used"
    expires_at = ensure_utc(token.expires_at)
    if expires_at is None or expires_at <= now:
        return "expired"
    return "active"


def active_device_count(session: Session, factory_account_id: int) -> int:
    return int(
        session.scalar(
            select(func.count())
            .select_from(AuthorizedDevice)
            .where(
                AuthorizedDevice.factory_account_id == factory_account_id,
                AuthorizedDevice.status == "active",
            )
        )
        or 0
    )


def cleanup_temporary_device_records(
    session: Session,
    *,
    now: datetime | None = None,
    token_retention_days: int = 7,
) -> tuple[int, int]:
    """Delete temporary device records that can no longer authorize anything.

    Challenges are deleted once consumed or expired; they are single-use by
    definition. Enrollment tokens are retained for ``token_retention_days``
    after use/revocation/expiry so administrators can still see recent
    history, then deleted. Valid, unexpired, unused tokens are never touched.

    Returns ``(challenges_deleted, tokens_deleted)``. Runs inside the caller's
    write transaction; callers must not commit here.
    """
    now = ensure_utc(now or utcnow()) or utcnow()
    challenges = session.execute(
        delete(DeviceChallenge).where(
            or_(
                DeviceChallenge.consumed_at.is_not(None),
                DeviceChallenge.expires_at <= now,
            )
        )
    )
    cutoff = now - timedelta(days=token_retention_days)
    tokens = session.execute(
        delete(DeviceEnrollmentToken).where(
            or_(
                and_(
                    DeviceEnrollmentToken.used_at.is_not(None),
                    DeviceEnrollmentToken.used_at <= cutoff,
                ),
                and_(
                    DeviceEnrollmentToken.revoked_at.is_not(None),
                    DeviceEnrollmentToken.revoked_at <= cutoff,
                ),
                DeviceEnrollmentToken.expires_at <= cutoff,
            )
        )
    )
    return challenges.rowcount or 0, tokens.rowcount or 0


def device_response(device: AuthorizedDevice) -> DeviceResponse:
    return DeviceResponse(
        id=device.id,
        factory_account_id=device.factory_account_id,
        device_fingerprint=device.device_identifier,
        label=device.label,
        platform=device.platform,
        app_version=device.app_version,
        status=device.status,  # type: ignore[arg-type]
        first_seen_at=ensure_utc(device.first_seen_at),
        last_seen_at=ensure_utc(device.last_seen_at),
        last_validated_at=ensure_utc(device.last_validated_at),
        revoked_at=ensure_utc(device.revoked_at),
    )


__all__ = [
    "DEVICE_ALGORITHM",
    "DEVICE_KEY_CURVE",
    "DEVICE_PUBLIC_KEY_ENCODING",
    "DEVICE_SIGNATURE_ENCODING",
    "DeviceKeyError",
    "UNCOMPRESSED_POINT_LENGTH",
    "active_device_count",
    "challenge_message",
    "cleanup_temporary_device_records",
    "device_fingerprint",
    "device_response",
    "enrollment_token_status",
    "fingerprint_from_pem",
    "generate_challenge_id",
    "generate_challenge_value",
    "parse_device_public_key",
    "verify_challenge_signature",
]
