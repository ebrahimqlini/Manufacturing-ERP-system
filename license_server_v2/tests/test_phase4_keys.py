"""Phase 4 signing-key generation, persistence and verification."""

from __future__ import annotations

import json
import os
import stat
from pathlib import Path

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from app.services.keys import (
    SigningKeyError,
    generate_signing_key,
    load_signing_private_key,
    load_signing_public_key,
)
from app.services.leases import (
    canonical_json_bytes,
    sign_payload,
    verify_lease,
)
from tests.conftest import SAMPLE_PUBLIC_KEY_PEM

PUBLIC_KEY_URL = "/api/v1/public-key"


def _settings(settings_factory, tmp_path: Path, **overrides: object) -> Settings:
    values: dict[str, object] = {
        "private_key_path": tmp_path / "keys" / "license_signing_private.pem",
        "public_key_path": tmp_path / "keys" / "license_signing_public.pem",
    }
    values.update(overrides)
    return settings_factory(**values)


def test_generation_writes_key_files_and_non_secret_metadata(
    settings_factory, tmp_path: Path
) -> None:
    settings = _settings(settings_factory, tmp_path)
    generated = generate_signing_key(settings)

    assert generated.private_key_path.is_file()
    assert generated.public_key_path.is_file()
    assert generated.key_id.startswith("ed25519:")
    assert len(generated.fingerprint_sha256) == 64

    private_bytes = generated.private_key_path.read_bytes()
    public_bytes = generated.public_key_path.read_bytes()
    assert b"PRIVATE KEY" in private_bytes
    assert b"PRIVATE KEY" not in public_bytes
    assert b"BEGIN PUBLIC KEY" in public_bytes

    metadata_path = generated.private_key_path.with_name("signing_key.json")
    metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
    assert metadata["key_id"] == generated.key_id
    assert metadata["algorithm"] == "Ed25519"
    assert metadata["public_key_fingerprint_sha256"] == generated.fingerprint_sha256
    assert "PRIVATE" not in metadata_path.read_text(encoding="utf-8")

    if os.name != "nt":
        mode = stat.S_IMODE(generated.private_key_path.stat().st_mode)
        assert mode & 0o077 == 0


def test_existing_key_is_not_replaced_without_explicit_force(
    settings_factory, tmp_path: Path
) -> None:
    settings = _settings(settings_factory, tmp_path)
    first = generate_signing_key(settings)
    first_private = first.private_key_path.read_bytes()

    with pytest.raises(SigningKeyError):
        generate_signing_key(settings)
    assert first.private_key_path.read_bytes() == first_private

    second = generate_signing_key(settings, force=True)
    assert second.key_id != first.key_id
    assert second.private_key_path.read_bytes() != first_private


def test_key_persists_across_application_restarts(
    settings_factory, tmp_path: Path
) -> None:
    settings = _settings(settings_factory, tmp_path)
    generated = generate_signing_key(settings)

    kids = []
    for _ in range(3):
        with TestClient(create_app(settings)) as client:
            body = client.get(PUBLIC_KEY_URL).json()
            assert body["configured"] is True
            kids.append(body["key_id"])
    assert kids == [generated.key_id] * 3

    loaded = load_signing_private_key(settings)
    assert loaded is not None
    assert loaded.key_id == generated.key_id


def test_public_key_endpoint_reports_kid_and_fingerprint(
    settings_factory, tmp_path: Path
) -> None:
    settings = _settings(settings_factory, tmp_path)
    generated = generate_signing_key(settings)
    with TestClient(create_app(settings)) as client:
        response = client.get(PUBLIC_KEY_URL)
    assert response.status_code == 200
    body = response.json()
    assert body["configured"] is True
    assert body["algorithm"] == "Ed25519"
    assert body["key_id"] == generated.key_id
    assert body["public_key_fingerprint_sha256"] == generated.fingerprint_sha256
    assert body["public_key_pem"] == generated.public_key_pem
    assert "PRIVATE KEY" not in response.text


