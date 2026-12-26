"""Egypt business-date rules for subscription eligibility."""

from __future__ import annotations

from datetime import date, datetime, timedelta, timezone

from app.models import SubscriptionPeriod
from app.services.business_time import (
    business_today,
    cairo_midnight_as_utc,
    cairo_now,
)
from app.services.leases import (
    evaluate_subscription_periods,
    format_utc,
    subscription_grace_ends_at,
)
from app.services.subscriptions import (
    derive_subscription_status,
    effective_subscription_status,
)


def _utc(year: int, month: int, day: int, hour: int = 0, minute: int = 0):
    return datetime(year, month, day, hour, minute, tzinfo=timezone.utc)


def _period(starts: date, ends: date, *, factory: int = 1, status: str = "active"):
    return SubscriptionPeriod(
        factory_account_id=factory,
        starts_on=starts,
        ends_on=ends,
        max_devices=1,
        status=status,
    )


def test_cairo_18_december_0030_is_still_17_december_in_utc() -> None:
    now = _utc(2026, 12, 17, 22, 30)  # 18 Dec 00:30 in Cairo
    assert business_today(now) == date(2026, 12, 18)

    eligibility = evaluate_subscription_periods(
        [_period(date(2026, 12, 18), date(2026, 12, 19))], now=now
    )
    assert eligibility.state == "active"
    assert eligibility.allows_new_lease is True


def test_cairo_17_december_2359_keeps_a_18_december_period_scheduled() -> None:
    now = _utc(2026, 12, 17, 21, 59)  # 17 Dec 23:59 in Cairo
    assert business_today(now) == date(2026, 12, 17)

    eligibility = evaluate_subscription_periods(
        [_period(date(2026, 12, 18), date(2026, 12, 19))], now=now
    )
    assert eligibility.state == "future"
    assert eligibility.reason == "subscription_not_started"
    assert eligibility.allows_new_lease is False


def test_cairo_19_december_end_date_is_inclusive() -> None:
    now = _utc(2026, 12, 18, 22, 30)  # 19 Dec 00:30 in Cairo
    eligibility = evaluate_subscription_periods(
        [_period(date(2026, 12, 1), date(2026, 12, 19))], now=now
    )
    assert eligibility.state == "active"


def test_cairo_20_december_is_no_longer_active() -> None:
    now = _utc(2026, 12, 19, 22, 30)  # 20 Dec 00:30 in Cairo
    eligibility = evaluate_subscription_periods(
        [_period(date(2026, 12, 1), date(2026, 12, 19))], now=now
    )
    assert eligibility.state == "grace"
    assert eligibility.state != "active"


def test_grace_boundary_is_exclusive() -> None:
    grace_end = subscription_grace_ends_at(date(2026, 12, 19))

    assert grace_end == cairo_midnight_as_utc(date(2026, 12, 23))
    assert grace_end == datetime(2026, 12, 22, 22, 0, tzinfo=timezone.utc)

    period = [_period(date(2026, 12, 1), date(2026, 12, 19))]
    assert evaluate_subscription_periods(
        period, now=grace_end - timedelta(seconds=1)
    ).state == "grace"
    assert evaluate_subscription_periods(period, now=grace_end).state == "expired"


def test_cairo_uses_dst_instead_of_a_fixed_offset() -> None:
    winter = cairo_now(_utc(2026, 1, 15, 12))
    summer = cairo_now(_utc(2026, 7, 15, 12))

    assert winter.utcoffset() == timedelta(hours=2)
    assert summer.utcoffset() == timedelta(hours=3)
    assert winter.utcoffset() != summer.utcoffset()


def test_lease_timestamps_stay_utc_instants() -> None:
    grace_end = subscription_grace_ends_at(date(2026, 12, 19))

    assert grace_end.tzinfo == timezone.utc
    assert format_utc(grace_end).endswith("Z")
    assert format_utc(grace_end) == "2026-12-22T22:00:00Z"


def test_every_factory_uses_the_same_time_rules() -> None:
    now = _utc(2026, 12, 17, 22, 30)
    first = evaluate_subscription_periods(
        [_period(date(2026, 12, 18), date(2026, 12, 19), factory=1)], now=now
    )
    second = evaluate_subscription_periods(
        [_period(date(2026, 12, 18), date(2026, 12, 19), factory=2)], now=now
    )
    assert first.state == second.state == "active"


def test_effective_status_default_uses_cairo_today(monkeypatch) -> None:
    monkeypatch.setattr(
        "app.services.subscriptions.business_today",
        lambda: date(2026, 12, 18),
    )
    period = _period(
        date(2026, 12, 18), date(2026, 12, 18), status="scheduled"
    )
    assert effective_subscription_status(period) == "active"
    assert (
        derive_subscription_status(date(2026, 12, 18), date(2026, 12, 18))
        == "active"
    )
