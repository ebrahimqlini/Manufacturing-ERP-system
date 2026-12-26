"""API request/response schemas."""

from __future__ import annotations

import re
from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

# Factory usernames are normalized to this canonical form before storage.
# 3-32 characters keeps the derived account_code inside its String(32) column.
# Only English letters, digits and underscore are accepted.
FACTORY_USERNAME_PATTERN = re.compile(r"^[a-z0-9_]{3,32}$")
FACTORY_EMAIL_PATTERN = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
EGYPTIAN_MOBILE_PATTERN = re.compile(r"^01[0125][0-9]{8}$")

FactoryStatus = Literal["pending", "active", "suspended", "expired", "closed"]
SubscriptionStatus = Literal["scheduled", "active", "expired", "cancelled"]
SubscriptionStatusInput = Literal["scheduled", "active"]


def normalize_factory_username(value: str) -> str:
    """Trim and casefold a factory username, then validate its shape."""
    normalized = (value or "").strip().casefold()
    if not FACTORY_USERNAME_PATTERN.fullmatch(normalized):
        raise ValueError(
            "Username must be 3-32 characters using English letters, digits "
            "or underscore only (no spaces or symbols)."
        )
    return normalized


def normalize_factory_email(
    value: str | None, *, required: bool = False
) -> str | None:
    """Trim and lowercase an owner email.

    Empty values become ``None`` unless ``required`` is set, in which case they
    are rejected. The address must contain a local part, ``@`` and a domain
    with a dot.
    """
    if value is None or not value.strip():
        if required:
            raise ValueError("Email is required.")
        return None
    normalized = value.strip().casefold()
    if len(normalized) > 254 or not FACTORY_EMAIL_PATTERN.fullmatch(normalized):
        raise ValueError(
            "A valid email address is required (for example name@example.com)."
        )
    return normalized


def normalize_factory_name(value: str) -> str:
    """Arabic/English letters, spaces and hyphen only; digits rejected."""
    cleaned = value.strip()
    if not cleaned:
        raise ValueError("Factory name is required.")
    if not all(char.isalpha() or char in " -" for char in cleaned):
        raise ValueError(
            "Factory name may contain Arabic or English letters, spaces and "
            "hyphen only."
        )
    return cleaned


def normalize_owner_name(
    value: str | None, *, required: bool = False
) -> str | None:
    """Arabic/English letters, spaces, hyphen or underscore only."""
    if value is None or not value.strip():
        if required:
            raise ValueError("Owner name is required.")
        return None
    cleaned = value.strip()
    if not all(char.isalpha() or char in " -'" for char in cleaned):
        raise ValueError(
            "Owner name may contain Arabic or English letters, spaces, "
            "hyphen or apostrophe only."
        )
    return cleaned


def normalize_owner_phone(
    value: str | None, *, required: bool = False
) -> str | None:
    """Exactly 11 digits starting with 010, 011, 012 or 015."""
    if value is None or not value.strip():
        if required:
            raise ValueError("Phone is required.")
        return None
    cleaned = value.strip()
    if not EGYPTIAN_MOBILE_PATTERN.fullmatch(cleaned):
        raise ValueError(
            "Phone must be exactly 11 digits starting with 010, 011, 012 or 015."
        )
    return cleaned


def _clean_required_text(value: str, label: str) -> str:
    cleaned = value.strip()
    if not cleaned:
        raise ValueError(f"{label} is required.")
    return cleaned


def _clean_optional_text(value: str | None) -> str | None:
    if value is None:
        return None
    cleaned = value.strip()
    return cleaned or None


# --- Health / public key ---------------------------------------------------


class DatabaseHealth(BaseModel):
    status: Literal["ok", "error"]
    engine: Literal["sqlite"] = "sqlite"


class HealthResponse(BaseModel):
    status: Literal["ok", "degraded"]
    service: str
    version: str
    environment: str
    database: DatabaseHealth


class PublicKeyResponse(BaseModel):
    configured: bool
    algorithm: str | None = None
    key_version: str | None = None
    # Stable identifier embedded in issued leases. It changes with the key so a
    # client can select the right embedded public key after rotation.
    key_id: str | None = None
    public_key_fingerprint_sha256: str | None = None
    public_key_pem: str | None = Field(
        default=None, description="Public key only. Private keys are never served."
    )
    detail: str | None = None


# --- Admin authentication --------------------------------------------------


class AdminLoginRequest(BaseModel):
    username: str = Field(min_length=1, max_length=64)
    password: str = Field(min_length=1, max_length=128)


