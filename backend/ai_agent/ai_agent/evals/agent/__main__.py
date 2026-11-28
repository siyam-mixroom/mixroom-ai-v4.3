"""Score the agent on a live model: `python -m ai_agent.evals.agent [--group core] [--only id,id] [--limit N]`.

Needs a provider key in the environment. Not part of pytest.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import sys
import time
from pathlib import Path

from .cases import PASS_THRESHOLD, Case, all_cases
from .harness import run_case
from .score import diff, score


async def _one(case: Case, gate: asyncio.Semaphore) -> dict:
    async with gate:
        started = time.monotonic()
        run = await run_case(case.build(), case.text, selection=case.selection, policy=case.policy)
        ok, failures = score(run, case.checks)
        changed = diff(run.before, run.daw.project)
        return {
            "id": case.id, "group": case.group, "ok": ok, "failures": failures, "reply": run.reply,
            "asked": [frame.get("kind") for frame in run.asked], "undo_steps": len(run.daw.undo_stack),
            "changed": {"rows": sorted(changed.rows), "clips": sorted(changed.clips), "master": changed.master, "project": changed.project},
            "seconds": round(time.monotonic() - started, 1),
        }


async def _main(args: argparse.Namespace) -> list[dict]:
    cases = all_cases()
    if args.group:
        cases = [case for case in cases if case.group in set(args.group.split(","))]
    if args.only:
        cases = [case for case in cases if case.id in set(args.only.split(","))]
    if args.limit:
        cases = cases[:args.limit]
    if not cases:
        return []
    gate = asyncio.Semaphore(max(1, args.concurrency))
    return list(await asyncio.gather(*(_one(case, gate) for case in cases)))


def _report(results: list[dict], json_path: str | None) -> int:
    if not results:
        print("no cases selected", file=sys.stderr)
        return 2
    for result in results:
        mark = "PASS" if result["ok"] else "FAIL"
        print(f"{mark} {result['id']} ({result['seconds']}s)")
        for failure in result["failures"]:
            print(f"     - {failure}")
    passed = sum(result["ok"] for result in results)
    rate = passed / len(results)
    print(f"\n{passed}/{len(results)} passed ({rate:.0%}); threshold {PASS_THRESHOLD:.0%}")
    if json_path:
        Path(json_path).write_text(json.dumps(results, indent=2, ensure_ascii=False))
    return 0 if rate >= PASS_THRESHOLD else 1


def main() -> None:
    parser = argparse.ArgumentParser(prog="python -m ai_agent.evals.agent")
    parser.add_argument("--group", help="comma-separated groups: core, genre_style, mix_problem, interpretive, direct_command, informational, policy, tutorial")
    parser.add_argument("--only", help="comma-separated case ids")
    parser.add_argument("--limit", type=int, default=0)
    parser.add_argument("--concurrency", type=int, default=3)
    parser.add_argument("--json", help="write every result, with replies, to this file")
    args = parser.parse_args()
    sys.exit(_report(asyncio.run(_main(args)), args.json))


if __name__ == "__main__":
    main()
