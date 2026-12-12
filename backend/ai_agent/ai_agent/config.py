"""Settings: everything comes from the environment (.env locally, task env in AWS)."""
from __future__ import annotations

from functools import lru_cache
from typing import Literal, Self

from pydantic import Field, SecretStr, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    env: Literal["local", "staging", "prod"] = "local"
    log_level: str = "INFO"
    role: Literal["gateway", "worker"] = "gateway"
    dictation_enabled: bool = False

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
    # Resource name of a Gemini context cache. Empty leaves Gemini messages unchanged.
    gemini_context_cache: str = ""
    model_registry_path: str = "ai_agent/llm/models.yaml"

    langfuse_host: str | None = None
    langfuse_public_key: str | None = None
    langfuse_secret_key: str | None = None

    # Shared host fence used by the staging deployment before replacing services.
    staging_admission_lock: str = ""
    worker_heartbeat_file: str = ""
    apigw_management_url: str = ""
    apigw_bridge_secret: SecretStr = SecretStr("")

    # protocol / limits
    ws_token_recheck_seconds: int = 300
    command_timeout_seconds: float = 30.0
    query_timeout_seconds: float = 20.0
    job_timeout_seconds: float = 600.0
    job_streams: dict[str, str] = Field(default_factory=lambda: {"agent": "jobs:agent"})
    stream_claim_idle_ms: int = 60_000
    # Must match the embedding_model written by `python -m ai_agent.docs.ingest`.
    doc_embedding_model: str = "openai:text-embedding-3-small"
    doc_min_similarity: float = Field(default=0.25, ge=0, le=1)
    example_embedding_model: str = "lexical-v1"
    pattern_embedding_model: str = "lexical-v1"
    composer_provider: Literal["llm", "rules", "midi_llm", "hybrid", "direct_midi"] = "llm"
    composer_midi_llm_enabled: bool = False
    composer_joint_core_enabled: bool = False
    composer_whole_song_peak_enabled: bool = False
    composer_harmonic_refinement_enabled: bool = False
    composer_whole_song_peak_candidates: int = Field(default=2, ge=1, le=2)
    composer_whole_song_render_seconds: float = Field(default=45, ge=5, le=90)
    composer_whole_song_refinement_seconds: float = Field(default=155, ge=20, le=300)
    composer_midi_llm_endpoint: str = "http://127.0.0.1:8788"
    composer_midi_llm_token: SecretStr = SecretStr("")
    composer_midi_llm_timeout: float = Field(default=45, ge=1, le=120)
    composer_request_timeout: float = Field(default=60, ge=1, le=180)
    composer_midi_llm_programs: dict[str, str] = Field(default_factory=dict)
    skill_token_budget: int = 2000
    # The agent thread keeps tool calls and their results.
    agent_history_tokens: int = 12000
    agent_standard_rounds: int = Field(default=8, ge=2, le=24)
    agent_production_rounds: int = Field(default=18, ge=4, le=40)
    agent_tool_operations: int = Field(default=64, ge=8, le=128)
    agent_budget_usd: float = Field(default=0.50, gt=0, le=10)
    agent_token_budget: int = Field(default=100_000, ge=10_000, le=500_000)
    agent_turn_timeout_seconds: float = Field(default=180, gt=0, le=3600)
    agent_production_timeout_seconds: float = Field(default=600, gt=0, le=3600)
    # Chat content and run history follow the App API retention default.
    retention_days: int = 90
    # Comma-separated emails allowed to edit limits, grants, and runtime outside local dev.
    admin_editor_emails: str = ""

    @property
    def is_local(self) -> bool:
        return self.env == "local"

    @model_validator(mode="after")
    def default_to_direct_midi_locally(self) -> Self:
        if self.is_local and "composer_provider" not in self.model_fields_set:
            self.composer_provider = "direct_midi"
        if self.is_local and "composer_whole_song_peak_enabled" not in self.model_fields_set:
            self.composer_whole_song_peak_enabled = True
        return self


@lru_cache
def get_settings() -> Settings:
    return Settings()
