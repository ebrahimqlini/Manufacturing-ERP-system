"""Database-backed abuse protection for the public device endpoints.

Counters are fixed windows keyed by endpoint and transport peer address. They
are stored in SQLite so they survive restarts and are shared by every process
using the same database file. A single ``INSERT ... ON CONFLICT DO UPDATE``
increments the counter atomically; the check and the increment therefore cannot
be bypassed by concurrent requests.

Only the transport peer address is used. Forwarded headers are deliberately
ignored (see ``app.services.rate_limit.get_client_source``); when a trusted
reverse proxy is added, it must rewrite the peer address or this limiter must be
extended explicitly.
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

from fastapi import HTTPException, Request, status
from sqlalchemy import delete
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from sqlalchemy.exc import OperationalError
from sqlalchemy.orm import Session

from app.config import Settings
from app.models import PublicEndpointRateLimit, ensure_utc, utcnow
from app.services.rate_limit import get_client_source
from app.services.transactions import is_locked_error

ENROLL_ENDPOINT = "devices.enroll"
CHALLENGE_ENDPOINT = "devices.challenges"
VALIDATE_ENDPOINT = "devices.validate"

# Window rows are retained briefly beyond their window for readability; they
# are not used for enforcement once the window has passed.
_WINDOW_RETENTION = timedelta(hours=1)


def window_start_for(now: datetime, window_seconds: int) -> datetime:
    now = ensure_utc(now) or utcnow()
    epoch = int(now.timestamp())
    floored = epoch - (epoch % window_seconds)
    return datetime.fromtimestamp(floored, tz=timezone.utc)


def enforce_device_rate_limit(
    session: Session,
    request: Request,
    *,
    endpoint: str,
    limit: int,
    settings: Settings,
    now: datetime | None = None,
) -> None:
    """Increment this source's counter and raise 429 when the limit is passed.

    The increment is committed immediately in its own short transaction so the
    later, longer ``BEGIN IMMEDIATE`` write transaction does not hold the write
    lock while a request is being rejected solely for volume.
    """
    if limit <= 0:
        return
    now = ensure_utc(now or utcnow()) or utcnow()
    source = get_client_source(request)
    window_seconds = settings.device_rate_limit_window_seconds
    start = window_start_for(now, window_seconds)

    statement = (
        sqlite_insert(PublicEndpointRateLimit)
        .values(
            endpoint=endpoint,
            source=source,
            window_start=start,
            count=1,
        )
        .on_conflict_do_update(
            index_elements=["endpoint", "source", "window_start"],
            set_={"count": PublicEndpointRateLimit.count + 1},
        )
        .returning(PublicEndpointRateLimit.count)
    )
    try:
        count = int(session.execute(statement).scalar_one())
        # Bounded growth: drop windows that can no longer be enforced.
        session.execute(
            delete(PublicEndpointRateLimit).where(
                PublicEndpointRateLimit.window_start < start - _WINDOW_RETENTION
            )
        )
        session.commit()
    except OperationalError as exc:
        session.rollback()
        if not is_locked_error(exc):
            raise
        # A competing writer holds the database lock. Surface a controlled
        # conflict instead of an uncontrolled 500; the caller may retry.
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "reason": "write_conflict",
                "message": "A conflicting write is in progress; retry the request.",
            },
        ) from exc

    if count > limit:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail={
                "reason": "rate_limited",
                "message": "Too many requests; retry later.",
            },
            headers={"Retry-After": str(window_seconds)},
        )


__all__ = [
    "CHALLENGE_ENDPOINT",
    "ENROLL_ENDPOINT",
    "VALIDATE_ENDPOINT",
    "enforce_device_rate_limit",
    "window_start_for",
]
