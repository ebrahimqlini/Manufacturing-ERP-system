"""Release management tests for application updates."""

from __future__ import annotations

import hashlib
import os
import zipfile
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.config import SERVER_ROOT
from app.main import create_app
from app.models import AppRelease, utcnow
from app.services.app_updates import (
    PRODUCTION_PACKAGE_ID,
    TEST_PACKAGE_ID,
    UpdateError,
    publish_release,
    storage_directory,
    withdraw_release,
)
from app.services.bootstrap import create_initial_admin
from tests.auth_helpers import STRONG_PASSWORD
from tests.conftest import TEST_ORIGIN

APK_DIR = SERVER_ROOT.parent / "mobile" / "build" / "app" / "outputs" / "flutter-apk"
ADMIN_URL = "/api/v1/admin/updates/releases"
CLIENT_URL = "/api/v1/updates"
PARAMS = {"package_id": TEST_PACKAGE_ID, "channel": "test"}


def _small_apk(source_name: str, target: Path) -> Path:
    source = APK_DIR / source_name
    if not source.exists():
        pytest.skip(f"{source_name} is not built")
    with zipfile.ZipFile(source) as archive:
        manifest = archive.read("AndroidManifest.xml")
    with zipfile.ZipFile(target, "w") as archive:
        archive.writestr("AndroidManifest.xml", manifest)
        archive.writestr("classes.dex", b"dex\n035\x00")
    return target


def _login(client: TestClient) -> dict[str, str]:
    response = client.post(
        "/api/v1/admin/auth/login",
        json={"username": "platformadmin", "password": STRONG_PASSWORD},
        headers={"Origin": TEST_ORIGIN},
    )
    assert response.status_code == 200, response.text
    return {
        "Origin": TEST_ORIGIN,
        "X-CSRF-Token": response.json()["csrf_token"],
    }


def _make_client(settings):
    client = TestClient(create_app(settings))
    client.__enter__()
    session = client.app.state.db.session()
    try:
        create_initial_admin(session, "platformadmin", STRONG_PASSWORD)
    finally:
        session.close()
    return client, _login(client)


@pytest.fixture()
def updates(tmp_path: Path, settings_factory):
    settings = settings_factory(update_storage_path=tmp_path / "updates")
    client, headers = _make_client(settings)
    try:
        yield client, headers, settings
    finally:
        client.__exit__(None, None, None)


def _upload(client, headers, apk: Path, **form):
    data = {"release_notes": "notes", "channel": "test"}
    data.update({key: str(value) for key, value in form.items()})
    return client.post(
        ADMIN_URL,
        headers=headers,
        files={
            "file": (
                "release.apk",
                apk.read_bytes(),
                "application/vnd.android.package-archive",
            )
        },
        data=data,
    )


def _stored(settings) -> list[Path]:
    return [p for p in settings.update_storage_path.iterdir() if p.suffix == ".apk"]


def test_admin_endpoints_require_auth(updates) -> None:
    client, headers, _settings = updates
    client.cookies.clear()
    assert client.get(ADMIN_URL).status_code == 401
    headers = _login(client)
    apk = _small_apk("app-debug.apk", Path(client.app.state.settings.database_path).parent / "x.apk")
    response = client.post(
        ADMIN_URL,
        headers={"Origin": TEST_ORIGIN},
        files={"file": ("release.apk", apk.read_bytes(), "application/vnd.android.package-archive")},
        data={"release_notes": "notes", "channel": "test"},
    )
    assert response.status_code == 403


def test_upload_valid_apk_creates_a_draft(updates, tmp_path: Path) -> None:
    client, headers, settings = updates
    apk = _small_apk("app-debug.apk", tmp_path / "valid.apk")

    response = _upload(client, headers, apk)

    assert response.status_code == 201, response.text
    body = response.json()
    assert body["package_id"] == TEST_PACKAGE_ID
    assert body["version_name"] == "1.0.1"
    assert body["version_code"] == 2
    assert body["status"] == "draft"
    assert len(body["sha256"]) == 64
    assert "storage_name" not in body
    assert len(_stored(settings)) == 1


