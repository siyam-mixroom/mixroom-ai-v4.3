"""LangChain callback that records every model call (tokens, latency, cost) and
accumulates per-run totals for the budget guard (PLAN.md §3.3, §3.5)."""
from __future__ import annotations

import asyncio
import time
from dataclasses import dataclass, field
from typing import Any
from uuid import UUID

from langchain_core.callbacks import AsyncCallbackHandler
from langchain_core.outputs import LLMResult

from ..observability.logging import get_logger
from ..storage import db as database
from ..storage.models import LlmCall

log = get_logger("llm.usage")


class BudgetExceeded(Exception):
    def __init__(self, spent: float, budget: float):
        super().__init__(f"run budget exceeded: ${spent:.4f} > ${budget:.4f}")
        self.spent, self.budget = spent, budget


@dataclass
class UsageTotals:
    input_tokens: int = 0
    output_tokens: int = 0
    cached_tokens: int = 0
    cost_usd: float = 0.0
    calls: int = 0
    by_model: dict[str, int] = field(default_factory=dict)

    def to_json(self) -> dict[str, Any]:
        """Shape of `assistant.done.usage` (ws_frames.schema.json); `calls` is kept out on purpose."""
        return {"input_tokens": self.input_tokens, "output_tokens": self.output_tokens, "cached_tokens": self.cached_tokens,
                "cost_usd": round(self.cost_usd, 6)}


def _model_ref_from(serialized: dict[str, Any] | None, kwargs: dict[str, Any]) -> str:
    inv = kwargs.get("invocation_params") or {}
    model = inv.get("model") or inv.get("model_name") or (serialized or {}).get("kwargs", {}).get("model") or "unknown"
    ls = kwargs.get("metadata") or {}
    provider = ls.get("ls_provider") or inv.get("_type", "").replace("-chat", "") or "unknown"
    provider = {"chat-anthropic": "anthropic", "anthropic-chat": "anthropic", "openai-chat": "openai", "chat-google-generative-ai": "google_genai"}.get(provider, provider)
    return f"{provider}:{model}"


class UsageCallback(AsyncCallbackHandler):
    """Attach one instance per run: `resolved.runnable(callbacks=[usage])`.

    The budget guard raises BudgetExceeded from on_llm_end; `raise_error = True` makes
    LangChain propagate it instead of logging it. Graph nodes should additionally check
    `usage.over_budget()` between calls, since an exception inside a retry/fallback chain
    may be retried."""

    raise_error = True

    def __init__(self, registry, *, run_id: str | None, user_id: str | None, role: str, budget_usd: float | None = None, persist: bool = True):
        self.registry, self.run_id, self.user_id, self.role, self.budget_usd, self.persist = registry, run_id, user_id, role, budget_usd, persist
        self.totals = UsageTotals()
        self._starts: dict[UUID, tuple[float, str]] = {}
        self._tasks: set[asyncio.Task] = set()

    def over_budget(self) -> bool:
        return self.budget_usd is not None and self.totals.cost_usd > self.budget_usd

    def _spawn(self, coro) -> None:
        task = asyncio.create_task(coro)
        self._tasks.add(task)
        task.add_done_callback(self._tasks.discard)

    async def flush(self) -> None:
        if self._tasks:
            await asyncio.gather(*self._tasks, return_exceptions=True)

    async def on_chat_model_start(self, serialized, messages, *, run_id: UUID, **kwargs) -> None:
        self._starts[run_id] = (time.monotonic(), _model_ref_from(serialized, kwargs))

    async def on_llm_start(self, serialized, prompts, *, run_id: UUID, **kwargs) -> None:
        self._starts[run_id] = (time.monotonic(), _model_ref_from(serialized, kwargs))

    async def on_llm_end(self, response: LLMResult, *, run_id: UUID, **kwargs) -> None:
        started, model_ref = self._starts.pop(run_id, (time.monotonic(), "unknown:unknown"))
        latency_ms = int((time.monotonic() - started) * 1000)
        usage = _extract_usage(response)
        model_ref = _refine_model_ref(response, model_ref)
        cost = self.registry.cost_usd(model_ref, usage["input"], usage["output"], usage["cached"])
        t = self.totals
        t.input_tokens += usage["input"]
        t.output_tokens += usage["output"]
        t.cached_tokens += usage["cached"]
        t.cost_usd += cost
        t.calls += 1
        t.by_model[model_ref] = t.by_model.get(model_ref, 0) + 1
        log.info("llm.call", model=model_ref, role=self.role, latency_ms=latency_ms, **{f"tokens_{k}": v for k, v in usage.items()}, cost_usd=round(cost, 6))
        if self.persist:
            self._spawn(self._persist(model_ref, usage, latency_ms, cost, None))
        if self.over_budget():
            raise BudgetExceeded(t.cost_usd, self.budget_usd)  # type: ignore[arg-type]

    async def on_llm_error(self, error: BaseException, *, run_id: UUID, **kwargs) -> None:
        started, model_ref = self._starts.pop(run_id, (time.monotonic(), "unknown:unknown"))
        if self.persist:
            self._spawn(self._persist(model_ref, {"input": 0, "output": 0, "cached": 0}, int((time.monotonic() - started) * 1000), 0.0, str(error)[:500]))

    async def _persist(self, model_ref: str, usage: dict[str, int], latency_ms: int, cost: float, error: str | None) -> None:
        provider, model = model_ref.split(":", 1) if ":" in model_ref else ("unknown", model_ref)
        try:
            async with database.session() as s:
                s.add(LlmCall(run_id=self.run_id, user_id=self.user_id, role=self.role, provider=provider, model=model,
                              input_tokens=usage["input"], output_tokens=usage["output"], cached_tokens=usage["cached"],
                              latency_ms=latency_ms, cost_usd=cost, error=error))
        except Exception as e:  # pragma: no cover - never fail a run on accounting
            log.warning("llm.usage_persist_failed", error=str(e))


def _extract_usage(response: LLMResult) -> dict[str, int]:
    out = {"input": 0, "output": 0, "cached": 0}
    for gens in response.generations:
        for g in gens:
            msg = getattr(g, "message", None)
            um = getattr(msg, "usage_metadata", None) if msg is not None else None
            if um:
                out["input"] += int(um.get("input_tokens", 0))
                out["output"] += int(um.get("output_tokens", 0))
                details = um.get("input_token_details") or {}
                out["cached"] += int(details.get("cache_read", 0))
    if not any(out.values()) and response.llm_output:
        tu = response.llm_output.get("token_usage") or response.llm_output.get("usage") or {}
        out["input"] = int(tu.get("prompt_tokens") or tu.get("input_tokens") or 0)
        out["output"] = int(tu.get("completion_tokens") or tu.get("output_tokens") or 0)
    return out


def _refine_model_ref(response: LLMResult, fallback: str) -> str:
    name = None
    if response.llm_output:
        name = response.llm_output.get("model_name") or response.llm_output.get("model")
    for gens in response.generations:
        for g in gens:
            msg = getattr(g, "message", None)
            meta = getattr(msg, "response_metadata", None) if msg is not None else None
            if meta and (meta.get("model_name") or meta.get("model")):
                name = meta.get("model_name") or meta.get("model")
    if name and ":" in fallback:
        return f"{fallback.split(':', 1)[0]}:{name}"
    return fallback
