"""action_examples and genre_profiles

Revision ID: 0003
Revises: 0002
Create Date: 2026-11-23

0001's create_all already builds these tables on a fresh database once the
models exist. This revision creates them for databases that applied 0001
earlier, then adds the example vector index either way. user_preferences
already ships with the initial schema.
"""
from __future__ import annotations

from sqlalchemy import inspect, text

from alembic import op

revision = "0003"
down_revision = "0002"
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    bind.execute(text("CREATE EXTENSION IF NOT EXISTS vector"))
    existing = set(inspect(bind).get_table_names())
    if "action_examples" not in existing or "genre_profiles" not in existing:
        from ai_agent.storage.models import ActionExample, GenreProfile

        if "action_examples" not in existing:
            ActionExample.__table__.create(bind)
        if "genre_profiles" not in existing:
            GenreProfile.__table__.create(bind)
    bind.execute(text(
        "CREATE INDEX IF NOT EXISTS ix_action_examples_embedding_hnsw "
        "ON action_examples USING hnsw (embedding vector_cosine_ops)"
    ))


def downgrade() -> None:
    bind = op.get_bind()
    bind.execute(text("DROP INDEX IF EXISTS ix_action_examples_embedding_hnsw"))
    bind.execute(text("DROP TABLE IF EXISTS genre_profiles"))
    bind.execute(text("DROP TABLE IF EXISTS action_examples"))