def test_client_fields_cannot_override_metadata(updates, tmp_path: Path) -> None:
    client, headers, _settings = updates
    apk = _small_apk("app-debug.apk", tmp_path / "override.apk")

    response = _upload(
        client, headers, apk,
        version_code=999, version_name="9.9.9",
        package_id=PRODUCTION_PACKAGE_ID, sha256="0" * 64,
    )

    assert response.status_code == 201, response.text
    body = response.json()
    assert body["version_code"] == 2
    assert body["version_name"] == "1.0.1"
    assert body["package_id"] == TEST_PACKAGE_ID
    assert body["sha256"] != "0" * 64


def test_production_package_is_rejected(updates, tmp_path: Path) -> None:
    client, headers, settings = updates
    apk = _small_apk("app-release.apk", tmp_path / "production.apk")

    response = _upload(client, headers, apk)

    assert response.status_code == 400
    assert response.json()["detail"]["reason"] == "production_package_rejected"
    assert _stored(settings) == []


def test_invalid_apk_is_rejected_and_cleaned_up(updates, tmp_path: Path) -> None:
    client, headers, settings = updates
    bad = tmp_path / "bad.apk"
    bad.write_bytes(b"not an apk")

    response = _upload(client, headers, bad)

    assert response.status_code == 400
    assert response.json()["detail"]["reason"] == "invalid_apk"
    assert list(settings.update_storage_path.iterdir()) == []


def test_publish_latest_download_and_withdraw(updates, tmp_path: Path) -> None:
    client, headers, _settings = updates
    apk = _small_apk("app-debug.apk", tmp_path / "lifecycle.apk")
    release = _upload(client, headers, apk).json()

    assert client.get(f"{CLIENT_URL}/latest", params=PARAMS).status_code == 404

    published = client.post(f"{ADMIN_URL}/{release['id']}/publish", headers=headers)
    assert published.status_code == 200, published.text
    assert published.json()["status"] == "published"

    latest = client.get(f"{CLIENT_URL}/latest", params=PARAMS)
    assert latest.status_code == 200
    assert latest.json()["id"] == release["id"]

    download = client.get(f"{CLIENT_URL}/releases/{release['id']}/download")
    assert download.status_code == 200
    assert hashlib.sha256(download.content).hexdigest() == latest.json()["sha256"]
    assert download.headers["x-checksum-sha256"] == latest.json()["sha256"]

    assert client.post(f"{ADMIN_URL}/{release['id']}/withdraw", headers=headers).status_code == 200
    assert client.get(f"{CLIENT_URL}/latest", params=PARAMS).status_code == 404
    assert client.get(f"{CLIENT_URL}/releases/{release['id']}/download").status_code == 404


def test_version_code_must_increase(updates, tmp_path: Path) -> None:
    client, headers, _settings = updates
    apk = _small_apk("app-debug.apk", tmp_path / "monotonic.apk")
    release = _upload(client, headers, apk).json()

    session = client.app.state.db.session()
    try:
        session.add(AppRelease(
            package_id=TEST_PACKAGE_ID, channel="test", version_code=999,
            version_name="9.9.9", release_notes="",
            storage_name="a" * 32 + ".apk", file_size=1, sha256="0" * 64,
            status="published", created_at=utcnow(), published_at=utcnow(),
        ))
        session.commit()
    finally:
        session.close()

    response = client.post(f"{ADMIN_URL}/{release['id']}/publish", headers=headers)
    assert response.status_code == 409
    assert response.json()["detail"]["reason"] == "version_not_increasing"


def test_unsupported_package_or_channel(updates) -> None:
    client, _headers, _settings = updates
    assert client.get(
        f"{CLIENT_URL}/latest",
        params={"package_id": PRODUCTION_PACKAGE_ID, "channel": "test"},
    ).status_code == 404
    assert client.get(
        f"{CLIENT_URL}/latest",
        params={"package_id": TEST_PACKAGE_ID, "channel": "other"},
    ).status_code == 404

def _storage_mapping(root: Path, tmp_path: Path) -> dict[str, Path]:
    return {
        "external": tmp_path / "external_updates",
        "internal": root / "updates",
        "static_child": root / "app" / "static" / "updates",
        "data_child": root / "data" / "updates",
        "keys_child": root / "keys" / "updates",
        "data_itself": root / "data",
        "keys_itself": root / "keys",
        "root_ancestor": root,
        "nested_safe": tmp_path / "a" / "b" / "updates",
        "nested_forbidden": root / "data" / "x" / "y",
    }


