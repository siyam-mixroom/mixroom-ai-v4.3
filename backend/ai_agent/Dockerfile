# Single image for the gateway and the worker (PLAN.md §7.1).
FROM python:3.12-slim AS base
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=ghcr.io/astral-sh/uv:0.5 /uv /uvx /bin/
WORKDIR /app

FROM base AS deps
COPY pyproject.toml README.md ./
RUN --mount=type=cache,target=/root/.cache/uv uv sync --no-install-project --extra dev

FROM deps AS app
COPY . .
RUN --mount=type=cache,target=/root/.cache/uv uv sync --extra dev
RUN useradd -m -u 10001 app && chown -R app:app /app
USER app
ENV PATH="/app/.venv/bin:$PATH"
EXPOSE 8000
HEALTHCHECK --interval=15s --timeout=3s CMD curl -fsS http://127.0.0.1:8000/healthz || exit 1
CMD ["uvicorn", "ai_agent.api.app:app", "--host", "0.0.0.0", "--port", "8000"]
