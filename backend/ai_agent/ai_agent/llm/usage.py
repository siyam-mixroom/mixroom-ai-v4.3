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

from ..context.builder import count_tokens
from ..observability.logging import get_logger
from ..storage import db as database
from ..storage.models import LlmCall

log = get_logger("llm.usage")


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


class UsageLimit(ValueError):
    """A prospective model call could not fit the remaining run budget."""


class UsageCallback(AsyncCallbackHandler):
    """Reserve projected cost and tokens per actual provider attempt."""

    raise_error = True

    def __init__(self, registry, *, run_id: str | None, user_id: str | None, role: str, budget_usd: float | None = None, persist: bool = True,
                 prior_cost_usd: float = 0.0, prior_tokens: int = 0, token_limit: int | None = None):
        self.registry, self.run_id, self.user_id, self.role, self.budget_usd, self.persist = registry, run_id, user_id, role, budget_usd, persist
        self.totals = UsageTotals()
        self.prior_cost_usd, self.prior_tokens, self.token_limit = prior_cost_usd, prior_tokens, token_limit
        self._starts: dict[UUID, tuple[float, str, str, int, float, dict[str, Any]]] = {}
        self._tasks: set[asyncio.Task] = set()
        self._capacity = asyncio.Condition()
        self.reserved_tokens = 0
        self.reserved_cost = 0.

    def over_budget(self) -> bool:
        return self.limit_reason() is not None

    def limit_reason(self, tokens: int = 0, cost_usd: float = 0.) -> str | None:
        cost = self.prior_cost_usd + self.totals.cost_usd
        consumed = self.prior_tokens + self.totals.input_tokens + self.totals.output_tokens
        if self.budget_usd is not None and cost + cost_usd >= self.budget_usd:
            return "The run reached its monetary model budget."
        if self.token_limit is not None and consumed + tokens >= self.token_limit:
            return "The run reached its model token budget."
        return None

    def _spawn(self, coro) -> None:
        task = asyncio.create_task(coro)
        self._tasks.add(task)
        task.add_done_callback(self._tasks.discard)

    async def flush(self) -> None:
        if self._tasks:
            await asyncio.gather(*self._tasks, return_exceptions=True)

    async def on_chat_model_start(self, serialized, messages, *, run_id: UUID, **kwargs) -> None:
        flattened = [message for batch in messages for message in batch]
        sizes = {kind: sum(count_tokens(message) for message in flattened if message.type == kind)
                 for kind in ("system", "human", "ai", "tool")}
        await self._reserve(serialized, kwargs, run_id, sum(sizes.values()), sizes)

    async def on_llm_start(self, serialized, prompts, *, run_id: UUID, **kwargs) -> None:
        estimated = sum(len(prompt.encode()) // 4 for prompt in prompts)
        await self._reserve(serialized, kwargs, run_id, estimated, {"text": estimated})

    async def _reserve(self, serialized, kwargs, run_id, prompt_tokens, sizes) -> None:
        metadata = kwargs.get("metadata") or {}
        if "mixroom_role" not in metadata:
            # Legacy callers provide accounting callbacks without reservations.
            self._starts[run_id] = (time.monotonic(), _model_ref_from(serialized, kwargs), self.role, 0, 0., {})
            return
        role = str(metadata["mixroom_role"])
        model_ref = _model_ref_from(serialized, kwargs)
        tool_bytes = int(metadata.get("mixroom_tools_bytes") or 0)
        input_budget = int(prompt_tokens * 1.2) + tool_bytes // 3 + 128
        output_budget = int(metadata.get("mixroom_output_limit") or 4096)
        reservation = input_budget + output_budget
        estimated_cost = self.registry.cost_usd(model_ref, input_budget, output_budget)
        dimensions = {"prompt_tokens_estimate": sizes, "tool_count": int(metadata.get("mixroom_tool_count") or 0),
                      "tool_schema_bytes": tool_bytes, "reserved_tokens": reservation, "estimated_cost_usd": estimated_cost,
                      "attempt": metadata.get("mixroom_attempt", "initial")}
        # Short, deterministic reporting remains available if the next call cannot fit.
        reserve_for_final = 1024 if role in {"composer", "goal_planner"} else 0
        if sections := metadata.get("mixroom_prompt_sections"):
            dimensions["prompt_sections"] = sections
        async with self._capacity:
            while self.limit_reason(self.reserved_tokens + reservation + reserve_for_final, self.reserved_cost + estimated_cost):
                if reason := self.limit_reason(reservation + reserve_for_final, estimated_cost):
                    log.info("llm.reservation_denied", role=role, model=model_ref, reason=reason, **dimensions)
                    raise UsageLimit(reason)
                await self._capacity.wait()
            self._starts[run_id] = (time.monotonic(), model_ref, role, reservation, estimated_cost, dimensions)
            self.reserved_tokens += reservation
            self.reserved_cost += estimated_cost

    async def on_llm_end(self, response: LLMResult, *, run_id: UUID, **kwargs) -> None:
        entry = self._starts.pop(run_id, None)
        if entry is None:
            return
        started, model_ref, role, reserved, estimate, dimensions = entry
        latency_ms = int((time.monotonic() - started) * 1000)
        usage = _extract_usage(response)
        model_ref = _refine_model_ref(response, model_ref)
        cost = self.registry.cost_usd(model_ref, usage["input"], usage["output"], usage["cached"])
        async with self._capacity:
            self.reserved_tokens -= reserved
            self.reserved_cost -= estimate
            t = self.totals
            t.input_tokens += usage["input"]
            t.output_tokens += usage["output"]
            t.cached_tokens += usage["cached"]
            t.cost_usd += cost
            t.calls += 1
            t.by_model[model_ref] = t.by_model.get(model_ref, 0) + 1
            self._capacity.notify_all()
        log.info("llm.call", model=model_ref, role=role, latency_ms=latency_ms,
                 **{f"tokens_{k}": v for k, v in usage.items()}, cost_usd=round(cost, 6), **dimensions)
        if self.persist:
            self._spawn(self._persist(model_ref, role, usage, latency_ms, cost, None))

    async def on_llm_error(self, error: BaseException, *, run_id: UUID, **kwargs) -> None:
        entry = self._starts.pop(run_id, None)
        if entry is None:
            return
        started, model_ref, role, reserved, estimate, dimensions = entry
        async with self._capacity:
            self.reserved_tokens -= reserved
            self.reserved_cost -= estimate
            self._capacity.notify_all()
        latency_ms = int((time.monotonic() - started) * 1000)
        detail = type(error).__name__
        log.warning("llm.call_failed", model=model_ref, role=role, error=detail, latency_ms=latency_ms, **dimensions)
        if self.persist:
            self._spawn(self._persist(model_ref, role, {"input": 0, "output": 0, "cached": 0}, latency_ms, 0.0, detail))

    async def _persist(self, model_ref: str, role: str, usage: dict[str, int], latency_ms: int, cost: float, error: str | None) -> None:
        provider, model = model_ref.split(":", 1) if ":" in model_ref else ("unknown", model_ref)
        try:
            async with database.session() as s:
                s.add(LlmCall(run_id=self.run_id, user_id=self.user_id, role=role, provider=provider, model=model,
                              input_tokens=usage["input"], output_tokens=usage["output"], cached_tokens=usage["cached"],
                              latency_ms=latency_ms, cost_usd=cost, error=error))
        except Exception as e:  # pragma: no cover - never fail a run on accounting
            log.warning("llm.usage_persist_failed", error=str(e))


def _extract_usage(response: LLMResult) -> dict[str, int]:
    out = {"input": 0, "output": 0, "cached": 0, "reasoning": 0}
    for gens in response.generations:
        for g in gens:
            msg = getattr(g, "message", None)
            um = getattr(msg, "usage_metadata", None) if msg is not None else None
            if um:
                out["input"] += int(um.get("input_tokens", 0))
                out["output"] += int(um.get("output_tokens", 0))
                details = um.get("input_token_details") or {}
                out["cached"] += int(details.get("cache_read", 0))
                out["reasoning"] += int((um.get("output_token_details") or {}).get("reasoning", 0))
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
