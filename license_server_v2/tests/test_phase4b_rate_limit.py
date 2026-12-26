"""Phase 4B database-backed public endpoint rate limiting."""

from __future__ import annotations

from datetime import timedelta

import pytest
from fastapi import HTTPException, status
from fastapi.testclient import TestClient
from sqlalchemy import func, select

from app.main import create_app
from app.models import PublicEndpointRateLimit, utcnow
from app.services.device_rate_limit import (
    CHALLENGE_ENDPOINT,
    ENROLL_ENDPOINT,
    VALIDATE_ENDPOINT,
    enforce_device_rate_limit,
    window_start_for,
)
from tests.phase4_helpers import ENROLL_URL, public_pem


def _request(host: str = "testclient"):
    from starlette.requests import Request

    return Request(
        {
            "type": "http",
            "http_version": "1.1",
            "method": "POST",
            "scheme": "http",
            "path": "/",
            "raw_path": b"/",
            "query_string": b"",
            "headers": [],
            "client": (host, 12345),
            "server": ("testserver", 80),
        }
    )


def _rows(phase4) -> list[PublicEndpointRateLimit]:
    session = phase4.session()
    try:
        return list(
            session.scalars(
                select(PublicEndpointRateLimit).order_by(PublicEndpointRateLimit.id)
            )
        )
    finally:
        session.close()


def _active_factory(phase4, *, max_devices: int = 3) -> dict:
    factory = phase4.create_factory()
    phase4.create_subscription(factory["id"], max_devices=max_devices)
    return factory


def test_enrollment_endpoint_is_rate_limited_with_retry_after(phase4) -> None:
    factory = _active_factory(phase4)
    phase4.settings.device_enroll_rate_limit = 2
    payloads = []
    for _ in range(2):
        token, _ = phase4.issue_token(factory["id"])
        payloads.append(
            {
                "enrollment_token": token,
                "public_key_pem": public_pem(phase4.new_device_key()),
            }
        )

    first = phase4.client.post(ENROLL_URL, json=payloads[0])
    second = phase4.client.post(ENROLL_URL, json=payloads[1])
    assert first.status_code == 201, first.text
    assert second.status_code == 201, second.text

    rejected = phase4.client.post(
        ENROLL_URL,
        json={
            "enrollment_token": "invalid",
            "public_key_pem": public_pem(phase4.new_device_key()),
        },
    )
    assert rejected.status_code == status.HTTP_429_TOO_MANY_REQUESTS
    assert rejected.json()["detail"]["reason"] == "rate_limited"
    assert rejected.headers["Retry-After"] == str(
        phase4.settings.device_rate_limit_window_seconds
    )

    rows = _rows(phase4)
    assert len(rows) == 1
    assert rows[0].endpoint == ENROLL_ENDPOINT
    assert rows[0].count == 3
    # No request body, token or key material is retained in the counter.
    assert "enrollment_token" not in (rows[0].source + rows[0].endpoint)


def test_limits_are_independent_per_endpoint_and_source(phase4) -> None:
    factory = _active_factory(phase4)
    _, device, _ = phase4.enroll_device(factory["id"])
    # enroll_device above already consumed one slot for this source.
    phase4.settings.device_enroll_rate_limit = 2
    phase4.settings.device_challenge_rate_limit = 5

    token, _ = phase4.issue_token(factory["id"])
    valid = {
        "enrollment_token": token,
        "public_key_pem": public_pem(phase4.new_device_key()),
    }
    assert phase4.client.post(ENROLL_URL, json=valid).status_code == 201
    assert phase4.client.post(ENROLL_URL, json=valid).status_code == 429

    # Exhausting enroll does not throttle challenges for the same source.
    for _ in range(3):
        assert phase4.challenge(device["device_fingerprint"]).status_code == 201

    # Separate sources have separate counters.
    session = phase4.client.app.state.db.session()
    try:
        now = utcnow()
        for _ in range(2):
            enforce_device_rate_limit(
                session,
                _request("198.51.100.7"),
                endpoint=CHALLENGE_ENDPOINT,
                limit=2,
                settings=phase4.settings,
                now=now,
            )
        with pytest.raises(HTTPException) as raised:
            enforce_device_rate_limit(
                session,
                _request("198.51.100.7"),
                endpoint=CHALLENGE_ENDPOINT,
                limit=2,
                settings=phase4.settings,
                now=now,
            )
        assert raised.value.status_code == 429
        # A different source is unaffected.
        enforce_device_rate_limit(
            session,
            _request("198.51.100.8"),
            endpoint=CHALLENGE_ENDPOINT,
            limit=2,
            settings=phase4.settings,
            now=now,
        )
    finally:
        session.close()


