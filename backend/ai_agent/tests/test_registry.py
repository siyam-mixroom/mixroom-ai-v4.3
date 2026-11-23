"""Model registry routing and cost logic (no provider SDKs needed)."""
from __future__ import annotations

import unittest
from pathlib import Path

from ai_agent.llm.registry import ModelRegistry, RegistryError

MODELS = Path(__file__).resolve().parent.parent / "ai_agent" / "llm" / "models.yaml"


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
            r.candidates_for("quick_action")

    def test_unknown_role(self):
        with self.assertRaises(RegistryError):
            ModelRegistry.from_file(MODELS).candidates_for("nope")

    def test_standard_tier_downgrades_advanced_roles(self):
        r = ModelRegistry.from_file(MODELS)
        self.assertEqual(r.candidates_for("composer", tier="standard")[0], r.tier_fallbacks["composer"])
        self.assertNotEqual(r.candidates_for("composer", tier="advanced")[0], r.tier_fallbacks["composer"])
        self.assertEqual(r.candidates_for("quick_action", tier="standard"), r.candidates_for("quick_action", tier="advanced"))

    def test_admin_override_goes_first(self):
        r = ModelRegistry.from_file(MODELS)
        r.overrides["conversation"] = {"model": "openai:gpt-5", "temperature": 0.9}
        self.assertEqual(r.candidates_for("conversation")[0], "openai:gpt-5")
        self.assertEqual(r.params_for("conversation")["temperature"], 0.9)

    def test_cost(self):
        r = ModelRegistry.from_file(MODELS)
        self.assertAlmostEqual(r.cost_usd("openai:gpt-5-mini", 1_000_000, 0), 0.25)
        self.assertAlmostEqual(r.cost_usd("openai:gpt-5-mini", 1_000_000, 1_000_000, cached_tokens=1_000_000), 2.03)
        self.assertEqual(r.cost_usd("unknown:model", 10, 10), 0.0)

    def test_every_candidate_has_pricing(self):
        r = ModelRegistry.from_file(MODELS)
        refs = {c for cfg in r.roles.values() for c in cfg.candidates} | set(r.embeddings) | set(r.tier_fallbacks.values())
        self.assertEqual(sorted(refs - set(r.pricing)), [])


if __name__ == "__main__":
    unittest.main()
