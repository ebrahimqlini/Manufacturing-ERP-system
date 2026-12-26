"""Versioned schema migrations.

The schema is owned by Alembic. Application startup and the bootstrap CLI call
:func:`upgrade_database`; no code path runs ``create_all`` or drops a database.
"""

from __future__ import annotations

from pathlib import Path

from alembic import command
from alembic.config import Config

SERVER_ROOT = Path(__file__).resolve().parent.parent
ALEMBIC_INI = SERVER_ROOT / "alembic.ini"
ALEMBIC_DIR = SERVER_ROOT / "alembic"


def upgrade_database(database_url: str, revision: str = "head") -> None:
    """Apply pending migrations to ``database_url``."""
    config = Config(str(ALEMBIC_INI))
    config.set_main_option("script_location", str(ALEMBIC_DIR))
    config.set_main_option("sqlalchemy.url", database_url)
    command.upgrade(config, revision)
