"""Plan caps. Local development does not enforce them."""
from __future__ import annotations

import unittest

from ai_agent.quota.service import QuotaService


class QuotaLimitTests(unittest.TestCase):
    def test_local_development_has_no_goal_or_prompt_cap(self):
        limits = QuotaService(unlimited=True).limits_for("free")
        self.assertIsNone(limits.ai_goal_runs_daily)
        self.assertIsNone(limits.ai_prompts_daily)
        self.assertIsNone(limits.ai_prompts_weekly)
        self.assertGreaterEqual(limits.goal_budget_usd, 100)
        self.assertEqual(limits.ai_model_tier, "standard")

    def test_enforced_plans_keep_the_free_goal_cap(self):
        limits = QuotaService(unlimited=False).limits_for("free")
        self.assertEqual(limits.ai_goal_runs_daily, 3)
        self.assertEqual(limits.ai_prompts_daily, 100)
        self.assertEqual(limits.goal_budget_usd, 0.5)
