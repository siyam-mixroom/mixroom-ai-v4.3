# syntax=docker/dockerfile:1
FROM python:3.12-slim@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016 AS base
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --uid 10001 --no-create-home app
WORKDIR /app

FROM base AS development
ENV UV_LINK_MODE=copy
COPY --from=ghcr.io/astral-sh/uv:0.11.8@sha256:3b7b60a81d3c57ef471703e5c83fd4aaa33abcd403596fb22ab07db85ae91347 /uv /uvx /bin/
ENV PATH="/app/.venv/bin:$PATH" PYTHONPATH="/opt/mixroom/llm_proxy/src"

HEALTHCHECK --interval=15s --timeout=3s CMD ["curl", "-fsS", "http://127.0.0.1:8000/healthz"]

FROM development AS dependencies
COPY backend/ai_agent/pyproject.toml backend/ai_agent/uv.lock backend/ai_agent/README.md ./
RUN --mount=type=cache,target=/root/.cache/uv uv sync --locked --no-install-project --extra mix

FROM base AS runtime
COPY --from=dependencies /app/.venv /app/.venv
COPY backend/ai_agent/ai_agent ./ai_agent
COPY backend/ai_agent/fake_daw ./fake_daw
COPY backend/ai_agent/contracts ./contracts
COPY backend/ai_agent/knowledge_base ./knowledge_base
COPY backend/ai_agent/alembic ./alembic
COPY backend/ai_agent/alembic.ini ./
# Shared Mix Resolver imports used by /v1/ai/mix/resolve.
COPY backend/llm_proxy/src/common/mix_resolve.py backend/llm_proxy/src/common/mix_selection_contract.py backend/llm_proxy/src/common/mix_magnitude_contract.py backend/llm_proxy/src/common/mix_plugin_contract.py backend/llm_proxy/src/common/plugin_identity.py /opt/mixroom/llm_proxy/src/common/
RUN touch /opt/mixroom/llm_proxy/src/common/__init__.py
ENV PATH="/app/.venv/bin:$PATH" PYTHONPATH="/opt/mixroom/llm_proxy/src"
USER 10001:10001
EXPOSE 8000
HEALTHCHECK --interval=15s --timeout=3s CMD ["curl", "-fsS", "http://127.0.0.1:8000/readyz"]
CMD ["uvicorn", "ai_agent.api.app:app", "--host", "0.0.0.0", "--port", "8000", "--no-proxy-headers", "--no-access-log", "--ws-max-size", "1048576", "--ws-max-queue", "32"]
