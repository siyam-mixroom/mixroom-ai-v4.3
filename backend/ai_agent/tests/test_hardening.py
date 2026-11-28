"""Milestone 9 and 10 checks that do not need Postgres or a model."""
from __future__ import annotations

import asyncio
import json
import time
import unittest
from datetime import UTC, datetime, timedelta

import pytest

fakeredis = pytest.importorskip("fakeredis")
from fakeredis import aioredis as fakeredis_aio  # noqa: E402

from ai_agent.admin_api import clean_limit_patch, editor_allowed, grant_count, runtime_patch  # noqa: E402
from ai_agent.bridge import relay  # noqa: E402
from ai_agent.bridge.daw_bridge import Command, DawBridge  # noqa: E402
from ai_agent.bridge.relay import session_channel  # noqa: E402
from ai_agent.contracts import get_contracts  # noqa: E402
from ai_agent.mix.resolve import CONTRACT, MixResolveError, fallback, parse_request, resolve  # noqa: E402
from ai_agent.retention import expired_ids  # noqa: E402
from fake_daw import FakeDaw  # noqa: E402


class RetentionTests(unittest.TestCase):
    def test_only_old_runs_are_selected(self):
        now = datetime(2026, 11, 23, tzinfo=UTC)
        old = now - timedelta(days=91)
        fresh = now - timedelta(days=10)
        ids = expired_ids([("old", old), ("fresh", fresh), ("unknown", None)], now=now, max_age=timedelta(days=90))
        self.assertEqual(ids, ["old"])


class AdminTests(unittest.TestCase):
    def test_local_editor_is_open_and_production_uses_the_allowlist(self):
        self.assertTrue(editor_allowed(None, set(), local=True))
        self.assertFalse(editor_allowed("other@mixroom.ai", {"andrew@mixroom.ai"}, local=False))
        self.assertTrue(editor_allowed("Andrew@mixroom.ai", {"andrew@mixroom.ai"}, local=False))

    def test_limit_patch_accepts_the_admin_site_fields(self):
        cleaned = clean_limit_patch({"free_daily_prompt_limit": 20, "free_weekly_prompt_limit": 80})
        self.assertEqual(cleaned["tier"], "free")
        self.assertEqual(cleaned["patch"]["ai_prompts_daily"], 20)
        self.assertEqual(grant_count(25), 25)
        with self.assertRaises(ValueError):
            grant_count(0)

    def test_runtime_patch_uses_a_known_role(self):
        value = runtime_patch({"feature": "composer", "model_override": "openai:gpt-5", "max_output_tokens_override": "16384"})
        self.assertEqual(value["role"], "composer")
        self.assertEqual(value["max_output_tokens_override"], 16384)
        with self.assertRaises(ValueError):
            runtime_patch({"feature": "not-a-role"})


class MixResolveTests(unittest.TestCase):
    def test_a_missing_model_returns_the_actions_unchanged(self):
        body = {"project": {"rows": []}, "goal": {"intents": []}, "actions": [{"type": "row_gain", "data": {"row_id": 1}}], "strict": False}
        parsed = parse_request(body)
        self.assertEqual(parsed["actions"][0]["type"], "row_gain")
        result = resolve(body, resolver=None)
        self.assertTrue(result["fallback_used"])
        self.assertEqual(result["fallback_reason"], "model_unavailable")
        self.assertEqual(result["actions"], parsed["actions"])

    def test_contract_mismatch_is_rejected(self):
        with self.assertRaises(MixResolveError):
            parse_request({"project": {}, "goal": {}, "actions": [], "strict": True, "mix_feature_contract_version": "mix_refine_v0"})

    def test_a_resolver_result_is_passed_through(self):
        class _Resolver:
            def resolve(self, **kwargs):
                return {"actions": [{"type": "kept", "data": {}}], "fallback_used": False, "fallback_reason": "", "debug_entries": [], "observability": {"contract": CONTRACT}}

        result = resolve({"project": {}, "goal": {}, "actions": [{"type": "row_gain", "data": {}}], "strict": True}, resolver=_Resolver())
        self.assertEqual(result["actions"][0]["type"], "kept")
        self.assertFalse(result["fallback_used"])

    def test_fallback_marks_the_contract(self):
        self.assertEqual(fallback([], "model_unavailable")["observability"]["contract"], CONTRACT)


