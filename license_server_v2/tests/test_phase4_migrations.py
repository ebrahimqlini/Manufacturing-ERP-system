"""Phase 4 migration: additive upgrade, constraints and temporary downgrade."""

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
    return {row[1]: bool(row[2]) for row in connection.execute(f"PRAGMA index_list({table})")}


def _columns(connection: sqlite3.Connection, table: str) -> set[str]:
    return {row[1] for row in connection.execute(f"PRAGMA table_info({table})")}


def test_phase3_database_upgrades_to_phase4_without_data_loss(tmp_path: Path) -> None:
    path = tmp_path / "phase3.sqlite"
    url = _url(path)
    upgrade_database(url, "0003_factory_subscriptions")

    connection = sqlite3.connect(path)
    try:
        connection.execute(
            "INSERT INTO factory_accounts "
            "(account_code, username, factory_name, owner_email, status, created_at, updated_at) "
            "VALUES (?, ?, ?, ?, 'active', ?, ?)",
            (
                "LEGACY-FAC",
                "legacy-fac",
                "Legacy Factory",
                "legacy@example.com",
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
            (
                factory_id,
                "standard",
                "2026-01-01",
                "2026-12-31",
                2,
                "active",
                "2026-01-01 00:00:00",
            ),
        )
        connection.execute(
            "INSERT INTO authorized_devices "
            "(factory_account_id, device_identifier, label, status, first_seen_at, last_seen_at) "
            "VALUES (?, ?, ?, 'active', ?, ?)",
            (
                factory_id,
                "legacy-device",
                "Legacy Device",
                "2026-01-01 00:00:00",
                "2026-01-01 00:00:00",
            ),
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
        assert connection.execute(
            "SELECT username, factory_name, owner_email, status FROM factory_accounts "
            "WHERE id = ?",
            (factory_id,),
        ).fetchone() == ("legacy-fac", "Legacy Factory", "legacy@example.com", "active")
        assert connection.execute(
            "SELECT plan_code, starts_on, ends_on, max_devices, status "
            "FROM subscription_periods"
        ).fetchone() == ("standard", "2026-01-01", "2026-12-31", 2, "active")
        assert connection.execute(
            "SELECT device_identifier, label, status FROM authorized_devices"
        ).fetchone() == ("legacy-device", "Legacy Device", "active")

        tables = {
            row[0]
            for row in connection.execute(
                "SELECT name FROM sqlite_master WHERE type = 'table'"
            )
        }
        assert "device_enrollment_tokens" in tables
        assert "device_challenges" in tables
        assert "public_key_pem" in _columns(connection, "authorized_devices")
        assert "last_validated_at" in _columns(connection, "authorized_devices")
        assert "key_id" in _columns(connection, "license_validation_records")
        indexes = _indexes(connection, "authorized_devices")
        assert indexes["ix_authorized_devices_device_identifier"] is False
        assert indexes["uq_authorized_devices_device_fingerprint"] is True
    finally:
        connection.close()


def test_device_identifier_is_globally_unique_after_phase4(tmp_path: Path) -> None:
    path = tmp_path / "phase4-unique.sqlite"
    url = _url(path)
    upgrade_database(url)
    connection = sqlite3.connect(path)
    try:
        insert_factory = (
            "INSERT INTO factory_accounts "
            "(account_code, username, factory_name, status, created_at, updated_at) "
            "VALUES (?, ?, ?, 'active', '2026-01-01 00:00:00', '2026-01-01 00:00:00')"
        )
        connection.execute(insert_factory, ("FAC-1", "fac-1", "One"))
        connection.execute(insert_factory, ("FAC-2", "fac-2", "Two"))
        connection.commit()
        first = connection.execute(
            "SELECT id FROM factory_accounts WHERE username = 'fac-1'"
        ).fetchone()[0]
        second = connection.execute(
            "SELECT id FROM factory_accounts WHERE username = 'fac-2'"
        ).fetchone()[0]

        insert_device = (
            "INSERT INTO authorized_devices "
            "(factory_account_id, device_identifier, public_key_pem, status, "
            "first_seen_at, last_seen_at) "
            "VALUES (?, ?, ?, 'active', '2026-01-01 00:00:00', '2026-01-01 00:00:00')"
        )
        connection.execute(insert_device, (first, "sha256:same", "PEM-ONE"))
        connection.commit()
        try:
            connection.execute(insert_device, (second, "sha256:same", "PEM-TWO"))
            connection.commit()
            raise AssertionError("duplicate device fingerprint was accepted")
        except sqlite3.IntegrityError:
            connection.rollback()
    finally:
        connection.close()


def test_phase4_downgrade_is_safe_on_a_temporary_database(tmp_path: Path) -> None:
    path = tmp_path / "phase4-downgrade.sqlite"
    url = _url(path)
    upgrade_database(url)

    connection = sqlite3.connect(path)
    try:
        connection.execute(
            "INSERT INTO factory_accounts "
            "(account_code, username, factory_name, status, created_at, updated_at) "
            "VALUES ('DOWNGRADE-ME', 'downgrade-me', 'Downgrade Factory', 'active', "
            "'2026-01-01 00:00:00', '2026-01-01 00:00:00')"
        )
        factory_id = connection.execute(
            "SELECT id FROM factory_accounts WHERE account_code = 'DOWNGRADE-ME'"
        ).fetchone()[0]
        connection.execute(
            "INSERT INTO device_enrollment_tokens "
            "(factory_account_id, token_hash, expires_at, created_at) "
            "VALUES (?, 'hash', '2026-12-31 00:00:00', '2026-01-01 00:00:00')",
            (factory_id,),
        )
        connection.commit()
    finally:
        connection.close()

    command.downgrade(_config(url), "0003_factory_subscriptions")

    connection = sqlite3.connect(path)
    try:
        assert connection.execute(
            "SELECT version_num FROM alembic_version"
        ).fetchone()[0] == "0003_factory_subscriptions"
        tables = {
            row[0]
            for row in connection.execute(
                "SELECT name FROM sqlite_master WHERE type = 'table'"
            )
        }
        assert "device_enrollment_tokens" not in tables
        assert "device_challenges" not in tables
        assert "public_endpoint_rate_limits" not in tables
        assert "public_key_pem" not in _columns(connection, "authorized_devices")
        assert "last_validated_at" not in _columns(connection, "authorized_devices")
        assert "key_id" not in _columns(connection, "license_validation_records")
        assert connection.execute(
            "SELECT account_code, username, factory_name FROM factory_accounts"
        ).fetchone() == ("DOWNGRADE-ME", "downgrade-me", "Downgrade Factory")
        assert _indexes(connection, "authorized_devices")[
            "ix_authorized_devices_device_identifier"
        ] is False
    finally:
        connection.close()


def test_legacy_duplicate_device_identifiers_survive_the_phase4_upgrade(
    tmp_path: Path,
) -> None:
    path = tmp_path / "legacy-duplicates.sqlite"
    url = _url(path)
    upgrade_database(url, "0003_factory_subscriptions")

    connection = sqlite3.connect(path)
    try:
        connection.execute(
            "INSERT INTO factory_accounts "
            "(account_code, username, factory_name, status, created_at, updated_at) "
            "VALUES ('LEG-A', 'leg-a', 'Legacy A', 'active', "
            "'2026-01-01 00:00:00', '2026-01-01 00:00:00')"
        )
        connection.execute(
            "INSERT INTO factory_accounts "
            "(account_code, username, factory_name, status, created_at, updated_at) "
            "VALUES ('LEG-B', 'leg-b', 'Legacy B', 'active', "
            "'2026-01-01 00:00:00', '2026-01-01 00:00:00')"
        )
        first, second = [
            row[0]
            for row in connection.execute(
                "SELECT id FROM factory_accounts ORDER BY id"
            )
        ]
        # Pre-Phase-4 devices had arbitrary, client-chosen identifiers and no
        # public key; duplicates across factories are historical reality.
        connection.executemany(
            "INSERT INTO authorized_devices "
            "(factory_account_id, device_identifier, label, status, "
            "first_seen_at, last_seen_at) "
            "VALUES (?, 'legacy-android-id', ?, 'active', "
            "'2026-01-01 00:00:00', '2026-01-01 00:00:00')",
            [(first, "First"), (second, "Second")],
        )
        connection.commit()
    finally:
        connection.close()

    # The partial unique index must not make this upgrade fail.
    upgrade_database(url)

    connection = sqlite3.connect(path)
    try:
        assert connection.execute(
            "SELECT version_num FROM alembic_version"
        ).fetchone()[0] == _head()
        rows = connection.execute(
            "SELECT factory_account_id, device_identifier, label, public_key_pem "
            "FROM authorized_devices ORDER BY id"
        ).fetchall()
        assert rows == [
            (first, "legacy-android-id", "First", None),
            (second, "legacy-android-id", "Second", None),
        ]

        # Key-bound rows remain globally unique by fingerprint.
        connection.execute(
            "INSERT INTO authorized_devices "
            "(factory_account_id, device_identifier, public_key_pem, status, "
            "first_seen_at, last_seen_at) "
            "VALUES (?, 'sha256:bound', 'PEM-ONE', 'active', "
            "'2026-01-01 00:00:00', '2026-01-01 00:00:00')",
            (first,),
        )
        connection.commit()
        try:
            connection.execute(
                "INSERT INTO authorized_devices "
                "(factory_account_id, device_identifier, public_key_pem, status, "
                "first_seen_at, last_seen_at) "
                "VALUES (?, 'sha256:bound', 'PEM-TWO', 'active', "
                "'2026-01-01 00:00:00', '2026-01-01 00:00:00')",
                (second,),
            )
            connection.commit()
            raise AssertionError("duplicate key fingerprint was accepted")
        except sqlite3.IntegrityError:
            connection.rollback()

        # A legacy NULL-key row may share a string with a key-bound row.
        connection.execute(
            "INSERT INTO authorized_devices "
            "(factory_account_id, device_identifier, label, status, "
            "first_seen_at, last_seen_at) "
            "VALUES (?, 'sha256:bound', 'Legacy Collision', 'active', "
            "'2026-01-01 00:00:00', '2026-01-01 00:00:00')",
            (second,),
        )
        connection.commit()
    finally:
        connection.close()


def test_metadata_matches_the_migrations_on_a_temporary_database(
    tmp_path: Path,
) -> None:
    path = tmp_path / "alembic-check.sqlite"
    url = _url(path)
    upgrade_database(url)
    # Raises if the ORM metadata and the migration history diverge, including
    # the partial unique fingerprint index and the rate-limit table.
    command.check(_config(url))
