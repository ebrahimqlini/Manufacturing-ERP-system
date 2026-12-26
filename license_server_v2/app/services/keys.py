"""Ed25519 signing-key management.

The private key is loaded only by signing operations and by the explicit
``generate-signing-key`` CLI command. It is never part of the settings object
returned by the API, never serialized into a response, and never generated as a
side effect of a request. The public key can be configured directly or derived
from the private key so the two halves cannot drift apart silently.
"""

from __future__ import annotations

import hashlib
import json
import os
import tempfile
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import (
    Ed25519PrivateKey,
    Ed25519PublicKey,
)

from app.config import Settings

PUBLIC_KEY_BEGIN = "-----BEGIN PUBLIC KEY-----"
PUBLIC_KEY_END = "-----END PUBLIC KEY-----"
PRIVATE_KEY_BEGIN = "-----BEGIN PRIVATE KEY-----"
# DER prefix of an Ed25519 SubjectPublicKeyInfo (RFC 8410).
ED25519_SPKI_PREFIX = bytes.fromhex("302a300506032b6570032100")
ED25519_SPKI_LENGTH = 44
ALGORITHM = "Ed25519"
KEY_ID_PREFIX = "ed25519:"
# 128 bits of the public-key fingerprint. This is a stable, non-secret
# identifier and changes automatically if the key is rotated.
KEY_ID_HEX_CHARS = 32


class SigningKeyError(RuntimeError):
    """Raised when signing configuration is missing, invalid or unsafe."""


@dataclass(frozen=True)
class SigningPublicKey:
    key_version: str
    pem: str
    key_id: str
    fingerprint_sha256: str
    algorithm: str = ALGORITHM


@dataclass(frozen=True)
class SigningPrivateKey:
    key_version: str
    key_id: str
    fingerprint_sha256: str
    public_key_pem: str
    public_key_raw: bytes
    private_key: Ed25519PrivateKey
    algorithm: str = ALGORITHM


@dataclass(frozen=True)
class GeneratedSigningKey:
    key_id: str
    key_version: str
    fingerprint_sha256: str
    public_key_pem: str
    private_key_path: Path
    public_key_path: Path
    created_at: datetime
    algorithm: str = ALGORITHM


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def _raw_public_key(settings: Settings) -> str | None:
    if settings.public_key_pem and settings.public_key_pem.strip():
        return settings.public_key_pem
    if settings.public_key_path is not None:
        path = settings.public_key_path
        if not path.is_file():
            raise SigningKeyError("Signing key is configured but its public key file is unavailable.")
        try:
            return path.read_text(encoding="utf-8")
        except OSError as exc:  # pragma: no cover - defensive
            raise SigningKeyError("Configured public key file could not be read.") from exc
    return None


def parse_public_key(pem: str) -> tuple[Ed25519PublicKey, bytes, str]:
    """Parse an Ed25519 SPKI PEM and return (key, raw bytes, canonical PEM)."""
    text = pem.replace("\\n", "\n").strip()
    if "PRIVATE KEY" in text:
        # Never echo the value back: it would leak private material into logs.
        raise SigningKeyError("A private key is configured where a public key is required.")
    if not text.startswith(PUBLIC_KEY_BEGIN) or not text.endswith(PUBLIC_KEY_END):
        raise SigningKeyError("Configured public key is not a PEM encoded public key.")
    try:
        key = serialization.load_pem_public_key(text.encode("utf-8"))
    except Exception as exc:  # noqa: BLE001 - cryptography raises several types
        raise SigningKeyError("Configured public key is not valid PEM.") from exc
    if not isinstance(key, Ed25519PublicKey):
        raise SigningKeyError("Configured public key is not an Ed25519 public key.")
    raw = key.public_bytes(
        encoding=serialization.Encoding.Raw,
        format=serialization.PublicFormat.Raw,
    )
    canonical = key.public_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    ).decode("ascii")
    return key, raw, canonical


def normalize_public_key(raw: str | None) -> str | None:
    """Return a normalized PEM public key, or ``None`` when nothing is configured."""
    if raw is None:
        return None
    text = raw.replace("\\n", "\n").strip()
    if not text:
        return None
    # Validate without rewriting the operator's configured text.
    parse_public_key(text)
    return text


def fingerprint_sha256(raw_public_key: bytes) -> str:
    return hashlib.sha256(raw_public_key).hexdigest()


def key_id_for_raw(raw_public_key: bytes) -> str:
    return KEY_ID_PREFIX + fingerprint_sha256(raw_public_key)[:KEY_ID_HEX_CHARS]


def _public_pem(private_key: Ed25519PrivateKey) -> tuple[bytes, str]:
    raw = private_key.public_key().public_bytes(
        encoding=serialization.Encoding.Raw,
        format=serialization.PublicFormat.Raw,
    )
    pem = private_key.public_key().public_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    ).decode("ascii")
    return raw, pem


