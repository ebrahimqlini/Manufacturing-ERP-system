"""Public key endpoint.

Returns the configured public signing key, or an explicit "not configured"
answer. The private key is never loaded, generated or exposed here.
"""

from __future__ import annotations

from fastapi import APIRouter, Request, status
from fastapi.responses import JSONResponse

from app.schemas import PublicKeyResponse
from app.services.keys import SigningKeyError, load_signing_public_key

router = APIRouter(tags=["system"])

NOT_CONFIGURED_DETAIL = "Signing is not configured on this server."


@router.get(
    "/public-key",
    response_model=PublicKeyResponse,
    responses={
        503: {
            "model": PublicKeyResponse,
            "description": "Signing configuration is present but unusable",
        }
    },
)
def public_key(request: Request) -> PublicKeyResponse | JSONResponse:
    settings = request.app.state.settings
    try:
        key = load_signing_public_key(settings)
    except SigningKeyError as exc:
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content=PublicKeyResponse(
                configured=False,
                detail=str(exc),
            ).model_dump(),
        )

    if key is None:
        return PublicKeyResponse(configured=False, detail=NOT_CONFIGURED_DETAIL)

    return PublicKeyResponse(
        configured=True,
        algorithm=key.algorithm,
        key_version=key.key_version,
        key_id=key.key_id,
        public_key_fingerprint_sha256=key.fingerprint_sha256,
        public_key_pem=key.pem,
    )
