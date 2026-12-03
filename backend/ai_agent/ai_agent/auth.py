"""App API token verification, ported from backend/llm_proxy/src/common/auth.py.

Tokens are hand-rolled HS256 JWTs minted by backend/app_api/src/common/app_auth_tokens.py:
header {alg: HS256, typ: JWT}; payload {iss, aud, iat, exp, jti, token_use, sub, sid, ...};
signature = base64url(HMAC-SHA256(secret, "<header>.<payload>")).

Verification = signature + iss/aud/exp/token_use + the session (sid) and account (sub)
still existing. The existence check is behind SessionStore so local dev needs no DynamoDB.

Standard library only, so it is testable without the service dependencies.

CLI (dev only):  python -m ai_agent.auth mint --sub dev-user --sid dev-session
"""
from __future__ import annotations

import argparse
import base64
import binascii
import hashlib
import hmac
import json
import os
import time
import uuid
from dataclasses import dataclass
from typing import Any, Protocol, cast


class AuthError(Exception):
    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code  # unauthorized | token_expired
        self.message = message


@dataclass(frozen=True)
class Principal:
    user_id: str
    session_id: str
    email: str | None
    name: str | None
    token_use: str
    expires_at: int
    claims: dict[str, Any]


class SessionStore(Protocol):
    async def session_is_valid(self, user_id: str, session_id: str) -> bool: ...


class StaticSessionStore:
    """Local dev: every signed, unexpired token is valid."""

    async def session_is_valid(self, user_id: str, session_id: str) -> bool:
        return bool(user_id and session_id)


class _AuthTable(Protocol):
    def get_item(self, *, Key: dict[str, str], ConsistentRead: bool) -> dict[str, Any]: ...


class _DynamoResource(Protocol):
    def Table(self, name: str) -> _AuthTable: ...


class DynamoSessionStore:
    """AWS: mirrors llm_proxy's lookup of the auth sessions + accounts tables."""

    def __init__(self, sessions_table: str, accounts_table: str, region: str):
        import boto3  # lazy: not needed locally

        ddb = cast(_DynamoResource, boto3.resource("dynamodb", region_name=region))
        self._sessions = ddb.Table(sessions_table)
        self._accounts = ddb.Table(accounts_table)

    async def session_is_valid(self, user_id: str, session_id: str) -> bool:
        import asyncio

        def check() -> bool:
            session = self._sessions.get_item(Key={"session_id": session_id}, ConsistentRead=True).get("Item")
            if not isinstance(session, dict) or str(session.get("user_id") or "").strip() != user_id:
                return False
            account = self._accounts.get_item(Key={"user_id": user_id}, ConsistentRead=True).get("Item")
            return isinstance(account, dict)

        return await asyncio.to_thread(check)


# ---- encoding helpers (byte-identical to app_auth_tokens.py) ----------------------------

