"""Admin-only subscription period management endpoints."""

from __future__ import annotations

from collections.abc import Iterator
from contextlib import contextmanager
from datetime import date, timedelta
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError, OperationalError
from sqlalchemy.orm import Session

from app.dependencies import get_session
from app.models import AdminUser, FactoryAccount, SubscriptionPeriod, utcnow
from app.schemas import (
    SubscriptionPeriodCancel,
    SubscriptionPeriodCreate,
    SubscriptionPeriodListResponse,
    SubscriptionPeriodRenew,
    SubscriptionPeriodResponse,
    SubscriptionStatus,
)
from app.security.dependencies import (
    require_allowed_origin,
    require_csrf_token,
    require_platform_admin,
)
from app.services.audit import record_audit
from app.services.business_time import business_today
from app.services.subscriptions import (
    derive_subscription_status,
    effective_subscription_status,
    find_overlapping_period,
    latest_renewable_period,
    subscription_period_response,
)
from app.services.transactions import (
    WriteConflictError,
    is_locked_error,
    write_transaction,
)

router = APIRouter(prefix="/admin/subscriptions", tags=["admin-subscriptions"])

SessionDep = Annotated[Session, Depends(get_session)]
AdminDep = Annotated[AdminUser, Depends(require_platform_admin)]
OriginDep = Annotated[None, Depends(require_allowed_origin)]
CsrfDep = Annotated[None, Depends(require_csrf_token)]


def _get_period_or_404(session: Session, subscription_id: int) -> SubscriptionPeriod:
    period = session.get(SubscriptionPeriod, subscription_id)
    if period is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Subscription period not found.",
        )
    return period


def _require_valid_date_range(starts_on: date, ends_on: date) -> None:
    if ends_on <= starts_on:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Subscription end date must be after the start date.",
        )


def _require_no_overlap(
    session: Session,
    factory_account_id: int,
    starts_on: date,
    ends_on: date,
) -> None:
    overlap = find_overlapping_period(
        session, factory_account_id, starts_on, ends_on
    )
    if overlap is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=(
                "The requested period overlaps an existing non-cancelled "
                "subscription period for this factory."
            ),
        )


def _today() -> date:
    # Business dates follow Egypt local time, never UTC.
    return business_today()


def _validate_explicit_status(
    requested: str | None, starts_on: date, ends_on: date
) -> str:
    """Return the date-derived status and reject contradictory overrides."""
    expected = derive_subscription_status(starts_on, ends_on)
    if requested is not None and requested != expected:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"Subscription status '{requested}' is inconsistent with the "
                f"supplied dates; expected '{expected}'."
            ),
        )
    return expected


def _is_sqlite_lock_error(exc: OperationalError) -> bool:
    return is_locked_error(exc)


@contextmanager
def _immediate_write(session: Session) -> Iterator[None]:
    """Serialized subscription write with a controlled 409 on lock timeout."""
    try:
        with write_transaction(session):
            yield
    except WriteConflictError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=(
                "A conflicting subscription write is in progress; retry the "
                "request."
            ),
        ) from exc
    except OperationalError as exc:
        if is_locked_error(exc):
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=(
                    "A conflicting subscription write is in progress; retry the "
                    "request."
                ),
            ) from exc
        raise


def _handle_write_error(
    session: Session,
    exc: IntegrityError | OperationalError,
    integrity_detail: str,
) -> None:
    """Roll back and translate expected write conflicts into HTTP 409."""
    session.rollback()
    if isinstance(exc, IntegrityError):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=integrity_detail,
        ) from exc
    if _is_sqlite_lock_error(exc):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=(
                "A conflicting subscription write is in progress; retry the "
                "request."
            ),
        ) from exc
    raise exc


