"""Shared constants and request helpers for admin-auth tests."""

from __future__ import annotations

from fastapi.testclient import TestClient

from app.services.bootstrap import create_initial_admin

TEST_ORIGIN = "http://127.0.0.1:8443"
OTHER_ALLOWED_ORIGIN = "http://localhost:8443"
EVIL_ORIGIN = "https://evil.example.com"

STRONG_PASSWORD = "Str0ngBootstrapPassw0rd"
NEW_PASSWORD = "N3wStr0ngPasswordValue"

LOGIN_URL = "/api/v1/admin/auth/login"
LOGOUT_URL = "/api/v1/admin/auth/logout"
ME_URL = "/api/v1/admin/auth/me"
CHANGE_PASSWORD_URL = "/api/v1/admin/auth/change-password"

CSRF_HEADER = "X-CSRF-Token"


def login(
    client: TestClient,
    username: str,
    password: str = STRONG_PASSWORD,
    *,
    origin: str | None = TEST_ORIGIN,
):
    headers = {} if origin is None else {"Origin": origin}
    return client.post(
        LOGIN_URL,
        json={"username": username, "password": password},
        headers=headers,
    )


def csrf_headers(csrf_token: str, *, origin: str = TEST_ORIGIN) -> dict[str, str]:
    return {"Origin": origin, CSRF_HEADER: csrf_token}


def login_csrf(client: TestClient, username: str, password: str = STRONG_PASSWORD) -> str:
    response = login(client, username, password)
    assert response.status_code == 200, response.text
    return response.json()["csrf_token"]


def create_admin_for(
    client: TestClient,
    username: str = "platformadmin",
    password: str = STRONG_PASSWORD,
):
    """Create an admin directly in the app's test database."""
    session = client.app.state.db.session()
    try:
        return create_initial_admin(session, username, password)
    finally:
        session.close()
