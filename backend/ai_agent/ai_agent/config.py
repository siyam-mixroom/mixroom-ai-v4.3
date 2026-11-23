"""Settings: everything comes from the environment (.env locally, task env in AWS)."""
from __future__ import annotations

from functools import lru_cache
from typing import Literal

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    env: Literal["local", "staging", "prod"] = "local"
    log_level: str = "INFO"
    role: Literal["gateway", "worker"] = "gateway"

    database_url: str = "postgresql+asyncpg://ai:ai@localhost:5432/ai_agent"
    database_url_sync: str = "postgresql://ai:ai@localhost:5432/ai_agent"
    redis_url: str = "redis://localhost:6379/0"
    s3_endpoint: str | None = None
    s3_bucket: str = "ai-agent-dev"
    s3_access_key: str | None = None
    s3_secret_key: str | None = None
    aws_region: str = "ap-northeast-2"

    app_auth_secret: str = Field(default="dev-app-auth-secret-change-me")
    app_auth_issuer: str = "mixroom-native-auth"
    app_auth_audience: str = "mixroom-app"
    session_store: Literal["static", "dynamo"] = "static"
    auth_accounts_table: str = ""
    auth_sessions_table: str = ""
    entitlements_base_url: str = ""

    anthropic_api_key: str | None = None
    openai_api_key: str | None = None
    google_api_key: str | None = None
    model_registry_path: str = "ai_agent/llm/models.yaml"

    langfuse_host: str | None = None
    langfuse_public_key: str | None = None
    langfuse_secret_key: str | None = None

    # protocol / limits
    ws_token_recheck_seconds: int = 300
    command_timeout_seconds: float = 30.0
    query_timeout_seconds: float = 20.0
    job_timeout_seconds: float = 600.0
    job_streams: dict[str, str] = Field(default_factory=lambda: {"conversation": "jobs:chat", "quick_action": "jobs:quick", "goal": "jobs:goal"})
    stream_claim_idle_ms: int = 60_000

    @property
    def is_local(self) -> bool:
        return self.env == "local"


@lru_cache
def get_settings() -> Settings:
    return Settings()
