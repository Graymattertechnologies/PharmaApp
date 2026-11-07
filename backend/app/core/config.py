from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict

DEV_CORS_ORIGIN_REGEX = r"http://(localhost|127\.0\.0\.1)(:\d+)?"


class Settings(BaseSettings):
    app_name: str = "Pharmacy Store Application API"
    app_env: str = "development"
    api_v1_prefix: str = "/api/v1"
    database_backend: str = "postgresql"
    database_url: str = ""
    mongodb_url: str = ""
    mongodb_database: str = "pharmacy_store_dev"
    cors_origins: str = "http://localhost:3000,http://localhost:5173,http://localhost:8081"
    prescription_storage_dir: str = "data/prescriptions"

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    @property
    def parsed_cors_origins(self) -> list[str]:
        return [origin.strip() for origin in self.cors_origins.split(",") if origin.strip()]

    @property
    def is_dev(self) -> bool:
        return self.app_env.strip().lower() in {"dev", "development"}

    @property
    def dev_cors_origin_regex(self) -> str:
        return DEV_CORS_ORIGIN_REGEX

    @property
    def normalized_database_backend(self) -> str:
        backend = self.database_backend.strip().lower()
        if backend in {"postgres", "postgresql"}:
            return "postgresql"
        if backend in {"mongo", "mongodb"}:
            return "mongodb"
        raise ValueError("DATABASE_BACKEND must be 'mongodb' or 'postgresql'")


@lru_cache
def get_settings() -> Settings:
    return Settings()
