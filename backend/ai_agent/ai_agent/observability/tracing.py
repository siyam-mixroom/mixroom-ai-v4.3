"""Langfuse tracing via its LangChain callback (PLAN.md §3.10). Returns [] when unconfigured."""
from __future__ import annotations

from typing import Any

from ..config import get_settings


def langfuse_callbacks(*, run_id: str | None = None, user_id: str | None = None, session_id: str | None = None,
                       tags: list[str] | None = None, metadata: dict[str, Any] | None = None) -> list:
    s = get_settings()
    if not (s.langfuse_host and s.langfuse_public_key and s.langfuse_secret_key):
        return []
    try:
        from langfuse.callback import CallbackHandler
    except ImportError:  # pragma: no cover
        return []
    return [CallbackHandler(public_key=s.langfuse_public_key, secret_key=s.langfuse_secret_key, host=s.langfuse_host,
                            trace_name=f"run:{run_id}" if run_id else None, user_id=user_id, session_id=session_id,
                            tags=tags or [], metadata=metadata or {})]
