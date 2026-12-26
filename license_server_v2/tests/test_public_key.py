"""Public-key endpoint tests, including the not-configured path."""

from __future__ import annotations

from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.config import SERVER_ROOT, Settings
from app.main import create_app
from tests.conftest import SAMPLE_PRIVATE_KEY_PEM, SAMPLE_PUBLIC_KEY_PEM

PUBLIC_KEY_URL = "/api/v1/public-key"


def _client(settings: Settings) -> TestClient:
    return TestClient(create_app(settings))


def test_public_key_reports_not_configured(settings_factory) -> None:
    with _client(settings_factory()) as client:
        response = client.get(PUBLIC_KEY_URL)
    assert response.status_code == 200
    body = response.json()
    assert body["configured"] is False
    assert body["public_key_pem"] is None
    assert body["algorithm"] is None
    assert "not configured" in body["detail"].lower()


def test_public_key_returns_configured_pem(settings_factory) -> None:
    with _client(settings_factory(public_key_pem=SAMPLE_PUBLIC_KEY_PEM)) as client:
        response = client.get(PUBLIC_KEY_URL)
    assert response.status_code == 200
    body = response.json()
    assert body["configured"] is True
    assert body["algorithm"] == "Ed25519"
    assert body["key_version"] == "v1"
    assert body["public_key_pem"] == SAMPLE_PUBLIC_KEY_PEM
    assert "PRIVATE KEY" not in response.text


def test_public_key_can_be_loaded_from_file(
    settings_factory, tmp_path: Path
) -> None:
    key_file = tmp_path / "keys" / "public_key.pem"
    key_file.parent.mkdir()
    key_file.write_text(SAMPLE_PUBLIC_KEY_PEM, encoding="utf-8")

    with _client(settings_factory(public_key_path=key_file, key_version="v7")) as client:
        body = client.get(PUBLIC_KEY_URL).json()
    assert body["configured"] is True
    assert body["key_version"] == "v7"
    assert body["public_key_pem"] == SAMPLE_PUBLIC_KEY_PEM


def test_private_key_configuration_is_refused(settings_factory) -> None:
    with _client(settings_factory(public_key_pem=SAMPLE_PRIVATE_KEY_PEM)) as client:
        response = client.get(PUBLIC_KEY_URL)
    assert response.status_code == 503
    body = response.json()
    assert body["configured"] is False
    assert body["public_key_pem"] is None
    assert "PRIVATE KEY" not in response.text
    assert "MC4CAQAwBQYDK2Vw" not in response.text


def test_malformed_public_key_is_reported_safely(settings_factory) -> None:
    with _client(settings_factory(public_key_pem="not-a-pem-key")) as client:
        response = client.get(PUBLIC_KEY_URL)
    assert response.status_code == 503
    assert response.json()["configured"] is False
    assert "not-a-pem-key" not in response.text


def test_missing_public_key_file_is_reported_safely(settings_factory, tmp_path: Path) -> None:
    with _client(settings_factory(public_key_path=tmp_path / "missing" / "public.pem")) as client:
        response = client.get(PUBLIC_KEY_URL)
    assert response.status_code == 503
    assert response.json()["configured"] is False
    assert "missing" not in response.json()["detail"].lower()


def _snapshot(root: Path) -> set[str]:
    ignored_dirs = {".venv", "data", "__pycache__", ".pytest_cache"}
    files: set[str] = set()
    for path in root.rglob("*"):
        relative = path.relative_to(root)
        if any(part in ignored_dirs for part in relative.parts):
            continue
        if path.is_file():
            files.add(relative.as_posix())
    return files


def test_no_signing_key_is_generated_automatically(settings_factory) -> None:
    settings = settings_factory()
    before = _snapshot(SERVER_ROOT)
    with _client(settings) as client:
        assert client.get(PUBLIC_KEY_URL).status_code == 200
    after = _snapshot(SERVER_ROOT)

    assert after == before
    # No key is created at the configured (isolated) key paths.
    assert not settings.resolved_private_key_path.exists()
    assert settings.resolved_public_key_path is not None
    assert not settings.resolved_public_key_path.exists()
    # And no new key material appears anywhere in the server root.
    assert not any(
        path.endswith((".pem", ".key", ".p8"))
        for path in (after - before)
    )


def test_default_test_settings_never_point_at_the_real_key_directory(
    settings_factory,
) -> None:
    settings = settings_factory()
    real_keys = (SERVER_ROOT / "keys").resolve()
    assert real_keys not in settings.resolved_private_key_path.resolve().parents
    assert settings.resolved_public_key_path is not None
    assert real_keys not in settings.resolved_public_key_path.resolve().parents


@pytest.mark.parametrize("method", ["post", "put", "delete", "patch"])
def test_public_key_is_read_only(settings_factory, method: str) -> None:
    with _client(settings_factory()) as client:
        assert client.request(method, PUBLIC_KEY_URL).status_code == 405
