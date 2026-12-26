"""Public device enrollment and license-validation endpoints.

These endpoints are intentionally public: authorization comes from a
single-use enrollment token or from proof of possession of a registered device
private key, never from a client-supplied factory id or subscription status.

Every state-changing flow runs inside an explicit SQLite ``BEGIN IMMEDIATE``
write transaction (see ``app.services.transactions``). Security-sensitive reads
therefore happen after the database write lock is held, and the authoritative
``utcnow()`` is captured inside the transaction rather than before waiting for
the lock.
"""

from __future__ import annotations

import logging
import uuid
from datetime import datetime, timedelta
from typing import Annotated, Any

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy import select, update
from sqlalchemy.exc import IntegrityError, OperationalError
from sqlalchemy.orm import Session

from app.config import Settings
from app.dependencies import get_session
from app.models import (
    AuthorizedDevice,
    DeviceChallenge,
    DeviceEnrollmentToken,
    FactoryAccount,
    LicenseValidationRecord,
    SubscriptionPeriod,
    ensure_utc,
    utcnow,
)
from app.schemas import (
    ChallengeRequest,
    ChallengeResponse,
    DeviceEnrollmentRequest,
    DeviceEnrollmentResponse,
    LeasePayload,
    LicenseValidationRequest,
    LicenseValidationResponse,
)
from app.security.tokens import hash_token
from app.services.audit import record_audit
from app.services.device_rate_limit import (
    CHALLENGE_ENDPOINT,
    ENROLL_ENDPOINT,
    VALIDATE_ENDPOINT,
    enforce_device_rate_limit,
)
from app.services.devices import (
    DeviceKeyError,
    active_device_count,
    challenge_message,
    cleanup_temporary_device_records,
    device_fingerprint,
    enrollment_token_status,
    generate_challenge_id,
    generate_challenge_value,
    parse_device_public_key,
    verify_challenge_signature,
)
from app.services.keys import SigningKeyError, require_signing_private_key
from app.services.leases import (
    b64url_encode,
    build_lease_payload,
    build_revocation_payload,
    canonical_json_bytes,
    evaluate_subscription_periods,
    lease_expiration,
    sign_payload,
    sign_revocation_payload,
)
from app.services.transactions import (
    WriteConflictError,
    is_locked_error,
    write_transaction,
)

router = APIRouter(prefix="/devices", tags=["devices"])
logger = logging.getLogger(__name__)

SessionDep = Annotated[Session, Depends(get_session)]


def get_runtime_settings(request: Request) -> Settings:
    return request.app.state.settings


SettingsDep = Annotated[Settings, Depends(get_runtime_settings)]


def _error(
    status_code: int,
    reason: str,
    message: str,
    *,
    extra: dict[str, Any] | None = None,
) -> HTTPException:
    detail: dict[str, Any] = {"reason": reason, "message": message}
    if extra:
        detail.update(extra)
    return HTTPException(status_code=status_code, detail=detail)


def _write_conflict() -> HTTPException:
    return _error(
        status.HTTP_409_CONFLICT,
        "write_conflict",
        "A conflicting write is in progress; retry the request.",
    )


def _factory_rejection(factory: FactoryAccount) -> HTTPException | None:
    messages = {
        "pending": "Factory account is not active.",
        "suspended": "Factory account is suspended.",
        "expired": "Factory account has expired.",
        "closed": "Factory account is closed.",
    }
    if factory.status == "active":
        return None
    reason = f"factory_{factory.status}"
    return _error(
        status.HTTP_403_FORBIDDEN,
        reason,
        messages.get(factory.status, "Factory account is not eligible."),
    )


