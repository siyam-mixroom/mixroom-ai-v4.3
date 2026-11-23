"""Cross-provider smoke test: the same tool-calling + structured-output prompt on
every configured provider (PLAN.md milestone 2).

    uv run python -m ai_agent.llm.smoke            # all providers with keys
    uv run python -m ai_agent.llm.smoke --role quick_action

Exit code 1 if any provider fails. Uses the real APIs; costs a few cents.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import time

from langchain_core.messages import HumanMessage, SystemMessage
from langchain_core.tools import StructuredTool
from pydantic import BaseModel, Field

from .registry import PROVIDER_ENV, ModelRegistry
from .usage import UsageCallback


class TempoCommand(BaseModel):
    bpm: float = Field(ge=20, le=400)
    time_stretch_audio: bool
    preserve_pitch: bool


class CommandBatch(BaseModel):
    commands: list[TempoCommand]
    reason: str


def _tool() -> StructuredTool:
    def set_tempo(bpm: float, time_stretch_audio: bool, preserve_pitch: bool) -> str:
        return json.dumps({"ok": True, "bpm": bpm})
    return StructuredTool.from_function(set_tempo, name="project_set_tempo", description="Set the project tempo in BPM.")


async def check_provider(registry: ModelRegistry, model_ref: str) -> tuple[bool, str]:
    usage = UsageCallback(registry, run_id=None, user_id=None, role="smoke", persist=False)
    started = time.monotonic()
    try:
        model = registry.raw(model_ref, temperature=0, max_tokens=512).with_config(callbacks=[usage])
        system = [SystemMessage(content="You control a DAW. Use tools when asked to change the project.")]
        # 1) tool calling
        bound = model.bind_tools([_tool()])
        resp = await bound.ainvoke(registry.prepare_messages(model_ref.split(":")[0], system + [HumanMessage(content="Set the tempo to 128 BPM, keep audio pitch, no stretching.")]))
        calls = getattr(resp, "tool_calls", [])
        if not calls or calls[0]["name"] != "project_set_tempo" or abs(float(calls[0]["args"]["bpm"]) - 128) > 0.01:
            return False, f"tool call wrong: {calls}"
        # 2) structured output
        structured = model.with_structured_output(CommandBatch)
        out = await structured.ainvoke(system + [HumanMessage(content="Produce a batch with one command setting the tempo to 96 BPM with time stretching and pitch preserved.")])
        if not isinstance(out, CommandBatch) or not out.commands or abs(out.commands[0].bpm - 96) > 0.01:
            return False, f"structured output wrong: {out}"
        # 3) streaming
        chunks = 0
        async for _ in model.astream([HumanMessage(content="Reply with the words: streaming works")]):
            chunks += 1
        if chunks == 0:
            return False, "no stream chunks"
        t = usage.totals
        return True, f"ok in {time.monotonic() - started:.1f}s, {t.calls} calls, {t.input_tokens}/{t.output_tokens} tokens, ${t.cost_usd:.4f}"
    except Exception as e:
        return False, f"{type(e).__name__}: {str(e)[:200]}"


async def main_async(role: str | None) -> int:
    registry = ModelRegistry.from_settings()
    if not registry.available:
        print("no provider keys configured (set ANTHROPIC_API_KEY / OPENAI_API_KEY / GOOGLE_API_KEY)")
        return 1
    refs = registry.candidates_for(role) if role else sorted({c for r in registry.roles.values() for c in r.candidates if c.split(":")[0] in registry.available})
    failures = 0
    for ref in refs:
        ok, msg = await check_provider(registry, ref)
        print(f"{'PASS' if ok else 'FAIL'} {ref}: {msg}")
        failures += 0 if ok else 1
    missing = sorted(set(PROVIDER_ENV) - registry.available)
    if missing:
        print(f"skipped providers without keys: {missing}")
    return 1 if failures else 0


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--role", default=None)
    args = ap.parse_args()
    raise SystemExit(asyncio.run(main_async(args.role)))


if __name__ == "__main__":
    main()
