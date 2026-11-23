"""LangGraph Postgres checkpointer factory (tables created by alembic 0001)."""
from __future__ import annotations

from contextlib import asynccontextmanager

from ..config import get_settings


@asynccontextmanager
async def checkpointer():
    """Async context manager yielding an AsyncPostgresSaver bound to DATABASE_URL_SYNC."""
    from langgraph.checkpoint.postgres.aio import AsyncPostgresSaver

    async with AsyncPostgresSaver.from_conn_string(get_settings().database_url_sync) as saver:
        yield saver
