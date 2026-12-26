"""Local administrative CLI (no HTTP surface).

Usage:
    python -m app.cli bootstrap-admin [--username NAME]
    python -m app.cli generate-signing-key [--force]
"""

from __future__ import annotations

import argparse
import getpass
import sys
from collections.abc import Callable, Sequence

from sqlalchemy import func, select

from app.config import Settings, get_settings
from app.db import build_database
from app.models import AdminUser
from app.security.passwords import PasswordPolicyError
from app.services.audit import record_audit
from app.services.bootstrap import BootstrapError, create_initial_admin
from app.services.keys import (
    GeneratedSigningKey,
    SigningKeyError,
    generate_signing_key,
)


def bootstrap_admin(
    settings: Settings | None = None,
    *,
    username: str | None = None,
    getpass_func: Callable[[str], str] | None = None,
) -> AdminUser:
    """Create the one allowed bootstrap admin. Passwords are never echoed."""
    settings = settings or get_settings()
    getpass_func = getpass_func or getpass.getpass
    database = build_database(settings)
    try:
        database.create_schema()
        session = database.session()
        try:
            if session.scalar(select(func.count()).select_from(AdminUser)):
                raise BootstrapError(
                    "An admin account already exists; bootstrap is allowed only once."
                )
            if username is None:
                username = input("Admin username: ")
            password = getpass_func("Password: ")
            confirm = getpass_func("Confirm password: ")
            if password != confirm:
                raise BootstrapError("Passwords do not match.")
            admin = create_initial_admin(session, username, password)
            return admin
        finally:
            session.close()
    finally:
        database.dispose()


def generate_signing_key_command(
    settings: Settings | None = None, *, force: bool = False
) -> GeneratedSigningKey:
    """Generate the signing key pair and audit non-secret metadata.

    Key generation is an explicit operator action. It never runs from a request
    and never overwrites an existing key unless ``force`` is explicitly given.
    Audit failure is reported but does not destroy the generated key files.
    """
    settings = settings or get_settings()
    generated = generate_signing_key(settings, force=force)

    database = None
    try:
        database = build_database(settings)
        database.create_schema()
        session = database.session()
        try:
            record_audit(
                session,
                "signing_key.generated",
                actor_type="system",
                entity_type="signing_key",
                details={
                    "key_id": generated.key_id,
                    "key_version": generated.key_version,
                    "algorithm": generated.algorithm,
                    "public_key_fingerprint_sha256": generated.fingerprint_sha256,
                    "created_at": generated.created_at.isoformat(),
                    "forced": force,
                },
            )
            session.commit()
        finally:
            session.close()
    except Exception as exc:  # noqa: BLE001 - files already generated safely
        print(
            f"Warning: signing-key audit event could not be recorded ({type(exc).__name__}).",
            file=sys.stderr,
        )
    finally:
        if database is not None:
            database.dispose()
    return generated


def main(
    argv: Sequence[str] | None = None,
    *,
    settings: Settings | None = None,
    getpass_func: Callable[[str], str] | None = None,
) -> int:
    parser = argparse.ArgumentParser(
        prog="python -m app.cli",
        description="Local administration for the manufacturing ERP license server.",
    )
    subparsers = parser.add_subparsers(dest="command", required=True)
    bootstrap = subparsers.add_parser(
        "bootstrap-admin",
        help="Create the first (and only automatic) platform admin account.",
    )
    bootstrap.add_argument(
        "--username",
        help="Admin username. Prompted interactively when omitted.",
    )
    signing = subparsers.add_parser(
        "generate-signing-key",
        help="Explicitly generate the Ed25519 lease-signing key pair.",
    )
    signing.add_argument(
        "--force",
        action="store_true",
        help="Replace existing key files. This invalidates previously issued leases.",
    )
    args = parser.parse_args(argv)

    if args.command == "generate-signing-key":
        try:
            generated = generate_signing_key_command(settings, force=args.force)
        except SigningKeyError as exc:
            print(f"Key generation failed: {exc}", file=sys.stderr)
            return 1
        except KeyboardInterrupt:
            print("Aborted.", file=sys.stderr)
            return 130
        print("Signing key generated.")
        print(f"key_id: {generated.key_id}")
        print(f"public key fingerprint (sha256): {generated.fingerprint_sha256}")
        print(f"private key file: {generated.private_key_path}")
        print(f"public key file: {generated.public_key_path}")
        print("Back up the private key securely; losing it requires key rotation.")
        return 0

    if args.command == "bootstrap-admin":
        try:
            admin = bootstrap_admin(
                settings, username=args.username, getpass_func=getpass_func
            )
        except (BootstrapError, PasswordPolicyError) as exc:
            print(f"Bootstrap failed: {exc}", file=sys.stderr)
            return 1
        except KeyboardInterrupt:
            print("Aborted.", file=sys.stderr)
            return 130
        print(f"Admin '{admin.username}' created.")
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
