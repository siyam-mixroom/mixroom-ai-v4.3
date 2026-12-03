"""App API token verification (stdlib only)."""
from __future__ import annotations

import asyncio
import time
import unittest
from unittest.mock import Mock, patch

from ai_agent.auth import (
    AuthError,
    DynamoSessionStore,
    StaticSessionStore,
    TokenVerifier,
    local_dev_token,
    mint_token,
)

SECRET = "test-secret"


class RejectingStore:
    async def session_is_valid(self, user_id: str, session_id: str) -> bool:
        return False


def verifier(store=None, now=None) -> TokenVerifier:
    return TokenVerifier(SECRET, "mixroom-native-auth", "mixroom-app", store or StaticSessionStore(), now=now or time.time)


class TokenTests(unittest.TestCase):
    def test_roundtrip(self):
        tok = mint_token(SECRET, sub="user-1", sid="sess-1", extra={"email": "a@b.c"})
        p = asyncio.run(verifier().verify(tok))
        self.assertEqual((p.user_id, p.session_id, p.email, p.token_use), ("user-1", "sess-1", "a@b.c", "access"))

    def test_wrong_secret(self):
        tok = mint_token("other", sub="u", sid="s")
        with self.assertRaises(AuthError) as cm:
            asyncio.run(verifier().verify(tok))
        self.assertEqual(cm.exception.code, "unauthorized")

    def test_tampered_payload(self):
        tok = mint_token(SECRET, sub="u", sid="s")
        h, p, s = tok.split(".")
        with self.assertRaises(AuthError):
            asyncio.run(verifier().verify(f"{h}.{p[:-2]}xx.{s}"))

    def test_expired(self):
        tok = mint_token(SECRET, sub="u", sid="s", ttl_seconds=60)
        with self.assertRaises(AuthError) as cm:
            asyncio.run(verifier(now=lambda: time.time() + 3600).verify(tok))
        self.assertEqual(cm.exception.code, "token_expired")

    def test_wrong_audience_and_issuer(self):
        for kw in ({"audience": "other-app"}, {"issuer": "someone-else"}):
            tok = mint_token(SECRET, sub="u", sid="s", **kw)
            with self.assertRaises(AuthError):
                asyncio.run(verifier().verify(tok))

    def test_refresh_token_use_rejected(self):
        tok = mint_token(SECRET, sub="u", sid="s", token_use="refresh")
        with self.assertRaises(AuthError):
            asyncio.run(verifier().verify(tok))

    def test_staging_access_only_rejects_id_token(self):
        staging = TokenVerifier(SECRET, "mixroom-native-auth", "mixroom-app", StaticSessionStore(), access_only=True)
        token = mint_token(SECRET, sub="u", sid="s", token_use="id")
        with self.assertRaises(AuthError):
            asyncio.run(staging.verify(token))
        self.assertEqual(asyncio.run(verifier().verify(token)).token_use, "id")

    def test_dynamo_session_validation_is_consistent_and_read_only(self):
        sessions = Mock()
        accounts = Mock()
        ddb = Mock()
        ddb.Table.side_effect = {"sessions": sessions, "accounts": accounts}.__getitem__
        sessions.get_item.return_value = {"Item": {"user_id": "u"}}
        accounts.get_item.return_value = {}
        with patch("boto3.resource", return_value=ddb):
            store = DynamoSessionStore("sessions", "accounts", "ap-northeast-2")
        self.assertFalse(asyncio.run(store.session_is_valid("u", "s")))
        sessions.get_item.assert_called_once_with(Key={"session_id": "s"}, ConsistentRead=True)
        accounts.get_item.assert_called_once_with(Key={"user_id": "u"}, ConsistentRead=True)
        sessions.delete_item.assert_not_called()

        accounts.get_item.return_value = {"Item": {"user_id": "u"}}
        self.assertTrue(asyncio.run(store.session_is_valid("u", "s")))
        sessions.get_item.return_value = {}
        self.assertFalse(asyncio.run(store.session_is_valid("u", "s")))

    def test_session_store_consulted(self):
        tok = mint_token(SECRET, sub="u", sid="s")
        with self.assertRaises(AuthError) as cm:
            asyncio.run(verifier(store=RejectingStore()).verify(tok))
        self.assertIn("Session", cm.exception.message)

    def test_malformed(self):
        for bad in ("", "abc", "a.b", "a.b.c.d"):
            with self.assertRaises(AuthError):
                asyncio.run(verifier().verify(bad))


class _Settings:
    def __init__(self, store: str, local: bool):
        self.session_store = store
        self.is_local = local
        self.app_auth_secret = SECRET
        self.app_auth_issuer = "mixroom-native-auth"
        self.app_auth_audience = "mixroom-app"


class LocalDevTokenTests(unittest.TestCase):
    def test_static_local_token_verifies(self):
        token = local_dev_token(_Settings("static", True))
        self.assertIsNotNone(token)
        principal = asyncio.run(verifier().verify(token or ""))
        self.assertEqual(principal.user_id, "dev-user")

    def test_hidden_outside_local_static(self):
        self.assertIsNone(local_dev_token(_Settings("dynamo", True)))
        self.assertIsNone(local_dev_token(_Settings("static", False)))


if __name__ == "__main__":
    unittest.main()
