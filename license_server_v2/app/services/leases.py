"""Versioned, deterministic signed-lease contract.

Signing rule: the signature is Ed25519 over the UTF-8 bytes of the canonical
JSON object returned in ``payload``. Canonical JSON is defined as
``json.dumps(payload, sort_keys=True, separators=(",", ":"), ensure_ascii=False)``
encoded as UTF-8. Fields never change meaning between versions; a breaking
change requires a new ``schema_version``.
"""

from __future__ import annotations

import base64
import binascii
import json
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta, timezone
from typing import Any, Sequence

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import (
    Ed25519PrivateKey,
    Ed25519PublicKey,
)

from app.models import FactoryAccount, SubscriptionPeriod, ensure_utc
from app.services.business_time import business_today, cairo_midnight_as_utc

ALGORITHM = "Ed25519"
LEASE_SCHEMA = "manufacturing-erp-license-lease"
LEASE_SCHEMA_VERSION = 1
CHALLENGE_SCHEMA = "manufacturing-erp-license-challenge"
CHALLENGE_SCHEMA_VERSION = 1

# Agreed product rules, deliberately not configurable: three days of
# subscription grace after the inclusive end date, and at most fourteen days of
# offline validity from the last successful server validation.
GRACE_PERIOD_DAYS = 3
OFFLINE_LEASE_DAYS = 14

CHALLENGE_PREFIX = f"{CHALLENGE_SCHEMA}:v{CHALLENGE_SCHEMA_VERSION}:"


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def as_utc(value: datetime) -> datetime:
    normalized = ensure_utc(value)
    assert normalized is not None
    return normalized


def format_utc(value: datetime) -> str:
    """Format an aware datetime as ``YYYY-MM-DDTHH:MM:SSZ``.

    Microseconds are truncated (floored), never rounded up, so a displayed
    expiry cannot be later than the real limit.
    """
    return (
        as_utc(value)
        .replace(microsecond=0)
        .astimezone(timezone.utc)
        .strftime("%Y-%m-%dT%H:%M:%SZ")
    )


def subscription_grace_ends_at(ends_on: date) -> datetime:
    """Exclusive UTC instant of Cairo midnight after end date + 3 Cairo days.

    Subscription dates are Egypt calendar dates, so the three grace days are
    three Cairo calendar days. A period ending on 2026-12-12 is valid through
    2026-12-12 and the three following Cairo days; grace ends at 00:00 Cairo
    on 2026-12-16 (converted to UTC, DST-aware). At exactly that instant the
    subscription is beyond grace. The three-day duration is unchanged.
    """
    return cairo_midnight_as_utc(ends_on + timedelta(days=1 + GRACE_PERIOD_DAYS))


def canonical_json_bytes(payload: dict[str, Any]) -> bytes:
    return json.dumps(
        payload,
        sort_keys=True,
        separators=(",", ":"),
        ensure_ascii=False,
    ).encode("utf-8")


