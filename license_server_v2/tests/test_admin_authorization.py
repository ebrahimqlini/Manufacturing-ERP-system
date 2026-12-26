"""Authorization dependency tests."""

from __future__ import annotations

from types import SimpleNamespace

import pytest
from fastapi import HTTPException

from app.security.dependencies import require_active_admin, require_role
from tests.auth_helpers import CHANGE_PASSWORD_URL, LOGOUT_URL, ME_URL


def test_protected_routes_reject_unauthenticated_requests(client) -> None:
    assert client.get(ME_URL).status_code == 401
    assert client.post(LOGOUT_URL).status_code == 401
    assert (
        client.post(
            CHANGE_PASSWORD_URL,
            json={"current_password": "x", "new_password": "y"},
        ).status_code
        == 401
    )


def test_require_role_allows_the_expected_role(admin) -> None:
    dependency = require_role("admin")
    resolved = dependency(admin=admin)
    assert resolved.id == admin.id


def test_require_role_denies_other_roles() -> None:
    dependency = require_role("admin")
    with pytest.raises(HTTPException) as excinfo:
        dependency(admin=SimpleNamespace(role="viewer", is_active=True))
    assert excinfo.value.status_code == 403


def test_require_active_admin_denies_disabled_accounts() -> None:
    with pytest.raises(HTTPException) as excinfo:
        require_active_admin(admin=SimpleNamespace(role="admin", is_active=False))
    assert excinfo.value.status_code == 403
