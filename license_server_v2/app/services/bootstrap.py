"""First-admin bootstrap (local CLI only; never exposed over HTTP)."""

from __future__ import annotations

import re
from datetime import datetime

from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.models import AdminUser, utcnow
from app.security.passwords import hash_password, validate_password_strength
from app.services.audit import record_audit

USERNAME_PATTERN = re.compile(r"^[a-z0-9][a-z0-9._-]{2,63}$")


class BootstrapError(RuntimeError):
    """Bootstrap was refused; the message is safe to show to the operator."""


def normalize_bootstrap_username(raw: str) -> str:
    username = (raw or "").strip().casefold()
    if not USERNAME_PATTERN.fullmatch(username):
        raise BootstrapError(
            "Username must be 3-64 characters using lowercase letters, digits, '.', '_' or '-'."
        )
    return username


def create_initial_admin(
    session: Session,
    username: str,
    password: str,
    *,
    now: datetime | None = None,
) -> AdminUser:
    username = normalize_bootstrap_username(username)
    validate_password_strength(password, username)

    if session.scalar(select(func.count()).select_from(AdminUser)):
        raise BootstrapError(
            "An admin account already exists; bootstrap is allowed only once."
        )

    admin = AdminUser(
        username=username,
        password_hash=hash_password(password),
        role="admin",
        is_active=True,
        password_changed_at=now or utcnow(),
    )
    session.add(admin)
    try:
        session.flush()
    except IntegrityError as exc:
        session.rollback()
        raise BootstrapError("An admin account with that username already exists.") from exc

    record_audit(
        session,
        "admin.bootstrap.created",
        actor_type="admin",
        actor_id=admin.id,
        entity_type="admin_user",
        entity_id=admin.id,
    )
    try:
        session.commit()
    except IntegrityError as exc:
        session.rollback()
        raise BootstrapError("An admin account already exists; bootstrap is allowed only once.") from exc
    return admin
