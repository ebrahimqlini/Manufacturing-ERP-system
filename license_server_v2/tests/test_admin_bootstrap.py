"""First-admin bootstrap tests (service and local CLI)."""

from __future__ import annotations

import pytest
from sqlalchemy import func, select

from app.cli import bootstrap_admin, main
from app.config import Settings
from app.db import build_database
from app.models import AdminUser, AuditEvent
from app.security.passwords import verify_password
from app.services.bootstrap import BootstrapError, create_initial_admin
from tests.auth_helpers import STRONG_PASSWORD


def _prompts(*values: str):
    iterator = iter(values)
    return lambda _prompt: next(iterator)


def _count_admins(settings: Settings) -> int:
    database = build_database(settings)
    try:
        session = database.session()
        try:
            return int(session.scalar(select(func.count()).select_from(AdminUser)) or 0)
        finally:
            session.close()
    finally:
        database.dispose()


def test_bootstrap_creates_first_admin_securely(settings_factory) -> None:
    settings = settings_factory()
    admin = bootstrap_admin(
        settings,
        username="owner",
        getpass_func=_prompts(STRONG_PASSWORD, STRONG_PASSWORD),
    )

    assert admin.username == "owner"
    assert admin.is_active is True

    database = build_database(settings)
    try:
        session = database.session()
        try:
            stored = session.scalar(select(AdminUser))
            assert stored is not None
            assert stored.password_hash is not None
            assert stored.password_hash.startswith("$argon2id$")
            assert STRONG_PASSWORD not in stored.password_hash
            assert verify_password(stored.password_hash, STRONG_PASSWORD)
            assert session.scalar(select(func.count()).select_from(AuditEvent)) == 1
        finally:
            session.close()
    finally:
        database.dispose()


def test_bootstrap_is_refused_when_an_admin_exists(settings_factory) -> None:
    settings = settings_factory()
    bootstrap_admin(
        settings, username="owner", getpass_func=_prompts(STRONG_PASSWORD, STRONG_PASSWORD)
    )

    with pytest.raises(BootstrapError):
        bootstrap_admin(
            settings,
            username="second",
            getpass_func=_prompts(STRONG_PASSWORD, STRONG_PASSWORD),
        )
    assert _count_admins(settings) == 1


def test_bootstrap_rejects_weak_password(settings_factory) -> None:
    settings = settings_factory()
    database = build_database(settings)
    try:
        database.create_schema()
        session = database.session()
        try:
            with pytest.raises(ValueError):
                create_initial_admin(session, "owner", "short")
            assert session.scalar(select(func.count()).select_from(AdminUser)) == 0
        finally:
            session.close()
    finally:
        database.dispose()


def test_startup_creates_no_admin(client) -> None:
    session = client.app.state.db.session()
    try:
        assert session.scalar(select(func.count()).select_from(AdminUser)) == 0
    finally:
        session.close()


def test_cli_never_prints_password_or_hash(settings_factory, capsys) -> None:
    settings = settings_factory()
    exit_code = main(
        ["bootstrap-admin", "--username", "owner"],
        settings=settings,
        getpass_func=_prompts(STRONG_PASSWORD, STRONG_PASSWORD),
    )
    captured = capsys.readouterr()

    assert exit_code == 0
    assert "owner" in captured.out
    combined = captured.out + captured.err
    assert STRONG_PASSWORD not in combined
    assert "$argon2" not in combined
    assert _count_admins(settings) == 1


def test_cli_rejects_mismatched_confirmation(settings_factory, capsys) -> None:
    settings = settings_factory()
    exit_code = main(
        ["bootstrap-admin", "--username", "owner"],
        settings=settings,
        getpass_func=_prompts(STRONG_PASSWORD, STRONG_PASSWORD + "x"),
    )
    captured = capsys.readouterr()

    assert exit_code == 1
    assert "do not match" in captured.err
    assert STRONG_PASSWORD not in captured.out + captured.err
    assert _count_admins(settings) == 0


def test_cli_rejects_weak_password(settings_factory, capsys) -> None:
    settings = settings_factory()
    exit_code = main(
        ["bootstrap-admin", "--username", "owner"],
        settings=settings,
        getpass_func=_prompts("short", "short"),
    )
    captured = capsys.readouterr()

    assert exit_code == 1
    assert "at least 12" in captured.err
    assert _count_admins(settings) == 0


def test_cli_requires_a_subcommand(capsys) -> None:
    with pytest.raises(SystemExit) as excinfo:
        main([])
    assert excinfo.value.code == 2
