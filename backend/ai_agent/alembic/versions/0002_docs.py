"""doc_chunks and faq_entries, plus HNSW indexes

Revision ID: 0002
Revises: 0001
Create Date: 2026-11-23

0001's create_all already builds these tables on a fresh database once the
models exist. This revision creates them for databases that applied 0001
earlier, then adds the vector indexes either way.
"""
from __future__ import annotations

from sqlalchemy import inspect, text

from alembic import op

revision = "0002"
down_revision = "0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    bind.execute(text("CREATE EXTENSION IF NOT EXISTS vector"))
    existing = set(inspect(bind).get_table_names())
    if "doc_chunks" not in existing or "faq_entries" not in existing:
        from ai_agent.storage.models import DocChunk, FaqEntry

        if "doc_chunks" not in existing:
            DocChunk.__table__.create(bind)
        if "faq_entries" not in existing:
            FaqEntry.__table__.create(bind)
    bind.execute(text(
        "CREATE INDEX IF NOT EXISTS ix_doc_chunks_embedding_hnsw "
        "ON doc_chunks USING hnsw (embedding vector_cosine_ops)"
    ))
    bind.execute(text(
        "CREATE INDEX IF NOT EXISTS ix_faq_entries_embedding_hnsw "
        "ON faq_entries USING hnsw (embedding vector_cosine_ops)"
    ))


def downgrade() -> None:
    bind = op.get_bind()
    bind.execute(text("DROP INDEX IF EXISTS ix_faq_entries_embedding_hnsw"))
    bind.execute(text("DROP INDEX IF EXISTS ix_doc_chunks_embedding_hnsw"))
    bind.execute(text("DROP TABLE IF EXISTS faq_entries"))
    bind.execute(text("DROP TABLE IF EXISTS doc_chunks"))
