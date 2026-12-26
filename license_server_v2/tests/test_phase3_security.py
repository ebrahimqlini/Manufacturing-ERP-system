"""Phase 3 security: auth, role, CSRF, origin and public-surface checks."""

from __future__ import annotations

from fastapi.testclient import TestClient

from app.models import AdminUser
from tests.auth_helpers import (
    CSRF_HEADER,
    EVIL_ORIGIN,
    STRONG_PASSWORD,
    TEST_ORIGIN,
    login,
)

FACTORIES_URL = "/api/v1/admin/factories"
SUBSCRIPTIONS_URL = "/api/v1/admin/subscriptions"


def _set_admin(client: TestClient, admin_id: int, **values: object) -> None:
    session = client.app.state.db.session()
    try:
        admin = session.get(AdminUser, admin_id)
        assert admin is not None
        for key, value in values.items():
            setattr(admin, key, value)
        session.commit()
    finally:
        session.close()


def _factory_payload() -> dict[str, str]:
    return {
        "username": "security_factory",
        "factory_name": "Security Factory",
        "email": "security.factory@example.com",
        "owner_name": "Security Owner",
        "owner_phone": "01012345678",
    }


def test_unauthenticated_requests_are_rejected(client) -> None:
    assert client.get(FACTORIES_URL).status_code == 401
    assert client.post(FACTORIES_URL, json=_factory_payload()).status_code == 401
    assert client.get(f"{FACTORIES_URL}/1").status_code == 401
    assert client.patch(f"{FACTORIES_URL}/1", json={"factory_name": "X"}).status_code == 401
    assert client.delete(f"{FACTORIES_URL}/1").status_code == 401
    assert client.get(SUBSCRIPTIONS_URL).status_code == 401
    assert client.get(f"{SUBSCRIPTIONS_URL}/1").status_code == 401
    assert client.post(f"{SUBSCRIPTIONS_URL}/1/renew", json={}).status_code == 401
    assert client.post(f"{SUBSCRIPTIONS_URL}/1/cancel", json={}).status_code == 401


def test_disabled_admin_is_rejected(client, admin, csrf_token) -> None:
    _set_admin(client, admin.id, is_active=False)
    response = client.get(FACTORIES_URL)
    assert response.status_code in (401, 403)
    write = client.post(
        FACTORIES_URL,
        json=_factory_payload(),
        headers={"Origin": TEST_ORIGIN, CSRF_HEADER: csrf_token},
    )
    assert write.status_code in (401, 403)


def test_wrong_role_is_rejected(client, admin, csrf_token) -> None:
    _set_admin(client, admin.id, role="viewer")
    assert client.get(FACTORIES_URL).status_code == 403
    response = client.post(
        FACTORIES_URL,
        json=_factory_payload(),
        headers={"Origin": TEST_ORIGIN, CSRF_HEADER: csrf_token},
    )
    assert response.status_code == 403


def test_write_endpoints_require_csrf(client, admin, login) -> None:
    assert login().status_code == 200
    response = client.post(
        FACTORIES_URL, json=_factory_payload(), headers={"Origin": TEST_ORIGIN}
    )
    assert response.status_code == 403
    assert response.json()["detail"] == "CSRF validation failed."


def test_write_endpoints_reject_a_forged_csrf_token(client, admin, login) -> None:
    assert login().status_code == 200
    response = client.post(
        FACTORIES_URL,
        json=_factory_payload(),
        headers={"Origin": TEST_ORIGIN, CSRF_HEADER: "forged-token"},
    )
    assert response.status_code == 403


def test_write_endpoints_require_an_allowed_origin(client, csrf_token) -> None:
    response = client.post(
        FACTORIES_URL,
        json=_factory_payload(),
        headers={"Origin": EVIL_ORIGIN, CSRF_HEADER: csrf_token},
    )
    assert response.status_code == 403
    assert response.json()["detail"] == "Request origin is not allowed."


def test_write_endpoints_require_an_origin_header(client, csrf_token) -> None:
    response = client.post(
        FACTORIES_URL,
        json=_factory_payload(),
        headers={CSRF_HEADER: csrf_token},
    )
    assert response.status_code == 403
    assert response.json()["detail"] == "Request origin is not allowed."


def test_patch_and_delete_require_csrf(client, create_factory) -> None:
    factory = create_factory(username="csrf_protected")
    patch = client.patch(
        f"{FACTORIES_URL}/{factory['id']}",
        json={"factory_name": "Changed"},
        headers={"Origin": TEST_ORIGIN},
    )
    assert patch.status_code == 403
    delete = client.delete(
        f"{FACTORIES_URL}/{factory['id']}", headers={"Origin": TEST_ORIGIN}
    )
    assert delete.status_code == 403


def test_cors_preflight_allows_patch_and_delete(client) -> None:
    preflight = client.options(
        FACTORIES_URL,
        headers={
            "Origin": TEST_ORIGIN,
            "Access-Control-Request-Method": "PATCH",
            "Access-Control-Request-Headers": "content-type,x-csrf-token",
        },
    )
    assert preflight.status_code == 200
    assert preflight.headers["access-control-allow-origin"] == TEST_ORIGIN
    allowed_methods = preflight.headers["access-control-allow-methods"]
    assert "PATCH" in allowed_methods
    assert "DELETE" in allowed_methods


def test_no_public_factory_or_subscription_registration(client) -> None:
    payload = _factory_payload()
    assert client.post("/api/v1/factories", json=payload).status_code == 404
    assert client.post("/api/v1/subscriptions", json={}).status_code == 404
    assert client.get("/api/v1/factories/1").status_code == 404
    assert client.get("/api/v1/subscriptions/1").status_code == 404

    assert client.get(FACTORIES_URL).status_code == 401
    assert client.post(FACTORIES_URL, json=payload).status_code == 401
    assert client.get(SUBSCRIPTIONS_URL).status_code == 401


def test_admin_factory_responses_are_not_cacheable(client, csrf_token) -> None:
    assert csrf_token
    response = client.get(FACTORIES_URL)
    assert response.status_code == 200
    assert response.headers["cache-control"] == "no-store"


def test_authenticated_admin_sees_no_secrets_in_factory_audit(
    client, create_factory, write_headers
) -> None:
    factory = create_factory(username="audit_clean")
    assert write_headers  # the account was created by the logged-in admin

    from sqlalchemy import select

    from app.models import AuditEvent

    session = client.app.state.db.session()
    try:
        events = list(
            session.scalars(
                select(AuditEvent).where(
                    AuditEvent.entity_type == "factory_account",
                    AuditEvent.entity_id == factory["id"],
                )
            )
        )
    finally:
        session.close()

    assert events
    forbidden = (STRONG_PASSWORD.lower(), "password", "token", "csrf", "$argon2")
    for event in events:
        blob = f"{event.event_type} {event.details or ''}".lower()
        for marker in forbidden:
            assert marker not in blob
