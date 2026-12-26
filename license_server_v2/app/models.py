"""Database schema for the standalone license server.

Phase 2 adds platform-admin authentication (sessions and login attempts) on
top of the Phase 1 licensing foundations. Phase 3 adds the operator-managed
factory account username and unique owner email that back the factory and
subscription administration endpoints. Phase 4 adds device enrollment tokens,
challenge-response state, stored device public keys and signed-lease issuance
metadata.
"""

from __future__ import annotations

from datetime import date, datetime, timezone

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    Date,
    DateTime,
    ForeignKey,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
    text,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db import Base


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def ensure_utc(value: datetime | None) -> datetime | None:
    """SQLite drops tzinfo; normalize values read back from the database."""
    if value is None:
        return None
    if value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc)


class TimestampMixin:
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, nullable=False
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, onupdate=utcnow, nullable=False
    )


class AdminUser(TimestampMixin, Base):
    """Administrator of the license server itself (not a factory user)."""

    __tablename__ = "admin_users"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    username: Mapped[str] = mapped_column(String(64), unique=True, index=True, nullable=False)
    email: Mapped[str | None] = mapped_column(String(255), unique=True)
    # Argon2id hash only; plaintext passwords are never stored.
    password_hash: Mapped[str | None] = mapped_column(String(255))
    role: Mapped[str] = mapped_column(String(32), default="admin", nullable=False)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False)
    last_login_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    password_changed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    disabled_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    sessions: Mapped[list["AdminSession"]] = relationship(
        back_populates="admin_user", cascade="all, delete-orphan"
    )


class AdminSession(Base):
    """Opaque, hashed admin session (never stores the raw token)."""

    __tablename__ = "admin_sessions"
    __table_args__ = (
        CheckConstraint("expires_at > created_at", name="ck_admin_sessions_expiry"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    admin_user_id: Mapped[int] = mapped_column(
        ForeignKey("admin_users.id", ondelete="CASCADE"), index=True, nullable=False
    )
    # SHA-256 hex digests only.
    token_hash: Mapped[str] = mapped_column(String(64), unique=True, index=True, nullable=False)
    csrf_token_hash: Mapped[str] = mapped_column(String(64), nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, nullable=False
    )
    last_used_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, nullable=False
    )
    expires_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), index=True, nullable=False
    )
    revoked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    revoked_reason: Mapped[str | None] = mapped_column(String(32))

    admin_user: Mapped[AdminUser] = relationship(back_populates="sessions")


