"""Health endpoint tests."""

from __future__ import annotations

from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.config import SERVER_ROOT, Settings

HEALTH_URL = "/api/v1/health"


def test_health_returns_ok(client: TestClient) -> None:
    response = client.get(HEALTH_URL)
    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "ok"
    assert body["database"] == {"status": "ok", "engine": "sqlite"}
    assert body["version"]
    assert body["service"]
    assert body["environment"] == "test"


def test_health_database_file_exists_and_is_connected(
    client: TestClient, settings: Settings
) -> None:
    assert Path(settings.database_path).is_file()
    assert client.app.state.db.check_connection() is True
    with client.app.state.db.engine.connect() as connection:
        assert connection.exec_driver_sql("SELECT 1").scalar_one() == 1


def test_health_reports_degraded_when_database_is_unreachable(client: TestClient) -> None:
    client.app.state.db.check_connection = lambda: False  # type: ignore[method-assign]
    response = client.get(HEALTH_URL)
    assert response.status_code == 503
    body = response.json()
    assert body["status"] == "degraded"
    assert body["database"]["status"] == "error"


def test_health_does_not_expose_filesystem_paths(
    client: TestClient, settings: Settings
) -> None:
    text = client.get(HEALTH_URL).text
    assert str(settings.database_path) not in text
    assert str(SERVER_ROOT) not in text
    assert ".sqlite" not in text
    assert "G:\\" not in text
    assert "C:\\" not in text


@pytest.mark.parametrize("method", ["post", "put", "delete", "patch"])
def test_health_rejects_write_methods(client: TestClient, method: str) -> None:
    assert client.request(method, HEALTH_URL).status_code == 405
