"""Database engine, session factory and connectivity checks."""

from __future__ import annotations

from sqlalchemy import Engine, create_engine, event, text
from sqlalchemy.orm import DeclarativeBase, Session, sessionmaker

from app.config import Settings
from app.migrations import upgrade_database


class Base(DeclarativeBase):
    """Declarative base shared by every ORM model."""


def _configure_sqlite_connection(dbapi_connection, _connection_record) -> None:
    cursor = dbapi_connection.cursor()
    # SQLite disables foreign-key enforcement per connection by default.
    cursor.execute("PRAGMA foreign_keys=ON")
    # Wait for a competing writer instead of failing instantly. Overridden per
    # Database instance through the engine's connect listener when configured.
    cursor.execute("PRAGMA busy_timeout=5000")
    cursor.close()


class Database:
    """Small wrapper around a SQLAlchemy engine bound to one SQLite file."""

    def __init__(
        self, url: str, *, echo: bool = False, busy_timeout_ms: int = 5000
    ) -> None:
        self._url = url
        self._engine: Engine = create_engine(
            url,
            echo=echo,
            future=True,
            connect_args={"check_same_thread": False},
        )

        def _configure(dbapi_connection, _connection_record) -> None:
            _configure_sqlite_connection(dbapi_connection, _connection_record)
            cursor = dbapi_connection.cursor()
            cursor.execute(f"PRAGMA busy_timeout={int(busy_timeout_ms)}")
            cursor.close()

        event.listen(self._engine, "connect", _configure)
        self._session_factory = sessionmaker(
            bind=self._engine,
            autoflush=False,
            expire_on_commit=False,
            class_=Session,
        )

    @property
    def engine(self) -> Engine:
        return self._engine

    def session(self) -> Session:
        return self._session_factory()

    def create_schema(self) -> None:
        """Bring the database up to the latest Alembic revision."""
        upgrade_database(self._url)

    def check_connection(self) -> bool:
        try:
            with self._engine.connect() as connection:
                connection.execute(text("SELECT 1"))
        except Exception:
            return False
        return True

    def dispose(self) -> None:
        self._engine.dispose()


def build_database(settings: Settings) -> Database:
    settings.database_path.parent.mkdir(parents=True, exist_ok=True)
    return Database(
        settings.database_url,
        echo=settings.sql_echo,
        busy_timeout_ms=settings.sqlite_busy_timeout_ms,
    )