class AdminLoginAttempt(Base):
    """Persisted login attempts used for rate limiting across restarts."""

    __tablename__ = "admin_login_attempts"
    __table_args__ = (
        Index("ix_admin_login_attempts_username_time", "username_normalized", "attempted_at"),
        Index("ix_admin_login_attempts_source_time", "source", "attempted_at"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    username_normalized: Mapped[str] = mapped_column(String(64), nullable=False)
    # Transport-level peer address (never a forwarded header), IPv4/IPv6.
    source: Mapped[str] = mapped_column(String(45), nullable=False)
    successful: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    attempted_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, nullable=False
    )


class FactoryAccount(TimestampMixin, Base):
    """A licensed factory (customer account)."""

    __tablename__ = "factory_accounts"
    __table_args__ = (
        CheckConstraint(
            "status IN ('pending', 'active', 'suspended', 'expired', 'closed')",
            name="ck_factory_accounts_status",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    account_code: Mapped[str] = mapped_column(String(32), unique=True, index=True, nullable=False)
    # Admin-managed, normalized (casefolded) username. Nullable so the Phase 3
    # migration can preserve any pre-existing factory rows safely; every row
    # created through the Phase 3 API has a username.
    username: Mapped[str | None] = mapped_column(String(64), unique=True, index=True)
    factory_name: Mapped[str] = mapped_column(String(255), nullable=False)
    owner_name: Mapped[str | None] = mapped_column(String(255))
    # Normalized (lowercase) owner email. Unique when present; SQLite allows
    # several NULL values in a unique index.
    owner_email: Mapped[str | None] = mapped_column(String(255), unique=True, index=True)
    owner_phone: Mapped[str | None] = mapped_column(String(32))
    status: Mapped[str] = mapped_column(String(16), default="pending", nullable=False)
    notes: Mapped[str | None] = mapped_column(Text)

    subscription_periods: Mapped[list["SubscriptionPeriod"]] = relationship(
        back_populates="factory_account", cascade="all, delete-orphan"
    )
    devices: Mapped[list["AuthorizedDevice"]] = relationship(
        back_populates="factory_account", cascade="all, delete-orphan"
    )
    validation_records: Mapped[list["LicenseValidationRecord"]] = relationship(
        back_populates="factory_account", cascade="all, delete-orphan"
    )
    audit_events: Mapped[list["AuditEvent"]] = relationship(back_populates="factory_account")


class SubscriptionPeriod(Base):
    """One subscription window belonging to a factory account."""

    __tablename__ = "subscription_periods"
    __table_args__ = (
        CheckConstraint("ends_on > starts_on", name="ck_subscription_periods_dates"),
        CheckConstraint("max_devices >= 1", name="ck_subscription_periods_max_devices"),
        CheckConstraint(
            "status IN ('scheduled', 'active', 'expired', 'cancelled')",
            name="ck_subscription_periods_status",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    factory_account_id: Mapped[int] = mapped_column(
        ForeignKey("factory_accounts.id", ondelete="CASCADE"), index=True, nullable=False
    )
    plan_code: Mapped[str] = mapped_column(String(32), default="standard", nullable=False)
    starts_on: Mapped[date] = mapped_column(Date, nullable=False)
    ends_on: Mapped[date] = mapped_column(Date, nullable=False)
    max_devices: Mapped[int] = mapped_column(Integer, default=1, nullable=False)
    # Stored administrative snapshot. Current validity must be derived from
    # starts_on/ends_on (see effective_subscription_status), not this column.
    status: Mapped[str] = mapped_column(String(16), default="scheduled", nullable=False)
    notes: Mapped[str | None] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, nullable=False
    )

    factory_account: Mapped[FactoryAccount] = relationship(back_populates="subscription_periods")
    validation_records: Mapped[list["LicenseValidationRecord"]] = relationship(
        back_populates="subscription_period"
    )


class AuthorizedDevice(Base):
    """A device allowed to obtain a lease for a factory account."""

    __tablename__ = "authorized_devices"
    __table_args__ = (
        UniqueConstraint(
            "factory_account_id", "device_identifier", name="uq_authorized_devices_account_device"
        ),
        # Legacy, pre-Phase-4 rows may hold arbitrary, possibly duplicated
        # client identifiers and have no public key. Only key-bound devices
        # (public_key_pem IS NOT NULL) must be globally unique by fingerprint.
        Index(
            "uq_authorized_devices_device_fingerprint",
            "device_identifier",
            unique=True,
            sqlite_where=text("public_key_pem IS NOT NULL"),
        ),
        CheckConstraint(
            "status IN ('active', 'revoked')", name="ck_authorized_devices_status"
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    factory_account_id: Mapped[int] = mapped_column(
        ForeignKey("factory_accounts.id", ondelete="CASCADE"), index=True, nullable=False
    )
    # SHA-256 fingerprint of the canonical uncompressed ECDSA P-256 public
    # point. Key-bound identifiers are globally unique: one device key belongs
    # to exactly one factory account, and a client-supplied id is never
    # accepted as identity.
    device_identifier: Mapped[str] = mapped_column(
        String(128), index=True, nullable=False
    )
    # Canonical SPKI PEM public key only; the device private key never leaves
    # the device and is never sent to this server.
    public_key_pem: Mapped[str | None] = mapped_column(Text)
    label: Mapped[str | None] = mapped_column(String(128))
    platform: Mapped[str | None] = mapped_column(String(32))
    app_version: Mapped[str | None] = mapped_column(String(32))
    status: Mapped[str] = mapped_column(String(16), default="active", nullable=False)
    first_seen_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, nullable=False
    )
    last_seen_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, nullable=False
    )
    last_validated_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    revoked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    factory_account: Mapped[FactoryAccount] = relationship(back_populates="devices")
    validation_records: Mapped[list["LicenseValidationRecord"]] = relationship(
        back_populates="device"
    )
    challenges: Mapped[list["DeviceChallenge"]] = relationship(
        back_populates="device", cascade="all, delete-orphan"
    )


class LicenseValidationRecord(Base):
    """Audit trail of lease issuance / denial attempts."""

    __tablename__ = "license_validation_records"
    __table_args__ = (
        CheckConstraint(
            "outcome IN ('issued', 'denied')", name="ck_license_validation_records_outcome"
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    factory_account_id: Mapped[int] = mapped_column(
        ForeignKey("factory_accounts.id", ondelete="CASCADE"), index=True, nullable=False
    )
    authorized_device_id: Mapped[int | None] = mapped_column(
        ForeignKey("authorized_devices.id", ondelete="SET NULL"), index=True
    )
    subscription_period_id: Mapped[int | None] = mapped_column(
        ForeignKey("subscription_periods.id", ondelete="SET NULL"), index=True
    )
    request_id: Mapped[str] = mapped_column(String(64), unique=True, nullable=False)
    outcome: Mapped[str] = mapped_column(String(16), nullable=False)
    reason: Mapped[str | None] = mapped_column(String(255))
    lease_expires_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    # Identifier of the signing key used for an issued lease; no key material.
    key_id: Mapped[str | None] = mapped_column(String(128))
    app_version_code: Mapped[int | None] = mapped_column(Integer)
    validated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, nullable=False
    )

    factory_account: Mapped[FactoryAccount] = relationship(back_populates="validation_records")
    device: Mapped[AuthorizedDevice | None] = relationship(back_populates="validation_records")
    subscription_period: Mapped[SubscriptionPeriod | None] = relationship(
        back_populates="validation_records"
    )


class ApplicationVersion(Base):
    """Published application build metadata (no APK storage in Phase 1)."""

    __tablename__ = "application_versions"
    __table_args__ = (
        CheckConstraint(
            "channel IN ('stable', 'beta')", name="ck_application_versions_channel"
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    version_name: Mapped[str] = mapped_column(String(32), nullable=False)
    version_code: Mapped[int] = mapped_column(Integer, unique=True, index=True, nullable=False)
    channel: Mapped[str] = mapped_column(String(16), default="stable", nullable=False)
    minimum_supported_version_code: Mapped[int | None] = mapped_column(Integer)
    artifact_sha256: Mapped[str | None] = mapped_column(String(64))
    is_active: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False)
    released_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, nullable=False
    )


class AuditEvent(Base):
    """Security-relevant event log for the license server."""

    __tablename__ = "audit_events"
    __table_args__ = (
        CheckConstraint(
            "actor_type IN ('system', 'admin', 'factory', 'device')",
            name="ck_audit_events_actor_type",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    factory_account_id: Mapped[int | None] = mapped_column(
        ForeignKey("factory_accounts.id", ondelete="SET NULL"), index=True
    )
    actor_type: Mapped[str] = mapped_column(String(16), default="system", nullable=False)
    # Polymorphic reference; no FK because actors live in different tables.
    actor_id: Mapped[int | None] = mapped_column(Integer)
    event_type: Mapped[str] = mapped_column(String(64), index=True, nullable=False)
    entity_type: Mapped[str | None] = mapped_column(String(64))
    entity_id: Mapped[int | None] = mapped_column(Integer)
    details: Mapped[str | None] = mapped_column(Text)
    occurred_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, index=True, nullable=False
    )

    factory_account: Mapped[FactoryAccount | None] = relationship(back_populates="audit_events")


class DeviceEnrollmentToken(Base):
    """Short-lived, single-use authorization to enroll one device.

    Only a SHA-256 hash of the raw token is stored; the raw value is returned
    exactly once at creation and can never be recovered from the database.
    """

    __tablename__ = "device_enrollment_tokens"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    factory_account_id: Mapped[int] = mapped_column(
        ForeignKey("factory_accounts.id", ondelete="CASCADE"), index=True, nullable=False
    )
    token_hash: Mapped[str] = mapped_column(
        String(64), unique=True, index=True, nullable=False
    )
    created_by_admin_id: Mapped[int | None] = mapped_column(
        ForeignKey("admin_users.id", ondelete="SET NULL"), index=True
    )
    expires_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), index=True, nullable=False
    )
    used_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    revoked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, nullable=False
    )

    factory_account: Mapped[FactoryAccount] = relationship()
    created_by_admin: Mapped[AdminUser | None] = relationship()


class DeviceChallenge(Base):
    """Single-use proof-of-possession challenge bound to one registered device.

    The server reconstructs the exact signed message from the stored nonce, so
    a client cannot choose or tamper with the message.
    """

    __tablename__ = "device_challenges"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    authorized_device_id: Mapped[int] = mapped_column(
        ForeignKey("authorized_devices.id", ondelete="CASCADE"),
        index=True,
        nullable=False,
    )
    challenge_id: Mapped[str] = mapped_column(
        String(64), unique=True, index=True, nullable=False
    )
    challenge: Mapped[str] = mapped_column(String(128), unique=True, nullable=False)
    expires_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), index=True, nullable=False
    )
    consumed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, nullable=False
    )

    device: Mapped[AuthorizedDevice] = relationship(back_populates="challenges")


