"""Persistent login attempt tracking and throttling."""

from __future__ import annotations

from datetime import datetime, timedelta

from fastapi import Request
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models import AdminLoginAttempt, ensure_utc, utcnow

UNKNOWN_SOURCE = "unknown"


def get_client_source(request: Request) -> str:
    """Transport-level peer address; forwarded headers are never trusted."""
    client = request.client
    source = client.host if client is not None else UNKNOWN_SOURCE
    return (source or UNKNOWN_SOURCE)[:45]


def normalize_username(username: str) -> str:
    return username.strip().casefold()


def is_login_rate_limited(
    session: Session,
    username: str,
    source: str,
    settings: Settings,
    *,
    now: datetime | None = None,
) -> bool:
    now = now or utcnow()
    window_start = now - timedelta(minutes=settings.login_window_minutes)

    def failures():
        return select(func.count()).select_from(AdminLoginAttempt).where(
            AdminLoginAttempt.successful.is_(False),
            AdminLoginAttempt.attempted_at >= window_start,
        )

    per_user = session.scalar(failures().where(AdminLoginAttempt.username_normalized == username)) or 0
    per_source = session.scalar(failures().where(AdminLoginAttempt.source == source)) or 0
    if (
        per_user < settings.login_max_attempts
        and per_source < settings.login_max_attempts_per_source
    ):
        return False

    # A temporary lockout measured from the last recorded failure. Rejected
    # attempts are not recorded, so an attacker cannot extend the lockout and
    # permanently deny the legitimate admin.
    lockout_floor = now - timedelta(minutes=settings.login_lockout_minutes)
    latest_user = session.scalar(
        select(func.max(AdminLoginAttempt.attempted_at)).where(
            AdminLoginAttempt.username_normalized == username,
            AdminLoginAttempt.successful.is_(False),
        )
    )
    latest_source = session.scalar(
        select(func.max(AdminLoginAttempt.attempted_at)).where(
            AdminLoginAttempt.source == source,
            AdminLoginAttempt.successful.is_(False),
        )
    )
    latest = max(
        (
            ensure_utc(value)
            for value in (latest_user, latest_source)
            if value is not None
        ),
        default=None,
    )
    return latest is not None and latest > lockout_floor


def record_login_attempt(
    session: Session,
    username: str,
    source: str,
    *,
    successful: bool,
    settings: Settings,
    now: datetime | None = None,
) -> None:
    now = now or utcnow()
    session.add(
        AdminLoginAttempt(
            username_normalized=username,
            source=source,
            successful=successful,
            attempted_at=now,
        )
    )
    cutoff = now - timedelta(hours=settings.login_attempt_retention_hours)
    session.execute(
        delete(AdminLoginAttempt).where(AdminLoginAttempt.attempted_at < cutoff)
    )
