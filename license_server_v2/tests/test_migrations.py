"""Migration tests: versioned schema, no data loss, repeated startup."""

from __future__ import annotations

import sqlite3
from pathlib import Path

from alembic.config import Config
from alembic.script import ScriptDirectory
from fastapi.testclient import TestClient
from sqlalchemy import func, inspect, select

from app.config import SERVER_ROOT, Settings
from app.db import build_database
from app.main import create_app
from app.migrations import upgrade_database
from app.models import AdminUser, FactoryAccount

DOMAIN_TABLES = {
    "admin_users",
    "admin_sessions",
    "admin_login_attempts",
    "factory_accounts",
    "subscription_periods",
    "authorized_devices",
    "license_validation_records",
    "application_versions",
    "audit_events",
}


def _url(path: Path) -> str:
    return f"sqlite+pysqlite:///{path.as_posix()}"


def _current_head() -> str:
    config = Config(str(SERVER_ROOT / "alembic.ini"))
    config.set_main_option("script_location", str(SERVER_ROOT / "alembic"))
    return ScriptDirectory.from_config(config).get_current_head()


def test_fresh_database_migrates_to_head(settings: Settings) -> None:
    database = build_database(settings)
    try:
        database.create_schema()
        tables = set(inspect(database.engine).get_table_names())
        assert DOMAIN_TABLES <= tables
        assert "alembic_version" in tables
        with database.engine.connect() as connection:
            version = connection.exec_driver_sql(
                "SELECT version_num FROM alembic_version"
            ).scalar_one()
        assert version == _current_head()
    finally:
        database.dispose()


def test_phase1_database_upgrades_without_data_loss(tmp_path: Path) -> None:
    path = tmp_path / "phase1.sqlite"
    url = _url(path)

    upgrade_database(url, "0001_initial")
    connection = sqlite3.connect(path)
    connection.execute(
        "INSERT INTO factory_accounts "
        "(account_code, factory_name, status, created_at, updated_at) VALUES (?, ?, ?, ?, ?)",
        ("FAC-LEGACY", "Legacy Factory", "active", "2026-01-01 00:00:00", "2026-01-01 00:00:00"),
    )
    connection.commit()
    connection.close()

    upgrade_database(url)

    connection = sqlite3.connect(path)
    try:
        rows = connection.execute(
            "SELECT account_code, factory_name FROM factory_accounts"
        ).fetchall()
        assert rows == [("FAC-LEGACY", "Legacy Factory")]
        admin_columns = {row[1] for row in connection.execute("PRAGMA table_info(admin_users)")}
        assert {"last_login_at", "password_changed_at", "disabled_at"} <= admin_columns
        assert connection.execute("SELECT COUNT(*) FROM admin_sessions").fetchone()[0] == 0
        assert connection.execute("SELECT COUNT(*) FROM admin_users").fetchone()[0] == 0
    finally:
        connection.close()


def test_repeated_startup_preserves_existing_rows(settings: Settings) -> None:
    with TestClient(create_app(settings)) as first:
        session = first.app.state.db.session()
        try:
            session.add(
                FactoryAccount(
                    account_code="FAC-KEEP",
                    factory_name="Kept Through Restart",
                    status="active",
                )
            )
            session.commit()
        finally:
            session.close()

    with TestClient(create_app(settings)) as second:
        session = second.app.state.db.session()
        try:
            assert session.scalar(select(func.count()).select_from(FactoryAccount)) == 1
            assert session.scalar(select(func.count()).select_from(AdminUser)) == 0
        finally:
            session.close()


def test_startup_does_not_create_an_admin(settings: Settings) -> None:
    with TestClient(create_app(settings)) as client:
        session = client.app.state.db.session()
        try:
            assert session.scalar(select(func.count()).select_from(AdminUser)) == 0
        finally:
            session.close()