class PublicEndpointRateLimit(Base):
    """Fixed-window request counter for an unauthenticated public endpoint.

    Counters live in the database so they survive restarts and are shared by
    every process using the same SQLite file. Rows are keyed by endpoint,
    transport peer address and window start; expired windows are cleaned up
    opportunistically. No request content or identity is stored.
    """

    __tablename__ = "public_endpoint_rate_limits"
    __table_args__ = (
        UniqueConstraint(
            "endpoint",
            "source",
            "window_start",
            name="uq_public_endpoint_rate_limits_window",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    endpoint: Mapped[str] = mapped_column(String(32), nullable=False)
    source: Mapped[str] = mapped_column(String(45), nullable=False)
    window_start: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), index=True, nullable=False
    )
    count: Mapped[int] = mapped_column(Integer, default=0, nullable=False)


class AppRelease(Base):
    """A managed APK release for one application package and channel."""

    __tablename__ = "app_releases"
    __table_args__ = (
        UniqueConstraint(
            "package_id",
            "channel",
            "version_code",
            name="uq_app_releases_package_channel_version",
        ),
        CheckConstraint(
            "status IN ('draft', 'published', 'withdrawn')",
            name="ck_app_releases_status",
        ),
        Index("ix_app_releases_lookup", "package_id", "channel", "status"),
    )
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    package_id: Mapped[str] = mapped_column(String(128), nullable=False)
    channel: Mapped[str] = mapped_column(String(32), nullable=False, default="test")
    version_code: Mapped[int] = mapped_column(Integer, nullable=False)
    version_name: Mapped[str] = mapped_column(String(64), nullable=False)
    release_notes: Mapped[str] = mapped_column(Text, default="", nullable=False)
    storage_name: Mapped[str] = mapped_column(String(128), unique=True, nullable=False)
    file_size: Mapped[int] = mapped_column(Integer, nullable=False)
    sha256: Mapped[str] = mapped_column(String(64), nullable=False)
    certificate_sha256: Mapped[str | None] = mapped_column(String(64))
    status: Mapped[str] = mapped_column(String(16), default="draft", nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, nullable=False
    )
    published_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    withdrawn_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_by_admin_id: Mapped[int | None] = mapped_column(
        ForeignKey("admin_users.id", ondelete="SET NULL")
    )