class AdminProfile(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    username: str
    email: str | None = None
    role: str
    is_active: bool
    last_login_at: datetime | None = None
    password_changed_at: datetime | None = None
    created_at: datetime


class AdminLoginResponse(BaseModel):
    admin: AdminProfile
    csrf_token: str
    session_expires_at: datetime


class ChangePasswordRequest(BaseModel):
    current_password: str = Field(min_length=1, max_length=128)
    new_password: str = Field(min_length=1, max_length=128)


# --- Factory accounts ------------------------------------------------------


class FactoryAccountCreate(BaseModel):
    """Operator-supplied factory account details.

    ``username`` is immutable after creation and becomes both the public
    identifier and the internal account code. ``email`` maps to the existing
    ``owner_email`` column.
    """

    model_config = ConfigDict(extra="forbid")

    username: str
    factory_name: str = Field(min_length=1, max_length=255)
    email: str
    owner_name: str = Field(min_length=1, max_length=255)
    owner_phone: str = Field(min_length=1, max_length=32)
    # Any status already defined by the schema; pending is the default.
    status: FactoryStatus = "pending"
    notes: str | None = Field(default=None, max_length=2000)

    @field_validator("username")
    @classmethod
    def _validate_username(cls, value: str) -> str:
        return normalize_factory_username(value)

    @field_validator("factory_name")
    @classmethod
    def _validate_factory_name(cls, value: str) -> str:
        return normalize_factory_name(value)

    @field_validator("email")
    @classmethod
    def _validate_email(cls, value: str | None) -> str | None:
        return normalize_factory_email(value, required=True)

    @field_validator("owner_name")
    @classmethod
    def _validate_owner_name(cls, value: str | None) -> str | None:
        return normalize_owner_name(value, required=True)

    @field_validator("owner_phone")
    @classmethod
    def _validate_owner_phone(cls, value: str | None) -> str | None:
        return normalize_owner_phone(value, required=True)

    @field_validator("notes")
    @classmethod
    def _clean_notes(cls, value: str | None) -> str | None:
        return _clean_optional_text(value)


class FactoryAccountUpdate(BaseModel):
    """Fields an operator may change after creation.

    ``username`` is accepted only to produce an explicit immutability error;
    a different value is rejected. ``status`` is handled by the dedicated
    activate/deactivate endpoints so every transition is audited.
    """

    model_config = ConfigDict(extra="forbid")

    username: str | None = None
    factory_name: str | None = Field(default=None, min_length=1, max_length=255)
    email: str | None = None
    owner_name: str | None = Field(default=None, max_length=255)
    owner_phone: str | None = Field(default=None, max_length=32)
    notes: str | None = Field(default=None, max_length=2000)

    @field_validator("username")
    @classmethod
    def _validate_username(cls, value: str | None) -> str | None:
        if value is None:
            return None
        return normalize_factory_username(value)

    @field_validator("factory_name")
    @classmethod
    def _validate_factory_name(cls, value: str | None) -> str | None:
        if value is None:
            return None
        return normalize_factory_name(value)

    @field_validator("email")
    @classmethod
    def _validate_email(cls, value: str | None) -> str | None:
        return normalize_factory_email(value)

    @field_validator("owner_name")
    @classmethod
    def _validate_owner_name(cls, value: str | None) -> str | None:
        return normalize_owner_name(value)

    @field_validator("owner_phone")
    @classmethod
    def _validate_owner_phone(cls, value: str | None) -> str | None:
        return normalize_owner_phone(value)

    @field_validator("notes")
    @classmethod
    def _clean_notes(cls, value: str | None) -> str | None:
        return _clean_optional_text(value)


class FactoryAccountResponse(BaseModel):
    id: int
    username: str
    factory_name: str
    email: str | None = None
    owner_name: str | None = None
    owner_phone: str | None = None
    status: FactoryStatus
    notes: str | None = None
    created_at: datetime
    updated_at: datetime


class FactoryAccountListResponse(BaseModel):
    items: list[FactoryAccountResponse]
    total: int
    page: int
    page_size: int


# --- Subscription periods --------------------------------------------------


class SubscriptionPeriodCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    factory_account_id: int = Field(gt=0)
    plan_code: str = Field(
        default="standard", min_length=1, max_length=32, pattern=r"^[A-Za-z0-9._-]+$"
    )
    starts_on: date
    ends_on: date
    max_devices: int = Field(default=1, ge=1, le=100_000)
    # Optional operator override. When omitted the status is derived from the
    # dates at creation time. When supplied it must match the date-derived
    # status exactly; contradictory values are rejected. Automatic expiry is a
    # later licensing phase.
    status: SubscriptionStatusInput | None = None
    notes: str | None = Field(default=None, max_length=2000)

    @field_validator("notes")
    @classmethod
    def _clean_notes(cls, value: str | None) -> str | None:
        return _clean_optional_text(value)


class SubscriptionPeriodRenew(BaseModel):
    """Renew the latest non-cancelled period by appending a new one."""

    model_config = ConfigDict(extra="forbid")

    ends_on: date
    # Optional later start. It may never be earlier than the later of the day
    # after the latest non-cancelled period ends and today (UTC).
    starts_on: date | None = None
    plan_code: str | None = Field(
        default=None, min_length=1, max_length=32, pattern=r"^[A-Za-z0-9._-]+$"
    )
    max_devices: int | None = Field(default=None, ge=1, le=100_000)
    notes: str | None = Field(default=None, max_length=2000)

    @field_validator("notes")
    @classmethod
    def _clean_notes(cls, value: str | None) -> str | None:
        return _clean_optional_text(value)


class SubscriptionPeriodCancel(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: str | None = Field(default=None, max_length=255)

    @field_validator("reason")
    @classmethod
    def _clean_reason(cls, value: str | None) -> str | None:
        return _clean_optional_text(value)


class SubscriptionPeriodResponse(BaseModel):
    id: int
    factory_account_id: int
    plan_code: str
    starts_on: date
    ends_on: date
    max_devices: int
    # Stored write-time/administrative snapshot. It is not authoritative for
    # current validity and may stay ``active`` after ``ends_on``.
    status: SubscriptionStatus
    # Date-derived status as of the current UTC date; ``cancelled`` is
    # preserved as the administrative terminal state.
    effective_status: SubscriptionStatus
    notes: str | None = None
    created_at: datetime


class SubscriptionPeriodListResponse(BaseModel):
    items: list[SubscriptionPeriodResponse]
    total: int
    page: int
    page_size: int


# --- Device enrollment and management -------------------------------------

DeviceStatus = Literal["active", "revoked"]
EnrollmentTokenStatus = Literal["active", "used", "revoked", "expired"]


class EnrollmentTokenCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    # Defaults to the server's configured short lifetime.
    expires_in_minutes: int | None = Field(default=None, ge=1, le=1440)


class EnrollmentTokenResponse(BaseModel):
    id: int
    factory_account_id: int
    status: EnrollmentTokenStatus
    expires_at: datetime
    used_at: datetime | None = None
    revoked_at: datetime | None = None
    created_at: datetime
    # Returned exactly once, at creation. It is never stored raw or returned by
    # list/revoke responses.
    token: str | None = Field(
        default=None, description="Raw enrollment token. Returned only once."
    )


class EnrollmentTokenListResponse(BaseModel):
    items: list[EnrollmentTokenResponse]
    total: int
    page: int
    page_size: int


class DeviceResponse(BaseModel):
    id: int
    factory_account_id: int
    device_fingerprint: str
    label: str | None = None
    platform: str | None = None
    app_version: str | None = None
    status: DeviceStatus
    first_seen_at: datetime
    last_seen_at: datetime
    last_validated_at: datetime | None = None
    revoked_at: datetime | None = None


class DeviceListResponse(BaseModel):
    items: list[DeviceResponse]
    total: int
    page: int
    page_size: int


class DeviceEnrollmentRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    enrollment_token: str = Field(min_length=1, max_length=256)
    public_key_pem: str = Field(min_length=1, max_length=4096)
    label: str | None = Field(default=None, max_length=128)
    platform: str | None = Field(default=None, max_length=32)
    app_version: str | None = Field(default=None, max_length=32)


class DeviceEnrollmentResponse(BaseModel):
    device_id: int
    device_fingerprint: str
    factory_account_id: int
    factory_username: str
    status: DeviceStatus
    registered_at: datetime


class ChallengeRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    device_fingerprint: str = Field(min_length=1, max_length=128)


class ChallengeResponse(BaseModel):
    challenge_id: str
    # Exact UTF-8 string to sign with the device private key.
    message_to_sign: str
    expires_at: datetime
    # Device signatures are ECDSA P-256 / SHA-256, DER-encoded. This is not the
    # lease-signing algorithm (Ed25519), which is reported separately by the
    # validation response.
    device_algorithm: Literal["ECDSA-P256-SHA256"] = "ECDSA-P256-SHA256"
    signature_encoding: Literal["DER"] = "DER"


class LicenseValidationRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    device_fingerprint: str = Field(min_length=1, max_length=128)
    challenge_id: str = Field(min_length=1, max_length=128)
    # Detached ECDSA P-256 / SHA-256 signature over message_to_sign, DER-encoded
    # and Base64URL-encoded without padding.
    signature: str = Field(min_length=1, max_length=256)
    app_version_code: int | None = Field(default=None, ge=0)


class LeasePayload(BaseModel):
    """Exact signed payload. Every value is a JSON string or integer."""

    schema_name: str = Field(alias="schema")
    schema_version: int
    algorithm: str
    issuer: str
    kid: str
    factory_account_id: int
    factory_username: str
    subscription_period_id: int
    device_fingerprint: str
    issued_at: str
    validated_at: str
    subscription_starts_on: str
    subscription_ends_on: str
    grace_ends_at: str
    lease_expires_at: str

    model_config = ConfigDict(populate_by_name=True)


class LicenseValidationResponse(BaseModel):
    schema_version: int
    algorithm: Literal["Ed25519"] = "Ed25519"
    key_id: str
    payload: LeasePayload
    # Canonical JSON bytes, base64url without padding. Verify the signature over
    # these exact bytes rather than re-encoding the payload yourself.
    canonical_payload_b64: str
    signature: str
    lease_expires_at: datetime


class AppReleaseResponse(BaseModel):
    id: int
    package_id: str
    channel: str
    version_code: int
    version_name: str
    release_notes: str
    file_size: int
    sha256: str
    certificate_sha256: str | None = None
    status: str
    created_at: datetime
    published_at: datetime | None = None
    withdrawn_at: datetime | None = None


class AppReleaseListResponse(BaseModel):
    items: list[AppReleaseResponse]
    total: int
    page: int
    page_size: int
