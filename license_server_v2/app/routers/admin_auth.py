"""Platform admin authentication endpoints."""

from __future__ import annotations

import logging
from datetime import datetime

from fastapi import APIRouter, Depends, HTTPException, Request, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.dependencies import get_session
from app.models import AdminSession, AdminUser, utcnow
from app.schemas import (
    AdminLoginRequest,
    AdminLoginResponse,
    AdminProfile,
    ChangePasswordRequest,
)
from app.security.dependencies import (
    get_current_session,
    require_active_admin,
    require_allowed_origin,
    require_csrf_token,
)
from app.security.passwords import (
    PasswordPolicyError,
    hash_password,
    validate_password_strength,
    verify_against_dummy,
    verify_password,
)
from app.services.audit import record_audit
from app.services.rate_limit import (
    get_client_source,
    is_login_rate_limited,
    normalize_username,
    record_login_attempt,
)
from app.services.sessions import (
    create_admin_session,
    revoke_other_sessions,
    revoke_session,
)

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/admin/auth", tags=["admin-auth"])

GENERIC_AUTH_ERROR = "Invalid username or password."
RATE_LIMIT_ERROR = "Too many authentication attempts. Try again later."
SESSION_TTL_ERROR = "Authentication required."


def _audit(session: Session, event_type: str, **kwargs) -> None:
    """Best-effort audit; never changes the auth outcome."""
    try:
        record_audit(session, event_type, **kwargs)
    except Exception:  # noqa: BLE001 - auditing must not break authentication
        logger.warning("Audit event '%s' could not be recorded.", event_type)


def _set_session_cookie(response: Response, settings: Settings, token: str) -> None:
    response.set_cookie(
        key=settings.admin_cookie_name,
        value=token,
        max_age=settings.session_ttl_minutes * 60,
        path=settings.admin_cookie_path,
        httponly=True,
        secure=settings.cookie_secure,
        samesite=settings.cookie_samesite,
    )


def _clear_session_cookie(response: Response, settings: Settings) -> None:
    response.delete_cookie(
        key=settings.admin_cookie_name,
        path=settings.admin_cookie_path,
        httponly=True,
        secure=settings.cookie_secure,
        samesite=settings.cookie_samesite,
    )


@router.post(
    "/login",
    response_model=AdminLoginResponse,
    responses={401: {"description": "Invalid credentials"}, 429: {"description": "Rate limited"}},
)
def login(
    payload: AdminLoginRequest,
    request: Request,
    response: Response,
    session: Session = Depends(get_session),
    _origin: None = Depends(require_allowed_origin),
) -> AdminLoginResponse:
    settings = request.app.state.settings
    username = normalize_username(payload.username)
    source = get_client_source(request)
    now = utcnow()

    if is_login_rate_limited(session, username, source, settings, now=now):
        _audit(session, "admin.auth.rate_limited", details={"reason": "rate_limited"})
        session.commit()
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=RATE_LIMIT_ERROR,
            headers={"Retry-After": str(settings.login_lockout_minutes * 60)},
        )

    admin = session.scalar(select(AdminUser).where(AdminUser.username == username))
    authenticated = False
    if admin is None or not admin.password_hash:
        verify_against_dummy(payload.password)
    else:
        authenticated = verify_password(admin.password_hash, payload.password)

    if admin is None or not authenticated or not admin.is_active:
        record_login_attempt(
            session, username, source, successful=False, settings=settings, now=now
        )
        reason = (
            "unknown_user"
            if admin is None
            else ("inactive" if not admin.is_active else "bad_password")
        )
        _audit(
            session,
            "admin.login.failed",
            actor_type="admin" if admin is not None else "system",
            actor_id=admin.id if admin is not None else None,
            entity_type="admin_user" if admin is not None else None,
            entity_id=admin.id if admin is not None else None,
            details={"reason": reason},
        )
        session.commit()
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail=GENERIC_AUTH_ERROR,
            headers={"WWW-Authenticate": "Cookie"},
        )

    raw_token, csrf_token, session_record = create_admin_session(
        session, admin, settings, now=now
    )
    admin.last_login_at = now
    record_login_attempt(session, username, source, successful=True, settings=settings, now=now)
    _audit(
        session,
        "admin.login.succeeded",
        actor_type="admin",
        actor_id=admin.id,
        entity_type="admin_session",
        entity_id=session_record.id,
    )
    session.commit()

    _set_session_cookie(response, settings, raw_token)
    return AdminLoginResponse(
        admin=AdminProfile.model_validate(admin),
        csrf_token=csrf_token,
        session_expires_at=session_record.expires_at,
    )


@router.get("/me", response_model=AdminProfile)
def me(admin: AdminUser = Depends(require_active_admin)) -> AdminProfile:
    return AdminProfile.model_validate(admin)


@router.post("/logout", status_code=status.HTTP_204_NO_CONTENT)
def logout(
    request: Request,
    response: Response,
    session: Session = Depends(get_session),
    session_record: AdminSession = Depends(get_current_session),
    admin: AdminUser = Depends(require_active_admin),
    _origin: None = Depends(require_allowed_origin),
    _csrf: None = Depends(require_csrf_token),
) -> Response:
    settings = request.app.state.settings
    revoke_session(session_record, "logout")
    _audit(
        session,
        "admin.logout",
        actor_type="admin",
        actor_id=admin.id,
        entity_type="admin_session",
        entity_id=session_record.id,
    )
    session.commit()
    _clear_session_cookie(response, settings)
    response.status_code = status.HTTP_204_NO_CONTENT
    return response


@router.post("/change-password", status_code=status.HTTP_204_NO_CONTENT)
def change_password(
    payload: ChangePasswordRequest,
    request: Request,
    response: Response,
    session: Session = Depends(get_session),
    session_record: AdminSession = Depends(get_current_session),
    admin: AdminUser = Depends(require_active_admin),
    _origin: None = Depends(require_allowed_origin),
    _csrf: None = Depends(require_csrf_token),
) -> Response:
    if not verify_password(admin.password_hash, payload.current_password):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Current password is incorrect.",
        )

    try:
        validate_password_strength(payload.new_password, admin.username)
    except PasswordPolicyError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc

    if verify_password(admin.password_hash, payload.new_password):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="New password must be different from the current password.",
        )

    now: datetime = utcnow()
    admin.password_hash = hash_password(payload.new_password)
    admin.password_changed_at = now
    revoked = revoke_other_sessions(
        session, admin.id, session_record.id, "password_change", now=now
    )
    _audit(
        session,
        "admin.password.changed",
        actor_type="admin",
        actor_id=admin.id,
        entity_type="admin_user",
        entity_id=admin.id,
    )
    if revoked:
        _audit(
            session,
            "admin.sessions.revoked",
            actor_type="admin",
            actor_id=admin.id,
            entity_type="admin_user",
            entity_id=admin.id,
            details={"reason": "password_change", "count": revoked},
        )
    session.commit()

    response.status_code = status.HTTP_204_NO_CONTENT
    return response
