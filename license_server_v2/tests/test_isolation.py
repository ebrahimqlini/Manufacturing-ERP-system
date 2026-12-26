"""Test database isolation from the real server database."""

from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient
from sqlalchemy import func, select

from app.config import Settings
from app.main import create_app
from app.models import FactoryAccount


def test_engine_is_bound_to_the_temporary_database(client: TestClient, settings: Settings) -> None:
    engine_path = Path(client.app.state.db.engine.url.database or "")
    assert engine_path == Path(settings.database_path)
    assert engine_path.is_file()
    assert engine_path.name == "test-license-server.sqlite"


def test_temporary_database_differs_from_default_server_database(client: TestClient) -> None:
    engine_path = Path(client.app.state.db.engine.url.database or "")
    default_path = Settings(_env_file=None).database_path
    assert engine_path != default_path
    assert default_path.name == "license_server.sqlite"
    assert default_path.parent.name == "data"


def test_two_test_databases_do_not_share_data(tmp_path: Path, settings_factory) -> None:
    first = settings_factory(database_path=tmp_path / "first" / "first.sqlite")
    second = settings_factory(database_path=tmp_path / "second" / "second.sqlite")

    with TestClient(create_app(first)) as first_client:
        session = first_client.app.state.db.session()
        try:
            session.add(
                FactoryAccount(account_code="ONLY-IN-FIRST", factory_name="First", status="active")
            )
            session.commit()
        finally:
            session.close()

        with TestClient(create_app(second)) as second_client:
            second_session = second_client.app.state.db.session()
            try:
                assert second_session.scalar(select(func.count()).select_from(FactoryAccount)) == 0
            finally:
                second_session.close()
