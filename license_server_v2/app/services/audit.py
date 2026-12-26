"""Audit-event helper.

Audit writes must never contain passwords, hashes, tokens or cookies, and a
failed audit write must never change the outcome of an authentication attempt.
"""

from __future__ import annotations

import json
import logging
from typing import Any

from sqlalchemy.orm import Session

from app.models import AuditEvent

logger = logging.getLogger(__name__)


def record_audit(
    session: Session,
    event_type: str,
    *,
    actor_type: str = "system",
    actor_id: int | None = None,
    factory_account_id: int | None = None,
    entity_type: str | None = None,
    entity_id: int | None = None,
    details: dict[str, Any] | None = None,
) -> None:
    payload = None
    if details:
        payload = json.dumps(details, separators=(",", ":"), sort_keys=True)
    try:
        # Savepoint: a failed audit insert cannot poison the caller's transaction.
        with session.begin_nested():
            session.add(
                AuditEvent(
                    event_type=event_type,
                    actor_type=actor_type,
                    actor_id=actor_id,
                    factory_account_id=factory_account_id,
                    entity_type=entity_type,
                    entity_id=entity_id,
                    details=payload,
                )
            )
    except Exception:  # noqa: BLE001 - auditing is best-effort by design
        logger.warning("Audit event '%s' could not be recorded.", event_type)
