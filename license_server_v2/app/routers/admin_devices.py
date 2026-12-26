"""Admin-only device enrollment and management endpoints."""

from __future__ import annotations

from datetime import timedelta
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Query, Request, status
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError, OperationalError
from sqlalchemy.orm import Session

from app.config import Settings
from app.dependencies import get_session
from app.models import (
    AdminUser,
    AuthorizedDevice,
    DeviceEnrollmentToken,
    FactoryAccount,
    ensure_utc,
    utcnow,
)
from app.schemas import (
    DeviceListResponse,
    DeviceResponse,
    EnrollmentTokenCreate,
    EnrollmentTokenListResponse,
    EnrollmentTokenResponse,
)
from app.security.dependencies import (
    require_allowed_origin,
    require_csrf_token,
    require_platform_admin,
)
from app.security.tokens import generate_token, hash_token
from app.services.audit import record_audit
from app.services.devices import (
    device_response,
    enrollment_token_status,
)
from app.services.transactions import (
    WriteConflictError,
    is_locked_error,
    write_transaction,
)

router = APIRouter(prefix="/admin", tags=["admin-devices"])

SessionDep = Annotated[Session, Depends(get_session)]
AdminDep = Annotated[AdminUser, Depends(require_platform_admin)]
OriginDep = Annotated[None, Depends(require_allowed_origin)]
CsrfDep = Annotated[None, Depends(require_csrf_token)]


def get_runtime_settings(request: Request) -> Settings:
    return request.app.state.settings


SettingsDep = Annotated[Settings, Depends(get_runtime_settings)]


def _get_factory_or_404(session: Session, factory_id: int) -> FactoryAccount:
    account = session.get(FactoryAccount, factory_id)
    if account is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Factory account not found."
        )
    return account


def _get_device_or_404(
    session: Session, factory_id: int, device_id: int
) -> AuthorizedDevice:
    device = session.get(AuthorizedDevice, device_id)
    if device is None or device.factory_account_id != factory_id:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Device not found."
        )
    return device


def _get_token_or_404(session: Session, token_id: int) -> DeviceEnrollmentToken:
    token = session.get(DeviceEnrollmentToken, token_id)
    if token is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Enrollment token not found.",
        )
    return token


def _token_response(
    token: DeviceEnrollmentToken, *, raw_token: str | None = None
) -> EnrollmentTokenResponse:
    return EnrollmentTokenResponse(
        id=token.id,
        factory_account_id=token.factory_account_id,
        status=enrollment_token_status(token),  # type: ignore[arg-type]
        expires_at=ensure_utc(token.expires_at),
        used_at=ensure_utc(token.used_at),
        revoked_at=ensure_utc(token.revoked_at),
        created_at=ensure_utc(token.created_at),
        token=raw_token,
    )


def _write_conflict() -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_409_CONFLICT,
        detail="A conflicting write is in progress; retry the request.",
    )


@router.post(
    "/factories/{factory_id}/enrollment-tokens",
    response_model=EnrollmentTokenResponse,
    status_code=status.HTTP_201_CREATED,
    responses={
        401: {"description": "Authentication required"},
        403: {"description": "CSRF/origin/role failure"},
        404: {"description": "Unknown factory"},
    },
)
def create_enrollment_token(
    factory_id: int,
    payload: EnrollmentTokenCreate,
    session: SessionDep,
    admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
    settings: SettingsDep,
) -> EnrollmentTokenResponse:
    factory = _get_factory_or_404(session, factory_id)
    ttl_minutes = payload.expires_in_minutes or settings.enrollment_token_ttl_minutes
    raw_token = generate_token()
    try:
        with write_transaction(session):
            now = utcnow()
            token = DeviceEnrollmentToken(
                factory_account_id=factory.id,
                token_hash=hash_token(raw_token),
                created_by_admin_id=admin.id,
                expires_at=now + timedelta(minutes=ttl_minutes),
            )
            session.add(token)
            session.flush()
            record_audit(
                session,
                "device.enrollment_token_issued",
                actor_type="admin",
                actor_id=admin.id,
                factory_account_id=factory.id,
                entity_type="device_enrollment_token",
                entity_id=token.id,
                details={
                    "expires_at": (now + timedelta(minutes=ttl_minutes)).isoformat(),
                    "ttl_minutes": ttl_minutes,
                },
            )
            session.commit()
            token_id = token.id
            expires_at = ensure_utc(token.expires_at)
            created_at = ensure_utc(token.created_at)
    except (WriteConflictError, OperationalError) as exc:
        if isinstance(exc, OperationalError) and not is_locked_error(exc):
            raise
        raise _write_conflict() from exc
    except IntegrityError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="The enrollment token could not be stored; retry the request.",
        ) from exc

    # The raw token is returned exactly here and is never stored or logged.
    return EnrollmentTokenResponse(
        id=token_id,
        factory_account_id=factory_id,
        status="active",
        expires_at=expires_at,
        used_at=None,
        revoked_at=None,
        created_at=created_at,
        token=raw_token,
    )


