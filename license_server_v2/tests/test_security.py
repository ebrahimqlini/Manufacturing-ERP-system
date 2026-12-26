"""Regression tests: no secrets, credentials or private material leak."""

from __future__ import annotations

import re
from pathlib import Path

from fastapi.testclient import TestClient

from app.config import SERVER_ROOT, Settings
from app.main import create_app

FORBIDDEN_MARKERS = (
    "PRIVATE KEY",
    "password",
    "secret",
    "api_key",
    "api-key",
    "access_token",
    "BEGIN RSA",
    ".sqlite",
    "C:\\",
    "D:\\",
    "G:\\",
)


def _all_api_text(client: TestClient) -> str:
    return "\n".join(
        (
            client.get("/api/v1/health").text,
            client.get("/api/v1/public-key").text,
        )
    )


def test_api_responses_leak_no_sensitive_markers(
    client: TestClient, settings: Settings
) -> None:
    text = _all_api_text(client)
    for marker in FORBIDDEN_MARKERS:
        assert marker.lower() not in text.lower(), marker
    assert str(settings.database_path) not in text
    assert str(SERVER_ROOT) not in text


def test_configured_public_key_response_contains_no_private_material(
    settings_factory,
) -> None:
    from tests.conftest import SAMPLE_PUBLIC_KEY_PEM

    with TestClient(create_app(settings_factory(public_key_pem=SAMPLE_PUBLIC_KEY_PEM))) as client:
        text = client.get("/api/v1/public-key").text
    assert "PRIVATE KEY" not in text
    assert "password" not in text.lower()


def test_env_example_contains_no_real_secret_values() -> None:
    example = SERVER_ROOT / ".env.example"
    assert example.is_file()
    secret_names = re.compile(r"(SECRET|PRIVATE|PASSWORD|TOKEN|API_KEY)", re.IGNORECASE)
    for line in example.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#") or "=" not in stripped:
            continue
        name, value = stripped.split("=", 1)
        if secret_names.search(name):
            value = value.strip()
            assert value == "" or value.startswith("<"), f"{name} must stay a placeholder"
    assert "BEGIN PUBLIC KEY" not in example.read_text(encoding="utf-8")
