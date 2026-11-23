"""Langfuse tracing via its LangChain callback (PLAN.md §3.10). Returns [] when unconfigured."""
from __future__ import annotations

import os
from typing import Any

from ..config import get_settings


def langfuse_callbacks(*, run_id: str | None = None, user_id: str | None = None, session_id: str | None = None,
                       tags: list[str] | None = None, metadata: dict[str, Any] | None = None) -> list:
    s = get_settings()
    if not (s.langfuse_host and s.langfuse_public_key and s.langfuse_secret_key):
        return []
    try:  # langfuse >= 3: credentials come from env, context via metadata keys
        from langfuse.langchain import CallbackHandler as V3Handler

        os.environ.setdefault("LANGFUSE_PUBLIC_KEY", s.langfuse_public_key)
        os.environ.setdefault("LANGFUSE_SECRET_KEY", s.langfuse_secret_key)
        os.environ.setdefault("LANGFUSE_HOST", s.langfuse_host)
        handler = V3Handler()
        handler.metadata = {**(metadata or {}), "langfuse_user_id": user_id, "langfuse_session_id": session_id,
                            "langfuse_tags": tags or [], "run_id": run_id}  # read by the graph config below
        return [handler]
    except ImportError:
        pass
    try:  # langfuse 2.x
        from langfuse.callback import CallbackHandler as V2Handler

        return [V2Handler(public_key=s.langfuse_public_key, secret_key=s.langfuse_secret_key, host=s.langfuse_host,
                          trace_name=f"run:{run_id}" if run_id else None, user_id=user_id, session_id=session_id,
                          tags=tags or [], metadata=metadata or {})]
    except ImportError:  # pragma: no cover
        return []


def langfuse_config_metadata(*, user_id: str | None, session_id: str | None, tags: list[str] | None = None) -> dict[str, Any]:
    """Merge into `config["metadata"]` of graph invocations so langfuse 3 attributes traces to the user/session."""
    return {"langfuse_user_id": user_id, "langfuse_session_id": session_id, "langfuse_tags": tags or []}
