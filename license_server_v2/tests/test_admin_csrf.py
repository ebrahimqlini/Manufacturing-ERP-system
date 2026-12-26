"""CSRF, origin and CORS tests."""

from __future__ import annotations

from fastapi.testclient import TestClient

from tests.auth_helpers import (
    CHANGE_PASSWORD_URL,
    CSRF_HEADER,
    EVIL_ORIGIN,
    LOGIN_URL,
    LOGOUT_URL,
    NEW_PASSWORD,
    OTHER_ALLOWED_ORIGIN,
    STRONG_PASSWORD,
    TEST_ORIGIN,
    csrf_headers,
    login_csrf,
)


def test_missing_csrf_token_is_rejected(client, admin) -> None:
    login_csrf(client, admin.username)
    response = client.post(
        LOGOUT_URL, headers={"Origin": TEST_ORIGIN}
    )
    assert response.status_code == 403
    assert response.json()["detail"] == "CSRF validation failed."


def test_invalid_csrf_token_is_rejected(client, admin) -> None:
    login_csrf(client, admin.username)
    response = client.post(
        LOGOUT_URL,
        headers={"Origin": TEST_ORIGIN, CSRF_HEADER: "forged-token"},
    )
    assert response.status_code == 403


def test_valid_csrf_token_is_accepted(client, admin) -> None:
    csrf_token = login_csrf(client, admin.username)
    response = client.post(
        LOGOUT_URL, headers=csrf_headers(csrf_token, origin=OTHER_ALLOWED_ORIGIN)
    )
    assert response.status_code == 204


def test_csrf_token_is_bound_to_its_session(client, admin) -> None:
    first = TestClient(client.app)
    second = TestClient(client.app)
    first_csrf = login_csrf(first, admin.username)
    second_csrf = login_csrf(second, admin.username)

    response = second.post(
        LOGOUT_URL,
        headers={"Origin": TEST_ORIGIN, CSRF_HEADER: first_csrf},
    )
    assert response.status_code == 403
    assert second.get("/api/v1/admin/auth/me").status_code == 200
    assert second_csrf


def test_invalid_origin_is_rejected_even_with_valid_csrf(client, admin) -> None:
    csrf_token = login_csrf(client, admin.username)
    response = client.post(
        CHANGE_PASSWORD_URL,
        json={"current_password": STRONG_PASSWORD, "new_password": NEW_PASSWORD},
        headers=csrf_headers(csrf_token, origin=EVIL_ORIGIN),
    )
    assert response.status_code == 403
    assert response.json()["detail"] == "Request origin is not allowed."


def test_missing_origin_is_rejected_on_login(client, admin) -> None:
    response = client.post(
        LOGIN_URL,
        json={"username": admin.username, "password": STRONG_PASSWORD},
    )
    assert response.status_code == 403


def test_cors_preflight_allows_configured_origin(client) -> None:
    response = client.options(
        LOGIN_URL,
        headers={
            "Origin": TEST_ORIGIN,
            "Access-Control-Request-Method": "POST",
            "Access-Control-Request-Headers": "content-type",
        },
    )
    assert response.status_code == 200
    assert response.headers["access-control-allow-origin"] == TEST_ORIGIN
    assert response.headers["access-control-allow-credentials"] == "true"


def test_cors_preflight_rejects_arbitrary_origin(client) -> None:
    response = client.options(
        LOGIN_URL,
        headers={
            "Origin": EVIL_ORIGIN,
            "Access-Control-Request-Method": "POST",
        },
    )
    assert response.status_code == 400
    assert "access-control-allow-origin" not in response.headers


def test_cors_never_uses_wildcard_with_credentials(client) -> None:
    response = client.get("/api/v1/health", headers={"Origin": EVIL_ORIGIN})
    allowed_origin = response.headers.get("access-control-allow-origin")
    assert allowed_origin is None
    assert allowed_origin != "*"


def test_auth_responses_are_not_cacheable(client, admin) -> None:
    login_csrf(client, admin.username)
    response = client.get("/api/v1/admin/auth/me")
    assert response.headers["cache-control"] == "no-store"
