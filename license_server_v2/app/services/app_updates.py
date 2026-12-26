"""Release management for application updates."""

from __future__ import annotations

import hashlib
import os
import uuid
from pathlib import Path

from fastapi import UploadFile
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError, OperationalError
from sqlalchemy.orm import Session

from app.config import SERVER_ROOT, Settings
from app.models import AdminUser, AppRelease, utcnow
from app.services.apk_metadata import ApkValidationError, read_apk_metadata
from app.services.transactions import (
    WriteConflictError,
    is_locked_error,
    write_transaction,
)

TEST_PACKAGE_ID = "com.paperfactory.erp.paper_factory_mobile.licensetest"
PRODUCTION_PACKAGE_ID = "com.paperfactory.erp.paper_factory_mobile"
SUPPORTED_CHANNELS: dict[str, str] = {"test": TEST_PACKAGE_ID}
_MAX_NOTES = 4000


class UpdateError(RuntimeError):
    def __init__(
        self, message: str, *, status_code: int = 400, reason: str = "invalid_update"
    ) -> None:
        super().__init__(message)
        self.status_code = status_code
        self.reason = reason


def _overlaps(path: Path, blocked: Path) -> bool:
    """True when either resolved path contains the other (incl. equality)."""
    if os.name == "nt":
        path = Path(os.path.normcase(str(path)))
        blocked = Path(os.path.normcase(str(blocked)))
    return (
        path == blocked
        or path.is_relative_to(blocked)
        or blocked.is_relative_to(path)
    )


def storage_directory(settings: Settings) -> Path:
    path = settings.update_storage_path.resolve()
    root = SERVER_ROOT.resolve()
    forbidden = [
        root / "app" / "static",
        root / "data",
        root / "keys",
    ]
    for blocked in forbidden:
        if _overlaps(path, blocked.resolve()):
            raise UpdateError(
                "The update storage cannot overlap application, database or key data.",
                status_code=500,
                reason="invalid_storage_configuration",
            )
    path.mkdir(parents=True, exist_ok=True)
    final = path.resolve()
    if final != path or any(
        _overlaps(final, blocked.resolve()) for blocked in forbidden
    ):
        raise UpdateError(
            "The update storage path changed during validation.",
            status_code=500,
            reason="invalid_storage_configuration",
        )
    return final


def supported_package(channel: str) -> str | None:
    return SUPPORTED_CHANNELS.get(channel)


async def store_upload(upload: UploadFile, settings: Settings) -> Path:
    directory = storage_directory(settings)
    partial = directory / (uuid.uuid4().hex + ".apk.part")
    total = 0
    try:
        with partial.open("wb") as handle:
            while True:
                chunk = await upload.read(1 << 20)
                if not chunk:
                    break
                total += len(chunk)
                if total > settings.max_apk_upload_bytes:
                    raise UpdateError(
                        "APK exceeds the size limit.",
                        status_code=413,
                        reason="apk_too_large",
                    )
                handle.write(chunk)
        if total == 0:
            raise UpdateError("APK file is empty.", reason="apk_empty")
        return partial
    except BaseException:
        partial.unlink(missing_ok=True)
        raise


def validate_upload(path: Path, settings: Settings, *, channel: str):
    expected = supported_package(channel)
    if expected is None:
        raise UpdateError(
            "Unsupported update channel.", status_code=404,
            reason="unsupported_channel",
        )
    try:
        metadata = read_apk_metadata(
            path, max_size_bytes=settings.max_apk_upload_bytes
        )
    except ApkValidationError as error:
        raise UpdateError(
            "The APK is invalid.", reason="invalid_apk"
        ) from error
    if metadata.package_id == PRODUCTION_PACKAGE_ID:
        raise UpdateError(
            "The production package cannot be published to this channel.",
            reason="production_package_rejected",
        )
    if metadata.package_id != expected:
        raise UpdateError(
            "The APK package does not match the channel.",
            reason="package_mismatch",
        )
    return metadata


def create_release(
    session: Session,
    settings: Settings,
    admin: AdminUser,
    *,
    upload_path: Path,
    release_notes: str,
    channel: str = "test",
) -> AppRelease:
    notes = (release_notes or "").strip()
    if len(notes) > _MAX_NOTES:
        raise UpdateError(
            "Release notes are too long.", status_code=422,
            reason="notes_too_long",
        )
    metadata = validate_upload(upload_path, settings, channel=channel)
    duplicate = session.scalar(
        select(AppRelease).where(
            AppRelease.package_id == metadata.package_id,
            AppRelease.channel == channel,
            AppRelease.version_code == metadata.version_code,
        )
    )
    if duplicate is not None:
        raise UpdateError(
            "This version code already exists for the channel.",
            status_code=409, reason="duplicate_version",
        )
    storage_name = uuid.uuid4().hex + ".apk"
    final_path = storage_directory(settings) / storage_name
    upload_path.rename(final_path)
    release = AppRelease(
        package_id=metadata.package_id,
        channel=channel,
        version_code=metadata.version_code,
        version_name=metadata.version_name,
        release_notes=notes,
        storage_name=storage_name,
        file_size=metadata.size_bytes,
        sha256=metadata.sha256,
        certificate_sha256=metadata.certificate_sha256,
        status="draft",
        created_at=utcnow(),
        created_by_admin_id=admin.id,
    )
    session.add(release)
    try:
        session.commit()
    except IntegrityError as error:
        session.rollback()
        final_path.unlink(missing_ok=True)
        raise UpdateError(
            "This version code already exists for the channel.",
            status_code=409, reason="duplicate_version",
        ) from error
    except BaseException:
        session.rollback()
        final_path.unlink(missing_ok=True)
        raise
    return release


