"""Admin-only factory account management endpoints."""

from __future__ import annotations

from collections.abc import Iterator
from contextlib import contextmanager
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from sqlalchemy import func, or_, select
from sqlalchemy.exc import IntegrityError, OperationalError
from sqlalchemy.orm import Session

from app.dependencies import get_session
from app.models import (
    AdminUser,
    AuditEvent,
    AuthorizedDevice,
    FactoryAccount,
    LicenseValidationRecord,
    SubscriptionPeriod,
)
from app.schemas import (
    FactoryAccountCreate,
    FactoryAccountListResponse,
    FactoryAccountResponse,
    FactoryAccountUpdate,
    FactoryStatus,
    SubscriptionPeriodListResponse,
)
from app.security.dependencies import (
    require_allowed_origin,
    require_csrf_token,
    require_platform_admin,
)
from app.services.audit import record_audit
from app.services.subscriptions import (
    factory_account_response,
    subscription_period_response,
)
from app.services.transactions import (
    WriteConflictError,
    is_locked_error,
    write_transaction,
)

router = APIRouter(prefix="/admin/factories", tags=["admin-factories"])

SessionDep = Annotated[Session, Depends(get_session)]
AdminDep = Annotated[AdminUser, Depends(require_platform_admin)]
OriginDep = Annotated[None, Depends(require_allowed_origin)]
CsrfDep = Annotated[None, Depends(require_csrf_token)]


def _get_factory_or_404(session: Session, factory_id: int) -> FactoryAccount:
    account = session.get(FactoryAccount, factory_id)
    if account is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Factory account not found."
        )
    return account


@contextmanager
def _immediate_write(session: Session) -> Iterator[None]:
    """Serialize factory state changes with device/subscription writes."""
    try:
        with write_transaction(session):
            yield
    except WriteConflictError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="A conflicting write is in progress; retry the request.",
        ) from exc
    except OperationalError as exc:
        if is_locked_error(exc):
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="A conflicting write is in progress; retry the request.",
            ) from exc
        raise


def _history_record_count(session: Session, factory_id: int) -> int:
    """Rows that make destructive deletion unsafe.

    Audit history itself counts: once an account has been created through the
    API it has history, so operators must deactivate it instead of deleting it.
    """
    total = 0
    for model in (SubscriptionPeriod, AuthorizedDevice, LicenseValidationRecord):
        total += int(
            session.scalar(
                select(func.count())
                .select_from(model)
                .where(model.factory_account_id == factory_id)
            )
            or 0
        )
    total += int(
        session.scalar(
            select(func.count())
            .select_from(AuditEvent)
            .where(AuditEvent.factory_account_id == factory_id)
        )
        or 0
    )
    return total


def _username_taken(session: Session, username: str, *, exclude_id: int | None = None) -> bool:
    query = select(FactoryAccount.id).where(
        or_(
            FactoryAccount.username == username,
            FactoryAccount.account_code == username.upper(),
        )
    )
    if exclude_id is not None:
        query = query.where(FactoryAccount.id != exclude_id)
    return session.scalar(query.limit(1)) is not None


def _email_taken(session: Session, email: str, *, exclude_id: int | None = None) -> bool:
    query = select(FactoryAccount.id).where(FactoryAccount.owner_email == email)
    if exclude_id is not None:
        query = query.where(FactoryAccount.id != exclude_id)
    return session.scalar(query.limit(1)) is not None


@router.post(
    "",
    response_model=FactoryAccountResponse,
    status_code=status.HTTP_201_CREATED,
    responses={
        401: {"description": "Authentication required"},
        403: {"description": "CSRF/origin/role failure"},
        409: {"description": "Duplicate username or email"},
    },
)
def create_factory(
    payload: FactoryAccountCreate,
    session: SessionDep,
    admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
) -> FactoryAccountResponse:
    if _username_taken(session, payload.username):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="A factory account with that username already exists.",
        )
    if payload.email is not None and _email_taken(session, payload.email):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="A factory account with that email already exists.",
        )

    account = FactoryAccount(
        account_code=payload.username.upper(),
        username=payload.username,
        factory_name=payload.factory_name,
        owner_email=payload.email,
        owner_name=payload.owner_name,
        owner_phone=payload.owner_phone,
        status=payload.status,
        notes=payload.notes,
    )
    session.add(account)
    try:
        session.flush()
    except IntegrityError as exc:
        session.rollback()
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="A factory account with that username or email already exists.",
        ) from exc

    record_audit(
        session,
        "factory.created",
        actor_type="admin",
        actor_id=admin.id,
        factory_account_id=account.id,
        entity_type="factory_account",
        entity_id=account.id,
        details={"status": account.status, "has_email": account.owner_email is not None},
    )
    try:
        session.commit()
    except IntegrityError as exc:
        session.rollback()
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="A factory account with that username or email already exists.",
        ) from exc
    return factory_account_response(account)


@router.get("", response_model=FactoryAccountListResponse)
def list_factories(
    session: SessionDep,
    _admin: AdminDep,
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=100),
    status_filter: FactoryStatus | None = Query(default=None, alias="status"),
    search: str | None = Query(default=None, max_length=100),
) -> FactoryAccountListResponse:
    conditions = []
    if status_filter is not None:
        conditions.append(FactoryAccount.status == status_filter)
    if search:
        needle = f"%{search.strip().casefold()}%"
        conditions.append(
            or_(
                func.lower(FactoryAccount.username).like(needle),
                func.lower(FactoryAccount.account_code).like(needle),
                func.lower(FactoryAccount.factory_name).like(needle),
                func.lower(FactoryAccount.owner_email).like(needle),
            )
        )

    count_query = select(func.count()).select_from(FactoryAccount)
    item_query = select(FactoryAccount)
    for condition in conditions:
        count_query = count_query.where(condition)
        item_query = item_query.where(condition)

    total = int(session.scalar(count_query) or 0)
    items = list(
        session.scalars(
            item_query.order_by(FactoryAccount.id)
            .offset((page - 1) * page_size)
            .limit(page_size)
        )
    )
    return FactoryAccountListResponse(
        items=[factory_account_response(item) for item in items],
        total=total,
        page=page,
        page_size=page_size,
    )