@router.post(
    "",
    response_model=SubscriptionPeriodResponse,
    status_code=status.HTTP_201_CREATED,
    responses={
        400: {"description": "Invalid date range or contradictory status"},
        401: {"description": "Authentication required"},
        403: {"description": "CSRF/origin/role failure"},
        404: {"description": "Unknown factory"},
        409: {"description": "Overlapping period or conflicting write"},
    },
)
def create_subscription(
    payload: SubscriptionPeriodCreate,
    session: SessionDep,
    admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
) -> SubscriptionPeriodResponse:
    factory = session.get(FactoryAccount, payload.factory_account_id)
    if factory is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Factory account not found."
        )

    _require_valid_date_range(payload.starts_on, payload.ends_on)

    with _immediate_write(session):
        period_status = _validate_explicit_status(
            payload.status, payload.starts_on, payload.ends_on
        )
        # Re-check only after the SQLite write lock is held.
        _require_no_overlap(
            session, factory.id, payload.starts_on, payload.ends_on
        )

        period = SubscriptionPeriod(
            factory_account_id=factory.id,
            plan_code=payload.plan_code,
            starts_on=payload.starts_on,
            ends_on=payload.ends_on,
            max_devices=payload.max_devices,
            status=period_status,
            notes=payload.notes,
        )
        session.add(period)
        try:
            session.flush()
            record_audit(
                session,
                "subscription.created",
                actor_type="admin",
                actor_id=admin.id,
                factory_account_id=factory.id,
                entity_type="subscription_period",
                entity_id=period.id,
                details={
                    "plan_code": period.plan_code,
                    "starts_on": period.starts_on.isoformat(),
                    "ends_on": period.ends_on.isoformat(),
                    "max_devices": period.max_devices,
                    "status": period.status,
                },
            )
            session.commit()
        except (IntegrityError, OperationalError) as exc:
            _handle_write_error(
                session,
                exc,
                "The subscription period could not be stored.",
            )

    return subscription_period_response(period)


@router.get("", response_model=SubscriptionPeriodListResponse)
def list_subscriptions(
    session: SessionDep,
    _admin: AdminDep,
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=100),
    factory_account_id: int | None = Query(default=None, gt=0),
    status_filter: SubscriptionStatus | None = Query(default=None, alias="status"),
) -> SubscriptionPeriodListResponse:
    if factory_account_id is not None and session.get(
        FactoryAccount, factory_account_id
    ) is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Factory account not found."
        )

    conditions = []
    if factory_account_id is not None:
        conditions.append(SubscriptionPeriod.factory_account_id == factory_account_id)
    if status_filter is not None:
        conditions.append(SubscriptionPeriod.status == status_filter)

    count_query = select(func.count()).select_from(SubscriptionPeriod)
    item_query = select(SubscriptionPeriod)
    for condition in conditions:
        count_query = count_query.where(condition)
        item_query = item_query.where(condition)

    total = int(session.scalar(count_query) or 0)
    items = list(
        session.scalars(
            item_query.order_by(
                SubscriptionPeriod.starts_on.desc(), SubscriptionPeriod.id.desc()
            )
            .offset((page - 1) * page_size)
            .limit(page_size)
        )
    )
    return SubscriptionPeriodListResponse(
        items=[subscription_period_response(item) for item in items],
        total=total,
        page=page,
        page_size=page_size,
    )


@router.get("/{subscription_id}", response_model=SubscriptionPeriodResponse)
def get_subscription(
    subscription_id: int,
    session: SessionDep,
    _admin: AdminDep,
) -> SubscriptionPeriodResponse:
    return subscription_period_response(_get_period_or_404(session, subscription_id))


