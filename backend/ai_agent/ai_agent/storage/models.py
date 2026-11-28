"""SQLAlchemy models (PLAN.md §5). LangGraph's checkpoint tables are created by
langgraph-checkpoint-postgres' `setup()` in the first migration, not here.
`doc_chunks` and `faq_entries` are the milestone 4 retrieval tables.
`action_examples` and `genre_profiles` are the milestone 4b knowledge tables.
`patterns` is the milestone 7 library. Every row is Mixroom-owned, licensed, or public domain.
"""
from __future__ import annotations

import uuid
from datetime import datetime

from pgvector.sqlalchemy import Vector
from sqlalchemy import JSON, BigInteger, Boolean, DateTime, Float, ForeignKey, Index, Integer, String, Text, func
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column

EMBEDDING_DIM = 1536


def _uuid() -> str:
    return str(uuid.uuid4())


class Base(DeclarativeBase):
    pass


class TimestampMixin:
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False)


class User(TimestampMixin, Base):
    """Mirror of the App API user id; App API stays the source of truth."""
    __tablename__ = "users"
    user_id: Mapped[str] = mapped_column(String(128), primary_key=True)
    entitlement_tier: Mapped[str] = mapped_column(String(32), default="free", nullable=False)
    tier_cached_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    locale: Mapped[str] = mapped_column(String(8), default="en", nullable=False)
    last_seen_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class Device(TimestampMixin, Base):
    __tablename__ = "devices"
    device_id: Mapped[str] = mapped_column(String(128), primary_key=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.user_id"), index=True, nullable=False)
    platform: Mapped[str] = mapped_column(String(16), nullable=False)
    app_version: Mapped[str] = mapped_column(String(32), nullable=False)
    last_seen_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class CapabilityManifest(Base):
    __tablename__ = "capability_manifests"
    manifest_hash: Mapped[str] = mapped_column(String(32), primary_key=True)
    platform: Mapped[str] = mapped_column(String(16), nullable=False)
    app_version: Mapped[str] = mapped_column(String(32), nullable=False)
    manifest: Mapped[dict] = mapped_column(JSON, nullable=False)
    command_count: Mapped[int] = mapped_column(Integer, nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)


class Session(Base):
    __tablename__ = "sessions"
    session_id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.user_id"), index=True, nullable=False)
    device_id: Mapped[str | None] = mapped_column(String(128))
    project_id: Mapped[str] = mapped_column(String(128), nullable=False)
    manifest_hash: Mapped[str] = mapped_column(ForeignKey("capability_manifests.manifest_hash"), nullable=False)
    locale: Mapped[str] = mapped_column(String(8), default="en", nullable=False)
    gateway_instance: Mapped[str | None] = mapped_column(String(64))
    started_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    ended_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    last_state_digest: Mapped[str | None] = mapped_column(String(64))


class Conversation(TimestampMixin, Base):
    """Mode 1 thread; conversation_id doubles as the LangGraph thread_id."""
    __tablename__ = "conversations"
    conversation_id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.user_id"), index=True, nullable=False)
    project_id: Mapped[str] = mapped_column(String(128), nullable=False)
    title: Mapped[str | None] = mapped_column(String(120))
    last_active_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)


