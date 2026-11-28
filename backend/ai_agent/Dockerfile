# Single image for the gateway and the worker (PLAN.md §7.1).
FROM python:3.12-slim AS base
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=ghcr.io/astral-sh/uv:0.5 /uv /uvx /bin/
WORKDIR /app

FROM base AS deps
COPY backend/ai_agent/pyproject.toml backend/ai_agent/README.md ./
RUN --mount=type=cache,target=/root/.cache/uv uv sync --no-install-project --extra dev --extra mix

FROM deps AS app
COPY backend/ai_agent/ ./
# The mix resolver lives with llm_proxy. Ship those modules beside the agent
# so /v1/ai/mix/resolve can import them. Missing ONNX files still fall back.
RUN mkdir -p /opt/mixroom/llm_proxy/src/common
COPY backend/llm_proxy/src/common/mix_resolve.py backend/llm_proxy/src/common/mix_selection_contract.py backend/llm_proxy/src/common/mix_magnitude_contract.py backend/llm_proxy/src/common/mix_plugin_contract.py backend/llm_proxy/src/common/plugin_identity.py /opt/mixroom/llm_proxy/src/common/
RUN touch /opt/mixroom/llm_proxy/src/common/__init__.py
ENV PYTHONPATH="/opt/mixroom/llm_proxy/src"
RUN --mount=type=cache,target=/root/.cache/uv uv sync --extra dev --extra mix
RUN useradd -m -u 10001 app && chown -R app:app /app
USER app
ENV PATH="/app/.venv/bin:$PATH"
EXPOSE 8000
HEALTHCHECK --interval=15s --timeout=3s CMD curl -fsS http://127.0.0.1:8000/healthz || exit 1
CMD ["uvicorn", "ai_agent.api.app:app", "--host", "0.0.0.0", "--port", "8000"]
