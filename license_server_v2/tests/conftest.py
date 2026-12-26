"""Shared pytest fixtures.

Every test runs against a throwaway SQLite file created inside pytest's
``tmp_path``; the real server database is never opened or modified.
"""

from __future__ import annotations

import os
from collections.abc import Callable, Iterator
from pathlib import Path

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from app.services.bootstrap import create_initial_admin
from app.services.keys import generate_signing_key
from tests.auth_helpers import STRONG_PASSWORD, TEST_ORIGIN, login as login_request
from tests.phase4_helpers import Phase4Harness

_UNSET = object()

# Structurally valid Ed25519 public key (public material only).
SAMPLE_PUBLIC_KEY_PEM = (
    "-----BEGIN PUBLIC KEY-----\n"
    "MCowBQYDK2VwAyEAAAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=\n"
    "-----END PUBLIC KEY-----"
)

SAMPLE_PRIVATE_KEY_PEM = (
    "-----BEGIN PRIVATE KEY-----\n"
    "MC4CAQAwBQYDK2VwBCIEIOLOq7Z0zB4o3XAMPLEnotarealkey000000000000\n"
    "-----END PRIVATE KEY-----"
)


@pytest.fixture(autouse=True)
def _ignore_ambient_server_env(monkeypatch: pytest.MonkeyPatch) -> None:
    """Ambient LICENSE_SERVER_* variables must not influence tests."""
    for name in list(os.environ):
        if name.startswith("LICENSE_SERVER_"):
            monkeypatch.delenv(name, raising=False)


@pytest.fixture()
def settings_factory(tmp_path: Path) -> Callable[..., Settings]:
    def _make(**overrides: object) -> Settings:
        values: dict[str, object] = {
            "environment": "test",
            "database_path": tmp_path / "db" / "test-license-server.sqlite",
            # Never resolve to the real server key directory: every test gets
            # an isolated, non-existent private-key location under tmp_path.
            # public_key_path stays None so the "not configured" path remains
            # reachable without touching the real keys directory.
            "private_key_path": tmp_path / "keys" / "license_signing_private.pem",
            "public_key_path": None,
            "public_key_pem": None,
            "key_version": "v1",
            "sql_echo": False,
        }
        values.update(overrides)
        return Settings(_env_file=None, **values)  # type: ignore[arg-type]

    return _make


@pytest.fixture()
def settings(settings_factory: Callable[..., Settings]) -> Settings:
    return settings_factory()


@pytest.fixture()
def app(settings: Settings) -> FastAPI:
    return create_app(settings)


@pytest.fixture()
def client(app: FastAPI) -> Iterator[TestClient]:
    with TestClient(app) as test_client:
        yield test_client


@pytest.fixture()
def admin_factory(client: TestClient) -> Callable[..., object]:
    def _create(
        username: str = "platformadmin", password: str = STRONG_PASSWORD
    ):
        session = client.app.state.db.session()
        try:
            return create_initial_admin(session, username, password)
        finally:
            session.close()

    return _create


@pytest.fixture()
def admin(admin_factory: Callable[..., object]):
    return admin_factory()


@pytest.fixture()
def login(client: TestClient, admin):
    def _login(
        password: str = STRONG_PASSWORD,
        *,
        username: str | None = None,
        origin=_UNSET,
    ):
        if origin is _UNSET:
            origin = TEST_ORIGIN
        return login_request(
            client,
            username or admin.username,
            password,
            origin=origin,
        )

    return _login


@pytest.fixture()
def csrf_token(client: TestClient, login) -> str:
    """Log in through the API and return the session-bound CSRF token."""
    response = login()
    assert response.status_code == 200, response.text
    return response.json()["csrf_token"]


@pytest.fixture()
def write_headers(csrf_token: str) -> dict[str, str]:
    """Origin + CSRF headers required by every admin write endpoint."""
    return {"Origin": TEST_ORIGIN, "X-CSRF-Token": csrf_token}


@pytest.fixture()
def phase4(tmp_path: Path, settings_factory: Callable[..., Settings]) -> Iterator[Phase4Harness]:
    """A signed-key app with an authenticated platform admin.

    The key pair lives under pytest's temporary directory; no real key or
    database is ever touched.
    """
    settings = settings_factory(
        private_key_path=tmp_path / "keys" / "license_signing_private.pem",
        public_key_path=tmp_path / "keys" / "license_signing_public.pem",
    )
    signing_key = generate_signing_key(settings)
    app = create_app(settings)
    with TestClient(app) as client:
        session = client.app.state.db.session()
        try:
            admin = create_initial_admin(session, "platformadmin", STRONG_PASSWORD)
        finally:
            session.close()
        response = login_request(
            client, admin.username, STRONG_PASSWORD, origin=TEST_ORIGIN
        )
        assert response.status_code == 200, response.text
        headers = {
            "Origin": TEST_ORIGIN,
            "X-CSRF-Token": response.json()["csrf_token"],
        }
        yield Phase4Harness(client, settings, signing_key, admin, headers)


@pytest.fixture()
def create_factory(client: TestClient, write_headers: dict[str, str]) -> Callable[..., dict]:
    """Create a factory through the API with unique, valid defaults per call."""

    def _letters(index: int) -> str:
        result = ""
        while index > 0:
            index, remainder = divmod(index - 1, 26)
            result = chr(ord("A") + remainder) + result
        return result

    def _create(**overrides: object) -> dict:
        index = _create.counter = getattr(_create, "counter", 0) + 1
        payload: dict[str, object] = {
            "username": f"factory_{index}",
            "factory_name": f"Factory {_letters(index)}",
            "email": f"owner{index}@example.com",
            "owner_name": "Owner Name",
            "owner_phone": "01012345678",
        }
        payload.update(overrides)
        response = client.post(
            "/api/v1/admin/factories", json=payload, headers=write_headers
        )
        assert response.status_code == 201, response.text
        return response.json()

    return _create
