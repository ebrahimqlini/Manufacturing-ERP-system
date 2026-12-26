"""Startup and routing tests."""

from __future__ import annotations

from fastapi import FastAPI
from fastapi.testclient import TestClient
from sqlalchemy import inspect

from app import __version__
from app.config import Settings
from app.main import API_PREFIX, create_app

EXPECTED_TABLES = {
    "admin_users",
    "admin_sessions",
    "admin_login_attempts",
    "factory_accounts",
    "subscription_periods",
    "authorized_devices",
    "license_validation_records",
    "application_versions",
    "audit_events",
    "device_enrollment_tokens",
    "device_challenges",
    "public_endpoint_rate_limits",
    "app_releases",
    "alembic_version",
}


def test_factory_returns_fastapi_app(settings: Settings) -> None:
    app = create_app(settings)
    assert isinstance(app, FastAPI)
    assert app.title == settings.app_name
    assert app.version == __version__
    assert app.state.settings is settings


def test_application_starts_and_exposes_only_expected_api_routes(client: TestClient) -> None:
    assert client.get(f"{API_PREFIX}/health").status_code == 200
    openapi = client.get("/openapi.json").json()
    api_paths = {path for path in openapi["paths"] if path.startswith(API_PREFIX)}
    assert api_paths == {
        f"{API_PREFIX}/health",
        f"{API_PREFIX}/public-key",
        f"{API_PREFIX}/admin/auth/login",
        f"{API_PREFIX}/admin/auth/logout",
        f"{API_PREFIX}/admin/auth/me",
        f"{API_PREFIX}/admin/auth/change-password",
        f"{API_PREFIX}/admin/factories",
        f"{API_PREFIX}/admin/factories/{{factory_id}}",
        f"{API_PREFIX}/admin/factories/{{factory_id}}/activate",
        f"{API_PREFIX}/admin/factories/{{factory_id}}/deactivate",
        f"{API_PREFIX}/admin/factories/{{factory_id}}/subscriptions",
        f"{API_PREFIX}/admin/subscriptions",
        f"{API_PREFIX}/admin/subscriptions/{{subscription_id}}",
        f"{API_PREFIX}/admin/subscriptions/{{subscription_id}}/renew",
        f"{API_PREFIX}/admin/subscriptions/{{subscription_id}}/cancel",
        f"{API_PREFIX}/admin/factories/{{factory_id}}/enrollment-tokens",
        f"{API_PREFIX}/admin/enrollment-tokens/{{token_id}}/revoke",
        f"{API_PREFIX}/admin/factories/{{factory_id}}/devices",
        f"{API_PREFIX}/admin/factories/{{factory_id}}/devices/{{device_id}}",
        f"{API_PREFIX}/admin/factories/{{factory_id}}/devices/{{device_id}}/revoke",
        f"{API_PREFIX}/devices/enroll",
        f"{API_PREFIX}/devices/challenges",
        f"{API_PREFIX}/devices/validate",
        f"{API_PREFIX}/admin/updates/releases",
        f"{API_PREFIX}/admin/updates/releases/{{release_id}}",
        f"{API_PREFIX}/admin/updates/releases/{{release_id}}/publish",
        f"{API_PREFIX}/admin/updates/releases/{{release_id}}/withdraw",
        f"{API_PREFIX}/updates/latest",
        f"{API_PREFIX}/updates/releases/{{release_id}}/download",
    }
    assert set(openapi["paths"]) == api_paths


def test_startup_creates_the_schema(client: TestClient) -> None:
    inspector = inspect(client.app.state.db.engine)
    assert set(inspector.get_table_names()) == EXPECTED_TABLES


def test_startup_is_repeatable(settings: Settings) -> None:
    for _ in range(2):
        with TestClient(create_app(settings)) as client:
            assert client.get(f"{API_PREFIX}/health").status_code == 200
    inspector = inspect(create_app(settings).state.db.engine)
    assert set(inspector.get_table_names()) == EXPECTED_TABLES


def test_importing_app_does_not_create_files_in_server_root(
    settings: Settings, tmp_path: Path
) -> None:
    from app.main import create_app as _create_app  # noqa: F401  (import only)

    _create_app(settings)

    # The configured key paths are isolated under tmp_path and stay absent:
    # importing/creating the app never generates signing keys.
    assert settings.resolved_private_key_path.is_relative_to(tmp_path)
    assert settings.resolved_public_key_path is not None
    assert settings.resolved_public_key_path.is_relative_to(tmp_path)
    assert not settings.resolved_private_key_path.exists()
    assert not settings.resolved_public_key_path.exists()
