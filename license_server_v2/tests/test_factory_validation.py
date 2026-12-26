"""Factory registration validation: usernames, names, email and phone."""

from __future__ import annotations

import pytest

FACTORIES_URL = "/api/v1/admin/factories"


def _payload(**overrides: object) -> dict[str, object]:
    data: dict[str, object] = {
        "username": "demo_factory",
        "factory_name": "مصنع تجريبي",
        "email": "demo.factory@example.com",
        "owner_name": "أحمد محمد",
        "owner_phone": "01012345678",
    }
    data.update(overrides)
    return data


def _create(client, headers, **overrides: object):
    return client.post(FACTORIES_URL, json=_payload(**overrides), headers=headers)


def test_valid_arabic_payload_is_accepted(client, write_headers) -> None:
    response = _create(client, write_headers)
    assert response.status_code == 201, response.text
    body = response.json()
    assert body["factory_name"] == "مصنع تجريبي"
    assert body["owner_name"] == "أحمد محمد"
    assert body["owner_phone"] == "01012345678"
    assert body["email"] == "demo.factory@example.com"


def test_valid_english_payload_is_accepted(client, write_headers) -> None:
    response = _create(
        client,
        write_headers,
        factory_name="Acme Factory",
        owner_name="Ahmed Mohamed",
    )
    assert response.status_code == 201, response.text


@pytest.mark.parametrize("prefix", ["010", "011", "012", "015"])
def test_every_valid_mobile_prefix_is_accepted(client, write_headers, prefix) -> None:
    response = _create(
        client,
        write_headers,
        username=f"factory_{prefix}",
        email=f"{prefix}@example.com",
        owner_phone=f"{prefix}12345678",
    )
    assert response.status_code == 201, response.text


@pytest.mark.parametrize(
    "phone",
    [
        "0101234567",      # 10 digits
        "010123456789",    # 12 digits
        "01312345678",     # invalid prefix
        "0121234567a",     # letters
        "010 123 4567",    # spaces
        "010-1234-567",    # symbols
        "",
    ],
)
def test_invalid_phone_is_rejected(client, write_headers, phone) -> None:
    assert _create(client, write_headers, owner_phone=phone).status_code == 422


@pytest.mark.parametrize(
    ("field", "value"),
    [
        ("factory_name", "Factory 1"),
        ("owner_name", "Ahmed 1"),
        ("factory_name", "Factory@Home"),
        ("owner_name", "Ahmed@Ali"),
        ("owner_name", "Ahmed_Ali"),
        ("factory_name", "123"),
    ],
)
def test_names_with_digits_or_symbols_are_rejected(
    client, write_headers, field, value
) -> None:
    assert _create(client, write_headers, **{field: value}).status_code == 422


def test_owner_name_accepts_an_apostrophe(client, write_headers) -> None:
    response = _create(client, write_headers, owner_name="Ahmed O'Neil")
    assert response.status_code == 201, response.text
    assert response.json()["owner_name"] == "Ahmed O'Neil"


@pytest.mark.parametrize(
    "email",
    ["user@", "user.com", "@gmail.com", "", "two words@example.com"],
)
def test_invalid_email_is_rejected(client, write_headers, email) -> None:
    assert _create(client, write_headers, email=email).status_code == 422


@pytest.mark.parametrize("field", ["email", "owner_name", "owner_phone"])
def test_missing_required_fields_are_rejected(client, write_headers, field) -> None:
    data = _payload()
    del data[field]
    response = client.post(FACTORIES_URL, json=data, headers=write_headers)
    assert response.status_code == 422


@pytest.mark.parametrize(
    "username",
    ["bad name", "bad-name", "bad.name", "مصنع", "bad!", "ab"],
)
def test_username_rejects_disallowed_characters(client, write_headers, username) -> None:
    assert _create(client, write_headers, username=username).status_code == 422


def test_duplicate_username_is_rejected(client, write_headers) -> None:
    first = _create(client, write_headers)
    assert first.status_code == 201, first.text
    second = _create(client, write_headers, email="other@example.com")
    assert second.status_code == 409


def test_api_bypass_with_invalid_data_is_rejected(client, write_headers) -> None:
    """No frontend involved: invalid values sent straight to the API."""
    response = client.post(
        FACTORIES_URL,
        json={
            "username": "bad name",
            "factory_name": "Factory 1",
            "email": "user@",
            "owner_name": "Ahmed 1",
            "owner_phone": "013",
        },
        headers=write_headers,
    )
    assert response.status_code == 422
    listed = client.get(FACTORIES_URL, headers=write_headers).json()
    assert listed["total"] == 0
