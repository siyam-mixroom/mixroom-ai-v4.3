"""Gateway entrypoint: `uvicorn ai_agent.api.app:app`."""
from __future__ import annotations

import socket
import uuid
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from redis.asyncio import Redis

from .. import __version__
from ..auth import build_verifier_from_env
from ..bridge import relay
from ..config import get_settings
from ..contracts import get_contracts
from ..observability.logging import configure_logging, get_logger
from ..quota.service import QuotaService
from ..storage import db as database
from .apigw import ApiGatewayBridge
from .apigw import router as apigw_router
from .deps import Runtime
from .dictation import router as dictation_router
from .routes import router
from .ws import websocket_endpoint

log = get_logger("gateway")


@asynccontextmanager
async def lifespan(app: FastAPI):
    settings = get_settings()
    configure_logging(settings.log_level, json_output=not settings.is_local)
    redis = Redis.from_url(settings.redis_url)
    for stream in settings.job_streams.values():
        await relay.ensure_group(redis, stream)
    app.state.runtime = Runtime(
        redis=redis, verifier=build_verifier_from_env(), contracts=get_contracts(), quota=QuotaService(),
        instance_id=f"{socket.gethostname()}-{uuid.uuid4().hex[:6]}",
    )
    database.engine()
    if settings.apigw_management_url:
        secret = settings.apigw_bridge_secret.get_secret_value()
        if settings.env != "staging" or len(secret) < 32:
            raise RuntimeError("API Gateway requires a protected staging configuration")
        app.state.apigw = ApiGatewayBridge(app, settings.apigw_management_url, secret)
    log.info("gateway.start", version=__version__, env=settings.env, commands=len(app.state.runtime.contracts.commands))
    try:
        yield
    finally:
        if bridge := getattr(app.state, "apigw", None):
            await bridge.close()
        await redis.aclose()
        await database.dispose()


def create_app() -> FastAPI:
    app = FastAPI(title="Mixroom AI Agent", version=__version__, lifespan=lifespan, docs_url="/docs" if get_settings().is_local else None)
    app.include_router(router)
    app.include_router(dictation_router)
    app.include_router(apigw_router)
    app.add_api_websocket_route("/v1/ai/ws", websocket_endpoint)

    @app.get("/healthz", include_in_schema=False)
    async def healthz():
        return {"ok": True, "version": __version__}

    @app.get("/readyz", include_in_schema=False)
    async def readyz(request: Request):
        try:
            await request.app.state.runtime.redis.ping()
            async with database.session() as s:
                await s.execute(__import__("sqlalchemy").text("SELECT 1"))
        except Exception:  # pragma: no cover
            return JSONResponse({"ok": False, "error": "unavailable"}, status_code=503)
        return {"ok": True}

    return app


app = create_app()


def main() -> None:
    import uvicorn

    uvicorn.run("ai_agent.api.app:app", host="0.0.0.0", port=8000, reload=get_settings().is_local,
                ws_max_size=1_048_576, ws_max_queue=32)
