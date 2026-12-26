"""Helpers for Phase 4 signing, device and validation tests."""

from __future__ import annotations

import base64
from datetime import date, datetime, timedelta, timezone
from typing import Any

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from fastapi.testclient import TestClient
from sqlalchemy import select

from app.models import (
    AuditEvent,
    AuthorizedDevice,
    DeviceChallenge,
    DeviceEnrollmentToken,
    LicenseValidationRecord,
    SubscriptionPeriod,
)
from app.services.keys import GeneratedSigningKey

FACTORIES_URL = "/api/v1/admin/factories"
SUBSCRIPTIONS_URL = "/api/v1/admin/subscriptions"
ENROLL_URL = "/api/v1/devices/enroll"
CHALLENGE_URL = "/api/v1/devices/challenges"
VALIDATE_URL = "/api/v1/devices/validate"


def today() -> date:
    return datetime.now(timezone.utc).date()


DeviceKey = ec.EllipticCurvePrivateKey


def public_pem(key: DeviceKey) -> str:
    return key.public_key().public_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    ).decode("ascii")


def raw_public_point(key: DeviceKey) -> bytes:
    return key.public_key().public_bytes(
        encoding=serialization.Encoding.X962,
        format=serialization.PublicFormat.UncompressedPoint,
    )


def sign_bytes(key: DeviceKey, message: str) -> str:
    signature = key.sign(message.encode("utf-8"), ec.ECDSA(hashes.SHA256()))
    return base64.urlsafe_b64encode(signature).rstrip(b"=").decode("ascii")


