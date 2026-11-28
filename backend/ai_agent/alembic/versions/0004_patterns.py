"""patterns

Revision ID: 0004
Revises: 0003
Create Date: 2026-11-23

0001's create_all already builds this table on a fresh database once the model
exists. This revision creates it for databases that applied 0001 earlier, then
adds the vector index either way.
"""
from __future__ import annotations

from sqlalchemy import inspect, text

from alembic import op

revision = "0004"
down_revision = "0003"
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    bind.execute(text("CREATE EXTENSION IF NOT EXISTS vector"))
    if "patterns" not in set(inspect(bind).get_table_names()):
        from ai_agent.storage.models import Pattern

        Pattern.__table__.create(bind)
    bind.execute(text(
        "CREATE INDEX IF NOT EXISTS ix_patterns_embedding_hnsw "
        "ON patterns USING hnsw (embedding vector_cosine_ops)"
    ))


def downgrade() -> None:
    bind = op.get_bind()
    bind.execute(text("DROP INDEX IF EXISTS ix_patterns_embedding_hnsw"))
    bind.execute(text("DROP TABLE IF EXISTS patterns"))
