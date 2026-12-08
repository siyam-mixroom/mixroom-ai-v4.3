"""API Gateway WebSocket authorizer and private event forwarder."""

from __future__ import annotations

import asyncio
import hashlib
import hmac
import json
import os
import time
from functools import lru_cache
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

import boto3

from ..auth import AuthError, DynamoSessionStore, TokenVerifier
from .apigw_wire import MAX_ENVELOPE_BYTES


@lru_cache
def parameter_store() -> Any:
    return boto3.client("ssm")


def read_parameter(name: str) -> str:
    return str(parameter_store().get_parameter(Name=name, WithDecryption=True)["Parameter"]["Value"]).strip()


def signing_secret(raw: str) -> str:
    try:
        decoded = json.loads(raw)
    except json.JSONDecodeError:
        return raw
    if isinstance(decoded, dict):
        return next((str(decoded[key]).strip() for key in ("secret", "jwt_secret", "app_auth_secret", "key")
                     if decoded.get(key)), "")
    return str(decoded).strip()


@lru_cache(maxsize=1)
def session_store() -> DynamoSessionStore:
    return DynamoSessionStore(os.environ["AUTH_SESSIONS_TABLE"], os.environ["AUTH_ACCOUNTS_TABLE"],
                              os.environ["AWS_REGION"])


def authorizer(event: dict[str, Any], _context: Any) -> dict[str, Any]:
    arn = event.get("methodArn", "")
    policy: dict[str, Any] = {
        "principalId": "rejected", "policyDocument": {"Version": "2012-10-17",
            "Statement": [{"Action": "execute-api:Invoke", "Effect": "Deny", "Resource": arn}]},
    }
    headers = {key.lower(): value for key, value in (event.get("headers") or {}).items()}
    if not arn.endswith("/$connect"):
        return policy
    credential = str(headers.get("authorization") or "").split()
    if len(credential) != 2 or credential[0].lower() != "bearer" or len(credential[1]) > 8192:
        return policy
    secret = signing_secret(read_parameter(os.environ["APP_AUTH_SSM_PARAMETER_NAME"]))
    if len(secret) < 32:
        raise RuntimeError("Missing staging App API signing secret")
    verifier = TokenVerifier(secret, os.environ["APP_AUTH_ISSUER"], os.environ["APP_AUTH_AUDIENCE"],
                             session_store(), access_only=True)
    try:
        principal = asyncio.run(verifier.verify(credential[1]))
    except AuthError:
        return policy
    policy["principalId"] = principal.user_id
    policy["policyDocument"]["Statement"][0]["Effect"] = "Allow"
    policy["context"] = {"userId": principal.user_id, "sessionId": principal.session_id,
                         "expiresAt": principal.expires_at}
    return policy


def signature(secret: str, timestamp: str, payload: bytes) -> str:
    return hmac.new(secret.encode(), timestamp.encode() + b"\n" + payload, hashlib.sha256).hexdigest()


@lru_cache(maxsize=1)
def bridge_signing_secret() -> str:
    secrets = boto3.client("secretsmanager")
    value = str(secrets.get_secret_value(SecretId=os.environ["BRIDGE_SECRET_ARN"])["SecretString"])
    if len(value) < 32:
        raise RuntimeError("Missing staging bridge signing key")
    return value


def forward(event: dict[str, Any], _context: Any) -> dict[str, int | str]:
    context = event.get("requestContext") or {}
    event_type = context.get("eventType")
    connection = context.get("connectionId")
    if not connection or event_type not in {"CONNECT", "MESSAGE", "DISCONNECT"}:
        return {"statusCode": 400, "body": ""}
    forwarded: dict[str, Any] = {"event": event_type, "connection": connection}
    if event_type == "CONNECT":
        identity = context.get("authorizer") or {}
        try:
            forwarded.update(user=str(identity["userId"]), session=str(identity["sessionId"]),
                             expires=int(identity["expiresAt"]))
        except (KeyError, ValueError, TypeError):
            return {"statusCode": 403, "body": ""}
    if event_type == "MESSAGE":
        body = event.get("body")
        if not isinstance(body, str) or event.get("isBase64Encoded") or len(body.encode()) > MAX_ENVELOPE_BYTES:
            return {"statusCode": 400, "body": ""}
        forwarded["frame"] = body

    payload = json.dumps(forwarded, separators=(",", ":")).encode()
    timestamp = str(int(time.time()))
    request = Request(os.environ["BRIDGE_URL"], data=payload, method="POST", headers={
        "Content-Type": "application/json",
        "X-Bridge-Timestamp": timestamp,
        "X-Bridge-Signature": signature(bridge_signing_secret(), timestamp, payload),
    })
    try:
        with urlopen(request, timeout=4) as response:  # noqa: S310 - fixed private staging URL
            return {"statusCode": response.status, "body": ""}
    except HTTPError as exc:
        return {"statusCode": exc.code, "body": ""}
    except (URLError, TimeoutError):
        return {"statusCode": 503, "body": ""}