def _b64url_json(payload: dict[str, Any]) -> str:
    encoded = json.dumps(payload, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("utf-8")
    return base64.urlsafe_b64encode(encoded).decode("ascii").rstrip("=")


def _decode_segment(segment: str) -> Any:
    padded = segment + "=" * (-len(segment) % 4)
    return json.loads(base64.urlsafe_b64decode(padded.encode("ascii")).decode("utf-8"))


def _sign(secret: str, signing_input: bytes) -> str:
    digest = hmac.new(secret.encode("utf-8"), signing_input, hashlib.sha256).digest()
    return base64.urlsafe_b64encode(digest).decode("ascii").rstrip("=")


# ---- verify / mint ---------------------------------------------------------------------

class TokenVerifier:
    def __init__(self, secret: str, issuer: str, audience: str, store: SessionStore, *, now: Any = time.time,
                 access_only: bool = False):
        if not secret:
            raise ValueError("APP_AUTH_SECRET is not configured")
        self.secret, self.issuer, self.audience, self.store, self._now = secret, issuer, audience, store, now
        self._access_only = access_only

    def decode_unverified(self, token: str) -> dict[str, Any]:
        parts = str(token or "").strip().split(".")
        if len(parts) != 3:
            raise AuthError("unauthorized", "Token format is invalid.")
        header_segment, payload_segment, signature_segment = parts
        try:
            signing_input = f"{header_segment}.{payload_segment}".encode("ascii")
            if not hmac.compare_digest(signature_segment, _sign(self.secret, signing_input)):
                raise AuthError("unauthorized", "Token signature is invalid.")
            payload = _decode_segment(payload_segment)
        except AuthError:
            raise
        except (ValueError, UnicodeError, binascii.Error) as e:  # malformed base64 / json / non-ascii
            raise AuthError("unauthorized", "Token format is invalid.") from e
        if not isinstance(payload, dict):
            raise AuthError("unauthorized", "Token payload is invalid.")
        return payload

    def check_claims(self, payload: dict[str, Any]) -> None:
        if str(payload.get("iss") or "").strip() != self.issuer:
            raise AuthError("unauthorized", "Token issuer is invalid.")
        if str(payload.get("aud") or "").strip() != self.audience:
            raise AuthError("unauthorized", "Token audience is invalid.")
        try:
            exp = int(payload.get("exp") or 0)
        except (TypeError, ValueError) as e:
            raise AuthError("unauthorized", "Token expiry is invalid.") from e
        if exp <= int(self._now()):
            raise AuthError("token_expired", "Token has expired.")
        allowed_uses = ("access",) if self._access_only else ("access", "id")
        if str(payload.get("token_use") or "").strip() not in allowed_uses:
            raise AuthError("unauthorized", "Token use is invalid.")
        if not str(payload.get("sub") or "").strip() or not str(payload.get("sid") or "").strip():
            raise AuthError("unauthorized", "Token session is invalid.")

    async def verify(self, token: str) -> Principal:
        payload = self.decode_unverified(token)
        self.check_claims(payload)
        user_id, session_id = str(payload["sub"]).strip(), str(payload["sid"]).strip()
        if not await self.store.session_is_valid(user_id, session_id):
            raise AuthError("unauthorized", "Session no longer exists.")
        return Principal(
            user_id=user_id, session_id=session_id,
            email=payload.get("email"), name=payload.get("name"),
            token_use=str(payload["token_use"]), expires_at=int(payload["exp"]), claims=dict(payload),
        )


def mint_token(secret: str, *, sub: str, sid: str, issuer: str = "mixroom-native-auth", audience: str = "mixroom-app",
               ttl_seconds: int = 3600, token_use: str = "access", extra: dict[str, Any] | None = None) -> str:
    """Dev-only helper matching App API's mint_token layout."""
    now = int(time.time())
    payload = {"iss": issuer, "aud": audience, "iat": now, "exp": now + max(60, ttl_seconds), "jti": str(uuid.uuid4()),
               "token_use": token_use, "sub": sub, "sid": sid, **(extra or {})}
    header_segment = _b64url_json({"alg": "HS256", "typ": "JWT"})
    payload_segment = _b64url_json(payload)
    signing_input = f"{header_segment}.{payload_segment}"
    return f"{signing_input}.{_sign(secret, signing_input.encode('ascii'))}"


def local_dev_token(settings: Any) -> str | None:
    """Mint a token for a loopback debug app. Static local sessions only."""
    if getattr(settings, "session_store", "") != "static" or not getattr(settings, "is_local", False):
        return None
    return mint_token(
        settings.app_auth_secret,
        sub="dev-user",
        sid="dev-session",
        issuer=settings.app_auth_issuer,
        audience=settings.app_auth_audience,
        ttl_seconds=12 * 60 * 60,
    )


def build_verifier_from_env() -> TokenVerifier:
    """Used by the gateway. Reads the Settings object (env + .env) so configuration has one source."""
    from .config import get_settings

    s = get_settings()
    if not s.is_local and (s.session_store != "dynamo" or s.app_auth_secret == "dev-app-auth-secret-change-me" or not s.app_auth_secret.strip()):
        raise RuntimeError("Non-local AI environments require App API session verification and a configured signing secret.")
    if s.session_store == "dynamo":
        if not s.auth_sessions_table or not s.auth_accounts_table:
            raise RuntimeError("App API session verification requires both DynamoDB table names.")
        store: SessionStore = DynamoSessionStore(s.auth_sessions_table, s.auth_accounts_table, s.aws_region)
    else:
        store = StaticSessionStore()
    return TokenVerifier(s.app_auth_secret, s.app_auth_issuer, s.app_auth_audience, store, access_only=s.env == "staging")


def _cli(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="ai_agent.auth")
    sub = ap.add_subparsers(dest="cmd", required=True)
    m = sub.add_parser("mint", help="mint a dev token signed with APP_AUTH_SECRET")
    m.add_argument("--sub", required=True)
    m.add_argument("--sid", required=True)
    m.add_argument("--email", default="dev@mixroom.ai")
    m.add_argument("--ttl", type=int, default=86400)
    args = ap.parse_args(argv)
    secret = os.environ.get("APP_AUTH_SECRET", "dev-app-auth-secret-change-me")
    print(mint_token(secret, sub=args.sub, sid=args.sid, ttl_seconds=args.ttl, extra={"email": args.email, "name": args.sub}))
    return 0


if __name__ == "__main__":
    raise SystemExit(_cli())
