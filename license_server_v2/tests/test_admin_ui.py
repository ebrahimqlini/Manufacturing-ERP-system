"""Admin web UI tests: serving, routing and no parallel authentication."""

from __future__ import annotations

from fastapi.testclient import TestClient


def test_admin_ui_is_served(client: TestClient) -> None:
    response = client.get("/admin")
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/html")
    body = response.text
    assert "License Admin" in body
    assert "const API = '/api/v1'" in body
    assert "/admin/auth/login" in body
    assert "X-CSRF-Token" in body
    assert "App Updates" in body
    assert "/admin/updates/releases" in body
    assert "release-upload-progress" in body
    assert "XMLHttpRequest" in body
    assert "addEventListener('submit'" in body
    assert "paperfactory-admin-theme" in body
    assert "theme-toggle" in body
    assert 'data-theme' in body
    # Device management is present and separate from token management.
    assert "Revoke Device" in body
    assert "revokeDevice" in body
    assert "Device is already revoked" in body
    # Only the local validation script is external; no third-party assets.
    assert '<script src="/admin/static/factory_validation.js"></script>' in body
    assert body.count("<script src=") == 1
    assert "https://" not in body.split("<script>")[0]


def test_factory_validation_asset_is_served(client: TestClient) -> None:
    response = client.get("/admin/static/factory_validation.js")
    assert response.status_code == 200
    assert "javascript" in response.headers["content-type"]
    assert "validateFactoryInput" in response.text


def test_admin_ui_trailing_slash(client: TestClient) -> None:
    response = client.get("/admin/")
    assert response.status_code == 200
    assert "License Admin" in response.text


def test_root_redirects_to_the_admin_ui(client: TestClient) -> None:
    response = client.get("/", follow_redirects=False)
    assert response.status_code == 307
    assert response.headers["location"] == "/admin"


def test_admin_ui_is_not_part_of_the_api_contract(client: TestClient) -> None:
    paths = client.app.openapi()["paths"]  # type: ignore[attr-defined]
    assert len(paths) == 29
    assert "/admin" not in paths
    assert "/" not in paths


def test_admin_ui_has_no_parallel_authentication(client: TestClient) -> None:
    # The UI is static HTML; the existing admin API still enforces session,
    # CSRF and Origin for every protected operation.
    assert client.get("/api/v1/admin/auth/me").status_code == 401
    write = client.post(
        "/api/v1/admin/factories",
        json={"username": "blocked_factory", "factory_name": "Blocked"},
    )
    assert write.status_code in (401, 403)


def test_admin_ui_exposes_no_secrets(client: TestClient) -> None:
    body = client.get("/admin").text
    assert "password_hash" not in body
    assert "csrf_token=" not in body
    assert "$argon2" not in body
    assert "admin_session" not in body