def _subscription_rejection(eligibility: Any) -> HTTPException | None:
    messages = {
        "subscription_cancelled": "The subscription has been cancelled.",
        "no_subscription": "No subscription exists for this factory.",
        "subscription_not_started": "The subscription has not started yet.",
        "subscription_expired": "The subscription and grace period have ended.",
    }
    if eligibility.allows_new_lease:
        return None
    return _error(
        status.HTTP_403_FORBIDDEN,
        eligibility.reason,
        messages.get(eligibility.reason, "The subscription is not eligible."),
    )


def _record_denial(
    session: Session,
    *,
    now: datetime,
    reason: str,
    factory: FactoryAccount | None,
    device: AuthorizedDevice | None,
    period: SubscriptionPeriod | None,
    app_version_code: int | None = None,
) -> None:
    if factory is not None:
        session.add(
            LicenseValidationRecord(
                factory_account_id=factory.id,
                authorized_device_id=device.id if device is not None else None,
                subscription_period_id=period.id if period is not None else None,
                request_id=str(uuid.uuid4()),
                outcome="denied",
                reason=reason[:255],
                validated_at=now,
                app_version_code=app_version_code,
            )
        )
    record_audit(
        session,
        "license.validation_denied",
        actor_type="device" if device is not None else "system",
        actor_id=device.id if device is not None else None,
        factory_account_id=factory.id if factory is not None else None,
        entity_type="authorized_device" if device is not None else None,
        entity_id=device.id if device is not None else None,
        details={"reason": reason},
    )
    try:
        session.commit()
    except Exception:  # noqa: BLE001 - a failed audit must not mask the denial
        session.rollback()
        logger.warning("Could not persist denied validation reason '%s'.", reason)


def _audit_only_denial(
    session: Session,
    *,
    reason: str,
    factory: FactoryAccount | None = None,
    entity_type: str | None = None,
    entity_id: int | None = None,
    details: dict[str, Any] | None = None,
) -> None:
    """Audit a non-validation denial without creating a validation record."""
    record_audit(
        session,
        "device.enrollment_token_rejected",
        actor_type="system",
        factory_account_id=factory.id if factory is not None else None,
        entity_type=entity_type,
        entity_id=entity_id,
        details={"reason": reason, **(details or {})},
    )
    try:
        session.commit()
    except Exception:  # noqa: BLE001 - a failed audit must not mask the denial
        session.rollback()
        logger.warning("Could not persist enrollment denial reason '%s'.", reason)


def _enrollment_deny(
    session: Session,
    *,
    status_code: int,
    reason: str,
    message: str,
    factory: FactoryAccount | None = None,
    entity_type: str | None = None,
    entity_id: int | None = None,
) -> HTTPException:
    _audit_only_denial(
        session,
        reason=reason,
        factory=factory,
        entity_type=entity_type,
        entity_id=entity_id,
    )
    return _error(status_code, reason, message)


def _deny(
    session: Session,
    *,
    now: datetime,
    status_code: int,
    reason: str,
    message: str,
    factory: FactoryAccount | None = None,
    device: AuthorizedDevice | None = None,
    period: SubscriptionPeriod | None = None,
    app_version_code: int | None = None,
    extra: dict[str, Any] | None = None,
) -> HTTPException:
    _record_denial(
        session,
        now=now,
        reason=reason,
        factory=factory,
        device=device,
        period=period,
        app_version_code=app_version_code,
    )
    return _error(status_code, reason, message, extra=extra)


def _revocation_extra(
    device: AuthorizedDevice, settings: Settings
) -> dict[str, Any] | None:
    """Signed proof of revocation, or None when no signing key is available.

    The client only clears trusted local state after verifying this proof
    against its pinned server key.
    """
    try:
        signing_key = require_signing_private_key(settings)
    except SigningKeyError:
        return None
    payload = build_revocation_payload(
        issuer=settings.issuer,
        key_id=signing_key.key_id,
        device_fingerprint=device.device_identifier,
        factory_account_id=device.factory_account_id,
        revoked_at=device.revoked_at or utcnow(),
    )
    return {
        "revocation_proof": sign_revocation_payload(
            payload, signing_key.private_key
        )
    }


