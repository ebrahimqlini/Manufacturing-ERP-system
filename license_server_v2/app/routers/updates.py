"""Read-only update endpoints for installed clients."""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Query, Request, status
from fastapi.responses import FileResponse
from sqlalchemy.orm import Session

from app.config import Settings
from app.dependencies import get_session
from app.models import AppRelease
from app.schemas import AppReleaseResponse
from app.services.app_updates import (
    UpdateError,
    latest_release,
    release_file,
)

router = APIRouter(prefix="/updates", tags=["updates"])

SessionDep = Annotated[Session, Depends(get_session)]


def get_runtime_settings(request: Request) -> Settings:
    return request.app.state.settings


SettingsDep = Annotated[Settings, Depends(get_runtime_settings)]


def _response(release: AppRelease) -> AppReleaseResponse:
    return AppReleaseResponse(
        id=release.id,
        package_id=release.package_id,
        channel=release.channel,
        version_code=release.version_code,
        version_name=release.version_name,
        release_notes=release.release_notes,
        file_size=release.file_size,
        sha256=release.sha256,
        certificate_sha256=release.certificate_sha256,
        status=release.status,
        created_at=release.created_at,
        published_at=release.published_at,
        withdrawn_at=release.withdrawn_at,
    )


def _raise(error: UpdateError) -> None:
    raise HTTPException(
        status_code=error.status_code,
        detail={"reason": error.reason, "message": str(error)},
    )


@router.get("/latest", response_model=AppReleaseResponse)
def latest_release_endpoint(
    session: SessionDep,
    package_id: str = Query(min_length=1, max_length=128),
    channel: str = Query(default="test", max_length=32),
) -> AppReleaseResponse:
    try:
        release = latest_release(
            session, package_id=package_id, channel=channel
        )
    except UpdateError as error:
        _raise(error)
    if release is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "reason": "no_release",
                "message": "No published release is available.",
            },
        )
    return _response(release)


@router.get("/releases/{release_id}/download")
def download_release_endpoint(
    release_id: int,
    session: SessionDep,
    settings: SettingsDep,
) -> FileResponse:
    try:
        release, path = release_file(session, settings, release_id)
    except UpdateError as error:
        _raise(error)
    return FileResponse(
        path,
        media_type="application/vnd.android.package-archive",
        filename=f"paperfactory-{release.version_code}.apk",
        headers={
            "X-Checksum-Sha256": release.sha256,
            "Cache-Control": "no-store",
        },
    )