@router.post(
    "/{subscription_id}/renew",
    response_model=SubscriptionPeriodResponse,
    status_code=status.HTTP_201_CREATED,
    responses={
        400: {"description": "Invalid date range, backdating, or shortening attempt"},
        401: {"description": "Authentication required"},
        403: {"description": "CSRF/origin/role failure"},
        404: {"description": "Unknown subscription"},
        409: {"description": "Not latest, cancelled, overlapping, or conflicting write"},
    },
)
def renew_subscription(
    subscription_id: int,
    payload: SubscriptionPeriodRenew,
    session: SessionDep,
    admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
) -> SubscriptionPeriodResponse:
    with _immediate_write(session):
        source = _get_period_or_404(session, subscription_id)
        if source.status == "cancelled":
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Cancelled subscription periods cannot be renewed.",
            )

        latest = latest_renewable_period(session, source.factory_account_id)
        if latest is None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="No renewable subscription period exists for this factory.",
            )
        if latest.id != source.id:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=(
                    "The supplied subscription period is not the latest "
                    "renewable period for this factory. Renew subscription "
                    f"period {latest.id} instead."
                ),
            )

        # Expired periods may be renewed, but the renewal must not be
        # backdated: the earliest allowed start is the later of the day after
        # the source ends and today in Egypt local time.
        natural_start = source.ends_on + timedelta(days=1)
        earliest_start = max(natural_start, _today())
        starts_on = payload.starts_on or earliest_start
        if starts_on < earliest_start:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=(
                    "Renewal must start on or after "
                    f"{earliest_start.isoformat()}; it cannot shorten an "
                    "existing subscription or be backdated."
                ),
            )
        _require_valid_date_range(starts_on, payload.ends_on)
        # Re-check only after the SQLite write lock is held.
        _require_no_overlap(
            session, source.factory_account_id, starts_on, payload.ends_on
        )

        period = SubscriptionPeriod(
            factory_account_id=source.factory_account_id,
            plan_code=payload.plan_code or source.plan_code,
            starts_on=starts_on,
            ends_on=payload.ends_on,
            max_devices=payload.max_devices
            if payload.max_devices is not None
            else source.max_devices,
            status=derive_subscription_status(starts_on, payload.ends_on),
            notes=payload.notes,
        )
        session.add(period)
        try:
            session.flush()
            record_audit(
                session,
                "subscription.renewed",
                actor_type="admin",
                actor_id=admin.id,
                factory_account_id=source.factory_account_id,
                entity_type="subscription_period",
                entity_id=period.id,
                details={
                    # Source and previous_ends_on always describe the same
                    # (latest) period because non-latest IDs are rejected.
                    "renewed_from_id": source.id,
                    "previous_ends_on": source.ends_on.isoformat(),
                    "starts_on": period.starts_on.isoformat(),
                    "ends_on": period.ends_on.isoformat(),
                    "plan_code": period.plan_code,
                    "max_devices": period.max_devices,
                    "status": period.status,
                },
            )
            session.commit()
        except (IntegrityError, OperationalError) as exc:
            _handle_write_error(
                session,
                exc,
                "The renewed subscription period could not be stored.",
            )

    return subscription_period_response(period)


@router.post(
    "/{subscription_id}/cancel",
    response_model=SubscriptionPeriodResponse,
    responses={
        401: {"description": "Authentication required"},
        403: {"description": "CSRF/origin/role failure"},
        404: {"description": "Unknown subscription"},
        409: {"description": "Already cancelled, historical, or conflicting write"},
    },
)
def cancel_subscription(
    subscription_id: int,
    payload: SubscriptionPeriodCancel | None = None,
    *,
    session: SessionDep,
    admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
) -> SubscriptionPeriodResponse:
    with _immediate_write(session):
        period = _get_period_or_404(session, subscription_id)
        if period.status == "cancelled":
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Subscription period is already cancelled.",
            )
        # Use the date-derived status: an old row may still be stored as
        # ``active`` after its end date has passed, but it is historical.
        if effective_subscription_status(period) == "expired":
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=(
                    "Expired subscription periods are historical and cannot be "
                    "cancelled."
                ),
            )

        previous = period.status
        period.status = "cancelled"
        try:
            session.flush()
            record_audit(
                session,
                "subscription.cancelled",
                actor_type="admin",
                actor_id=admin.id,
                factory_account_id=period.factory_account_id,
                entity_type="subscription_period",
                entity_id=period.id,
                details={
                    "previous_status": previous,
                    "reason": payload.reason if payload is not None else None,
                },
            )
            session.commit()
        except (IntegrityError, OperationalError) as exc:
            _handle_write_error(
                session,
                exc,
                "The subscription period could not be cancelled.",
            )

    return subscription_period_response(period)
