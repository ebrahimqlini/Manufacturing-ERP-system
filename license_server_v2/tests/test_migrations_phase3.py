"""Phase 3 migration: additive upgrade and safe temporary downgrade."""

from __future__ import annotations

import sqlite3
from pathlib import Path

from alembic import command
from alembic.config import Config
from alembic.script import ScriptDirectory

from app.config import SERVER_ROOT
from app.migrations import upgrade_database


def _url(path: Path) -> str:
    return f"sqlite+pysqlite:///{path.as_posix()}"


def _config(url: str) -> Config:
    config = Config(str(SERVER_ROOT / "alembic.ini"))
    config.set_main_option("script_location", str(SERVER_ROOT / "alembic"))
    config.set_main_option("sqlalchemy.url", url)
    return config


def _head() -> str:
    return ScriptDirectory.from_config(_config("sqlite://")).get_current_head()


def _indexes(connection: sqlite3.Connection, table: str) -> dict[str, bool]:
    result: dict[str, bool] = {}
    for row in connection.execute(f"PRAGMA index_list({table})"):
        result[row[1]] = bool(row[2])
    return result


def test_phase2_database_upgrades_to_phase3_without_data_loss(tmp_path: Path) -> None:
    path = tmp_path / "phase2.sqlite"
    url = _url(path)

    upgrade_database(url, "0002_admin_auth")
    connection = sqlite3.connect(path)
    try:
        connection.execute(
            "INSERT INTO factory_accounts "
            "(account_code, factory_name, owner_email, status, created_at, updated_at) "
            "VALUES (?, ?, ?, ?, ?, ?)",
            (
                "LEGACY-FAC",
                "Legacy Factory",
                "legacy@example.com",
                "active",
                "2026-01-01 00:00:00",
                "2026-01-01 00:00:00",
            ),
        )
        factory_id = connection.execute(
            "SELECT id FROM factory_accounts WHERE account_code = 'LEGACY-FAC'"
        ).fetchone()[0]
        connection.execute(
            "INSERT INTO subscription_periods "
            "(factory_account_id, plan_code, starts_on, ends_on, max_devices, status, created_at) "
            "VALUES (?, ?, ?, ?, ?, ?, ?)",
            (factory_id, "standard", "2026-01-01", "2026-12-31", 2, "active", "2026-01-01 00:00:00"),
        )
        connection.commit()
    finally:
        connection.close()

    upgrade_database(url)

    connection = sqlite3.connect(path)
    try:
        assert connection.execute(
            "SELECT version_num FROM alembic_version"
        ).fetchone()[0] == _head()
        factory = connection.execute(
            "SELECT account_code, factory_name, owner_email, username, status "
            "FROM factory_accounts WHERE id = ?",
            (factory_id,),
        ).fetchone()
        assert factory == (
            "LEGACY-FAC",
            "Legacy Factory",
            "legacy@example.com",
            None,
            "active",
        )
        assert connection.execute(
            "SELECT factory_account_id, plan_code, starts_on, ends_on, max_devices, status "
            "FROM subscription_periods"
        ).fetchone() == (
            factory_id,
            "standard",
            "2026-01-01",
            "2026-12-31",
            2,
            "active",
        )
        columns = {row[1] for row in connection.execute("PRAGMA table_info(factory_accounts)")}
        assert "username" in columns
        indexes = _indexes(connection, "factory_accounts")
        assert indexes.get("ix_factory_accounts_username") is True
        assert indexes.get("ix_factory_accounts_owner_email") is True
    finally:
        connection.close()


def test_phase3_unique_indexes_are_enforced(tmp_path: Path) -> None:
    path = tmp_path / "phase3-unique.sqlite"
    url = _url(path)
    upgrade_database(url)

    connection = sqlite3.connect(path)
    try:
        insert = (
            "INSERT INTO factory_accounts "
            "(account_code, username, factory_name, owner_email, status, created_at, updated_at) "
            "VALUES (?, ?, ?, ?, 'active', '2026-01-01 00:00:00', '2026-01-01 00:00:00')"
        )
        connection.execute(insert, ("FAC-1", "same-name", "One", "one@example.com"))
        connection.commit()

        try:
            connection.execute(insert, ("FAC-2", "same-name", "Two", "two@example.com"))
            connection.commit()
            raise AssertionError("duplicate username was accepted")
        except sqlite3.IntegrityError:
            connection.rollback()

        try:
            connection.execute(insert, ("FAC-3", "other-name", "Three", "one@example.com"))
            connection.commit()
            raise AssertionError("duplicate email was accepted")
        except sqlite3.IntegrityError:
            connection.rollback()

        # NULL usernames and emails remain allowed (legacy rows).
        connection.execute(insert, ("FAC-4", None, "Four", None))
        connection.execute(insert, ("FAC-5", None, "Five", None))
        connection.commit()
        assert connection.execute("SELECT COUNT(*) FROM factory_accounts").fetchone()[0] == 3
    finally:
        connection.close()


def test_phase3_downgrade_is_safe_on_a_temporary_database(tmp_path: Path) -> None:
    path = tmp_path / "phase3-downgrade.sqlite"
    url = _url(path)
    upgrade_database(url)

    connection = sqlite3.connect(path)
    try:
        connection.execute(
            "INSERT INTO factory_accounts "
            "(account_code, username, factory_name, owner_email, status, created_at, updated_at) "
            "VALUES (?, ?, ?, ?, 'active', '2026-01-01 00:00:00', '2026-01-01 00:00:00')",
            ("DOWNGRADE-ME", "downgrade-me", "Downgrade Factory", "down@example.com"),
        )
        connection.commit()
    finally:
        connection.close()

    command.downgrade(_config(url), "0002_admin_auth")

    connection = sqlite3.connect(path)
    try:
        assert connection.execute(
            "SELECT version_num FROM alembic_version"
        ).fetchone()[0] == "0002_admin_auth"
        columns = {row[1] for row in connection.execute("PRAGMA table_info(factory_accounts)")}
        assert "username" not in columns
        row = connection.execute(
            "SELECT account_code, factory_name, owner_email FROM factory_accounts"
        ).fetchone()
        assert row == ("DOWNGRADE-ME", "Downgrade Factory", "down@example.com")
        indexes = _indexes(connection, "factory_accounts")
        assert "ix_factory_accounts_username" not in indexes
        assert "ix_factory_accounts_owner_email" not in indexes
        assert indexes.get("ix_factory_accounts_account_code") is True
    finally:
        connection.close()
