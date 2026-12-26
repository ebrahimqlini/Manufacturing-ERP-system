"""Application factory for the standalone license server."""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from app import __version__
from app import models  # noqa: F401  (register ORM mappers)
from app.admin_ui import router as admin_ui_router
from app.config import Settings, get_settings
from app.db import build_database
from app.routers import api_router

API_PREFIX = "/api/v1"
logger = logging.getLogger(__name__)


def create_app(settings: Settings | None = None) -> FastAPI:
    settings = settings or get_settings()
    database = build_database(settings)

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        database.create_schema()
        yield
        database.dispose()

    app = FastAPI(
        title=settings.app_name,
        version=__version__,
        lifespan=lifespan,
        docs_url="/docs" if settings.environment != "production" else None,
        redoc_url=None,
        openapi_url="/openapi.json" if settings.environment != "production" else None,
    )
    app.state.settings = settings
    app.state.db = database

    # Exact origins only; credentials require a concrete origin, never "*".
    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.allowed_origins_list,
        allow_credentials=True,
        allow_methods=["GET", "POST", "PATCH", "DELETE"],
        allow_headers=["Content-Type", "X-CSRF-Token"],
        max_age=600,
    )

    @app.middleware("http")
    async def security_headers(request: Request, call_next):
        response = await call_next(request)
        response.headers.setdefault("X-Content-Type-Options", "nosniff")
        if request.url.path.startswith(f"{API_PREFIX}/admin"):
            response.headers["Cache-Control"] = "no-store"
        return response

    @app.exception_handler(Exception)
    async def unhandled_exception(_request: Request, exc: Exception) -> JSONResponse:
        # Log the exception type only; request bodies may hold credentials.
        logger.error("Unhandled application error: %s", type(exc).__name__)
        return JSONResponse(
            status_code=500, content={"detail": "Internal server error."}
        )

    app.include_router(api_router, prefix=API_PREFIX)
    # Operator UI at /admin (outside the versioned API prefix). It carries no
    # authentication of its own and is excluded from the OpenAPI contract.
    app.include_router(admin_ui_router)
    return app
