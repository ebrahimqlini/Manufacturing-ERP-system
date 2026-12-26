"""Shared factory/subscription presentation and interval helpers."""

from __future__ import annotations

from datetime import date

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import FactoryAccount, SubscriptionPeriod, ensure_utc, utcnow
from app.schemas import FactoryAccountResponse, SubscriptionPeriodResponse
from app.services.business_time import business_today


def factory_account_response(account: FactoryAccount) -> FactoryAccountResponse:
    """Public, safe representation of a factory account.

    ``account_code`` is an internal identifier and is not exposed; legacy rows
    without a username fall back to the original account code.
    """
    return FactoryAccountResponse(
        id=account.id,
        username=account.username or account.account_code.lower(),
        factory_name=account.factory_name,
        email=account.owner_email,
        owner_name=account.owner_name,
        owner_phone=account.owner_phone,
        status=account.status,  # type: ignore[arg-type]
        notes=account.notes,
        created_at=ensure_utc(account.created_at),
        updated_at=ensure_utc(account.updated_at),
    )


def subscription_period_response(period: SubscriptionPeriod) -> SubscriptionPeriodResponse:
    return SubscriptionPeriodResponse(
        id=period.id,
        factory_account_id=period.factory_account_id,
        plan_code=period.plan_code,
        starts_on=period.starts_on,
        ends_on=period.ends_on,
        max_devices=period.max_devices,
        # ``status`` is the stored snapshot; ``effective_status`` is derived
        # from the dates at read time. Future licensing code must use the
        # latter (or the dates directly), never the stored column alone.
        status=period.status,  # type: ignore[arg-type]
        effective_status=effective_subscription_status(period),  # type: ignore[arg-type]
        notes=period.notes,
        created_at=ensure_utc(period.created_at),
    )


def derive_subscription_status(
    starts_on: date, ends_on: date, *, today: date | None = None
) -> str:
    """Return the status implied by the inclusive UTC date range.

    The start and end dates are inclusive: a period ending today is still
    active; it becomes expired the following day. This is the write-time
    snapshot used at creation, and the basis for the read-time effective
    status. Automatic persistence of expiry is deliberately left to the later
    licensing phase.
    """
    today = today or business_today()
    if ends_on < today:
        return "expired"
    if starts_on > today:
        return "scheduled"
    return "active"


def effective_subscription_status(
    period: SubscriptionPeriod, *, today: date | None = None
) -> str:
    """Return date-derived status without mutating the stored snapshot.

    ``cancelled`` is an administrative terminal state and is preserved. Every
    other row is evaluated from its inclusive start/end dates as of the
    current UTC date, so an old row whose stored status is ``active`` is still
    reported as ``expired`` once its end date has passed.
    """
    if period.status == "cancelled":
        return "cancelled"
    return derive_subscription_status(period.starts_on, period.ends_on, today=today)


def find_overlapping_period(
    session: Session,
    factory_account_id: int,
    starts_on: date,
    ends_on: date,
    *,
    exclude_id: int | None = None,
) -> SubscriptionPeriod | None:
    """Return a non-cancelled period that intersects the inclusive range.

    Cancelled periods are retained as history but no longer reserve time, so a
    replacement period may reuse that window.
    """
    query = (
        select(SubscriptionPeriod)
        .where(
            SubscriptionPeriod.factory_account_id == factory_account_id,
            SubscriptionPeriod.status != "cancelled",
            SubscriptionPeriod.starts_on <= ends_on,
            SubscriptionPeriod.ends_on >= starts_on,
        )
        .order_by(SubscriptionPeriod.id)
        .limit(1)
    )
    if exclude_id is not None:
        query = query.where(SubscriptionPeriod.id != exclude_id)
    return session.scalar(query)


def latest_renewable_period(
    session: Session, factory_account_id: int
) -> SubscriptionPeriod | None:
    return session.scalar(
        select(SubscriptionPeriod)
        .where(
            SubscriptionPeriod.factory_account_id == factory_account_id,
            SubscriptionPeriod.status != "cancelled",
        )
        .order_by(
            SubscriptionPeriod.ends_on.desc(), SubscriptionPeriod.id.desc()
        )
        .limit(1)
    )
