"""Password hashing and policy tests."""

from __future__ import annotations

import pytest

from app.security.passwords import (
    MAX_PASSWORD_LENGTH,
    MIN_PASSWORD_LENGTH,
    PasswordPolicyError,
    hash_password,
    validate_password_strength,
    verify_against_dummy,
    verify_password,
)
from tests.auth_helpers import STRONG_PASSWORD


def test_argon2id_hash_is_used() -> None:
    digest = hash_password(STRONG_PASSWORD)
    assert digest.startswith("$argon2id$")
    assert "m=65536,t=3,p=4" in digest
    assert digest != STRONG_PASSWORD
    assert STRONG_PASSWORD not in digest


def test_correct_and_incorrect_passwords() -> None:
    digest = hash_password(STRONG_PASSWORD)
    assert verify_password(digest, STRONG_PASSWORD) is True
    assert verify_password(digest, STRONG_PASSWORD + "x") is False


def test_missing_or_malformed_hash_fails_closed() -> None:
    assert verify_password(None, STRONG_PASSWORD) is False
    assert verify_password("", STRONG_PASSWORD) is False
    assert verify_password("not-a-hash", STRONG_PASSWORD) is False


def test_dummy_verification_does_not_raise() -> None:
    verify_against_dummy("anything")


@pytest.mark.parametrize(
    "password",
    [
        "",
        "short",
        "a1" * (MIN_PASSWORD_LENGTH // 2 - 1),
    ],
)
def test_short_passwords_are_rejected(password: str) -> None:
    with pytest.raises(PasswordPolicyError):
        validate_password_strength(password)


def test_overlong_password_is_rejected() -> None:
    with pytest.raises(PasswordPolicyError):
        validate_password_strength("A1" + "x" * MAX_PASSWORD_LENGTH)


def test_password_requires_letter_and_digit() -> None:
    with pytest.raises(PasswordPolicyError):
        validate_password_strength("OnlyLettersHereNoDigits")
    with pytest.raises(PasswordPolicyError):
        validate_password_strength("1234567890123456")


def test_password_must_not_contain_username() -> None:
    with pytest.raises(PasswordPolicyError):
        validate_password_strength("Platformadmin12345", "platformadmin")


def test_strong_password_is_accepted() -> None:
    validate_password_strength(STRONG_PASSWORD, "platformadmin")
