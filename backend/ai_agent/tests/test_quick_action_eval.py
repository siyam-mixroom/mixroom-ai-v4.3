"""Gold Quick Action plans: they validate, they score, and the fake client applies them atomically."""
from __future__ import annotations

import unittest

from ai_agent.contracts import get_contracts
from ai_agent.evals.quick_action.cases import (
    VOCAL_CLIP,
    apply_commands,
    contract_cases,
    load_prompts,
    mechanical_cases,
    new_contract_daw,
    utterance_cases,
)
from ai_agent.evals.quick_action.score import score_commands
from ai_agent.graphs.agent.batch import CommandBatch
from ai_agent.graphs.agent.check import check_batch
from ai_agent.graphs.agent.snapshot import compact_snapshot
from fake_daw import FakeDaw
from fake_daw.catalog import EFFECTS, INSTRUMENTS, LIBRARY


class EvalSeedTests(unittest.TestCase):
    def test_every_live_prompt_is_a_case(self):
        prompts = load_prompts()
        cases = [c for c in utterance_cases() if c["source"].startswith("tools/")]
        self.assertEqual([p["name"] for p in prompts], [c["id"] for c in cases])
        self.assertEqual(len({c["id"] for c in utterance_cases()}), len(utterance_cases()))

    def test_gold_plans_validate_score_and_apply(self):
        contracts = get_contracts()
        for case in utterance_cases():
            daw = FakeDaw.demo_project()
            snap = compact_snapshot(daw.project.snapshot("essential", INSTRUMENTS, EFFECTS, len(LIBRARY)))
            before = daw.project.state_digest()
            ok, why = score_commands(case, case["reference"])
            self.assertTrue(ok, f"{case['id']}: {why}")
            if not case["reference"]:
                self.assertEqual(daw.project.state_digest(), before)
                continue
            checked = check_batch(CommandBatch.from_commands(case["reference"], "gold"), daw.manifest(), contracts, snap)
            self.assertTrue(checked.ok, f"{case['id']}: {checked.errors}")
            result = apply_commands(daw, checked.commands)
            self.assertTrue(result["ok"], f"{case['id']}: {result.get('error')}")
            mutating = any(contracts.commands[c["name"]].mutating for c in checked.commands)
            if mutating:
                self.assertNotEqual(daw.project.state_digest(), before, case["id"])
            else:
                self.assertEqual(daw.project.state_digest(), before, case["id"])
            if len(checked.commands) > 1 or checked.commands:
                self.assertEqual(len(daw.undo_stack), 1 if mutating or result["ok"] else 0)

    def test_a_wrong_plan_fails_the_scorer(self):
        tempo = next(c for c in mechanical_cases() if c["id"] == "tempo_100")
        ok, _ = score_commands(tempo, [{"name": "transport.restart", "args": {}}])
        self.assertFalse(ok)
        muddy = next(c for c in utterance_cases() if c["id"] == "mix_muddy")
        ok, _ = score_commands(muddy, [{"name": "row.delete", "args": {"row_id": 0}}])
        self.assertFalse(ok)

    def test_delete_vocal_is_the_destructive_gold_case(self):
        case = next(c for c in mechanical_cases() if c["id"] == "delete_vocal_clip")
        self.assertEqual(case["reference"][0]["args"]["clip_id"], VOCAL_CLIP)
        self.assertTrue(get_contracts().commands["clip.delete"].destructive)

    def test_state_contract_cases_are_atomic(self):
        for case in contract_cases():
            daw = new_contract_daw()
            before = daw.project.state_digest()
            result = apply_commands(daw, case["commands"])
            self.assertEqual(result["ok"], case["accepted"], f"{case['id']}: {result.get('error')}")
            if case["accepted"]:
                self.assertEqual(daw.project.rows[2].instrument_id, "mixroom.warm_pad")
                self.assertEqual(daw.project.clips["midi-clip"].notes[0].pitch, 60)
                self.assertEqual(len(daw.undo_stack), 1)
            else:
                self.assertTrue(result["rolled_back"])
                self.assertEqual(daw.project.state_digest(), before)
                self.assertEqual(daw.undo_stack, [])