def test_public_key_is_derived_when_only_private_key_is_configured(
    settings_factory, tmp_path: Path
) -> None:
    settings = settings_factory(
        private_key_path=tmp_path / "keys" / "license_signing_private.pem",
        public_key_path=None,
    )
    generated = generate_signing_key(settings)
    assert generated.public_key_path.is_file()

    with TestClient(create_app(settings)) as client:
        body = client.get(PUBLIC_KEY_URL).json()
    assert body["configured"] is True
    assert body["key_id"] == generated.key_id
    assert body["public_key_pem"] == generated.public_key_pem


def test_mismatched_public_and_private_keys_are_refused(
    settings_factory, tmp_path: Path
) -> None:
    settings = _settings(settings_factory, tmp_path)
    generate_signing_key(settings)
    mismatched = settings_factory(
        private_key_path=settings.private_key_path,
        public_key_path=None,
        public_key_pem=SAMPLE_PUBLIC_KEY_PEM,
    )
    with TestClient(create_app(mismatched)) as client:
        response = client.get(PUBLIC_KEY_URL)
    assert response.status_code == 503
    body = response.json()
    assert body["configured"] is False
    assert "does not match" in body["detail"].lower()
    assert "PRIVATE KEY" not in response.text


def test_lease_signature_verification_rejects_tampering_and_wrong_keys(
    settings_factory, tmp_path: Path
) -> None:
    settings = _settings(settings_factory, tmp_path)
    generated = generate_signing_key(settings)
    private = load_signing_private_key(settings)
    assert private is not None
    payload = {
        "schema": "manufacturing-erp-license-lease",
        "schema_version": 1,
        "kid": generated.key_id,
        "factory_username": "acme",
    }
    signature = sign_payload(payload, private.private_key)

    assert verify_lease(payload, signature, generated.public_key_pem) is True
    assert (
        verify_lease(
            payload,
            signature,
            generated.public_key_pem,
            expected_kid=generated.key_id,
        )
        is True
    )

    tampered = dict(payload)
    tampered["factory_username"] = "other"
    assert verify_lease(tampered, signature, generated.public_key_pem) is False

    assert (
        verify_lease(payload, signature, generated.public_key_pem, expected_kid="ed25519:unknown")
        is False
    )

    other = Ed25519PrivateKey.generate()
    other_public = other.public_key().public_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    ).decode("ascii")
    assert verify_lease(payload, signature, other_public) is False


def test_canonical_payload_is_deterministic_and_utf8() -> None:
    payload = {"b": "é", "a": [1, 2, 3], "schema_version": 1}
    first = canonical_json_bytes(payload)
    second = canonical_json_bytes(dict(reversed(list(payload.items()))))
    assert first == second
    assert first.decode("utf-8") == '{"a":[1,2,3],"b":"é","schema_version":1}'


def test_public_key_exists_but_private_key_is_not_configured(
    settings_factory, tmp_path: Path
) -> None:
    settings = _settings(settings_factory, tmp_path)
    generated = generate_signing_key(settings)
    generated.private_key_path.unlink()

    public = load_signing_public_key(settings)
    assert public is not None
    assert public.key_id == generated.key_id
    assert load_signing_private_key(settings) is None


def test_cli_generation_prints_only_public_metadata(
    settings_factory, tmp_path: Path, capsys
) -> None:
    from app.cli import main

    settings = _settings(settings_factory, tmp_path)
    exit_code = main(["generate-signing-key"], settings=settings)
    captured = capsys.readouterr()
    assert exit_code == 0
    assert "key_id:" in captured.out
    assert "PRIVATE KEY" not in captured.out
    assert "PRIVATE KEY" not in captured.err
    assert settings.resolved_private_key_path.is_file()

    # The audit event is non-secret and stored in the temporary database.
    import sqlite3

    connection = sqlite3.connect(settings.database_path)
    try:
        row = connection.execute(
            "SELECT event_type, details FROM audit_events "
            "WHERE event_type = 'signing_key.generated'"
        ).fetchone()
    finally:
        connection.close()
    assert row is not None
    assert "PRIVATE" not in row[1]
