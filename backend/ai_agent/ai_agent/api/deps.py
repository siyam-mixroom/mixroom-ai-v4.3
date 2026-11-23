"""Shared runtime objects for the gateway process."""
from __future__ import annotations

from dataclasses import dataclass

from fastapi import Depends, HTTPException, Request, status
from redis.asyncio import Redis

from ..auth import AuthError, Principal, TokenVerifier
from ..contracts import Contracts
from ..quota.service import QuotaService


@dataclass
class Runtime:
    redis: Redis
    verifier: TokenVerifier
    contracts: Contracts
    quota: QuotaService
    instance_id: str


def runtime(request: Request) -> Runtime:
    return request.app.state.runtime


async def current_principal(request: Request, rt: Runtime = Depends(runtime)) -> Principal:
    header = request.headers.get("authorization", "")
    token = header[7:].strip() if header.lower().startswith("bearer ") else ""
    if not token:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, detail={"code": "unauthorized", "message": "Missing bearer token."})
    try:
        return await rt.verifier.verify(token)
    except AuthError as e:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, detail={"code": e.code, "message": e.message}) from e
