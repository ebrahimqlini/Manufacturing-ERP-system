"""Admin session lifecycle."""

from __future__ import annotations

from datetime import datetime, timedelta

from sqlalchemy import select, update
from sqlalchemy.orm import Session

from app.config import Settings
from app.models import AdminSession, AdminUser, utcnow
from app.security.tokens import generate_token, hash_token


def create_admin_session(
    session: Session,
    admin: AdminUser,
    settings: Settings,
    *,
    now: datetime | None = None,
) -> tuple[str, str, AdminSession]:
    """Create a session and return ``(raw_token, csrf_token, record)``.

    Only SHA-256 hashes of both tokens are persisted.
    """
    now = now or utcnow()
    raw_token = generate_token()
    csrf_token = generate_token()
    record = AdminSession(
        admin_user_id=admin.id,
        token_hash=hash_token(raw_token),
        csrf_token_hash=hash_token(csrf_token),
        created_at=now,
        last_used_at=now,
        expires_at=now + timedelta(minutes=settings.session_ttl_minutes),
    )
    session.add(record)
    session.flush()
    return raw_token, csrf_token, record


def find_session_by_token(session: Session, raw_token: str) -> AdminSession | None:
    return session.scalar(
        select(AdminSession).where(AdminSession.token_hash == hash_token(raw_token))
    )


def revoke_session(
    session_record: AdminSession,
    reason: str,
    *,
    now: datetime | None = None,
) -> bool:
    if session_record.revoked_at is not None:
        return False
    session_record.revoked_at = now or utcnow()
    session_record.revoked_reason = reason
    return True


def revoke_other_sessions(
    session: Session,
    admin_user_id: int,
    keep_session_id: int,
    reason: str,
    *,
    now: datetime | None = None,
) -> int:
    result = session.execute(
        update(AdminSession)
        .where(
            AdminSession.admin_user_id == admin_user_id,
            AdminSession.id != keep_session_id,
            AdminSession.revoked_at.is_(None),
        )
        .values(revoked_at=now or utcnow(), revoked_reason=reason)
        .execution_options(synchronize_session=False)
    )
    return int(result.rowcount or 0)


def revoke_admin_sessions(
    session: Session,
    admin_user_id: int,
    reason: str,
    *,
    now: datetime | None = None,
) -> int:
    result = session.execute(
        update(AdminSession)
        .where(
            AdminSession.admin_user_id == admin_user_id,
            AdminSession.revoked_at.is_(None),
        )
        .values(revoked_at=now or utcnow(), revoked_reason=reason)
        .execution_options(synchronize_session=False)
    )
    return int(result.rowcount or 0)