def _periods_for(session: Session, factory_id: int) -> list[SubscriptionPeriod]:
    return list(
        session.scalars(
            select(SubscriptionPeriod)
            .where(SubscriptionPeriod.factory_account_id == factory_id)
            .order_by(SubscriptionPeriod.ends_on, SubscriptionPeriod.id)
        )
    )


@router.post(
    "/enroll",
    response_model=DeviceEnrollmentResponse,
    status_code=status.HTTP_201_CREATED,
    responses={
        400: {"description": "Invalid device public key"},
        401: {"description": "Invalid, expired, used or revoked enrollment token"},
        403: {"description": "Factory or subscription is not eligible"},
        409: {"description": "Device already registered, conflict, or device limit reached"},
        429: {"description": "Too many requests from this source"},
    },
)
def enroll_device(
    payload: DeviceEnrollmentRequest,
    request: Request,
    session: SessionDep,
    settings: SettingsDep,
) -> DeviceEnrollmentResponse:
    enforce_device_rate_limit(
        session,
        request,
        endpoint=ENROLL_ENDPOINT,
        limit=settings.device_enroll_rate_limit,
        settings=settings,
    )
    try:
        with write_transaction(session):
            # Authoritative time is captured only after the write lock is held,
            # so a request that waited cannot accept an already-expired token.
            now = utcnow()
            cleanup_temporary_device_records(
                session,
                now=now,
                token_retention_days=settings.enrollment_token_retention_days,
            )
            token = session.scalar(
                select(DeviceEnrollmentToken).where(
                    DeviceEnrollmentToken.token_hash
                    == hash_token(payload.enrollment_token)
                )
            )
            if token is None:
                raise _enrollment_deny(
                    session,
                    status_code=status.HTTP_401_UNAUTHORIZED,
                    reason="invalid_enrollment_token",
                    message="Enrollment token is invalid, expired, or already used.",
                )
            token_state = enrollment_token_status(token, now=now)
            if token_state == "expired":
                raise _enrollment_deny(
                    session,
                    status_code=status.HTTP_401_UNAUTHORIZED,
                    reason="enrollment_token_expired",
                    message="Enrollment token has expired.",
                    factory=token.factory_account,
                    entity_type="device_enrollment_token",
                    entity_id=token.id,
                )
            if token_state == "used":
                raise _enrollment_deny(
                    session,
                    status_code=status.HTTP_409_CONFLICT,
                    reason="enrollment_token_used",
                    message="Enrollment token has already been used.",
                    factory=token.factory_account,
                    entity_type="device_enrollment_token",
                    entity_id=token.id,
                )
            if token_state == "revoked":
                raise _enrollment_deny(
                    session,
                    status_code=status.HTTP_401_UNAUTHORIZED,
                    reason="enrollment_token_revoked",
                    message="Enrollment token has been revoked.",
                    factory=token.factory_account,
                    entity_type="device_enrollment_token",
                    entity_id=token.id,
                )

            factory = token.factory_account
            if factory is None:
                raise _enrollment_deny(
                    session,
                    status_code=status.HTTP_403_FORBIDDEN,
                    reason="factory_unavailable",
                    message="The factory account is unavailable.",
                    entity_type="device_enrollment_token",
                    entity_id=token.id,
                )
            rejection = _factory_rejection(factory)
            if rejection is not None:
                _audit_only_denial(
                    session,
                    reason=rejection.detail["reason"],
                    factory=factory,
                    entity_type="device_enrollment_token",
                    entity_id=token.id,
                )
                raise rejection

            try:
                canonical_pem, raw_key = parse_device_public_key(
                    payload.public_key_pem
                )
            except DeviceKeyError as exc:
                raise _error(
                    status.HTTP_400_BAD_REQUEST, "invalid_public_key", str(exc)
                ) from exc
            fingerprint = device_fingerprint(raw_key)

            existing = session.scalar(
                select(AuthorizedDevice).where(
                    AuthorizedDevice.device_identifier == fingerprint
                )
            )
            if existing is not None:
                raise _enrollment_deny(
                    session,
                    status_code=status.HTTP_409_CONFLICT,
                    reason=(
                        "device_already_registered"
                        if existing.factory_account_id == factory.id
                        else "device_conflict"
                    ),
                    message=(
                        "This device key is already registered."
                        if existing.factory_account_id == factory.id
                        else "This device key is registered to another factory."
                    ),
                    factory=factory,
                    entity_type="authorized_device",
                    entity_id=existing.id,
                )

            eligibility = evaluate_subscription_periods(
                _periods_for(session, factory.id), now=now
            )
            if eligibility.state not in {"active", "grace", "future"}:
                raise _enrollment_deny(
                    session,
                    status_code=status.HTTP_403_FORBIDDEN,
                    reason=eligibility.reason,
                    message="The factory does not have an eligible subscription.",
                    factory=factory,
                    entity_type="device_enrollment_token",
                    entity_id=token.id,
                )

            period = eligibility.period
            assert period is not None
            if active_device_count(session, factory.id) >= period.max_devices:
                raise _enrollment_deny(
                    session,
                    status_code=status.HTTP_409_CONFLICT,
                    reason="device_limit_reached",
                    message="The subscription device limit has been reached.",
                    factory=factory,
                    entity_type="device_enrollment_token",
                    entity_id=token.id,
                )

            # Conditional single-use transition. Exactly one row must change,
            # even if a writer bypasses this application or a future refactor
            # removes the surrounding write transaction.
            consumed = session.execute(
                update(DeviceEnrollmentToken)
                .where(
                    DeviceEnrollmentToken.id == token.id,
                    DeviceEnrollmentToken.used_at.is_(None),
                    DeviceEnrollmentToken.revoked_at.is_(None),
                    DeviceEnrollmentToken.expires_at > now,
                )
                .values(used_at=now)
                .execution_options(synchronize_session=False)
            )
            if consumed.rowcount != 1:
                raise _error(
                    status.HTTP_409_CONFLICT,
                    "enrollment_token_conflict",
                    "The enrollment token could not be consumed; request a new one.",
                )

            device = AuthorizedDevice(
                factory_account_id=factory.id,
                device_identifier=fingerprint,
                public_key_pem=canonical_pem,
                label=payload.label,
                platform=payload.platform,
                app_version=payload.app_version,
                status="active",
                first_seen_at=now,
                last_seen_at=now,
            )
            session.add(device)
            session.flush()
            record_audit(
                session,
                "device.enrollment_token_used",
                actor_type="device",
                actor_id=device.id,
                factory_account_id=factory.id,
                entity_type="device_enrollment_token",
                entity_id=token.id,
                details={"device_id": device.id},
            )
            record_audit(
                session,
                "device.enrolled",
                actor_type="device",
                actor_id=device.id,
                factory_account_id=factory.id,
                entity_type="authorized_device",
                entity_id=device.id,
                details={
                    "fingerprint": fingerprint,
                    "algorithm": "ECDSA-P256-SHA256",
                    "platform": payload.platform,
                    "label": payload.label,
                    "subscription_period_id": period.id,
                },
            )
            session.commit()

            # Build the response from stable local values; no ORM refresh is
            # needed after the commit.
            device_id = device.id
            device_fingerprint_value = device.device_identifier
            factory_id = factory.id
            factory_username = factory.username or factory.account_code.lower()
            device_status = device.status
            registered_at = ensure_utc(device.first_seen_at)
    except WriteConflictError as exc:
        raise _write_conflict() from exc
    except OperationalError as exc:
        if not is_locked_error(exc):
            raise
        raise _write_conflict() from exc
    except IntegrityError as exc:
        raise _error(
            status.HTTP_409_CONFLICT,
            "device_conflict",
            "The device could not be registered because it conflicts with an existing device.",
        ) from exc

    return DeviceEnrollmentResponse(
        device_id=device_id,
        device_fingerprint=device_fingerprint_value,
        factory_account_id=factory_id,
        factory_username=factory_username,
        status=device_status,  # type: ignore[arg-type]
        registered_at=registered_at,
    )