@router.get("/{factory_id}", response_model=FactoryAccountResponse)
def get_factory(
    factory_id: int,
    session: SessionDep,
    _admin: AdminDep,
) -> FactoryAccountResponse:
    return factory_account_response(_get_factory_or_404(session, factory_id))


@router.patch("/{factory_id}", response_model=FactoryAccountResponse)
def update_factory(
    factory_id: int,
    payload: FactoryAccountUpdate,
    session: SessionDep,
    admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
) -> FactoryAccountResponse:
    account = _get_factory_or_404(session, factory_id)
    data = payload.model_dump(exclude_unset=True)

    if "username" in data:
        if data["username"] is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Username cannot be changed.",
            )
        if data["username"] != account.username:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Username cannot be changed.",
            )

    if "factory_name" in data and data["factory_name"] is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Factory name is required.",
        )

    changed: list[str] = []

    if "factory_name" in data and data["factory_name"] != account.factory_name:
        account.factory_name = data["factory_name"]
        changed.append("factory_name")

    if "email" in data and data["email"] != account.owner_email:
        new_email = data["email"]
        if new_email is not None and _email_taken(
            session, new_email, exclude_id=account.id
        ):
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="A factory account with that email already exists.",
            )
        account.owner_email = new_email
        changed.append("email")

    if "owner_name" in data and data["owner_name"] != account.owner_name:
        account.owner_name = data["owner_name"]
        changed.append("owner_name")

    if "owner_phone" in data and data["owner_phone"] != account.owner_phone:
        account.owner_phone = data["owner_phone"]
        changed.append("owner_phone")

    if "notes" in data and data["notes"] != account.notes:
        account.notes = data["notes"]
        changed.append("notes")

    if changed:
        try:
            session.flush()
        except IntegrityError as exc:
            session.rollback()
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="A factory account with that email already exists.",
            ) from exc
        record_audit(
            session,
            "factory.updated",
            actor_type="admin",
            actor_id=admin.id,
            factory_account_id=account.id,
            entity_type="factory_account",
            entity_id=account.id,
            details={"changed_fields": sorted(changed)},
        )
        session.commit()

    return factory_account_response(account)


def _set_factory_status(
    session: Session,
    admin: AdminUser,
    account: FactoryAccount,
    target_status: str,
    event_type: str,
) -> FactoryAccountResponse:
    """Change status. The caller must hold an immediate write transaction."""
    previous = account.status
    if previous == target_status:
        return factory_account_response(account)
    account.status = target_status
    session.flush()
    record_audit(
        session,
        event_type,
        actor_type="admin",
        actor_id=admin.id,
        factory_account_id=account.id,
        entity_type="factory_account",
        entity_id=account.id,
        details={"previous_status": previous, "status": target_status},
    )
    session.commit()
    return factory_account_response(account)


@router.post("/{factory_id}/activate", response_model=FactoryAccountResponse)
def activate_factory(
    factory_id: int,
    session: SessionDep,
    admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
) -> FactoryAccountResponse:
    with _immediate_write(session):
        account = _get_factory_or_404(session, factory_id)
        return _set_factory_status(
            session, admin, account, "active", "factory.activated"
        )


@router.post("/{factory_id}/deactivate", response_model=FactoryAccountResponse)
def deactivate_factory(
    factory_id: int,
    session: SessionDep,
    admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
) -> FactoryAccountResponse:
    with _immediate_write(session):
        account = _get_factory_or_404(session, factory_id)
        return _set_factory_status(
            session, admin, account, "suspended", "factory.deactivated"
        )


@router.delete("/{factory_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_factory(
    factory_id: int,
    session: SessionDep,
    admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
) -> Response:
    with _immediate_write(session):
        account = _get_factory_or_404(session, factory_id)
        entity_id = account.id
        display_username = account.username or account.account_code.lower()
        if _history_record_count(session, entity_id) > 0:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=(
                    "Factory account has subscription or related history and cannot be "
                    "deleted; deactivate it instead."
                ),
            )

        session.delete(account)
        session.flush()
        record_audit(
            session,
            "factory.deleted",
            actor_type="admin",
            actor_id=admin.id,
            factory_account_id=None,
            entity_type="factory_account",
            entity_id=entity_id,
            details={"username": display_username},
        )
        session.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get(
    "/{factory_id}/subscriptions",
    response_model=SubscriptionPeriodListResponse,
)
def factory_subscription_history(
    factory_id: int,
    session: SessionDep,
    _admin: AdminDep,
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=100),
) -> SubscriptionPeriodListResponse:
    _get_factory_or_404(session, factory_id)
    base = select(SubscriptionPeriod).where(
        SubscriptionPeriod.factory_account_id == factory_id
    )
    total = int(
        session.scalar(
            select(func.count())
            .select_from(SubscriptionPeriod)
            .where(SubscriptionPeriod.factory_account_id == factory_id)
        )
        or 0
    )
    items = list(
        session.scalars(
            base.order_by(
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
