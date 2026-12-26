"""Single source of the business calendar date.

Subscription dates are calendar dates interpreted in Egypt local time
(``Africa/Cairo``, DST-aware). Audit records, signatures, Lease issue and
expiry timestamps remain real UTC instants and are not affected.
"""

from __future__ import annotations

from datetime import date, datetime, time, timezone
from zoneinfo import ZoneInfo

CAIRO = ZoneInfo("Africa/Cairo")


def as_utc(moment: datetime | None = None) -> datetime:
    value = moment or datetime.now(timezone.utc)
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc)


def cairo_now(moment: datetime | None = None) -> datetime:
    """The same instant in Egypt local time (handles DST automatically)."""
    return as_utc(moment).astimezone(CAIRO)


def business_today(moment: datetime | None = None) -> date:
    """The calendar date used for every subscription decision."""
    return cairo_now(moment).date()


def cairo_midnight_as_utc(day: date) -> datetime:
    """UTC instant of 00:00 Egypt local time on ``day``."""
    return datetime.combine(day, time.min, tzinfo=CAIRO).astimezone(timezone.utc)