@router.post(
    "/challenges",
    response_model=ChallengeResponse,
    status_code=status.HTTP_201_CREATED,
    responses={
        401: {"description": "Unknown device"},
        403: {"description": "Revoked device or ineligible factory"},
        429: {"description": "Too many requests from this source"},
    },
)
def create_challenge(
    payload: ChallengeRequest,
    request: Request,
    session: SessionDep,
    settings: SettingsDep,
) -> ChallengeResponse:
    enforce_device_rate_limit(
        session,
        request,
        endpoint=CHALLENGE_ENDPOINT,
        limit=settings.device_challenge_rate_limit,
        settings=settings,
    )
    try:
        with write_transaction(session):
            now = utcnow()
            cleanup_temporary_device_records(
                session,
                now=now,
                token_retention_days=settings.enrollment_token_retention_days,
            )
            device = session.scalar(
                select(AuthorizedDevice).where(
                    AuthorizedDevice.device_identifier
                    == payload.device_fingerprint.strip()
                )
            )
            if device is None:
                raise _error(
                    status.HTTP_401_UNAUTHORIZED,
                    "unknown_device",
                    "The device is not registered.",
                )
            if device.status != "active":
                raise _error(
                    status.HTTP_403_FORBIDDEN,
                    "device_revoked",
                    "The device has been revoked.",
                    extra=_revocation_extra(device, settings),
                )
            factory = device.factory_account
            if factory is None:
                raise _error(
                    status.HTTP_403_FORBIDDEN,
                    "factory_unavailable",
                    "The factory account is unavailable.",
                )
            rejection = _factory_rejection(factory)
            if rejection is not None:
                raise _error(
                    rejection.status_code,
                    rejection.detail["reason"],
                    rejection.detail["message"],
                )

            challenge_value = generate_challenge_value()
            challenge = DeviceChallenge(
                authorized_device_id=device.id,
                challenge_id=generate_challenge_id(),
                challenge=challenge_value,
                expires_at=now
                + timedelta(seconds=settings.challenge_ttl_seconds),
            )
            session.add(challenge)
            session.commit()

            challenge_id = challenge.challenge_id
            expires_at = ensure_utc(challenge.expires_at)
    except WriteConflictError as exc:
        raise _write_conflict() from exc
    except OperationalError as exc:
        if not is_locked_error(exc):
            raise
        raise _write_conflict() from exc
    except IntegrityError as exc:
        raise _write_conflict() from exc

    return ChallengeResponse(
        challenge_id=challenge_id,
        message_to_sign=challenge_message(challenge_value),
        expires_at=expires_at,
    )


