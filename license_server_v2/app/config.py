"""Environment-driven configuration.

Every value can be supplied through ``license_server_v2/.env`` or through real
environment variables prefixed with ``LICENSE_SERVER_``. No secret is ever
hard-coded in this module; the private signing key is intentionally not part of
the configuration model so it can never be read or served by this service.
"""

from __future__ import annotations

from functools import lru_cache
from pathlib import Path
from typing import Literal

from pydantic import Field, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

SERVER_ROOT = Path(__file__).resolve().parent.parent


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=SERVER_ROOT / ".env",
        env_file_encoding="utf-8",
        env_prefix="LICENSE_SERVER_",
        extra="ignore",
    )

    app_name: str = "Manufacturing ERP License Server"
    environment: str = "development"
    host: str = "127.0.0.1"
    port: int = Field(default=8443, ge=1, le=65535)

    # Independent SQLite database; never the factory application database.
    database_path: Path = Path("data/license_server.sqlite")
    sql_echo: bool = False

    # Dedicated persistent storage for uploaded APK releases, outside the ERP
    # database, factory data and any public/static web root.
    update_storage_path: Path = Path("updates")
    max_apk_upload_bytes: int = Field(default=300 * 1024 * 1024, ge=1024)

    # Public half of the signing key. When no public key is configured but a
    # private key file exists, the public key is derived from it.
    public_key_pem: str | None = None
    public_key_path: Path | None = None
    # Private signing key path. It is never served by the API. When omitted the
    # default is ``keys/license_signing_private.pem`` from the server root.
    private_key_path: Path | None = None
    key_version: str = "v1"
    # Issuer identifier embedded in every signed lease.
    issuer: str = "manufacturing-erp-license-server"

    # --- SQLite write serialization --------------------------------------
    # Time a writer waits for ``BEGIN IMMEDIATE`` before returning a controlled
    # 409 conflict. Must stay below typical reverse-proxy request timeouts.
    sqlite_busy_timeout_ms: int = Field(default=5000, ge=100, le=60000)

    # --- Device enrollment and proof-of-possession -----------------------
    enrollment_token_ttl_minutes: int = Field(default=60, ge=1, le=1440)
    challenge_ttl_seconds: int = Field(default=120, ge=1, le=3600)
    # Used/revoked/expired enrollment tokens are retained this long so admins
    # can still see recent history, then cleaned up opportunistically.
    enrollment_token_retention_days: int = Field(default=7, ge=1, le=365)

    # --- Public device endpoint abuse protection -------------------------
    # Database-backed fixed-window counters, keyed by transport peer address.
    device_rate_limit_window_seconds: int = Field(default=60, ge=1, le=3600)
    device_enroll_rate_limit: int = Field(default=20, ge=1, le=10000)
    device_challenge_rate_limit: int = Field(default=60, ge=1, le=10000)
    device_validate_rate_limit: int = Field(default=120, ge=1, le=10000)

    # --- Platform admin authentication -----------------------------------
    session_ttl_minutes: int = Field(default=480, ge=5, le=43200)
    admin_cookie_name: str = "admin_session"
    admin_cookie_path: str = "/api/v1/admin"
    cookie_secure: bool = False
    cookie_samesite: Literal["lax", "strict"] = "lax"

    # Comma-separated exact origins allowed to call state-changing endpoints.
    allowed_origins: str = "http://127.0.0.1:8443,http://localhost:8443"

    # Login throttling (persisted, survives restarts).
    login_max_attempts: int = Field(default=5, ge=1, le=100)
    login_max_attempts_per_source: int = Field(default=20, ge=1, le=1000)
    login_window_minutes: int = Field(default=15, ge=1, le=1440)
    login_lockout_minutes: int = Field(default=15, ge=1, le=1440)
    login_attempt_retention_hours: int = Field(default=24, ge=1, le=720)

    @property
    def allowed_origins_list(self) -> list[str]:
        return [origin.strip().rstrip("/") for origin in self.allowed_origins.split(",") if origin.strip()]

    @field_validator(
        "database_path",
        "public_key_path",
        "private_key_path",
        "update_storage_path",
        mode="after",
    )
    @classmethod
    def _resolve_path(cls, value: Path | None) -> Path | None:
        if value is None:
            return None
        path = value.expanduser()
        if not path.is_absolute():
            path = SERVER_ROOT / path
        return path.resolve()

    @property
    def database_url(self) -> str:
        return f"sqlite+pysqlite:///{self.database_path.as_posix()}"

    @property
    def resolved_private_key_path(self) -> Path:
        if self.private_key_path is not None:
            return self.private_key_path
        return (SERVER_ROOT / "keys" / "license_signing_private.pem").resolve()

    @property
    def resolved_public_key_path(self) -> Path | None:
        if self.public_key_path is not None:
            return self.public_key_path
        # Derive the paired public key next to the private key so an operator
        # who only points at a private key still gets a usable public endpoint.
        if self.private_key_path is not None:
            return self.private_key_path.with_name("license_signing_public.pem")
        return (SERVER_ROOT / "keys" / "license_signing_public.pem").resolve()


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    return Settings()
