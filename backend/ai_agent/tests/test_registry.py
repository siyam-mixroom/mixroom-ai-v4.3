"""Model registry routing and cost logic (no provider SDKs needed)."""
from __future__ import annotations

import asyncio
import unittest
from pathlib import Path

import pytest
from langchain_core.language_models.fake_chat_models import FakeListChatModel
from langchain_core.messages import HumanMessage
from langchain_core.rate_limiters import BaseRateLimiter

from ai_agent.llm.registry import ModelRegistry, RegistryError, ResolvedModel
from ai_agent.llm.usage import UsageCallback, UsageLimit

MODELS = Path(__file__).resolve().parent.parent / "ai_agent" / "llm" / "models.yaml"


async def test_role_metadata_and_in_flight_budget_prevent_a_second_model_call(monkeypatch):
    entered, release = asyncio.Event(), asyncio.Event()
    recorded = []

    class Gate(BaseRateLimiter):
        def acquire(self, *, blocking=True):
            raise AssertionError("The asynchronous fixture should not use the synchronous provider")

        async def aacquire(self, *, blocking=True):
            entered.set()
            await release.wait()
            return True

    async def record(_model, role, _usage, _latency, _cost, _error):
        recorded.append(role)

    class MeasuredModel(FakeListChatModel):
        def _generate(self, *args, **kwargs):
            result = super()._generate(*args, **kwargs)
            result.generations[0].message.usage_metadata = {"input_tokens": 200, "output_tokens": 20, "total_tokens": 220}
            return result

    registry = ModelRegistry.from_file(MODELS)
    usage = UsageCallback(registry, run_id=None, user_id=None, role="agent", token_limit=1800)
    monkeypatch.setattr(usage, "_persist", record)
    model = MeasuredModel(responses=["scripted"], rate_limiter=Gate())
    resolved = ResolvedModel("composer", "openai:gpt-6-luna", [], [model], 500)
    chain = resolved.runnable(callbacks=[usage])
    first = asyncio.create_task(chain.ainvoke([HumanMessage(content="Write a bass part.")]))
    second = None
    try:
        await asyncio.wait_for(entered.wait(), timeout=2)
        assert usage.reserved_tokens > 500
        second = asyncio.create_task(chain.ainvoke([HumanMessage(content="Write a lead.")]))
        await asyncio.sleep(.05)
        assert not second.done()
        assert usage.totals.calls == 0
    finally:
        release.set()
        await first
    assert second is not None
    with pytest.raises(UsageLimit, match="model token budget"):
        await asyncio.wait_for(second, timeout=5)
    await usage.flush()
    assert usage.totals.calls == 1
    assert usage.reserved_tokens == 0
    assert recorded == ["composer"]


class RegistryTests(unittest.TestCase):
    def test_all_roles_resolve_with_all_providers(self):
        r = ModelRegistry.from_file(MODELS)
        for role in r.roles:
            self.assertTrue(r.candidates_for(role))

    def test_missing_provider_is_skipped(self):
        r = ModelRegistry.from_file(MODELS, available_providers={"openai"})
        self.assertTrue(all(c.startswith("openai:") for c in r.candidates_for("composer")))

    def test_no_provider_raises(self):
        r = ModelRegistry.from_file(MODELS, available_providers=set())
        with self.assertRaises(RegistryError):
            r.candidates_for("agent")

    def test_unknown_role(self):
        with self.assertRaises(RegistryError):
            ModelRegistry.from_file(MODELS).candidates_for("nope")

    def test_every_role_is_luna_on_fast_with_its_own_reasoning(self):
        r = ModelRegistry.from_file(MODELS)
        expected = {
            "summarizer": "none",
            "agent": "high",
            "goal_planner": "high",
            "composer": "high",
        }
        self.assertEqual(set(expected), set(r.roles))
        for role, effort in expected.items():
            self.assertEqual(r.candidates_for(role), ["openai:gpt-6-luna"])
            self.assertEqual(r.candidates_for(role, tier="standard"), ["openai:gpt-6-luna"])
            params = r.params_for(role)
            self.assertEqual(params["service_tier"], "fast")
            self.assertEqual(params["reasoning_effort"], effort)
        self.assertAlmostEqual(r.cost_usd("openai:gpt-6-luna", 1_000_000, 1_000_000, cached_tokens=1_000_000), 1.02)

    def test_admin_override_goes_first(self):
        r = ModelRegistry.from_file(MODELS)
        r.overrides["agent"] = {"model": "openai:gpt-5", "temperature": 0.9}
        self.assertEqual(r.candidates_for("agent")[0], "openai:gpt-5")
        self.assertEqual(r.params_for("agent")["temperature"], 0.9)

    def test_cost(self):
        r = ModelRegistry.from_file(MODELS)
        self.assertAlmostEqual(r.cost_usd("openai:gpt-5-mini", 1_000_000, 0), 0.25)
        self.assertAlmostEqual(r.cost_usd("openai:gpt-5-mini", 1_000_000, 1_000_000, cached_tokens=1_000_000), 2.03)
        self.assertEqual(r.cost_usd("unknown:model", 10, 10), 0.0)

    def test_gemini_cache_attaches_only_when_a_name_is_configured(self):
        from langchain_core.messages import HumanMessage, SystemMessage

        system = SystemMessage(content="Stay in key.")
        human = HumanMessage(content="hi")
        plain = ModelRegistry.prepare_messages("google_genai", [system, human], cache_name="")
        self.assertEqual(plain[0].content, "Stay in key.")
        self.assertEqual(getattr(plain[0], "additional_kwargs", {}), {})
        cached = ModelRegistry.prepare_messages("google_genai", [system, human], cache_name="cachedContents/mixroom")
        self.assertEqual(cached[0].additional_kwargs["cached_content"], "cachedContents/mixroom")
        self.assertEqual(cached[0].content, "Stay in key.")
        self.assertIs(cached[1], human)
        self.assertEqual(ModelRegistry.prepare_messages("openai", [system], cache_name="cachedContents/mixroom")[0], system)

    def test_every_candidate_has_pricing(self):
        r = ModelRegistry.from_file(MODELS)
        refs = {c for cfg in r.roles.values() for c in cfg.candidates} | set(r.embeddings) | set(r.tier_fallbacks.values())
        self.assertEqual(sorted(refs - set(r.pricing)), [])


if __name__ == "__main__":
    unittest.main()