@pytest.mark.parametrize(
    ("name", "valid"),
    [
        ("external", True),
        ("internal", True),
        ("nested_safe", True),
        ("static_child", False),
        ("data_child", False),
        ("keys_child", False),
        ("data_itself", False),
        ("keys_itself", False),
        ("root_ancestor", False),
        ("nested_forbidden", False),
    ],
)
def test_storage_directory_overlap(
    name: str, valid: bool, tmp_path: Path, settings_factory
) -> None:
    root = SERVER_ROOT.resolve()
    path = _storage_mapping(root, tmp_path)[name]
    settings = settings_factory(update_storage_path=path)
    existed = path.exists()
    if valid:
        result = storage_directory(settings)
        assert result == path.resolve()
        if name == "internal" and not existed:
            try:
                result.rmdir()
            except OSError:
                pass
    else:
        with pytest.raises(UpdateError):
            storage_directory(settings)
        if not existed:
            assert not path.exists()

@pytest.mark.skipif(os.name != "nt", reason="Windows case semantics")
def test_storage_directory_windows_case_variant(
    tmp_path: Path, settings_factory
) -> None:
    forbidden = Path(str(SERVER_ROOT.resolve() / "DATA"))
    settings = settings_factory(update_storage_path=forbidden / "updates")
    with pytest.raises(UpdateError):
        storage_directory(settings)


def test_storage_directory_symlink_into_forbidden(
    tmp_path: Path, settings_factory
) -> None:
    link = tmp_path / "link"
    try:
        link.symlink_to(SERVER_ROOT.resolve() / "data", target_is_directory=True)
    except (OSError, NotImplementedError):
        pytest.skip("directory symlinks are not permitted here")
    settings = settings_factory(update_storage_path=link / "updates")
    with pytest.raises(UpdateError):
        storage_directory(settings)

def test_withdraw_persists_in_a_new_session(updates, tmp_path: Path) -> None:
    client, headers, _settings = updates
    apk = _small_apk("app-debug.apk", tmp_path / "withdraw.apk")
    release = _upload(client, headers, apk).json()
    assert client.post(
        f"{ADMIN_URL}/{release['id']}/publish", headers=headers
    ).status_code == 200
    assert client.post(
        f"{ADMIN_URL}/{release['id']}/withdraw", headers=headers
    ).status_code == 200

    session = client.app.state.db.session()
    try:
        stored = session.get(AppRelease, release["id"])
        assert stored.status == "withdrawn"
        assert stored.published_at is not None
        assert stored.withdrawn_at is not None
    finally:
        session.close()

def test_publish_commit_failure_leaves_draft(
    updates, tmp_path: Path, monkeypatch
) -> None:
    from sqlalchemy.exc import OperationalError

    client, headers, _settings = updates
    apk = _small_apk("app-debug.apk", tmp_path / "commit-fail.apk")
    release = _upload(client, headers, apk).json()
    session = client.app.state.db.session()
    try:
        def boom(self):
            raise OperationalError("commit", {}, Exception("boom"))

        monkeypatch.setattr(session.__class__, "commit", boom)
        with pytest.raises(OperationalError):
            publish_release(session, release["id"])
    finally:
        session.close()

    fresh = client.app.state.db.session()
    try:
        stored = fresh.get(AppRelease, release["id"])
        assert stored.status == "draft"
        assert stored.published_at is None
    finally:
        fresh.close()

def test_withdraw_commit_failure_leaves_published(
    updates, tmp_path: Path, monkeypatch
) -> None:
    from sqlalchemy.exc import OperationalError

    client, headers, _settings = updates
    apk = _small_apk("app-debug.apk", tmp_path / "withdraw-fail.apk")
    release = _upload(client, headers, apk).json()
    assert client.post(
        f"{ADMIN_URL}/{release['id']}/publish", headers=headers
    ).status_code == 200

    session = client.app.state.db.session()
    try:
        def boom(self):
            raise OperationalError("commit", {}, Exception("boom"))

        monkeypatch.setattr(session.__class__, "commit", boom)
        with pytest.raises(OperationalError):
            withdraw_release(session, release["id"])
    finally:
        session.close()

    fresh = client.app.state.db.session()
    try:
        stored = fresh.get(AppRelease, release["id"])
        assert stored.status == "published"
        assert stored.withdrawn_at is None
    finally:
        fresh.close()