def test_invalid_requests_still_consume_the_budget(phase4) -> None:
    phase4.settings.device_enroll_rate_limit = 1
    invalid = phase4.client.post(
        ENROLL_URL,
        json={
            "enrollment_token": "nope",
            "public_key_pem": public_pem(phase4.new_device_key()),
        },
    )
    assert invalid.status_code == 401, invalid.text
    second = phase4.client.post(
        ENROLL_URL,
        json={
            "enrollment_token": "nope",
            "public_key_pem": public_pem(phase4.new_device_key()),
        },
    )
    assert second.status_code == 429


def test_window_rollover_resets_the_counter_and_cleans_old_windows(phase4) -> None:
    factory = _active_factory(phase4)
    phase4.settings.device_enroll_rate_limit = 1
    token, _ = phase4.issue_token(factory["id"])
    first = phase4.client.post(
        ENROLL_URL,
        json={
            "enrollment_token": token,
            "public_key_pem": public_pem(phase4.new_device_key()),
        },
    )
    assert first.status_code == 201, first.text
    assert phase4.client.post(
        ENROLL_URL,
        json={
            "enrollment_token": "nope",
            "public_key_pem": public_pem(phase4.new_device_key()),
        },
    ).status_code == 429

    # Age the current window beyond the retention horizon. The next request
    # starts a fresh window and deletes the stale row.
    session = phase4.session()
    try:
        row = session.scalars(select(PublicEndpointRateLimit)).one()
        row.window_start = utcnow() - timedelta(hours=2)
        session.commit()
    finally:
        session.close()

    token, _ = phase4.issue_token(factory["id"])
    after = phase4.client.post(
        ENROLL_URL,
        json={
            "enrollment_token": token,
            "public_key_pem": public_pem(phase4.new_device_key()),
        },
    )
    assert after.status_code == 201, after.text
    rows = _rows(phase4)
    assert len(rows) == 1
    assert rows[0].count == 1


def test_counters_survive_an_application_restart(phase4) -> None:
    factory = _active_factory(phase4)
    phase4.settings.device_enroll_rate_limit = 2
    token, _ = phase4.issue_token(factory["id"])
    first = phase4.client.post(
        ENROLL_URL,
        json={
            "enrollment_token": token,
            "public_key_pem": public_pem(phase4.new_device_key()),
        },
    )
    assert first.status_code == 201, first.text
    invalid = {
        "enrollment_token": "nope",
        "public_key_pem": public_pem(phase4.new_device_key()),
    }
    assert phase4.client.post(ENROLL_URL, json=invalid).status_code == 401
    assert phase4.client.post(ENROLL_URL, json=invalid).status_code == 429

    restarted = create_app(phase4.settings)
    try:
        with TestClient(restarted) as restarted_client:
            response = restarted_client.post(
                ENROLL_URL,
                json={
                    "enrollment_token": "nope",
                    "public_key_pem": public_pem(phase4.new_device_key()),
                },
            )
        assert response.status_code == 429, response.text
    finally:
        restarted.state.db.dispose()


def test_validate_endpoint_is_rate_limited(phase4) -> None:
    phase4.settings.device_validate_rate_limit = 1
    unknown = "sha256:" + "a" * 64
    payload = {
        "device_fingerprint": unknown,
        "challenge_id": "missing",
        "signature": "missing",
    }
    assert phase4.client.post(
        "/api/v1/devices/validate", json=payload
    ).status_code == 401
    limited = phase4.client.post("/api/v1/devices/validate", json=payload)
    assert limited.status_code == 429
    assert limited.json()["detail"]["reason"] == "rate_limited"


def test_window_start_is_stable_within_a_window() -> None:
    anchor = window_start_for(utcnow().replace(microsecond=0), 60)
    first = window_start_for(anchor, 60)
    second = window_start_for(anchor + timedelta(seconds=59), 60)
    third = window_start_for(anchor + timedelta(seconds=60), 60)
    assert first == second
    assert third > second
    assert int(first.timestamp()) % 60 == 0


def test_endpoint_labels_are_distinct() -> None:
    assert len({ENROLL_ENDPOINT, CHALLENGE_ENDPOINT, VALIDATE_ENDPOINT}) == 3
    assert all(len(value) <= 32 for value in (
        ENROLL_ENDPOINT,
        CHALLENGE_ENDPOINT,
        VALIDATE_ENDPOINT,
    ))


def test_rate_limit_table_is_scoped_to_this_server_database(phase4) -> None:
    session = phase4.session()
    try:
        count = session.scalar(
            select(func.count()).select_from(PublicEndpointRateLimit)
        )
    finally:
        session.close()
    assert count == 0
