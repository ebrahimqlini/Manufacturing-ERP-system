"""app release management

Revision ID: 0005_app_releases
Revises: 0004_license_validation
Create Date: 2026-12-19 00:00:00.000000
"""

from __future__ import annotations

from collections.abc import Sequence

from alembic import op
import sqlalchemy as sa

revision: str = '0005_app_releases'
down_revision: str | None = '0004_license_validation'
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        'app_releases',
        sa.Column('id', sa.Integer(), nullable=False),
        sa.Column('package_id', sa.String(length=128), nullable=False),
        sa.Column('channel', sa.String(length=32), nullable=False),
        sa.Column('version_code', sa.Integer(), nullable=False),
        sa.Column('version_name', sa.String(length=64), nullable=False),
        sa.Column('release_notes', sa.Text(), nullable=False),
        sa.Column('storage_name', sa.String(length=128), nullable=False),
        sa.Column('file_size', sa.Integer(), nullable=False),
        sa.Column('sha256', sa.String(length=64), nullable=False),
        sa.Column('certificate_sha256', sa.String(length=64), nullable=True),
        sa.Column('status', sa.String(length=16), nullable=False),
        sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
        sa.Column('published_at', sa.DateTime(timezone=True), nullable=True),
        sa.Column('withdrawn_at', sa.DateTime(timezone=True), nullable=True),
        sa.Column('created_by_admin_id', sa.Integer(), nullable=True),
        sa.CheckConstraint(
            "status IN ('draft', 'published', 'withdrawn')",
            name='ck_app_releases_status',
        ),
        sa.ForeignKeyConstraint(
            ['created_by_admin_id'], ['admin_users.id'], ondelete='SET NULL'
        ),
        sa.PrimaryKeyConstraint('id'),
        sa.UniqueConstraint(
            'package_id',
            'channel',
            'version_code',
            name='uq_app_releases_package_channel_version',
        ),
        sa.UniqueConstraint('storage_name'),
    )
    with op.batch_alter_table('app_releases', schema=None) as batch_op:
        batch_op.create_index(
            'ix_app_releases_lookup',
            ['package_id', 'channel', 'status'],
            unique=False,
        )


def downgrade() -> None:
    with op.batch_alter_table('app_releases', schema=None) as batch_op:
        batch_op.drop_index('ix_app_releases_lookup')
    op.drop_table('app_releases')