@router.post(
    "/validate",
    response_model=LicenseValidationResponse,
    responses={
        401: {"description": "Unknown device, invalid/expired/reused challenge, or invalid proof"},
        403: {"description": "Revoked device, factory or subscription ineligible"},
        409: {"description": "Conflicting write"},
        429: {"description": "Too many requests from this source"},
        503: {"description": "Signing key is not configured"},
    },
)
def validate_license(
    payload: LicenseValidationRequest,
    request: Request,
    session: SessionDep,
    settings: SettingsDep,
) -> LicenseValidationResponse:
    enforce_device_rate_limit(
        session,
        request,
        endpoint=VALIDATE_ENDPOINT,
        limit=settings.device_validate_rate_limit,
        settings=settings,
    )
    try:
        with write_transaction(session):
            now = utcnow()
            device = session.scalar(
                select(AuthorizedDevice).where(
                    AuthorizedDevice.device_identifier
                    == payload.device_fingerprint.strip()
                )
            )
            if device is None:
                raise _deny(
                    session,
                    now=now,
                    status_code=status.HTTP_401_UNAUTHORIZED,
                    reason="unknown_device",
                    message="The device is not registered.",
                    app_version_code=payload.app_version_code,
                )

            factory = device.factory_account
            if device.status != "active":
                raise _deny(
                    session,
                    now=now,
                    status_code=status.HTTP_403_FORBIDDEN,
                    reason="device_revoked",
                    message="The device has been revoked.",
                    factory=factory,
                    device=device,
                    app_version_code=payload.app_version_code,
                    extra=_revocation_extra(device, settings),
                )

            challenge = session.scalar(
                select(DeviceChallenge).where(
                    DeviceChallenge.challenge_id == payload.challenge_id.strip()
                )
            )
            if challenge is None or challenge.authorized_device_id != device.id:
                raise _deny(
                    session,
                    now=now,
                    status_code=status.HTTP_401_UNAUTHORIZED,
                    reason="invalid_challenge",
                    message="The challenge is invalid.",
                    factory=factory,
                    device=device,
                    app_version_code=payload.app_version_code,
                )
            if challenge.consumed_at is not None:
                raise _deny(
                    session,
                    now=now,
                    status_code=status.HTTP_401_UNAUTHORIZED,
                    reason="challenge_reused",
                    message="The challenge has already been used.",
                    factory=factory,
                    device=device,
                    app_version_code=payload.app_version_code,
                )
            expires_at = ensure_utc(challenge.expires_at)
            if expires_at is None or expires_at <= now:
                raise _deny(
                    session,
                    now=now,
                    status_code=status.HTTP_401_UNAUTHORIZED,
                    reason="challenge_expired",
                    message="The challenge has expired.",
                    factory=factory,
                    device=device,
                    app_version_code=payload.app_version_code,
                )

            message = challenge_message(challenge.challenge)
            if not verify_challenge_signature(
                device.public_key_pem, message, payload.signature
            ):
                # An invalid proof never consumes the challenge, so the device
                # may retry within the TTL.
                raise _deny(
                    session,
                    now=now,
                    status_code=status.HTTP_401_UNAUTHORIZED,
                    reason="invalid_proof",
                    message="Proof of possession could not be verified.",
                    factory=factory,
                    device=device,
                    app_version_code=payload.app_version_code,
                )

            # Conditional single-use transition, after signature verification.
            # A second concurrent submission updates zero rows.
            consumed = session.execute(
                update(DeviceChallenge)
                .where(
                    DeviceChallenge.id == challenge.id,
                    DeviceChallenge.consumed_at.is_(None),
                    DeviceChallenge.expires_at > now,
                )
                .values(consumed_at=now)
                .execution_options(synchronize_session=False)
            )
            if consumed.rowcount != 1:
                raise _deny(
                    session,
                    now=now,
                    status_code=status.HTTP_401_UNAUTHORIZED,
                    reason="challenge_reused",
                    message="The challenge has already been used.",
                    factory=factory,
                    device=device,
                    app_version_code=payload.app_version_code,
                )

            if factory is None:
                raise _deny(
                    session,
                    now=now,
                    status_code=status.HTTP_403_FORBIDDEN,
                    reason="factory_unavailable",
                    message="The factory account is unavailable.",
                    device=device,
                    app_version_code=payload.app_version_code,
                )
            rejection = _factory_rejection(factory)
            if rejection is not None:
                raise _deny(
                    session,
                    now=now,
                    status_code=rejection.status_code,
                    reason=rejection.detail["reason"],
                    message=rejection.detail["message"],
                    factory=factory,
                    device=device,
                    app_version_code=payload.app_version_code,
                )

            eligibility = evaluate_subscription_periods(
                _periods_for(session, factory.id), now=now
            )
            subscription_rejection = _subscription_rejection(eligibility)
            if subscription_rejection is not None:
                raise _deny(
                    session,
                    now=now,
                    status_code=subscription_rejection.status_code,
                    reason=subscription_rejection.detail["reason"],
                    message=subscription_rejection.detail["message"],
                    factory=factory,
                    device=device,
                    period=eligibility.period,
                    app_version_code=payload.app_version_code,
                )

            period = eligibility.period
            assert period is not None
            # A subscription downgrade below the number of already-enrolled
            # active devices blocks new leases until enough devices are revoked.
            if active_device_count(session, factory.id) > period.max_devices:
                raise _deny(
                    session,
                    now=now,
                    status_code=status.HTTP_409_CONFLICT,
                    reason="device_limit_reached",
                    message=(
                        "The subscription device limit is lower than the number of "
                        "active devices; revoke devices before validating again."
                    ),
                    factory=factory,
                    device=device,
                    period=period,
                    app_version_code=payload.app_version_code,
                )

            # Floor to whole seconds here so the stored validation record and
            # the signed payload contain the same instant.
            lease_expires_at = lease_expiration(period, now).replace(microsecond=0)
            if lease_expires_at <= now:
                raise _deny(
                    session,
                    now=now,
                    status_code=status.HTTP_403_FORBIDDEN,
                    reason="subscription_expired",
                    message="The subscription and grace period have ended.",
                    factory=factory,
                    device=device,
                    period=period,
                    app_version_code=payload.app_version_code,
                )

            try:
                signing_key = require_signing_private_key(settings)
            except SigningKeyError:
                raise _deny(
                    session,
                    now=now,
                    status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                    reason="signing_not_configured",
                    message="Signing is not configured on this server.",
                    factory=factory,
                    device=device,
                    period=period,
                    app_version_code=payload.app_version_code,
                )

            lease_payload = build_lease_payload(
                issuer=settings.issuer,
                key_id=signing_key.key_id,
                factory=factory,
                period=period,
                device_fingerprint=device.device_identifier,
                validated_at=now,
                lease_expires_at=lease_expires_at,
            )
            signature = sign_payload(lease_payload, signing_key.private_key)
            canonical_b64 = b64url_encode(canonical_json_bytes(lease_payload))

            device.last_seen_at = now
            device.last_validated_at = now
            session.add(
                LicenseValidationRecord(
                    factory_account_id=factory.id,
                    authorized_device_id=device.id,
                    subscription_period_id=period.id,
                    request_id=str(uuid.uuid4()),
                    outcome="issued",
                    reason=None,
                    lease_expires_at=lease_expires_at,
                    key_id=signing_key.key_id,
                    app_version_code=payload.app_version_code,
                    validated_at=now,
                )
            )
            record_audit(
                session,
                "license.lease_issued",
                actor_type="device",
                actor_id=device.id,
                factory_account_id=factory.id,
                entity_type="authorized_device",
                entity_id=device.id,
                details={
                    "subscription_period_id": period.id,
                    "key_id": signing_key.key_id,
                    "lease_expires_at": lease_expires_at.isoformat(),
                    "subscription_ends_on": period.ends_on.isoformat(),
                },
            )
            session.commit()

            key_id = signing_key.key_id
            schema_version = lease_payload["schema_version"]
    except WriteConflictError as exc:
        raise _write_conflict() from exc
    except OperationalError as exc:
        if not is_locked_error(exc):
            raise
        raise _write_conflict() from exc
    except IntegrityError as exc:
        raise _write_conflict() from exc

    return LicenseValidationResponse(
        schema_version=schema_version,
        key_id=key_id,
        payload=LeasePayload.model_validate(lease_payload),
        canonical_payload_b64=canonical_b64,
        signature=signature,
        lease_expires_at=lease_expires_at,
    )
