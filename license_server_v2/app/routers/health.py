"""Health endpoint: application status plus real database connectivity."""

from __future__ import annotations

from fastapi import APIRouter, Request, Response, status

from app import __version__
from app.schemas import DatabaseHealth, HealthResponse

router = APIRouter(tags=["system"])


@router.get(
    "/health",
    response_model=HealthResponse,
    responses={503: {"model": HealthResponse, "description": "Database unreachable"}},
)
def health(request: Request, response: Response) -> HealthResponse:
    settings = request.app.state.settings
    database = request.app.state.db
    connected = database.check_connection()

    if not connected:
        response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
        return HealthResponse(
            status="degraded",
            service=settings.app_name,
            version=__version__,
            environment=settings.environment,
            database=DatabaseHealth(status="error"),
        )

    return HealthResponse(
        status="ok",
        service=settings.app_name,
        version=__version__,
        environment=settings.environment,
        database=DatabaseHealth(status="ok"),
    )
