"""Schema, relationship and constraint tests."""

from __future__ import annotations

from datetime import date, datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import func, inspect, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.models import (
    ApplicationVersion,
    AuditEvent,
    AuthorizedDevice,
    FactoryAccount,
    LicenseValidationRecord,
    SubscriptionPeriod,
)

EXPECTED_TABLES = {
    "admin_users",
    "admin_sessions",
    "admin_login_attempts",
    "factory_accounts",
    "subscription_periods",
    "authorized_devices",
    "license_validation_records",
    "application_versions",
    "audit_events",
    "device_enrollment_tokens",
    "device_challenges",
    "public_endpoint_rate_limits",
    "app_releases",
    "alembic_version",
}


def _session(client: TestClient) -> Session:
    return client.app.state.db.session()


def _seed_account(session: Session) -> FactoryAccount:
    account = FactoryAccount(
        account_code="FAC-001",
        factory_name="Delta Plastics",
        status="active",
    )
    session.add(account)
    session.flush()

    period = SubscriptionPeriod(
        factory_account_id=account.id,
        starts_on=date(2026, 1, 1),
        ends_on=date(2026, 12, 31),
        max_devices=2,
        status="active",
    )
    device = AuthorizedDevice(
        factory_account_id=account.id,
        device_identifier="device-fingerprint-001",
        platform="android",
        status="active",
    )
    session.add_all([period, device])
    session.flush()

    session.add(
        LicenseValidationRecord(
            factory_account_id=account.id,
            authorized_device_id=device.id,
            subscription_period_id=period.id,
            request_id="req-0001",
            outcome="issued",
            lease_expires_at=datetime.now(timezone.utc) + timedelta(days=14),
        )
    )
    session.add(
        AuditEvent(
            factory_account_id=account.id,
            actor_type="system",
            event_type="license.issued",
            entity_type="factory_account",
            entity_id=account.id,
        )
    )
    session.commit()
    return account


def test_every_table_exists(client: TestClient) -> None:
    tables = set(inspect(client.app.state.db.engine).get_table_names())
    assert tables == EXPECTED_TABLES


def test_sqlite_foreign_keys_are_enforced(client: TestClient) -> None:
    with client.app.state.db.engine.connect() as connection:
        assert connection.exec_driver_sql("PRAGMA foreign_keys").scalar_one() == 1


def test_relationships_round_trip(client: TestClient) -> None:
    session = _session(client)
    try:
        account = _seed_account(session)
        session.expire_all()

        loaded = session.scalar(select(FactoryAccount).where(FactoryAccount.id == account.id))
        assert loaded is not None
        assert len(loaded.subscription_periods) == 1
        assert len(loaded.devices) == 1
        assert len(loaded.validation_records) == 1
        assert len(loaded.audit_events) == 1

        record = loaded.validation_records[0]
        assert record.device is not None
        assert record.device.device_identifier == "device-fingerprint-001"
        assert record.subscription_period is not None
        assert record.subscription_period.max_devices == 2
        assert record.factory_account is loaded
    finally:
        session.close()


def test_deleting_account_cascades_owned_rows(client: TestClient) -> None:
    session = _session(client)
    try:
        account = _seed_account(session)
        session.delete(account)
        session.commit()

        assert session.scalar(select(func.count()).select_from(FactoryAccount)) == 0
        assert session.scalar(select(func.count()).select_from(SubscriptionPeriod)) == 0
        assert session.scalar(select(func.count()).select_from(AuthorizedDevice)) == 0
        assert session.scalar(select(func.count()).select_from(LicenseValidationRecord)) == 0
        # Audit history survives, detached from the removed account.
        assert session.scalar(select(func.count()).select_from(AuditEvent)) == 1
        assert session.scalar(select(AuditEvent.factory_account_id)) is None
    finally:
        session.close()


def test_unknown_factory_reference_is_rejected(client: TestClient) -> None:
    session = _session(client)
    try:
        session.add(
            SubscriptionPeriod(
                factory_account_id=999_999,
                starts_on=date(2026, 1, 1),
                ends_on=date(2026, 2, 1),
            )
        )
        with pytest.raises(IntegrityError):
            session.commit()
    finally:
        session.rollback()
        session.close()


def test_subscription_dates_are_validated(client: TestClient) -> None:
    session = _session(client)
    try:
        account = FactoryAccount(account_code="FAC-002", factory_name="Bad Dates", status="active")
        session.add(account)
        session.flush()
        session.add(
            SubscriptionPeriod(
                factory_account_id=account.id,
                starts_on=date(2026, 5, 1),
                ends_on=date(2026, 5, 1),
            )
        )
        with pytest.raises(IntegrityError):
            session.commit()
    finally:
        session.rollback()
        session.close()


def test_device_identifier_is_unique_per_factory(client: TestClient) -> None:
    session = _session(client)
    try:
        account = _seed_account(session)
        session.add(
            AuthorizedDevice(
                factory_account_id=account.id,
                device_identifier="device-fingerprint-001",
            )
        )
        with pytest.raises(IntegrityError):
            session.commit()
    finally:
        session.rollback()
        session.close()


def test_application_version_and_admin_models_accept_rows(client: TestClient) -> None:
    from app.models import AdminUser

    session = _session(client)
    try:
        session.add(ApplicationVersion(version_name="1.0.0", version_code=1))
        session.add(AdminUser(username="owner"))
        session.commit()
        assert session.scalar(select(func.count()).select_from(ApplicationVersion)) == 1
        assert session.scalar(select(func.count()).select_from(AdminUser)) == 1
    finally:
        session.close()