class Run(TimestampMixin, Base):
    """One agent run (any mode). run_id doubles as the LangGraph thread_id for Modes 2 and 3."""
    __tablename__ = "runs"
    run_id: Mapped[str] = mapped_column(String(36), primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.user_id"), index=True, nullable=False)
    session_id: Mapped[str | None] = mapped_column(String(36), index=True)
    project_id: Mapped[str] = mapped_column(String(128), nullable=False)
    conversation_id: Mapped[str | None] = mapped_column(String(36), index=True)
    mode: Mapped[str] = mapped_column(String(16), nullable=False)
    status: Mapped[str] = mapped_column(String(16), default="queued", nullable=False, index=True)
    current_node: Mapped[str | None] = mapped_column(String(64))
    user_text: Mapped[str] = mapped_column(Text, nullable=False)
    message_id: Mapped[str | None] = mapped_column(String(128))
    request_payload: Mapped[dict | None] = mapped_column(JSON)
    auth_session_id: Mapped[str | None] = mapped_column(String(128))
    device_id: Mapped[str | None] = mapped_column(String(128))
    terminal_frame: Mapped[dict | None] = mapped_column(JSON)
    task_plan: Mapped[dict | None] = mapped_column(JSON)
    steering: Mapped[dict | None] = mapped_column(JSON)
    pending_question_id: Mapped[str | None] = mapped_column(String(128))
    worker_lease: Mapped[str | None] = mapped_column(String(64))
    summary: Mapped[str | None] = mapped_column(Text)
    error: Mapped[dict | None] = mapped_column(JSON)
    input_tokens: Mapped[int] = mapped_column(BigInteger, default=0, nullable=False)
    output_tokens: Mapped[int] = mapped_column(BigInteger, default=0, nullable=False)
    cached_tokens: Mapped[int] = mapped_column(BigInteger, default=0, nullable=False)
    cost_usd: Mapped[float] = mapped_column(Float, default=0.0, nullable=False)
    budget_usd: Mapped[float | None] = mapped_column(Float)
    active_ms: Mapped[int] = mapped_column(Integer, default=0, server_default="0", nullable=False)
    started_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    finished_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    last_heartbeat_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    __table_args__ = (Index("ix_runs_message", "user_id", "project_id", "message_id", unique=True),)


class RunOperation(Base):
    __tablename__ = "run_operations"
    run_id: Mapped[str] = mapped_column(ForeignKey("runs.run_id", ondelete="CASCADE"), primary_key=True)
    operation_id: Mapped[str] = mapped_column(String(128), primary_key=True)
    kind: Mapped[str] = mapped_column(String(32), nullable=False)
    frame: Mapped[dict] = mapped_column(JSON, nullable=False)
    lease: Mapped[str | None] = mapped_column(String(64))
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    receipt: Mapped[dict | None] = mapped_column(JSON)


class RunStep(Base):
    """Audit trail: every model call, batch, query and question in order."""
    __tablename__ = "run_steps"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    run_id: Mapped[str] = mapped_column(ForeignKey("runs.run_id"), index=True, nullable=False)
    seq: Mapped[int] = mapped_column(Integer, nullable=False)
    phase: Mapped[str | None] = mapped_column(String(64))
    kind: Mapped[str] = mapped_column(String(24), nullable=False)  # llm | batch | query | ask_user | job | note
    payload: Mapped[dict | None] = mapped_column(JSON)
    result: Mapped[dict | None] = mapped_column(JSON)
    ok: Mapped[bool | None] = mapped_column(Boolean)
    duration_ms: Mapped[int | None] = mapped_column(Integer)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    __table_args__ = (Index("ix_run_steps_run_seq", "run_id", "seq", unique=True),)


class LlmCall(Base):
    __tablename__ = "llm_calls"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    run_id: Mapped[str | None] = mapped_column(String(36), index=True)
    user_id: Mapped[str | None] = mapped_column(String(128), index=True)
    role: Mapped[str] = mapped_column(String(32), nullable=False)
    provider: Mapped[str] = mapped_column(String(32), nullable=False)
    model: Mapped[str] = mapped_column(String(96), nullable=False)
    input_tokens: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    output_tokens: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    cached_tokens: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    latency_ms: Mapped[int | None] = mapped_column(Integer)
    cost_usd: Mapped[float] = mapped_column(Float, default=0.0, nullable=False)
    fallback_used: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    trace_id: Mapped[str | None] = mapped_column(String(64))
    error: Mapped[str | None] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False, index=True)


class UsageCounter(Base):
    """Per-user counters by period key (UTC day 'd:2026-11-23' / ISO week 'w:2026-47'), replaces AiUsageMetricsTable."""
    __tablename__ = "usage_counters"
    user_id: Mapped[str] = mapped_column(ForeignKey("users.user_id"), primary_key=True)
    period: Mapped[str] = mapped_column(String(16), primary_key=True)
    kind: Mapped[str] = mapped_column(String(16), primary_key=True)  # prompts | goal_runs
    used: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    reserved: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False)


class UsageEvent(Base):
    """Ledger for analytics, replaces AiUsageEventsTable."""
    __tablename__ = "usage_events"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    user_id: Mapped[str] = mapped_column(String(128), index=True, nullable=False)
    run_id: Mapped[str | None] = mapped_column(String(36), index=True)
    project_id: Mapped[str | None] = mapped_column(String(128))
    kind: Mapped[str] = mapped_column(String(16), nullable=False)
    mode: Mapped[str] = mapped_column(String(16), nullable=False)
    status: Mapped[str] = mapped_column(String(16), nullable=False)  # reserved | finalized | released
    tokens: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    cost_usd: Mapped[float] = mapped_column(Float, default=0.0, nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False, index=True)


class AdminOverride(TimestampMixin, Base):
    """Replaces AiPromptLimitSettingsTable: free-tier limits, per-user grants, per-role runtime overrides."""
    __tablename__ = "admin_overrides"
    key: Mapped[str] = mapped_column(String(128), primary_key=True)  # e.g. "limits:free", "grant:<user_id>", "runtime:composer"
    value: Mapped[dict] = mapped_column(JSON, nullable=False)
    updated_by: Mapped[str | None] = mapped_column(String(128))


class UserPreferences(TimestampMixin, Base):
    """Long-term taste memory (PLAN.md §3.11); user-visible and clearable."""
    __tablename__ = "user_preferences"
    user_id: Mapped[str] = mapped_column(ForeignKey("users.user_id"), primary_key=True)
    genres: Mapped[list] = mapped_column(JSON, default=list, nullable=False)
    instruments: Mapped[list] = mapped_column(JSON, default=list, nullable=False)
    mix_profile: Mapped[str | None] = mapped_column(String(32))
    language: Mapped[str | None] = mapped_column(String(8))
    notes: Mapped[dict] = mapped_column(JSON, default=dict, nullable=False)