def b64url_encode(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def b64url_decode(value: str) -> bytes:
    text = value.strip()
    padding = "=" * (-len(text) % 4)
    try:
        return base64.urlsafe_b64decode(text + padding)
    except (binascii.Error, ValueError) as exc:
        raise ValueError("Value is not valid base64url.") from exc


def sign_payload(payload: dict[str, Any], private_key: Ed25519PrivateKey) -> str:
    signature = private_key.sign(canonical_json_bytes(payload))
    return b64url_encode(signature)


def verify_payload_signature(
    payload: dict[str, Any], signature: str, public_key: Ed25519PublicKey
) -> bool:
    try:
        decoded = b64url_decode(signature)
        public_key.verify(decoded, canonical_json_bytes(payload))
    except (InvalidSignature, ValueError):
        return False
    return True


def verify_lease(
    payload: dict[str, Any],
    signature: str,
    public_key_pem: str,
    *,
    expected_kid: str | None = None,
) -> bool:
    """Verification helper mirroring the future client contract.

    Rejects an unknown ``kid`` (when the caller knows the expected key id), an
    unparsable public key, a malformed signature, or any payload tampering.
    """
    from cryptography.hazmat.primitives import serialization

    if expected_kid is not None and payload.get("kid") != expected_kid:
        return False
    try:
        key = serialization.load_pem_public_key(public_key_pem.encode("utf-8"))
    except Exception:  # noqa: BLE001
        return False
    if not isinstance(key, Ed25519PublicKey):
        return False
    return verify_payload_signature(payload, signature, key)


@dataclass(frozen=True)
class SubscriptionEligibility:
    """Date-derived eligibility for a factory's subscription periods."""

    state: str
    reason: str
    period: SubscriptionPeriod | None
    grace_ends_at: datetime | None

    @property
    def allows_new_lease(self) -> bool:
        return self.state in {"active", "grace"}


def _latest(periods: Sequence[SubscriptionPeriod]) -> SubscriptionPeriod:
    return max(periods, key=lambda item: (item.ends_on, item.id or 0))


def evaluate_subscription_periods(
    periods: Sequence[SubscriptionPeriod], *, now: datetime | None = None
) -> SubscriptionEligibility:
    """Select the period that governs the current moment.

    Cancelled periods are historical and ignored. Stored ``expired``/``active``
    values are not trusted for validity; the inclusive dates and the agreed
    grace window decide. If several non-cancelled periods exist, an actually
    active one wins, then one inside grace, then the nearest future one, then
    the latest expired one.
    """
    now = as_utc(now or utcnow())
    today = business_today(now)
    non_cancelled = [period for period in periods if period.status != "cancelled"]

    if not non_cancelled:
        if periods:
            return SubscriptionEligibility(
                state="cancelled",
                reason="subscription_cancelled",
                period=_latest(periods),
                grace_ends_at=None,
            )
        return SubscriptionEligibility(
            state="none", reason="no_subscription", period=None, grace_ends_at=None
        )

    active = [
        period
        for period in non_cancelled
        if period.starts_on <= today <= period.ends_on
    ]
    if active:
        period = _latest(active)
        return SubscriptionEligibility(
            state="active",
            reason="active",
            period=period,
            grace_ends_at=subscription_grace_ends_at(period.ends_on),
        )

    in_grace = [
        period
        for period in non_cancelled
        if period.ends_on < today and now < subscription_grace_ends_at(period.ends_on)
    ]
    if in_grace:
        period = _latest(in_grace)
        return SubscriptionEligibility(
            state="grace",
            reason="grace_period",
            period=period,
            grace_ends_at=subscription_grace_ends_at(period.ends_on),
        )

    future = [period for period in non_cancelled if period.starts_on > today]
    if future:
        period = min(future, key=lambda item: (item.starts_on, item.id or 0))
        return SubscriptionEligibility(
            state="future",
            reason="subscription_not_started",
            period=period,
            grace_ends_at=subscription_grace_ends_at(period.ends_on),
        )

    period = _latest(non_cancelled)
    return SubscriptionEligibility(
        state="expired",
        reason="subscription_expired",
        period=period,
        grace_ends_at=subscription_grace_ends_at(period.ends_on),
    )


def lease_expiration(period: SubscriptionPeriod, validated_at: datetime) -> datetime:
    """Earlier of subscription end + 3 days and validation + 14 days."""
    validated_at = as_utc(validated_at)
    grace_end = subscription_grace_ends_at(period.ends_on)
    offline_limit = validated_at + timedelta(days=OFFLINE_LEASE_DAYS)
    return min(grace_end, offline_limit)


REVOCATION_SCHEMA = "manufacturing-erp-device-revocation"
REVOCATION_SCHEMA_VERSION = 1


def build_revocation_payload(
    *,
    issuer: str,
    key_id: str,
    device_fingerprint: str,
    factory_account_id: int,
    revoked_at: datetime,
) -> dict[str, Any]:
    """Canonical payload proving this server revoked a device."""
    return {
        "algorithm": ALGORITHM,
        "device_fingerprint": device_fingerprint,
        "factory_account_id": factory_account_id,
        "issuer": issuer,
        "kid": key_id,
        "revoked_at": format_utc(revoked_at),
        "schema": REVOCATION_SCHEMA,
        "schema_version": REVOCATION_SCHEMA_VERSION,
    }


def sign_revocation_payload(
    payload: dict[str, Any], private_key: Ed25519PrivateKey
) -> dict[str, Any]:
    """Sign the canonical revocation payload with the lease signing key."""
    canonical = canonical_json_bytes(payload)
    return {
        "payload": payload,
        "canonical_payload_b64": b64url_encode(canonical),
        "signature": b64url_encode(private_key.sign(canonical)),
    }


def build_lease_payload(
    *,
    issuer: str,
    key_id: str,
    factory: FactoryAccount,
    period: SubscriptionPeriod,
    device_fingerprint: str,
    validated_at: datetime,
    lease_expires_at: datetime,
) -> dict[str, Any]:
    """Build the exact object that is canonicalized and signed.

    ``factory_username`` is the immutable Phase 3 username (with a safe legacy
    fallback). No mutable operational data or secrets are included.
    """
    validated_at = as_utc(validated_at)
    return {
        "algorithm": ALGORITHM,
        "device_fingerprint": device_fingerprint,
        "factory_account_id": factory.id,
        "factory_username": factory.username or factory.account_code.lower(),
        "grace_ends_at": format_utc(subscription_grace_ends_at(period.ends_on)),
        "issued_at": format_utc(validated_at),
        "issuer": issuer,
        "kid": key_id,
        "lease_expires_at": format_utc(lease_expires_at),
        "schema": LEASE_SCHEMA,
        "schema_version": LEASE_SCHEMA_VERSION,
        "subscription_ends_on": period.ends_on.isoformat(),
        "subscription_period_id": period.id,
        "subscription_starts_on": period.starts_on.isoformat(),
        "validated_at": format_utc(validated_at),
    }
