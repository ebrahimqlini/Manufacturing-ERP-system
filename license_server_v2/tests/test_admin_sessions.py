"""Session lifecycle, cookie and password-change tests."""

from __future__ import annotations

from datetime import timedelta

from fastapi.testclient import TestClient
from sqlalchemy import func, select, update

from app.main import create_app
from app.models import AdminSession, AdminUser, utcnow
from app.security.tokens import hash_token
from tests.auth_helpers import (
    CHANGE_PASSWORD_URL,
    CSRF_HEADER,
    LOGOUT_URL,
    ME_URL,
    NEW_PASSWORD,
    STRONG_PASSWORD,
    create_admin_for,
    csrf_headers,
    login,
    login_csrf,
)


def _one_session(client: TestClient) -> AdminSession:
    session = client.app.state.db.session()
    try:
        record = session.scalar(select(AdminSession))
        assert record is not None
        return record
    finally:
        session.close()


def test_authenticated_me_returns_safe_profile(client, admin, login) -> None:
    login()
    response = client.get(ME_URL)
    assert response.status_code == 200
    body = response.json()
    assert body["username"] == admin.username
    assert body["role"] == "admin"
    assert "password_hash" not in response.text
    assert "csrf_token" not in body
    assert "token" not in response.text.lower()


def test_unauthenticated_requests_are_rejected(client) -> None:
    assert client.get(ME_URL).status_code == 401
    assert client.post(LOGOUT_URL, headers={"Origin": "http://127.0.0.1:8443"}).status_code == 401
    assert (
        client.post(
            CHANGE_PASSWORD_URL,
            json={"current_password": STRONG_PASSWORD, "new_password": NEW_PASSWORD},
            headers={"Origin": "http://127.0.0.1:8443"},
        ).status_code
        == 401
    )


def test_invalid_cookie_token_is_rejected(client, admin) -> None:
    anonymous = TestClient(client.app)
    response = anonymous.get(ME_URL, headers={"Cookie": "admin_session=not-a-real-token"})
    assert response.status_code == 401


def test_expired_session_is_rejected(client, admin, login) -> None:
    login()
    session = client.app.state.db.session()
    try:
        now = utcnow()
        session.execute(
            update(AdminSession).values(
                created_at=now - timedelta(days=2),
                expires_at=now - timedelta(days=1),
            )
        )
        session.commit()
    finally:
        session.close()
    assert client.get(ME_URL).status_code == 401


def test_revoked_session_is_rejected(client, admin, login) -> None:
    login()
    session = client.app.state.db.session()
    try:
        session.execute(update(AdminSession).values(revoked_at=utcnow()))
        session.commit()
    finally:
        session.close()
    assert client.get(ME_URL).status_code == 401


def test_raw_session_token_is_never_stored(client, admin, login) -> None:
    login()
    raw_token = client.cookies.get("admin_session")
    assert raw_token

    record = _one_session(client)
    assert record.token_hash == hash_token(raw_token)
    assert record.token_hash != raw_token
    for column in AdminSession.__table__.columns:
        value = getattr(record, column.key)
        assert raw_token != str(value)


def test_logout_revokes_session_and_clears_cookie(client, admin, login) -> None:
    csrf_token = login().json()["csrf_token"]
    response = client.post(LOGOUT_URL, headers=csrf_headers(csrf_token))

    assert response.status_code == 204
    assert "Max-Age=0" in response.headers["set-cookie"]
    assert client.get(ME_URL).status_code == 401

    record = _one_session(client)
    assert record.revoked_at is not None
    assert record.revoked_reason == "logout"


def test_password_change_keeps_current_session_and_revokes_others(client, admin) -> None:
    first_csrf = login_csrf(client, admin.username)
    second = TestClient(client.app)
    second_csrf = login_csrf(second, admin.username)
    assert second_csrf

    response = client.post(
        CHANGE_PASSWORD_URL,
        json={"current_password": STRONG_PASSWORD, "new_password": NEW_PASSWORD},
        headers=csrf_headers(first_csrf),
    )
    assert response.status_code == 204

    assert client.get(ME_URL).status_code == 200
    assert second.get(ME_URL).status_code == 401

    fresh = TestClient(client.app)
    assert login(fresh, admin.username, STRONG_PASSWORD).status_code == 401
    assert login(fresh, admin.username, NEW_PASSWORD).status_code == 200


def test_password_change_rejects_wrong_current_password(client, admin) -> None:
    csrf_token = login_csrf(client, admin.username)
    response = client.post(
        CHANGE_PASSWORD_URL,
        json={"current_password": "Wr0ngPasswordValue", "new_password": NEW_PASSWORD},
        headers=csrf_headers(csrf_token),
    )
    assert response.status_code == 400
    assert response.json()["detail"] == "Current password is incorrect."


def test_password_change_rejects_weak_password(client, admin) -> None:
    csrf_token = login_csrf(client, admin.username)
    response = client.post(
        CHANGE_PASSWORD_URL,
        json={"current_password": STRONG_PASSWORD, "new_password": "short"},
        headers=csrf_headers(csrf_token),
    )
    assert response.status_code == 400
    assert "at least 12" in response.json()["detail"]


def test_password_change_rejects_reusing_current_password(client, admin) -> None:
    csrf_token = login_csrf(client, admin.username)
    response = client.post(
        CHANGE_PASSWORD_URL,
        json={"current_password": STRONG_PASSWORD, "new_password": STRONG_PASSWORD},
        headers=csrf_headers(csrf_token),
    )
    assert response.status_code == 400


def test_disabling_admin_revokes_sessions(client, admin, login) -> None:
    login()
    session = client.app.state.db.session()
    try:
        stored = session.get(AdminUser, admin.id)
        stored.is_active = False
        session.commit()
    finally:
        session.close()

    assert client.get(ME_URL).status_code == 401

    session = client.app.state.db.session()
    try:
        assert session.scalar(
            select(func.count())
            .select_from(AdminSession)
            .where(AdminSession.revoked_at.isnot(None))
        ) == 1
    finally:
        session.close()


def test_cookie_flags_for_local_development(client, admin, login) -> None:
    response = login()
    cookie = response.headers["set-cookie"]
    assert "HttpOnly" in cookie
    assert "SameSite=lax" in cookie
    assert "Path=/api/v1/admin" in cookie
    assert "Secure" not in cookie


def test_cookie_is_secure_when_configured(settings_factory) -> None:
    settings = settings_factory(cookie_secure=True)
    with TestClient(create_app(settings)) as client:
        create_admin_for(client)
        response = login(client, "platformadmin")
        assert response.status_code == 200
        assert "Secure" in response.headers["set-cookie"]


def test_csrf_header_is_required_for_logout(client, admin, login) -> None:
    login()
    assert client.post(LOGOUT_URL, headers={"Origin": "http://127.0.0.1:8443"}).status_code == 403
    assert (
        client.post(
            LOGOUT_URL,
            headers={"Origin": "http://127.0.0.1:8443", CSRF_HEADER: "wrong-token"},
        ).status_code
        == 403
    )