class DocChunk(Base):
    """One manual or engineering-doc section. `embedding` matches `embedding_model`."""

    __tablename__ = "doc_chunks"
    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    source: Mapped[str] = mapped_column(String(240), nullable=False)
    heading: Mapped[str] = mapped_column(String(300), nullable=False)
    language: Mapped[str] = mapped_column(String(8), nullable=False)
    audience: Mapped[str] = mapped_column(String(16), nullable=False)  # user | engineering
    text: Mapped[str] = mapped_column(Text, nullable=False)
    section: Mapped[int | None] = mapped_column(Integer)
    ordinal: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    embedding: Mapped[list] = mapped_column(Vector(EMBEDDING_DIM), nullable=False)
    embedding_model: Mapped[str] = mapped_column(String(64), nullable=False)
    app_version_min: Mapped[str | None] = mapped_column(String(32))
    app_version_max: Mapped[str | None] = mapped_column(String(32))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    __table_args__ = (Index("ix_doc_chunks_audience_lang", "audience", "language"),)


class FaqEntry(Base):
    """Seeded from user-manual sections 21–27. Same embedding space as doc_chunks."""

    __tablename__ = "faq_entries"
    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    question: Mapped[str] = mapped_column(String(300), nullable=False)
    answer: Mapped[str] = mapped_column(Text, nullable=False)
    tags: Mapped[list] = mapped_column(JSON, default=list, nullable=False)
    language: Mapped[str] = mapped_column(String(8), nullable=False)
    section: Mapped[int | None] = mapped_column(Integer)
    source: Mapped[str] = mapped_column(String(240), nullable=False)
    embedding: Mapped[list] = mapped_column(Vector(EMBEDDING_DIM), nullable=False)
    embedding_model: Mapped[str] = mapped_column(String(64), nullable=False)
    app_version_min: Mapped[str | None] = mapped_column(String(32))
    app_version_max: Mapped[str | None] = mapped_column(String(32))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    __table_args__ = (Index("ix_faq_entries_language", "language"),)


class ActionExample(Base):
    """Curated or accepted request → command batch. Same embedding width as the manuals."""

    __tablename__ = "action_examples"
    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    request: Mapped[str] = mapped_column(Text, nullable=False)
    snapshot_summary: Mapped[str] = mapped_column(Text, nullable=False, default="")
    commands: Mapped[list] = mapped_column(JSON, nullable=False)
    embedding: Mapped[list] = mapped_column(Vector(EMBEDDING_DIM), nullable=False)
    embedding_model: Mapped[str] = mapped_column(String(64), nullable=False)
    source: Mapped[str] = mapped_column(String(16), nullable=False)  # curated | accepted_run
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)


class GenreProfile(TimestampMixin, Base):
    """Shared genre meaning for Goal and the Composer (PLAN.md §3.11)."""

    __tablename__ = "genre_profiles"
    genre: Mapped[str] = mapped_column(String(32), primary_key=True)
    structure_templates: Mapped[list] = mapped_column(JSON, nullable=False)
    tempo_min: Mapped[float] = mapped_column(Float, nullable=False)
    tempo_max: Mapped[float] = mapped_column(Float, nullable=False)
    instrumentation: Mapped[list] = mapped_column(JSON, nullable=False)
    mix_targets: Mapped[dict] = mapped_column(JSON, nullable=False)


class Pattern(Base):
    """One reusable groove. `license` is mixroom-original, licensed, or public-domain."""

    __tablename__ = "patterns"
    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    role: Mapped[str] = mapped_column(String(16), nullable=False)
    genres: Mapped[list] = mapped_column(JSON, nullable=False)
    tempo_min: Mapped[float] = mapped_column(Float, nullable=False)
    tempo_max: Mapped[float] = mapped_column(Float, nullable=False)
    meter_numerator: Mapped[int] = mapped_column(Integer, nullable=False)
    meter_denominator: Mapped[int] = mapped_column(Integer, nullable=False)
    energy: Mapped[float] = mapped_column(Float, nullable=False)
    notation: Mapped[dict] = mapped_column(JSON, nullable=False)
    description: Mapped[str] = mapped_column(Text, nullable=False)
    embedding: Mapped[list] = mapped_column(Vector(EMBEDDING_DIM), nullable=False)
    embedding_model: Mapped[str] = mapped_column(String(64), nullable=False)
    license: Mapped[str] = mapped_column(String(32), nullable=False)
    source: Mapped[str] = mapped_column(String(32), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    __table_args__ = (Index("ix_patterns_role", "role"),)


class Feedback(Base):
    __tablename__ = "feedback"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    run_id: Mapped[str] = mapped_column(ForeignKey("runs.run_id"), index=True, nullable=False)
    user_id: Mapped[str] = mapped_column(String(128), index=True, nullable=False)
    rating: Mapped[int] = mapped_column(Integer, nullable=False)  # -1 | 1
    text: Mapped[str | None] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
