from functools import lru_cache
from pathlib import Path

from pydantic import model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

DEV_CORS_ORIGIN_REGEX = r"http://(localhost|127\.0\.0\.1)(:\d+)?"
BACKEND_DIR = Path(__file__).resolve().parents[2]


class Settings(BaseSettings):
    app_name: str = "Pharmacy Store Application API"
    app_env: str = "development"
    api_prefix: str = "/api"
    api_v1_prefix: str = "/api/v1"
    postgres_dsn: str = ""
    gemini_api_key: str = ""
    gemini_model: str = "gemini-3.8-flash"
    gemini_timeout_seconds: float = 60.0

    database_backend: str = "postgresql"
    DATABASE_URL: str = ""
    database_url: str = ""
    postgres_url: str = ""
    cors_origins: str = "*"
    # Low stock, expiry, udhaar and refill alerts raised by the server itself.
    alert_jobs_enabled: bool = True
    prescription_storage_dir: str = "data/prescriptions"

    jwt_access_secret: str = "development-only-change-this-secret-before-deploy"
    jwt_access_ttl_seconds: int = 900
    jwt_refresh_ttl_days: int = 7

    otp_ttl_minutes: int = 10
    otp_max_attempts: int = 5
    tmp_password_ttl_hours: int = 24

    seed_superadmin_identifier: str = "superadmin@medishop.local"
    seed_superadmin_password: str = ""
    seed_owner_identifier: str = "+919876512345"
    seed_owner_password: str = ""

    smtp_host: str = ""
    smtp_port: int = 587
    smtp_username: str = ""
    smtp_password: str = ""
    smtp_from_email: str = ""
    smtp_from_name: str = "MediShop"
    smtp_use_tls: bool = True
    smtp_use_ssl: bool = False
    smtp_timeout_seconds: int = 15
    email_enabled: bool = True
    app_base_url: str = "http://127.0.0.1:8000"
    support_email: str = ""

    # Module 4 OCR, NVIDIA & OpenAI Integration
    ocr_provider_order: str = "tesseract,gemini,nvidia,openai"
    tesseract_cmd: str = ""
    # Barcode lookup (PR #15): free product databases are asked only when a
    # scanned code is not in the master catalogue; results are cached.
    barcode_external_lookup: bool = True
    barcode_lookup_timeout_seconds: float = 5.0
    openai_api_key: str = ""
    openai_model: str = "gpt-4o-mini"
    openai_base_url: str = "https://api.openai.com/v1"
    nvidia_api_key: str = ""
    nvidia_model: str = "meta/llama-3.2-11b-vision-instruct"
    nvidia_base_url: str = "https://integrate.api.nvidia.com/v1"

    @property
    def effective_database_url(self) -> str:
        return self.database_url or self.DATABASE_URL or self.postgres_url or self.postgres_dsn

    @property
    def asyncpg_url(self) -> str:
        url = self.effective_database_url.strip()
        if url.startswith("postgresql+asyncpg://"):
            return "postgresql://" + url[len("postgresql+asyncpg://"):]
        if url.startswith("postgresql+psycopg://"):
            return "postgresql://" + url[len("postgresql+psycopg://"):]
        return url

    @property
    def sqlalchemy_database_url(self) -> str:
        url = self.effective_database_url.strip()
        if url.startswith("postgresql://"):
            return "postgresql+asyncpg://" + url[len("postgresql://"):]
        if url.startswith("postgres://"):
            return "postgresql+asyncpg://" + url[len("postgres://"):]
        return url

    @model_validator(mode="after")
    def validate_jwt_secret_and_sync_db(self) -> "Settings":
        resolved = self.database_url or self.DATABASE_URL or self.postgres_url or self.postgres_dsn
        if resolved:
            if not self.database_url:
                self.database_url = resolved
            if not self.DATABASE_URL:
                self.DATABASE_URL = resolved
            if not self.postgres_url:
                self.postgres_url = resolved
            if not self.postgres_dsn:
                self.postgres_dsn = self.asyncpg_url

        if len(self.jwt_access_secret.encode("utf-8")) < 32:
            raise ValueError("JWT_ACCESS_SECRET must be at least 32 bytes.")
        if self.app_env.strip().lower() in {"prod", "production"} and (
            self.jwt_access_secret
            in {
                "development-only-change-this-secret-before-deploy",
                "replace-with-a-long-random-secret",
            }
        ):
            raise ValueError("Set a unique JWT_ACCESS_SECRET before production.")
        return self

    model_config = SettingsConfigDict(
        env_file=str(BACKEND_DIR / ".env"),
        env_file_encoding="utf-8",
        extra="ignore",
        case_sensitive=False,
    )

    @property
    def parsed_cors_origins(self) -> list[str]:
        origins = [
            origin.strip()
            for origin in self.cors_origins.split(",")
            if origin.strip()
        ]
        return origins or ["*"]

    @property
    def parsed_ocr_provider_order(self) -> list[str]:
        return [p.strip().lower() for p in self.ocr_provider_order.split(",") if p.strip()]

    @property
    def is_development(self) -> bool:
        return self.app_env.strip().lower() == "development"

    @property
    def uses_postgresql(self) -> bool:
        return self.effective_database_url.strip().lower().startswith(
            ("postgresql://", "postgres://", "postgresql+asyncpg://", "postgresql+psycopg://")
        )

    @property
    def smtp_configured(self) -> bool:
        return bool(self.smtp_host.strip() and self.smtp_from_email.strip())

    @property
    def mail_enabled(self) -> bool:
        return bool(self.email_enabled and self.smtp_configured)

    @property
    def is_dev(self) -> bool:
        return self.app_env.strip().lower() in {"dev", "development"}

    @property
    def dev_cors_origin_regex(self) -> str:
        return DEV_CORS_ORIGIN_REGEX

    @property
    def normalized_database_backend(self) -> str:
        backend = self.database_backend.strip().lower()
        if backend in {"postgres", "postgresql", ""}:
            return "postgresql"
        raise ValueError("DATABASE_BACKEND must be 'postgresql'")


@lru_cache
def get_settings() -> Settings:
    return Settings()