@router.get(
    "/factories/{factory_id}/enrollment-tokens",
    response_model=EnrollmentTokenListResponse,
)
def list_enrollment_tokens(
    factory_id: int,
    session: SessionDep,
    _admin: AdminDep,
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=100),
) -> EnrollmentTokenListResponse:
    _get_factory_or_404(session, factory_id)
    total = int(
        session.scalar(
            select(func.count())
            .select_from(DeviceEnrollmentToken)
            .where(DeviceEnrollmentToken.factory_account_id == factory_id)
        )
        or 0
    )
    items = list(
        session.scalars(
            select(DeviceEnrollmentToken)
            .where(DeviceEnrollmentToken.factory_account_id == factory_id)
            .order_by(DeviceEnrollmentToken.id.desc())
            .offset((page - 1) * page_size)
            .limit(page_size)
        )
    )
    return EnrollmentTokenListResponse(
        items=[_token_response(item) for item in items],
        total=total,
        page=page,
        page_size=page_size,
    )


@router.post(
    "/enrollment-tokens/{token_id}/revoke",
    response_model=EnrollmentTokenResponse,
    responses={
        401: {"description": "Authentication required"},
        403: {"description": "CSRF/origin/role failure"},
        404: {"description": "Unknown enrollment token"},
        409: {"description": "Token already used or revoked"},
    },
)
def revoke_enrollment_token(
    token_id: int,
    session: SessionDep,
    admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
) -> EnrollmentTokenResponse:
    try:
        with write_transaction(session):
            now = utcnow()
            token = _get_token_or_404(session, token_id)
            current = enrollment_token_status(token, now=now)
            if current == "used":
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="A used enrollment token cannot be revoked.",
                )
            if current == "revoked":
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="Enrollment token is already revoked.",
                )
            token.revoked_at = now
            record_audit(
                session,
                "device.enrollment_token_revoked",
                actor_type="admin",
                actor_id=admin.id,
                factory_account_id=token.factory_account_id,
                entity_type="device_enrollment_token",
                entity_id=token.id,
                details={"previous_status": current},
            )
            session.commit()
            # Capture primitive response values before the session is used by
            # anything else; expire_on_commit is False, so these are stable.
            response = _token_response(token)
    except (WriteConflictError, OperationalError) as exc:
        if isinstance(exc, OperationalError) and not is_locked_error(exc):
            raise
        raise _write_conflict() from exc
    return response


@router.get(
    "/factories/{factory_id}/devices",
    response_model=DeviceListResponse,
)
def list_devices(
    factory_id: int,
    session: SessionDep,
    _admin: AdminDep,
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=100),
    status_filter: str | None = Query(default=None, alias="status"),
) -> DeviceListResponse:
    _get_factory_or_404(session, factory_id)
    conditions = [AuthorizedDevice.factory_account_id == factory_id]
    if status_filter is not None:
        if status_filter not in {"active", "revoked"}:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Device status must be 'active' or 'revoked'.",
            )
        conditions.append(AuthorizedDevice.status == status_filter)
    count_query = select(func.count()).select_from(AuthorizedDevice)
    item_query = select(AuthorizedDevice)
    for condition in conditions:
        count_query = count_query.where(condition)
        item_query = item_query.where(condition)
    total = int(session.scalar(count_query) or 0)
    items = list(
        session.scalars(
            item_query.order_by(AuthorizedDevice.id.desc())
            .offset((page - 1) * page_size)
            .limit(page_size)
        )
    )
    return DeviceListResponse(
        items=[device_response(item) for item in items],
        total=total,
        page=page,
        page_size=page_size,
    )


@router.get(
    "/factories/{factory_id}/devices/{device_id}",
    response_model=DeviceResponse,
)
def get_device(
    factory_id: int,
    device_id: int,
    session: SessionDep,
    _admin: AdminDep,
) -> DeviceResponse:
    return device_response(_get_device_or_404(session, factory_id, device_id))


@router.post(
    "/factories/{factory_id}/devices/{device_id}/revoke",
    response_model=DeviceResponse,
    responses={
        401: {"description": "Authentication required"},
        403: {"description": "CSRF/origin/role failure"},
        404: {"description": "Unknown device"},
        409: {"description": "Device already revoked"},
    },
)
def revoke_device(
    factory_id: int,
    device_id: int,
    session: SessionDep,
    admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
) -> DeviceResponse:
    try:
        with write_transaction(session):
            now = utcnow()
            device = _get_device_or_404(session, factory_id, device_id)
            if device.status == "revoked":
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="Device is already revoked.",
                )
            device.status = "revoked"
            device.revoked_at = now
            record_audit(
                session,
                "device.revoked",
                actor_type="admin",
                actor_id=admin.id,
                factory_account_id=device.factory_account_id,
                entity_type="authorized_device",
                entity_id=device.id,
                details={
                    "previous_status": "active",
                    "fingerprint": device.device_identifier,
                },
            )
            session.commit()
            response = device_response(device)
    except (WriteConflictError, OperationalError) as exc:
        if isinstance(exc, OperationalError) and not is_locked_error(exc):
            raise
        raise _write_conflict() from exc
    return response
