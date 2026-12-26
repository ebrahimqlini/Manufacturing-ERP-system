"""Authentication and authorization dependencies for admin endpoints."""

from __future__ import annotations

from typing import Annotated
from urllib.parse import urlparse

from fastapi import Depends, HTTPException, Request, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.dependencies import get_session
from app.models import AdminSession, AdminUser, ensure_utc, utcnow
from app.security.tokens import hash_token, tokens_match
from app.services.sessions import revoke_admin_sessions

AUTHENTICATION_ERROR = "Authentication required."
PERMISSION_ERROR = "You do not have permission to perform this action."
ORIGIN_ERROR = "Request origin is not allowed."
CSRF_ERROR = "CSRF validation failed."
CSRF_HEADER = "x-csrf-token"


def _authentication_error() -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail=AUTHENTICATION_ERROR,
        headers={"WWW-Authenticate": "Cookie"},
    )


def get_current_session(
    request: Request,
    session: Session = Depends(get_session),
) -> AdminSession:
    """Resolve and validate the opaque session cookie."""
    settings = request.app.state.settings
    raw_token = request.cookies.get(settings.admin_cookie_name)
    if not raw_token:
        raise _authentication_error()

    record = session.scalar(
        select(AdminSession).where(AdminSession.token_hash == hash_token(raw_token))
    )
    if record is None:
        raise _authentication_error()

    now = utcnow()
    expires_at = ensure_utc(record.expires_at)
    if record.revoked_at is not None or expires_at is None or expires_at <= now:
        raise _authentication_error()

    admin = record.admin_user
    if admin is None or not admin.is_active:
        # A disabled account loses every session immediately, even if an
        # operator disabled it directly in the database.
        revoke_admin_sessions(session, record.admin_user_id, "admin_disabled", now=now)
        session.commit()
        raise _authentication_error()

    record.last_used_at = now
    session.commit()
    return record


def get_authenticated_admin(
    session_record: AdminSession = Depends(get_current_session),
) -> AdminUser:
    return session_record.admin_user


def require_active_admin(
    admin: AdminUser = Depends(get_authenticated_admin),
) -> AdminUser:
    if not admin.is_active:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Admin account is disabled.")
    return admin


def require_role(*roles: str):
    """Reusable role gate for future admin permissions."""

    def dependency(admin: AdminUser = Depends(require_active_admin)) -> AdminUser:
        if admin.role not in roles:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN, detail=PERMISSION_ERROR
            )
        return admin

    return dependency


def require_csrf_token(
    request: Request,
    session_record: AdminSession = Depends(get_current_session),
) -> None:
    token = request.headers.get(CSRF_HEADER)
    if not token or not tokens_match(token, session_record.csrf_token_hash):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail=CSRF_ERROR)


def _origin_of(value: str) -> str | None:
    parsed = urlparse(value)
    if parsed.scheme and parsed.netloc:
        return f"{parsed.scheme}://{parsed.netloc}"
    return None


def require_allowed_origin(request: Request) -> None:
    """Reject state-changing requests from unconfigured origins.

    Browsers always send ``Origin`` for cross-origin and same-origin POSTs; a
    ``Referer`` fallback keeps ordinary same-origin navigation working. Missing
    or unknown origins are rejected rather than trusted.
    """
    settings = request.app.state.settings
    origin = request.headers.get("origin")
    if not origin:
        referer = request.headers.get("referer")
        origin = _origin_of(referer) if referer else None

    if not origin:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail=ORIGIN_ERROR)
    if origin.rstrip("/") not in settings.allowed_origins_list:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail=ORIGIN_ERROR)


# Reusable dependency for the Phase 3 factory/subscription administration
# endpoints. It requires an active account with the platform ``admin`` role.
require_platform_admin = require_role("admin")

# Convenience aliases for future protected routers.
CurrentAdmin = Annotated[AdminUser, Depends(require_active_admin)]