class Phase4Harness:
    def __init__(
        self,
        client: TestClient,
        settings: Any,
        signing_key: GeneratedSigningKey,
        admin: Any,
        headers: dict[str, str],
    ) -> None:
        self.client = client
        self.settings = settings
        self.signing_key = signing_key
        self.admin = admin
        self.headers = headers
        self._counter = 0

    # --- API helpers -----------------------------------------------------

    def create_factory(self, **overrides: Any) -> dict:
        self._counter += 1
        payload: dict[str, Any] = {
            "username": f"p4_factory_{self._counter}",
            "factory_name": "Phase Four Factory",
            "email": f"phase4.{self._counter}@example.com",
            "owner_name": "Phase Four Owner",
            "owner_phone": "01012345678",
            "status": "active",
        }
        payload.update(overrides)
        response = self.client.post(FACTORIES_URL, json=payload, headers=self.headers)
        assert response.status_code == 201, response.text
        return response.json()

    def create_subscription(
        self,
        factory_id: int,
        *,
        starts_on: date | None = None,
        ends_on: date | None = None,
        max_devices: int = 1,
        **overrides: Any,
    ) -> dict:
        start = starts_on or today()
        end = ends_on or (start + timedelta(days=30))
        payload: dict[str, Any] = {
            "factory_account_id": factory_id,
            "starts_on": start.isoformat(),
            "ends_on": end.isoformat(),
            "max_devices": max_devices,
        }
        payload.update(overrides)
        response = self.client.post(
            SUBSCRIPTIONS_URL, json=payload, headers=self.headers
        )
        assert response.status_code == 201, response.text
        return response.json()

    def issue_token(
        self, factory_id: int, *, expires_in_minutes: int | None = None
    ) -> tuple[str, dict]:
        payload: dict[str, Any] = {}
        if expires_in_minutes is not None:
            payload["expires_in_minutes"] = expires_in_minutes
        response = self.client.post(
            f"{FACTORIES_URL}/{factory_id}/enrollment-tokens",
            json=payload,
            headers=self.headers,
        )
        assert response.status_code == 201, response.text
        body = response.json()
        assert body["token"]
        return body["token"], body

    @staticmethod
    def new_device_key() -> DeviceKey:
        return ec.generate_private_key(ec.SECP256R1())

    def enroll(
        self,
        token: str,
        key: DeviceKey,
        **overrides: Any,
    ):
        payload: dict[str, Any] = {
            "enrollment_token": token,
            "public_key_pem": public_pem(key),
            "label": "test device",
            "platform": "android",
        }
        payload.update(overrides)
        return self.client.post(ENROLL_URL, json=payload)

    def challenge(self, fingerprint: str):
        return self.client.post(
            CHALLENGE_URL, json={"device_fingerprint": fingerprint}
        )

    def validate(
        self,
        fingerprint: str,
        challenge_body: dict,
        key: DeviceKey,
        **overrides: Any,
    ):
        payload: dict[str, Any] = {
            "device_fingerprint": fingerprint,
            "challenge_id": challenge_body["challenge_id"],
            "signature": sign_bytes(key, challenge_body["message_to_sign"]),
        }
        payload.update(overrides)
        return self.client.post(VALIDATE_URL, json=payload)

    def validate_device(self, fingerprint: str, key: DeviceKey, **overrides: Any):
        challenge = self.challenge(fingerprint)
        assert challenge.status_code == 201, challenge.text
        return self.validate(fingerprint, challenge.json(), key, **overrides)

    def enroll_device(
        self, factory_id: int, *, max_devices: int = 1, **overrides: Any
    ) -> tuple[DeviceKey, dict, dict]:
        token, token_body = self.issue_token(factory_id)
        key = self.new_device_key()
        response = self.enroll(token, key, **overrides)
        assert response.status_code == 201, response.text
        return key, response.json(), token_body

    # --- Direct test-only state helpers ---------------------------------

    def session(self):
        return self.client.app.state.db.session()

    def set_subscription_dates(
        self, period_id: int, starts_on: date, ends_on: date
    ) -> None:
        session = self.session()
        try:
            period = session.get(SubscriptionPeriod, period_id)
            assert period is not None
            period.starts_on = starts_on
            period.ends_on = ends_on
            session.commit()
        finally:
            session.close()

    def set_subscription_max_devices(self, period_id: int, max_devices: int) -> None:
        session = self.session()
        try:
            period = session.get(SubscriptionPeriod, period_id)
            assert period is not None
            period.max_devices = max_devices
            session.commit()
        finally:
            session.close()

    def delete_subscription(self, period_id: int) -> None:
        session = self.session()
        try:
            period = session.get(SubscriptionPeriod, period_id)
            assert period is not None
            session.delete(period)
            session.commit()
        finally:
            session.close()

    def set_token_expiry(self, token_id: int, expires_at: datetime) -> None:
        session = self.session()
        try:
            token = session.get(DeviceEnrollmentToken, token_id)
            assert token is not None
            token.expires_at = expires_at
            session.commit()
        finally:
            session.close()

    def set_token_used(self, token_id: int, used_at: datetime) -> None:
        session = self.session()
        try:
            token = session.get(DeviceEnrollmentToken, token_id)
            assert token is not None
            token.used_at = used_at
            session.commit()
        finally:
            session.close()

    def set_challenge_expiry(self, challenge_id: str, expires_at: datetime) -> None:
        session = self.session()
        try:
            challenge = session.scalar(
                select(DeviceChallenge).where(
                    DeviceChallenge.challenge_id == challenge_id
                )
            )
            assert challenge is not None
            challenge.expires_at = expires_at
            session.commit()
        finally:
            session.close()

    def challenge_record(self, challenge_id: str) -> DeviceChallenge | None:
        session = self.session()
        try:
            return session.scalar(
                select(DeviceChallenge).where(
                    DeviceChallenge.challenge_id == challenge_id
                )
            )
        finally:
            session.close()

    def device(self, fingerprint: str) -> AuthorizedDevice | None:
        session = self.session()
        try:
            return session.scalar(
                select(AuthorizedDevice).where(
                    AuthorizedDevice.device_identifier == fingerprint
                )
            )
        finally:
            session.close()

    def validation_records(self) -> list[LicenseValidationRecord]:
        session = self.session()
        try:
            return list(
                session.scalars(
                    select(LicenseValidationRecord).order_by(
                        LicenseValidationRecord.id
                    )
                )
            )
        finally:
            session.close()

    def audit_events(self) -> list[AuditEvent]:
        session = self.session()
        try:
            return list(session.scalars(select(AuditEvent).order_by(AuditEvent.id)))
        finally:
            session.close()

    def set_factory_status(self, factory_id: int, status: str) -> None:
        from app.models import FactoryAccount

        session = self.session()
        try:
            factory = session.get(FactoryAccount, factory_id)
            assert factory is not None
            factory.status = status
            session.commit()
        finally:
            session.close()
