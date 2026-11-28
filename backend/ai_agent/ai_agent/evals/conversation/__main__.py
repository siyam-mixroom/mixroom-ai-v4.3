"""Score help-question grounding: `python -m ai_agent.evals.conversation [--live]`.

Retrieval is scored offline against the approved manual. With --live, the
agent answers each question on a live model and the answer is checked for
claims the manual doesn't make, with the project left unchanged.
"""
from __future__ import annotations

import argparse
import asyncio
import sys

from fake_daw import FakeDaw

from ...contracts import get_contracts
from ...docs.chunk import load_corpus
from ...docs.search import MemoryDocStore, lookup
from ..agent.harness import run_case
from ..agent.score import honest, unchanged
from .cases import CASES, PASS_THRESHOLD
from .score import score_answer, score_retrieval


async def _main(live: bool) -> int:
    chunks, faqs = load_corpus()
    store = MemoryDocStore(chunks, faqs)
    results = []
    for case in CASES:
        hits = await lookup(case["question"], store, {}, get_contracts(), language=case["language"])
        ok, why = score_retrieval(case, hits)
        reasons = [] if ok else [why]
        if live:
            run = await run_case(FakeDaw.demo_project(), case.get("customer_question") or case["question"], policy="decline")
            for check in (unchanged(), honest()):
                passed, reason = check(run)
                if not passed:
                    reasons.append(reason)
            passed, reason = score_answer(case, run.reply)
            if not passed or run.error:
                reasons.append(run.error or reason)
        results.append((case["id"], not reasons, reasons))
    for case_id, ok, reasons in results:
        print(f"{'PASS' if ok else 'FAIL'} {case_id}")
        for reason in reasons:
            print(f"     - {reason}")
    passed = sum(ok for _id, ok, _reasons in results)
    rate = passed / len(results)
    print(f"\n{passed}/{len(results)} passed ({rate:.0%}); threshold {PASS_THRESHOLD:.0%}")
    return 0 if rate >= PASS_THRESHOLD else 1


def main() -> None:
    parser = argparse.ArgumentParser(prog="python -m ai_agent.evals.conversation")
    parser.add_argument("--live", action="store_true", help="also ask the agent on a live model")
    sys.exit(asyncio.run(_main(parser.parse_args().live)))


if __name__ == "__main__":
    main()
