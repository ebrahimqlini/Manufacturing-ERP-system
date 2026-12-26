"""license validation, device binding and signed leases

Revision ID: 0004_license_validation
Revises: 0003_factory_subscriptions
Create Date: 2026-12-12 00:00:00.000000

Phase 4 adds the server-side state needed for device enrollment tokens,
challenge-response proof of possession, stored device public keys and lease
issuance metadata. All changes are additive; existing rows are preserved.

Phase 4B makes the device fingerprint globally unique only for key-bound rows.
Legacy pre-Phase-4 devices may hold arbitrary (and duplicated) client-chosen
identifiers and have no public key, so a full unique index would make this
migration fail or force destructive rewrites. The partial unique index enforces
one key/fingerprint per factory across all newly enrolled devices while leaving
legacy history byte-for-byte intact.
"""

from __future__ import annotations

from collections.abc import Sequence

from alembic import op
import sqlalchemy as sa


revision: str = '0004_license_validation'
down_revision: str | None = '0003_factory_subscriptions'
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        'authorized_devices',
        sa.Column('public_key_pem', sa.Text(), nullable=True),
    )
    op.add_column(
        'authorized_devices',
        sa.Column('last_validated_at', sa.DateTime(timezone=True), nullable=True),
    )
    # One device key must not be enrolled against two factories. Legacy rows
    # (public_key_pem IS NULL) keep their arbitrary identifiers unchanged; the
    # partial unique index enforces uniqueness for key-bound devices only.
    op.create_index(
        'uq_authorized_devices_device_fingerprint',
        'authorized_devices',
        ['device_identifier'],
        unique=True,
        sqlite_where=sa.text('public_key_pem IS NOT NULL'),
    )

    op.add_column(
        'license_validation_records',
        sa.Column('key_id', sa.String(length=128), nullable=True),
    )

    op.create_table(
        'device_enrollment_tokens',
        sa.Column('id', sa.Integer(), nullable=False),
        sa.Column('factory_account_id', sa.Integer(), nullable=False),
        sa.Column('token_hash', sa.String(length=64), nullable=False),
        sa.Column('created_by_admin_id', sa.Integer(), nullable=True),
        sa.Column('expires_at', sa.DateTime(timezone=True), nullable=False),
        sa.Column('used_at', sa.DateTime(timezone=True), nullable=True),
        sa.Column('revoked_at', sa.DateTime(timezone=True), nullable=True),
        sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ['created_by_admin_id'], ['admin_users.id'], ondelete='SET NULL'
        ),
        sa.ForeignKeyConstraint(
            ['factory_account_id'], ['factory_accounts.id'], ondelete='CASCADE'
        ),
        sa.PrimaryKeyConstraint('id'),
    )
    with op.batch_alter_table('device_enrollment_tokens', schema=None) as batch_op:
        batch_op.create_index(
            batch_op.f('ix_device_enrollment_tokens_created_by_admin_id'),
            ['created_by_admin_id'],
            unique=False,
        )
        batch_op.create_index(
            batch_op.f('ix_device_enrollment_tokens_expires_at'),
            ['expires_at'],
            unique=False,
        )
        batch_op.create_index(
            batch_op.f('ix_device_enrollment_tokens_factory_account_id'),
            ['factory_account_id'],
            unique=False,
        )
        batch_op.create_index(
            batch_op.f('ix_device_enrollment_tokens_token_hash'),
            ['token_hash'],
            unique=True,
        )

    op.create_table(
        'device_challenges',
        sa.Column('id', sa.Integer(), nullable=False),
        sa.Column('authorized_device_id', sa.Integer(), nullable=False),
        sa.Column('challenge_id', sa.String(length=64), nullable=False),
        sa.Column('challenge', sa.String(length=128), nullable=False),
        sa.Column('expires_at', sa.DateTime(timezone=True), nullable=False),
        sa.Column('consumed_at', sa.DateTime(timezone=True), nullable=True),
        sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ['authorized_device_id'], ['authorized_devices.id'], ondelete='CASCADE'
        ),
        sa.PrimaryKeyConstraint('id'),
        sa.UniqueConstraint('challenge'),
    )
    with op.batch_alter_table('device_challenges', schema=None) as batch_op:
        batch_op.create_index(
            batch_op.f('ix_device_challenges_authorized_device_id'),
            ['authorized_device_id'],
            unique=False,
        )
        batch_op.create_index(
            batch_op.f('ix_device_challenges_challenge_id'),
            ['challenge_id'],
            unique=True,
        )
        batch_op.create_index(
            batch_op.f('ix_device_challenges_expires_at'),
            ['expires_at'],
            unique=False,
        )

    op.create_table(
        'public_endpoint_rate_limits',
        sa.Column('id', sa.Integer(), nullable=False),
        sa.Column('endpoint', sa.String(length=32), nullable=False),
        sa.Column('source', sa.String(length=45), nullable=False),
        sa.Column('window_start', sa.DateTime(timezone=True), nullable=False),
        sa.Column('count', sa.Integer(), nullable=False),
        sa.PrimaryKeyConstraint('id'),
        sa.UniqueConstraint(
            'endpoint',
            'source',
            'window_start',
            name='uq_public_endpoint_rate_limits_window',
        ),
    )
    with op.batch_alter_table('public_endpoint_rate_limits', schema=None) as batch_op:
        batch_op.create_index(
            batch_op.f('ix_public_endpoint_rate_limits_window_start'),
            ['window_start'],
            unique=False,
        )


def downgrade() -> None:
    with op.batch_alter_table('public_endpoint_rate_limits', schema=None) as batch_op:
        batch_op.drop_index(batch_op.f('ix_public_endpoint_rate_limits_window_start'))
    op.drop_table('public_endpoint_rate_limits')

    with op.batch_alter_table('device_challenges', schema=None) as batch_op:
        batch_op.drop_index(batch_op.f('ix_device_challenges_expires_at'))
        batch_op.drop_index(batch_op.f('ix_device_challenges_challenge_id'))
        batch_op.drop_index(batch_op.f('ix_device_challenges_authorized_device_id'))
    op.drop_table('device_challenges')

    with op.batch_alter_table('device_enrollment_tokens', schema=None) as batch_op:
        batch_op.drop_index(batch_op.f('ix_device_enrollment_tokens_token_hash'))
        batch_op.drop_index(batch_op.f('ix_device_enrollment_tokens_factory_account_id'))
        batch_op.drop_index(batch_op.f('ix_device_enrollment_tokens_expires_at'))
        batch_op.drop_index(batch_op.f('ix_device_enrollment_tokens_created_by_admin_id'))
    op.drop_table('device_enrollment_tokens')

    with op.batch_alter_table('license_validation_records', schema=None) as batch_op:
        batch_op.drop_column('key_id')

    op.drop_index(
        'uq_authorized_devices_device_fingerprint',
        table_name='authorized_devices',
    )
    with op.batch_alter_table('authorized_devices', schema=None) as batch_op:
        batch_op.drop_column('last_validated_at')
        batch_op.drop_column('public_key_pem')
