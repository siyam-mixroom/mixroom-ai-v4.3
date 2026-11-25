"""Manual chunking, FAQ seeding, manifest fallback, and grounding retrieval. No model."""
from __future__ import annotations

import unittest
from pathlib import Path

from langchain_core.messages import AIMessage, HumanMessage

from ai_agent.context.builder import extractive_summary, trim_history
from ai_agent.contracts import get_contracts
from ai_agent.docs.chunk import audience_for, load_corpus
from ai_agent.docs.embed import LEXICAL, embed_lexical
from ai_agent.docs.ingest import check_corpus
from ai_agent.docs.search import MemoryDocStore, lookup, manifest_hits
from ai_agent.evals.conversation.cases import CASES
from ai_agent.evals.conversation.score import score_answer, score_retrieval
from ai_agent.storage.models import EMBEDDING_DIM
from fake_daw import FakeDaw


class CorpusTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.chunks, cls.faqs = load_corpus()
        cls.store = MemoryDocStore(cls.chunks, cls.faqs)

    def test_manuals_and_excludes(self):
        self.assertEqual(check_corpus(), [])
        sources = {c.source for c in self.chunks}
        self.assertIn("docs/MIXROOM_DAW_USER_MANUAL_EN.md", sources)
        self.assertIn("docs/MIXROOM_DAW_USER_MANUAL_KO.md", sources)
        self.assertTrue(any(c.audience == "engineering" for c in self.chunks))
        self.assertIsNone(audience_for(Path("docs/engineering/adr/0003-ai-v4-agent-architecture.md")))
        self.assertIsNone(audience_for(Path("docs/engineering/evidence/pro11_frozen_20261016/README.md")))
        self.assertEqual(audience_for(Path("docs/engineering/app_architecture.md")), "engineering")

    def test_faq_covers_sections_21_to_27(self):
        for language in ("en", "ko"):
            sections = {faq.section for faq in self.faqs if faq.language == language}
            self.assertTrue(set(range(21, 28)) <= sections)

    def test_screenshot_path_is_kept(self):
        self.assertTrue(any("assets/daw_manual/android_ai_chat.png" in c.text for c in self.chunks))

    def test_grounding_cases_retrieve_the_cited_facts(self):
        import asyncio

        contracts = get_contracts()

        async def run():
            for case in CASES:
                hits = await lookup(case["question"], self.store, {"commands": [], "queries": []}, contracts, language=case["language"])
                ok, why = score_retrieval(case, hits)
                self.assertTrue(ok, f"{case['id']}: {why}")
                self.assertTrue(all(h.kind != "manifest" for h in hits), case["id"])

        asyncio.run(run())

    def test_empty_store_falls_back_to_the_manifest(self):
        import asyncio

        daw = FakeDaw.demo_project()
        hits = asyncio.run(lookup("set the tempo", MemoryDocStore([]), daw.manifest(), get_contracts()))
        self.assertTrue(hits)
        self.assertTrue(all(hit.kind == "manifest" for hit in hits))
        self.assertIn("project.set_tempo", [hit.heading for hit in hits])

    def test_manifest_search_ignores_unknown_commands(self):
        hits = manifest_hits("tempo", {"commands": ["not.a.command"], "queries": []}, get_contracts())
        self.assertEqual(hits, [])

    def test_ungrounded_answer_fails_the_scorer(self):
        ok, why = score_answer(CASES[0], "Yes, Mixroom exports Dolby Atmos surround sound.")
        self.assertFalse(ok)
        self.assertIn("Dolby Atmos", why)

    def test_lexical_embedding_is_stable_and_1536(self):
        first = embed_lexical("export the project")
        self.assertEqual(len(first), EMBEDDING_DIM)
        self.assertEqual(first, embed_lexical("export the project"))
        self.assertEqual(LEXICAL, "lexical-v1")


class HistoryTests(unittest.TestCase):
    def test_overflow_keeps_the_latest_message_and_summarizes_the_rest(self):
        early = HumanMessage(content="x" * 400, id="m1")
        reply = AIMessage(content="y" * 400, id="m2")
        latest = HumanMessage(content="How do I export?", id="m3")
        kept, dropped, summary = trim_history([early, reply, latest], budget_tokens=30)
        self.assertEqual(kept[-1].id, "m3")
        self.assertIn(early, dropped)
        self.assertTrue(summary)
        self.assertIn("How do I export?", extractive_summary([latest]))
        self.assertNotIn("How do I export?", summary or "")