class LocalCapacityTests(unittest.TestCase):
    def test_two_devices_do_not_share_a_project(self):
        left = FakeDaw.demo_project()
        right = FakeDaw.demo_project()
        frame = {
            "type": "command.exec_batch",
            "batch_id": "left-tempo",
            "expected_state_digest": left.project.state_digest(),
            "commands": [{"command_id": "tempo", "name": "project.set_tempo", "args": {"bpm": 140, "time_stretch_audio": False, "preserve_pitch": True}}],
        }
        self.assertTrue(left.handle_frame(frame)["ok"])
        self.assertEqual(left.project.tempo_bpm, 140)
        self.assertEqual(right.project.tempo_bpm, 90)
        self.assertNotEqual(session_channel("device-a"), session_channel("device-b"))

    def test_fake_daw_batches_stay_inside_the_quick_action_budget(self):
        daw = FakeDaw.demo_project()
        samples = []
        for index in range(40):
            started = time.perf_counter()
            result = daw.handle_frame({
                "type": "command.exec_batch",
                "batch_id": f"budget-{index}",
                "expected_state_digest": daw.project.state_digest(),
                "commands": [{"command_id": f"tempo-{index}", "name": "project.set_tempo", "args": {"bpm": 100, "time_stretch_audio": False, "preserve_pitch": True}}],
            })
            samples.append(time.perf_counter() - started)
            self.assertTrue(result["ok"])
        samples.sort()
        p95 = samples[max(0, int(len(samples) * 0.95) - 1)]
        self.assertLess(p95, 1.5)


async def _bridge_gateway(redis, daw: FakeDaw, session_id: str, stop: asyncio.Event, ready: asyncio.Event) -> None:
    pubsub = redis.pubsub()
    await pubsub.subscribe(relay.session_channel(session_id))
    ready.set()
    try:
        while not stop.is_set():
            msg = await pubsub.get_message(ignore_subscribe_messages=True, timeout=0.05)
            if not msg:
                await asyncio.sleep(0.005)
                continue
            frame = json.loads(msg["data"])
            reply = daw.handle_frame(frame)
            if reply is not None:
                if reply.get("type") == "command.result":
                    await relay.set_digest(redis, session_id, reply["state_digest"])
                assert await relay.publish_reply(redis, reply)
    finally:
        await pubsub.unsubscribe(relay.session_channel(session_id))
        await pubsub.aclose()


@pytest.mark.asyncio
async def test_quick_action_tempo_batches_stay_under_1_5s_on_the_bridge():
    """The worker path, not a direct FakeDaw call. Compose is not included."""
    redis = fakeredis_aio.FakeRedis()
    daw = FakeDaw.demo_project()
    stop = asyncio.Event()
    session_id, run_id = "sess-latency", "run-latency"
    ready = asyncio.Event()
    task = asyncio.create_task(_bridge_gateway(redis, daw, session_id, stop, ready))
    await ready.wait()
    await relay.set_run_session(redis, run_id, session_id)
    bridge = DawBridge(redis, session_id, run_id, get_contracts(), command_timeout=2, query_timeout=2, job_timeout=2)
    samples: list[float] = []
    try:
        async with bridge:
            for index in range(20):
                started = time.perf_counter()
                result = await bridge.batch(
                    [Command("project.set_tempo", {"bpm": 100, "time_stretch_audio": False, "preserve_pitch": True})],
                    label="tempo",
                    expected_state_digest=daw.project.state_digest(),
                    batch_id=f"tempo-{index}",
                )
                samples.append(time.perf_counter() - started)
                assert result.ok
    finally:
        stop.set()
        await task
        await redis.aclose()
    samples.sort()
    p95 = samples[max(0, int(len(samples) * 0.95) - 1)]
    assert p95 < 1.5
