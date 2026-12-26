"""Login endpoint tests."""

from __future__ import annotations

from datetime import timedelta

from fastapi.testclient import TestClient
from sqlalchemy import func, select, update

from app.config import Settings
from app.main import create_app
from app.models import AdminLoginAttempt, AdminUser, utcnow
from tests.auth_helpers import (
    EVIL_ORIGIN,
    OTHER_ALLOWED_ORIGIN,
    STRONG_PASSWORD,
    create_admin_for,
    login,
)


def test_login_success_returns_profile_and_csrf(client, admin, login) -> None:
    response = login()
    assert response.status_code == 200
    body = response.json()

    assert body["admin"]["username"] == admin.username
    assert body["admin"]["role"] == "admin"
    assert body["csrf_token"]
    assert body["session_expires_at"]
    assert "password_hash" not in response.text
    assert "$argon2" not in response.text

    raw_session = client.cookies.get("admin_session")
    assert raw_session
    assert raw_session not in response.text
    assert body["csrf_token"] != raw_session


def test_wrong_password_and_unknown_user_share_generic_error(client, admin, login) -> None:
    wrong = login(password="Wr0ngPasswordValue")
    unknown = login(username="doesnotexist", password="Wr0ngPasswordValue")

    assert wrong.status_code == unknown.status_code == 401
    assert wrong.json() == unknown.json() == {"detail": "Invalid username or password."}


def test_username_is_case_insensitive(client, admin, login) -> None:
    assert login(username=admin.username.upper()).status_code == 200


def test_inactive_admin_cannot_log_in(client, admin, login) -> None:
    session = client.app.state.db.session()
    try:
        stored = session.get(AdminUser, admin.id)
        stored.is_active = False
        session.commit()
    finally:
        session.close()

    response = login()
    assert response.status_code == 401
    assert response.json() == {"detail": "Invalid username or password."}


def test_login_requires_configured_origin(client, admin, login) -> None:
    assert login(origin=None).status_code == 403
    assert login(origin=EVIL_ORIGIN).status_code == 403
    assert login(origin=OTHER_ALLOWED_ORIGIN).status_code == 200


def _rate_limited_client(settings_factory, **overrides) -> TestClient:
    defaults = {
        "login_max_attempts": 3,
        "login_max_attempts_per_source": 1000,
        "login_window_minutes": 15,
        "login_lockout_minutes": 10,
    }
    defaults.update(overrides)
    settings = settings_factory(**defaults)
    client = TestClient(create_app(settings))
    client.__enter__()
    create_admin_for(client)
    return client


def test_lockout_is_temporary_and_not_permanent(settings_factory) -> None:
    client = _rate_limited_client(settings_factory)
    try:
        for _ in range(3):
            assert login(client, "platformadmin", "Wr0ngPasswordValue").status_code == 401

        locked = login(client, "platformadmin", STRONG_PASSWORD)
        assert locked.status_code == 429
        assert "Retry-After" in locked.headers
        assert locked.json()["detail"].startswith("Too many authentication attempts")

        session = client.app.state.db.session()
        try:
            session.execute(
                update(AdminLoginAttempt).values(
                    attempted_at=utcnow() - timedelta(minutes=11)
                )
            )
            session.commit()
        finally:
            session.close()

        assert login(client, "platformadmin", STRONG_PASSWORD).status_code == 200
    finally:
        client.__exit__(None, None, None)


def test_lockout_persists_across_application_restarts(settings_factory) -> None:
    settings = settings_factory(
        login_max_attempts=2,
        login_max_attempts_per_source=1000,
        login_window_minutes=15,
        login_lockout_minutes=10,
    )
    with TestClient(create_app(settings)) as first:
        create_admin_for(first)
        for _ in range(2):
            assert login(first, "platformadmin", "Wr0ngPasswordValue").status_code == 401

    with TestClient(create_app(settings)) as second:
        blocked = login(second, "platformadmin", STRONG_PASSWORD)
        assert blocked.status_code == 429


def test_rate_limit_is_also_applied_per_source(settings_factory) -> None:
    settings = settings_factory(
        login_max_attempts=100,
        login_max_attempts_per_source=2,
        login_window_minutes=15,
        login_lockout_minutes=10,
    )
    with TestClient(create_app(settings)) as client:
        create_admin_for(client)
        assert login(client, "ghost-one", "Wr0ngPasswordValue").status_code == 401
        assert login(client, "ghost-two", "Wr0ngPasswordValue").status_code == 401

        blocked = login(client, "platformadmin", STRONG_PASSWORD)
        assert blocked.status_code == 429


def test_rejected_rate_limited_attempt_does_not_extend_lockout(settings_factory) -> None:
    client = _rate_limited_client(settings_factory)
    try:
        for _ in range(3):
            login(client, "platformadmin", "Wr0ngPasswordValue")
        assert login(client, "platformadmin", STRONG_PASSWORD).status_code == 429

        session = client.app.state.db.session()
        try:
            assert session.scalar(select(func.count()).select_from(AdminLoginAttempt)) == 3
        finally:
            session.close()
    finally:
        client.__exit__(None, None, None)