def _read_private_key(path: Path) -> Ed25519PrivateKey:
    try:
        data = path.read_bytes()
    except OSError as exc:
        raise SigningKeyError("The private signing key file could not be read.") from exc
    if b"PUBLIC KEY" in data and b"PRIVATE KEY" not in data:
        raise SigningKeyError("A public key is configured where a private key is required.")
    try:
        key = serialization.load_pem_private_key(data, password=None)
    except Exception as exc:  # noqa: BLE001 - cryptography raises several types
        raise SigningKeyError("The private signing key is not a valid unencrypted PEM key.") from exc
    if not isinstance(key, Ed25519PrivateKey):
        raise SigningKeyError("The private signing key is not an Ed25519 key.")
    return key


def load_signing_private_key(settings: Settings) -> SigningPrivateKey | None:
    """Load the private key, or return ``None`` when no key file exists.

    A present-but-unusable key raises :class:`SigningKeyError`; it is never
    silently ignored. If a public key is configured separately it must match
    the private key, which prevents an accidental silent key replacement.
    """
    path = settings.resolved_private_key_path
    if not path.is_file():
        return None
    private_key = _read_private_key(path)
    raw, public_pem = _public_pem(private_key)

    configured = _raw_public_key(settings)
    # Only compare when the operator explicitly configured the public half.
    if configured is not None and configured.strip():
        _, configured_raw, _ = parse_public_key(configured)
        if configured_raw != raw:
            raise SigningKeyError(
                "The configured public key does not match the private signing key."
            )

    fingerprint = fingerprint_sha256(raw)
    return SigningPrivateKey(
        key_version=settings.key_version,
        key_id=key_id_for_raw(raw),
        fingerprint_sha256=fingerprint,
        public_key_pem=public_pem,
        public_key_raw=raw,
        private_key=private_key,
    )


def require_signing_private_key(settings: Settings) -> SigningPrivateKey:
    key = load_signing_private_key(settings)
    if key is None:
        raise SigningKeyError(
            "Signing is not configured on this server; no private signing key is available."
        )
    return key


def load_signing_public_key(settings: Settings) -> SigningPublicKey | None:
    """Return the public key from the private key when available, else config."""
    private = load_signing_private_key(settings)
    if private is not None:
        return SigningPublicKey(
            key_version=private.key_version,
            pem=private.public_key_pem,
            key_id=private.key_id,
            fingerprint_sha256=private.fingerprint_sha256,
        )
    pem = normalize_public_key(_raw_public_key(settings))
    if pem is None:
        return None
    _, raw, _ = parse_public_key(pem)
    return SigningPublicKey(
        key_version=settings.key_version,
        pem=pem,
        key_id=key_id_for_raw(raw),
        fingerprint_sha256=fingerprint_sha256(raw),
    )


def _write_file(path: Path, data: bytes, mode: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(path.parent, 0o700)
    except OSError:  # pragma: no cover - best effort on Windows
        pass
    fd, temporary = tempfile.mkstemp(dir=path.parent, prefix=".key-", suffix=".tmp")
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        try:
            os.chmod(temporary, mode)
        except OSError:  # pragma: no cover - best effort on Windows
            pass
        os.replace(temporary, path)
    except Exception:
        try:
            os.unlink(temporary)
        except OSError:
            pass
        raise
    try:
        os.chmod(path, mode)
    except OSError:  # pragma: no cover - best effort on Windows
        pass


def generate_signing_key(
    settings: Settings,
    *,
    force: bool = False,
) -> GeneratedSigningKey:
    """Explicitly generate a new Ed25519 key pair.

    This is only called by the operator CLI. Existing files are never replaced
    unless ``force=True`` is supplied explicitly.
    """
    private_path = settings.resolved_private_key_path
    public_path = settings.resolved_public_key_path
    if public_path is None:  # pragma: no cover - resolved_public_key_path always set
        public_path = private_path.with_name("license_signing_public.pem")
    if not force:
        existing = [str(path) for path in (private_path, public_path) if path.exists()]
        if existing:
            raise SigningKeyError(
                "A signing key already exists and was not replaced. "
                "Use an explicit rotation/force action if replacement is intended."
            )

    private_key = Ed25519PrivateKey.generate()
    raw, public_pem = _public_pem(private_key)
    private_pem = private_key.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )
    fingerprint = fingerprint_sha256(raw)
    key_id = key_id_for_raw(raw)
    created_at = utcnow()

    _write_file(private_path, private_pem, 0o600)
    _write_file(public_path, public_pem.encode("ascii"), 0o644)

    metadata = {
        "algorithm": ALGORITHM,
        "key_id": key_id,
        "key_version": settings.key_version,
        "public_key_fingerprint_sha256": fingerprint,
        "created_at": created_at.isoformat().replace("+00:00", "Z"),
    }
    _write_file(
        private_path.with_name("signing_key.json"),
        json.dumps(metadata, indent=2, sort_keys=True).encode("utf-8") + b"\n",
        0o644,
    )

    return GeneratedSigningKey(
        key_id=key_id,
        key_version=settings.key_version,
        fingerprint_sha256=fingerprint,
        public_key_pem=public_pem,
        private_key_path=private_path,
        public_key_path=public_path,
        created_at=created_at,
    )
