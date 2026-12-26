"""Admin web UI.

Serves a static HTML/JS console that talks to the existing JSON API. It adds
no authentication of its own: login, session cookies, CSRF and Origin checks
remain the ones implemented under ``/api/v1/admin``.
"""

from __future__ import annotations

from pathlib import Path

from fastapi import APIRouter, status
from fastapi.responses import FileResponse, RedirectResponse

router = APIRouter(tags=["admin-ui"], include_in_schema=False)

_INDEX = Path(__file__).resolve().parent / "static" / "admin" / "index.html"
_VALIDATION_JS = Path(__file__).resolve().parent / "static" / "admin" / "factory_validation.js"


@router.get("/")
def root() -> RedirectResponse:
    """The server has no API at its root; send operators to the admin UI."""
    return RedirectResponse(
        "/admin", status_code=status.HTTP_307_TEMPORARY_REDIRECT
    )


@router.get("/admin")
@router.get("/admin/")
def admin_ui() -> FileResponse:
    return FileResponse(_INDEX, media_type="text/html")


@router.get("/admin/static/factory_validation.js")
def factory_validation_js() -> FileResponse:
    return FileResponse(_VALIDATION_JS, media_type="application/javascript")