def get_release(session: Session, release_id: int) -> AppRelease:
    release = session.get(AppRelease, release_id)
    if release is None:
        raise UpdateError(
            "Release not found.", status_code=404, reason="release_not_found"
        )
    return release


def list_releases(
    session: Session,
    *,
    status: str | None = None,
    page: int = 1,
    page_size: int = 20,
) -> tuple[list[AppRelease], int]:
    query = select(AppRelease)
    count = select(func.count()).select_from(AppRelease)
    if status is not None:
        query = query.where(AppRelease.status == status)
        count = count.where(AppRelease.status == status)
    total = int(session.scalar(count) or 0)
    items = list(
        session.scalars(
            query.order_by(AppRelease.id.desc())
            .offset((page - 1) * page_size)
            .limit(page_size)
        )
    )
    return items, total


def _conflict() -> UpdateError:
    return UpdateError(
        "A conflicting update is in progress; retry.",
        status_code=409, reason="write_conflict",
    )


def publish_release(session: Session, release_id: int) -> AppRelease:
    try:
        with write_transaction(session):
            release = session.get(AppRelease, release_id)
            if release is None:
                raise UpdateError(
                    "Release not found.", status_code=404,
                    reason="release_not_found",
                )
            if release.status != "draft":
                raise UpdateError(
                    "Only a draft can be published.",
                    status_code=409, reason="invalid_state",
                )
            latest = session.scalar(
                select(AppRelease)
                .where(
                    AppRelease.package_id == release.package_id,
                    AppRelease.channel == release.channel,
                    AppRelease.status == "published",
                )
                .order_by(AppRelease.version_code.desc())
                .limit(1)
            )
            if latest is not None and release.version_code <= latest.version_code:
                raise UpdateError(
                    "The version code must be greater than the published release.",
                    status_code=409, reason="version_not_increasing",
                )
            release.status = "published"
            release.published_at = utcnow()
            session.commit()
    except WriteConflictError as exc:
        raise _conflict() from exc
    except OperationalError as exc:
        if not is_locked_error(exc):
            raise
        raise _conflict() from exc
    return release


def withdraw_release(session: Session, release_id: int) -> AppRelease:
    try:
        with write_transaction(session):
            release = session.get(AppRelease, release_id)
            if release is None:
                raise UpdateError(
                    "Release not found.", status_code=404,
                    reason="release_not_found",
                )
            if release.status != "published":
                raise UpdateError(
                    "Only a published release can be withdrawn.",
                    status_code=409, reason="invalid_state",
                )
            release.status = "withdrawn"
            release.withdrawn_at = utcnow()
            session.commit()
    except WriteConflictError as exc:
        raise _conflict() from exc
    except OperationalError as exc:
        if not is_locked_error(exc):
            raise
        raise _conflict() from exc
    return release


def latest_release(
    session: Session, *, package_id: str, channel: str
) -> AppRelease | None:
    expected = supported_package(channel)
    if expected is None or package_id != expected:
        raise UpdateError(
            "Unsupported package or channel.",
            status_code=404, reason="unsupported_package",
        )
    return session.scalar(
        select(AppRelease)
        .where(
            AppRelease.package_id == package_id,
            AppRelease.channel == channel,
            AppRelease.status == "published",
        )
        .order_by(AppRelease.version_code.desc(), AppRelease.published_at.desc())
        .limit(1)
    )


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def release_file(
    session: Session, settings: Settings, release_id: int
) -> tuple[AppRelease, Path]:
    release = session.get(AppRelease, release_id)
    if release is None or release.status != "published":
        raise UpdateError(
            "Release not found.", status_code=404, reason="release_not_found"
        )
    directory = storage_directory(settings)
    path = (directory / release.storage_name).resolve()
    if path.parent != directory or path.suffix != ".apk":
        raise UpdateError(
            "Stored release path is invalid.",
            status_code=500, reason="invalid_storage",
        )
    if not path.is_file():
        raise UpdateError(
            "Release file is missing.", status_code=404, reason="file_missing"
        )
    if path.stat().st_size != release.file_size:
        raise UpdateError(
            "Release file does not match its metadata.",
            status_code=409, reason="file_mismatch",
        )
    if _sha256(path) != release.sha256:
        raise UpdateError(
            "Release file does not match its metadata.",
            status_code=409, reason="file_mismatch",
        )
    # The hash is checked before the response starts; a filesystem writer with
    # access to the private storage directory could still swap the file
    # afterwards. The directory is restricted to the server account.
    return release, path
