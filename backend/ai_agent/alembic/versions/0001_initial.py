"""initial schema + pgvector + LangGraph checkpoint tables

Revision ID: 0001
Revises:
Create Date: 2026-11-23
"""
from __future__ import annotations

import os

from alembic import op
from sqlalchemy import text

from ai_agent.storage.models import Base

revision = "0001"
down_revision = None
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    bind.execute(text("CREATE EXTENSION IF NOT EXISTS vector"))
    Base.metadata.create_all(bind=bind)
    # LangGraph checkpointer tables (checkpoints, checkpoint_writes, checkpoint_blobs, checkpoint_migrations)
    try:
        from langgraph.checkpoint.postgres import PostgresSaver

        url = os.environ.get("DATABASE_URL_SYNC") or bind.engine.url.render_as_string(hide_password=False)
        url = url.replace("postgresql+psycopg://", "postgresql://", 1)  # LangGraph wants a plain libpq URI
        with PostgresSaver.from_conn_string(url) as saver:
            saver.setup()
    except ImportError:  # pragma: no cover
        pass


def downgrade() -> None:
    bind = op.get_bind()
    Base.metadata.drop_all(bind=bind)
    for table in ("checkpoint_writes", "checkpoint_blobs", "checkpoints", "checkpoint_migrations"):
        bind.execute(text(f"DROP TABLE IF EXISTS {table}"))
