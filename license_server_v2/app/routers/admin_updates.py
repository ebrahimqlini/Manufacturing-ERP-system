"""Platform-admin release management for application updates."""

from __future__ import annotations

from typing import Annotated

from fastapi import (
    APIRouter,
    Depends,
    File,
    Form,
    HTTPException,
    Query,
    Request,
    UploadFile,
    status,
)
from sqlalchemy.orm import Session

from app.config import Settings
from app.dependencies import get_session
from app.models import AdminUser, AppRelease
from app.schemas import AppReleaseListResponse, AppReleaseResponse
from app.security.dependencies import (
    require_allowed_origin,
    require_csrf_token,
    require_platform_admin,
)
from app.services.app_updates import (
    UpdateError,
    create_release,
    get_release,
    list_releases,
    publish_release,
    store_upload,
    withdraw_release,
)

router = APIRouter(prefix="/admin/updates", tags=["admin-updates"])

SessionDep = Annotated[Session, Depends(get_session)]
AdminDep = Annotated[AdminUser, Depends(require_platform_admin)]
OriginDep = Annotated[None, Depends(require_allowed_origin)]
CsrfDep = Annotated[None, Depends(require_csrf_token)]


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


@router.post(
    "/releases",
    response_model=AppReleaseResponse,
    status_code=status.HTTP_201_CREATED,
)
async def upload_release(
    session: SessionDep,
    admin: AdminDep,
    settings: SettingsDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
    file: UploadFile = File(...),
    release_notes: str = Form(default=""),
    channel: str = Form(default="test"),
) -> AppReleaseResponse:
    partial = await store_upload(file, settings)
    try:
        release = create_release(
            session,
            settings,
            admin,
            upload_path=partial,
            release_notes=release_notes,
            channel=channel,
        )
    except UpdateError as error:
        partial.unlink(missing_ok=True)
        _raise(error)
    return _response(release)


@router.get("/releases", response_model=AppReleaseListResponse)
def list_releases_endpoint(
    session: SessionDep,
    _admin: AdminDep,
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=100),
    release_status: str | None = Query(default=None, alias="status"),
) -> AppReleaseListResponse:
    if release_status is not None and release_status not in {
        "draft",
        "published",
        "withdrawn",
    }:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail="Release status must be draft, published or withdrawn.",
        )
    items, total = list_releases(
        session, status=release_status, page=page, page_size=page_size
    )
    return AppReleaseListResponse(
        items=[_response(item) for item in items],
        total=total,
        page=page,
        page_size=page_size,
    )


@router.get("/releases/{release_id}", response_model=AppReleaseResponse)
def get_release_endpoint(
    release_id: int,
    session: SessionDep,
    _admin: AdminDep,
) -> AppReleaseResponse:
    try:
        return _response(get_release(session, release_id))
    except UpdateError as error:
        _raise(error)


@router.post(
    "/releases/{release_id}/publish", response_model=AppReleaseResponse
)
def publish_release_endpoint(
    release_id: int,
    session: SessionDep,
    _admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
) -> AppReleaseResponse:
    try:
        return _response(publish_release(session, release_id))
    except UpdateError as error:
        _raise(error)


@router.post(
    "/releases/{release_id}/withdraw", response_model=AppReleaseResponse
)
def withdraw_release_endpoint(
    release_id: int,
    session: SessionDep,
    _admin: AdminDep,
    _origin: OriginDep,
    _csrf: CsrfDep,
) -> AppReleaseResponse:
    try:
        return _response(withdraw_release(session, release_id))
    except UpdateError as error:
        _raise(error)
