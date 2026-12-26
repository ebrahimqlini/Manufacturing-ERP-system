"""factory account username and unique owner email

Revision ID: 0003_factory_subscriptions
Revises: 0002_admin_auth
Create Date: 2026-12-12 00:00:00.000000

Phase 3 adds the operator-managed, normalized factory username and makes the
owner email unique. Both changes are additive: the username is nullable so
pre-existing factory rows (if any) are preserved without inventing values, and
SQLite permits multiple NULL emails in the unique index.
"""

from __future__ import annotations

from collections.abc import Sequence

from alembic import op
import sqlalchemy as sa


revision: str = '0003_factory_subscriptions'
down_revision: str | None = '0002_admin_auth'
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        'factory_accounts',
        sa.Column('username', sa.String(length=64), nullable=True),
    )
    op.create_index(
        'ix_factory_accounts_username',
        'factory_accounts',
        ['username'],
        unique=True,
    )
    op.create_index(
        'ix_factory_accounts_owner_email',
        'factory_accounts',
        ['owner_email'],
        unique=True,
    )


def downgrade() -> None:
    op.drop_index('ix_factory_accounts_owner_email', table_name='factory_accounts')
    op.drop_index('ix_factory_accounts_username', table_name='factory_accounts')
    with op.batch_alter_table('factory_accounts', schema=None) as batch_op:
        batch_op.drop_column('username')
