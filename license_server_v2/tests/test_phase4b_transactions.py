"""Phase 4B write-transaction serialization and controlled conflicts."""

from __future__ import annotations

import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import text
from sqlalchemy.exc import OperationalError

from app.db import Database
from app.main import create_app
from app.services.transactions import (
    WriteConflictError,
    is_locked_error,
    write_transaction,
)
from tests.phase4_helpers import ENROLL_URL, public_pem

_RATE_LIMIT_INSERT = (
    "INSERT INTO public_endpoint_rate_limits "
    "(endpoint, source, window_start, count) "
    "VALUES (:endpoint, :source, '2026-01-01 00:00:00', 1)"
)


def _open(url: str, *, busy_timeout_ms: int = 5000) -> Database:
    return Database(url, busy_timeout_ms=busy_timeout_ms)


def _count_rows(url: str) -> int:
    database = _open(url)
    session = database.session()
    try:
        return int(
            session.execute(
                text("SELECT COUNT(*) FROM public_endpoint_rate_limits")
            ).scalar_one()
        )
    finally:
        session.close()
        database.dispose()


def test_write_transaction_commits_and_releases_the_lock(phase4) -> None:
    database = _open(phase4.settings.database_url)
    session = database.session()
    try:
        with write_transaction(session):
            session.execute(
                text(_RATE_LIMIT_INSERT),
                {"endpoint": "tx", "source": "one"},
            )
            session.commit()
    finally:
        session.close()
        database.dispose()

    assert _count_rows(phase4.settings.database_url) == 1


def test_write_transaction_rolls_back_on_exception(phase4) -> None:
    database = _open(phase4.settings.database_url)
    session = database.session()
    try:
        with pytest.raises(RuntimeError):
            with write_transaction(session):
                session.execute(
                    text(_RATE_LIMIT_INSERT),
                    {"endpoint": "tx", "source": "two"},
                )
                raise RuntimeError("boom")
    finally:
        session.close()
        database.dispose()

    assert _count_rows(phase4.settings.database_url) == 0


def test_second_connection_times_out_with_a_controlled_conflict(phase4) -> None:
    url = phase4.settings.database_url
    holder = _open(url)
    holder_session = holder.session()
    holder_session.execute(text("BEGIN IMMEDIATE"))
    holder_session.execute(
        text(_RATE_LIMIT_INSERT), {"endpoint": "tx", "source": "holder"}
    )

    challenger = _open(url, busy_timeout_ms=100)
    challenger_session = challenger.session()
    try:
        started = time.monotonic()
        with pytest.raises(WriteConflictError):
            with write_transaction(challenger_session):
                challenger_session.execute(
                    text(_RATE_LIMIT_INSERT),
                    {"endpoint": "tx", "source": "challenger"},
                )
        elapsed = time.monotonic() - started
        # It waited for the configured busy timeout instead of failing instantly.
        assert 0.05 <= elapsed < 3.0
    finally:
        challenger_session.close()
        challenger.dispose()
        holder_session.rollback()
        holder_session.close()
        holder.dispose()


def test_second_connection_proceeds_once_the_first_commits(phase4) -> None:
    url = phase4.settings.database_url
    holder = _open(url)
    holder_session = holder.session()
    holder_session.execute(text("BEGIN IMMEDIATE"))
    holder_session.execute(
        text(_RATE_LIMIT_INSERT), {"endpoint": "tx", "source": "holder"}
    )

    def _other_writer() -> None:
        database = _open(url)
        session = database.session()
        try:
            with write_transaction(session):
                session.execute(
                    text(_RATE_LIMIT_INSERT),
                    {"endpoint": "tx", "source": "waiter"},
                )
                session.commit()
        finally:
            session.close()
            database.dispose()

    try:
        with ThreadPoolExecutor(max_workers=1) as pool:
            future = pool.submit(_other_writer)
            time.sleep(0.3)
            assert not future.done()
            holder_session.commit()
            future.result(timeout=10)
    finally:
        holder_session.close()
        holder.dispose()

    assert _count_rows(url) == 2


def test_a_separate_process_cannot_bypass_the_write_lock(phase4, tmp_path: Path) -> None:
    script = tmp_path / "hold_lock.py"
    ready = tmp_path / "ready.txt"
    script.write_text(
        "\n".join(
            [
                "import pathlib, sqlite3, sys, time",
                "db, ready = sys.argv[1], sys.argv[2]",
                "connection = sqlite3.connect(db)",
                "connection.execute('PRAGMA busy_timeout=5000')",
                "connection.execute('BEGIN IMMEDIATE')",
                "connection.execute(",
                "    \"INSERT INTO public_endpoint_rate_limits \"",
                "    \"(endpoint, source, window_start, count) \"",
                "    \"VALUES ('proc', 'proc', '2026-01-01 00:00:00', 1)\"",
                ")",
                "pathlib.Path(ready).write_text('ready')",
                "time.sleep(1.5)",
                "connection.commit()",
                "connection.close()",
            ]
        ),
        encoding="utf-8",
    )
    process = subprocess.Popen(
        [sys.executable, str(script), str(phase4.settings.database_path), str(ready)]
    )
    try:
        deadline = time.monotonic() + 15
        while not ready.exists() and time.monotonic() < deadline:
            time.sleep(0.02)
        assert ready.exists(), "holder process never acquired the write lock"

        database = _open(phase4.settings.database_url, busy_timeout_ms=100)
        session = database.session()
        try:
            with pytest.raises(WriteConflictError):
                with write_transaction(session):
                    session.execute(
                        text(_RATE_LIMIT_INSERT),
                        {"endpoint": "proc", "source": "parent"},
                    )
        finally:
            session.close()
            database.dispose()
    finally:
        process.wait(timeout=15)


def test_public_endpoint_returns_409_instead_of_500_when_locked(phase4) -> None:
    settings = phase4.settings.model_copy(update={"sqlite_busy_timeout_ms": 100})
    locked_app = create_app(settings)
    url = phase4.settings.database_url
    holder = _open(url)
    holder_session = holder.session()
    holder_session.execute(text("BEGIN IMMEDIATE"))
    holder_session.execute(
        text(_RATE_LIMIT_INSERT), {"endpoint": "tx", "source": "present"}
    )
    try:
        with TestClient(locked_app) as locked_client:
            response = locked_client.post(
                ENROLL_URL,
                json={
                    "enrollment_token": "irrelevant",
                    "public_key_pem": public_pem(phase4.new_device_key()),
                },
            )
    finally:
        holder_session.rollback()
        holder_session.close()
        holder.dispose()
        locked_app.state.db.dispose()

    assert response.status_code == 409, response.text
    assert response.json()["detail"]["reason"] == "write_conflict"


def test_locked_error_detection_matches_sqlite_messages() -> None:
    assert is_locked_error(OperationalError("stmt", {}, Exception("database is locked")))
    assert is_locked_error(OperationalError("stmt", {}, Exception("database is busy")))
    assert not is_locked_error(
        OperationalError("stmt", {}, Exception("no such table: nope"))
    )