def test_download_rejects_same_size_tampering(updates, tmp_path: Path) -> None:
    client, headers, settings = updates
    apk = _small_apk("app-debug.apk", tmp_path / "tamper-download.apk")
    release = _upload(client, headers, apk).json()
    assert client.post(
        f"{ADMIN_URL}/{release['id']}/publish", headers=headers
    ).status_code == 200

    stored = next(p for p in settings.update_storage_path.iterdir() if p.suffix == ".apk")
    original = stored.read_bytes()
    tampered = bytearray(original)
    tampered[len(tampered) // 2] ^= 0xFF
    assert len(tampered) == len(original) == release["file_size"]
    stored.write_bytes(bytes(tampered))

    response = client.get(f"{CLIENT_URL}/releases/{release['id']}/download")

    assert response.status_code == 409
    assert response.json()["detail"]["reason"] == "file_mismatch"
    assert bytes(tampered) not in response.content

def test_concurrent_publication_keeps_strict_monotonicity(updates) -> None:
    import threading
    from concurrent.futures import ThreadPoolExecutor

    from sqlalchemy import select

    from app.models import AppRelease
    from app.services.app_updates import UpdateError, publish_release

    client, _headers, _settings = updates
    session = client.app.state.db.session()
    ids = {}
    try:
        for version in (1, 2):
            release = AppRelease(
                package_id=TEST_PACKAGE_ID,
                channel="test",
                version_code=version,
                version_name=f"1.0.{version}",
                release_notes="",
                storage_name=f"{version:032x}.apk",
                file_size=1,
                sha256="0" * 64,
                status="draft",
                created_at=utcnow(),
            )
            session.add(release)
            session.flush()
            ids[version] = release.id
        session.commit()
    finally:
        session.close()
    barrier = threading.Barrier(2)

    def attempt(version):
        own = client.app.state.db.session()
        try:
            barrier.wait(timeout=10)
            publish_release(own, ids[version])
            return "published"
        except UpdateError:
            return "conflict"
        finally:
            own.close()

    with ThreadPoolExecutor(max_workers=2) as pool:
        futures = {version: pool.submit(attempt, version) for version in (1, 2)}
        results = {version: future.result() for version, future in futures.items()}

    session = client.app.state.db.session()
    try:
        published = sorted(
            release.version_code
            for release in session.scalars(
                select(AppRelease).where(
                    AppRelease.status == "published",
                    AppRelease.channel == "test",
                )
            )
        )
    finally:
        session.close()

    assert 2 in published
    assert published in ([2], [1, 2])
    if results[1] == "published":
        assert results[2] == "published"

def test_concurrent_duplicate_uploads_create_one_release(
    updates, tmp_path: Path
) -> None:
    import threading
    from concurrent.futures import ThreadPoolExecutor

    from sqlalchemy import select

    from app.models import AppRelease

    client, headers, settings = updates
    apk = _small_apk("app-debug.apk", tmp_path / "duplicate.apk")
    payload = apk.read_bytes()
    barrier = threading.Barrier(2)
    def attempt(_):
        barrier.wait(timeout=10)
        return client.post(
            ADMIN_URL,
            headers=headers,
            files={
                "file": (
                    "release.apk",
                    payload,
                    "application/vnd.android.package-archive",
                )
            },
            data={"release_notes": "duplicate", "channel": "test"},
        )

    with ThreadPoolExecutor(max_workers=2) as pool:
        responses = [
            future.result()
            for future in [pool.submit(attempt, 1), pool.submit(attempt, 2)]
        ]

    assert sorted(response.status_code for response in responses) == [201, 409]
    session = client.app.state.db.session()
    try:
        rows = list(session.scalars(select(AppRelease)))
    finally:
        session.close()
    assert len(rows) == 1
    stored = list(settings.update_storage_path.iterdir())
    assert len([p for p in stored if p.suffix == ".apk"]) == 1
    assert [p for p in stored if p.suffix == ".part"] == []
