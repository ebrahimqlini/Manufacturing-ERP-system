"""Phase 4 lease date/grace/selection unit tests."""

from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
from types import SimpleNamespace

from app.services.business_time import cairo_midnight_as_utc
from app.services.leases import (
    GRACE_PERIOD_DAYS,
    OFFLINE_LEASE_DAYS,
    build_lease_payload,
    evaluate_subscription_periods,
    lease_expiration,
    subscription_grace_ends_at,
)


def _period(
    id: int,
    starts_on: date,
    ends_on: date,
    *,
    status: str = "active",
    max_devices: int = 1,
):
    return SimpleNamespace(
        id=id,
        starts_on=starts_on,
        ends_on=ends_on,
        status=status,
        max_devices=max_devices,
    )


def _at(year: int, month: int, day: int, hour: int = 12) -> datetime:
    return datetime(year, month, day, hour, tzinfo=timezone.utc)


def test_grace_period_is_three_full_days_after_the_inclusive_end_date() -> None:
    # Grace is three Cairo calendar days after the inclusive end date.
    assert subscription_grace_ends_at(date(2026, 12, 12)) == cairo_midnight_as_utc(
        date(2026, 12, 16)
    )
    assert GRACE_PERIOD_DAYS == 3
    assert OFFLINE_LEASE_DAYS == 14


def test_active_period_allows_a_new_lease() -> None:
    period = _period(1, date(2026, 1, 1), date(2026, 1, 31))
    eligibility = evaluate_subscription_periods([period], now=_at(2026, 1, 15))
    assert eligibility.state == "active"
    assert eligibility.allows_new_lease is True
    assert eligibility.period is period


def test_future_period_is_not_active_before_its_start_date() -> None:
    period = _period(1, date(2026, 1, 5), date(2026, 1, 31))
    # 21:00 UTC is 23:00 in Cairo on January 4, still before the start date.
    eligibility = evaluate_subscription_periods([period], now=_at(2026, 1, 4, 21))
    assert eligibility.state == "future"
    assert eligibility.reason == "subscription_not_started"
    assert eligibility.allows_new_lease is False


def test_start_date_is_inclusive() -> None:
    period = _period(1, date(2026, 1, 5), date(2026, 1, 31))
    eligibility = evaluate_subscription_periods([period], now=_at(2026, 1, 5, 0))
    assert eligibility.state == "active"


def test_expired_period_is_allowed_inside_grace() -> None:
    period = _period(1, date(2026, 1, 1), date(2026, 1, 8))
    eligibility = evaluate_subscription_periods([period], now=_at(2026, 1, 10))
    assert eligibility.state == "grace"
    assert eligibility.reason == "grace_period"
    assert eligibility.allows_new_lease is True


def test_exact_grace_boundary_is_expired() -> None:
    period = _period(1, date(2026, 1, 1), date(2026, 1, 8))
    # Grace ends 2026-01-12T00:00:00Z; exactly then it is no longer valid.
    eligibility = evaluate_subscription_periods(
        [period], now=datetime(2026, 1, 12, 0, 0, tzinfo=timezone.utc)
    )
    assert eligibility.state == "expired"
    assert eligibility.allows_new_lease is False


def test_cancelled_periods_are_never_eligible() -> None:
    period = _period(1, date(2026, 1, 1), date(2026, 1, 31), status="cancelled")
    eligibility = evaluate_subscription_periods([period], now=_at(2026, 1, 15))
    assert eligibility.state == "cancelled"
    assert eligibility.reason == "subscription_cancelled"
    assert eligibility.allows_new_lease is False


def test_no_periods_means_no_subscription() -> None:
    eligibility = evaluate_subscription_periods([], now=_at(2026, 1, 15))
    assert eligibility.state == "none"
    assert eligibility.reason == "no_subscription"


def test_active_period_wins_over_overlapping_expired_and_future_periods() -> None:
    expired = _period(1, date(2025, 11, 1), date(2025, 12, 1))
    active = _period(2, date(2026, 1, 1), date(2026, 1, 31))
    future = _period(3, date(2026, 3, 1), date(2026, 3, 31))
    eligibility = evaluate_subscription_periods(
        [future, expired, active], now=_at(2026, 1, 15)
    )
    assert eligibility.state == "active"
    assert eligibility.period.id == 2


def test_latest_grace_period_wins_when_several_expired_periods_exist() -> None:
    older = _period(1, date(2025, 12, 1), date(2025, 12, 10))
    latest = _period(2, date(2025, 12, 20), date(2025, 12, 30))
    eligibility = evaluate_subscription_periods(
        [older, latest], now=_at(2026, 1, 1)
    )
    # Both are inside grace except the older one; the latest picks the window.
    assert eligibility.state == "grace"
    assert eligibility.period.id == 2


def test_lease_expiration_uses_fourteen_days_when_grace_is_far_away() -> None:
    period = _period(1, date(2026, 1, 1), date(2026, 6, 1))
    validated_at = _at(2026, 1, 15)
    expires = lease_expiration(period, validated_at)
    assert expires == validated_at + timedelta(days=14)


def test_lease_expiration_uses_grace_end_when_it_is_earlier() -> None:
    period = _period(1, date(2026, 1, 1), date(2026, 1, 20))
    validated_at = _at(2026, 1, 15)
    expires = lease_expiration(period, validated_at)
    assert expires == subscription_grace_ends_at(date(2026, 1, 20))
    assert expires < validated_at + timedelta(days=14)


def test_lease_expiration_never_exceeds_fourteen_days_from_validation() -> None:
    period = _period(1, date(2026, 1, 1), date(2027, 12, 31))
    validated_at = _at(2026, 1, 15)
    expires = lease_expiration(period, validated_at)
    assert expires <= validated_at + timedelta(days=14)


def test_build_payload_uses_immutable_username_and_inclusive_dates() -> None:
    factory = SimpleNamespace(id=7, username="acme", account_code="ACME")
    period = _period(9, date(2026, 1, 1), date(2026, 1, 31))
    validated_at = _at(2026, 1, 15)
    payload = build_lease_payload(
        issuer="test-issuer",
        key_id="ed25519:abc",
        factory=factory,
        period=period,
        device_fingerprint="sha256:def",
        validated_at=validated_at,
        lease_expires_at=validated_at + timedelta(days=14),
    )
    assert payload["schema_version"] == 1
    assert payload["issuer"] == "test-issuer"
    assert payload["kid"] == "ed25519:abc"
    assert payload["factory_account_id"] == 7
    assert payload["factory_username"] == "acme"
    assert payload["subscription_period_id"] == 9
    assert payload["subscription_starts_on"] == "2026-01-01"
    assert payload["subscription_ends_on"] == "2026-01-31"
    assert payload["grace_ends_at"] == cairo_midnight_as_utc(
        date(2026, 2, 4)
    ).strftime("%Y-%m-%dT%H:%M:%SZ")
    assert payload["issued_at"] == "2026-01-15T12:00:00Z"
    assert payload["validated_at"] == payload["issued_at"]
