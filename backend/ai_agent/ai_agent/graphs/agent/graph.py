"""The primary LangGraph conversation, scoped to a user, project and chat.

The graph answers directly, requests typed tools or pauses for user input.
Related commands from one model response form one verified DAW transaction.
Production returns a structured result to this graph for further work.
"""
from __future__ import annotations

import asyncio
import contextvars
import dataclasses
import json
import time
from collections.abc import Mapping
from typing import Annotated, Any, TypedDict

from langchain_core.messages import AIMessage, BaseMessage, HumanMessage, RemoveMessage, ToolMessage
from langgraph.config import get_config
from langgraph.graph import END, START, StateGraph
from langgraph.graph.message import REMOVE_ALL_MESSAGES, add_messages
from langgraph.types import Command as GraphCommand
from langgraph.types import interrupt
from pydantic import ValidationError

from ...bridge.daw_bridge import BridgeError, Command
from ...config import get_settings
from ...observability.logging import get_logger
from ...tools.results import encode_query_result, fit_json, is_truncated
from ...tools.specs import tool_name_for
from .. import dispatch
from ..common import interrupt_value, stable_id, stream_model, stream_text
from .batch import CommandBatch
from .check import COMPOSE_NAMES, VIEW_ONLY, can_mutate, check_batch
from .confirm import CONFIRM_OPTIONS, confirmation_prompt, is_confirmed
from .notes_check import note_problems
from .planning import PlanUpdate
from .project_checkpoints import MAX_CHECKPOINTS, MAX_NOTE_CLIPS, capture, compare
from .prompt import SUMMARY_RULES, summary_input, system_prompt
from .receipts import command_receipts, snapshot_changes
from .snapshot import compact_snapshot
from .tools import (
    ASK,
    COMPOSE,
    DECIDE,
    EVALUATE_MIDI,
    PLAN_READ,
    PLAN_UPDATE,
    PRODUCE,
    PROJECT_CHECKPOINT,
    PROJECT_COMPARE,
    REFINE_MIDI,
    REFINE_TRUE_PEAK,
    REFINE_WHOLE_SONG_PEAK,
    RESUME_PRODUCTION,
    VERIFY_MIDI_REFINEMENT,
    AgentTools,
    agent_tools,
)

log = get_logger("agent")
NO_ANSWER = "I couldn't answer that."
CANCELLED = "Cancelled. I didn't change the project."
STEP_LIMIT = "I stopped after several steps without finishing. Tell me what to try next."
KEEP_TOOL_CHARS = 1500
_RESULT_CHARS = 12_000
_CUT_OFF = {"ok": False, "error": "cancelled", "message": "This step was cut off before it finished. Nothing more was applied."}
_MIDI_VERIFICATION_ACTION = {
    "applied_verification_unavailable": "The MIDI edit was saved. Audio verification is still pending. "
                                        "You can ask me to verify the saved edit without changing it.",
    "applied_verification_mismatch": "The MIDI edit was saved. The final result differs from the approved comparison. "
                                      "Review the edited clip and use Undo if the edit is still your latest action.",
}


class AgentState(TypedDict, total=False):
    messages: Annotated[list[BaseMessage], add_messages]
    summary: str
    snapshot_text: str
    phase: str
    tool_rounds: int
    tool_operations: int
    repeated_calls: int
    previous_calls: str
    productions: int
    production_approval: str | None
    budget_reason: str
    task_plan: dict[str, Any] | None
    project_checkpoints: list[dict[str, Any]]
    pending: dict[str, Any] | None
    plan_pending: dict[str, Any] | None
    result_text: str
    receipts: list[dict[str, Any]]
    steering_ids: list[str]
    peak_refinement_attempted: bool
    whole_song_peak_attempted: bool
    midi_refinement_attempted: bool
    midi_refinement_outcome: dict[str, Any] | None
    midi_verification_retry: dict[str, Any] | None
    production_record: dict[str, Any] | None
    production_outcome: dict[str, Any] | None
    active_run_id: str
    replan: bool
    stop: bool


def _cfg() -> dict[str, Any]:
    return get_config().get("configurable") or {}


def thread_id(ctx: dispatch.JobContext) -> str:
    """Per user and chat. A shared project carries one chat id for everyone who opens it."""
    identity = json.dumps([ctx.user_id, ctx.project_id, ctx.payload.get("conversation_id") or ctx.run_id], separators=(",", ":"))
    return f"agent:project:{identity}"


async def prepare(state: AgentState) -> dict[str, Any]:
    from ...context.builder import rolling_summary, trim_history

    cfg = _cfg()
    ctx: dispatch.JobContext = cfg["ctx"]
    await ctx.bridge.status("running", mode=ctx.mode, phase="build_context", progress=0.15, message="Reading the project")
    started = time.monotonic()
    snapshot_text = await _snapshot_text(ctx)
    history = list(state.get("messages") or [])
    user = HumanMessage(content=ctx.payload.get("text") or "", id=f"user:{ctx.run_id}")
    if all(message.id != user.id for message in history):
        history.append(user)
    repaired = repair_history(history, user.id)
    budget = int(ctx.meta.get("history_token_budget") or get_settings().agent_history_tokens)
    kept, dropped, _ = trim_history(repaired, budget_tokens=budget, summarizer=lambda _messages: "")
    summary = state.get("summary") or ""
    if dropped:
        summary = await rolling_summary(summary, dropped, summarize=cfg.get("summarizer"))
    ctx.meta.setdefault("latency_ms", {})["context"] = round((time.monotonic() - started) * 1000)
    return {
        "messages": [RemoveMessage(id=REMOVE_ALL_MESSAGES), *kept],
        "summary": summary,
        "snapshot_text": snapshot_text,
        "phase": "build_context",
        "tool_rounds": 0,
        "tool_operations": 0,
        "previous_calls": "",
        "repeated_calls": 0,
        "productions": 0,
        "task_plan": None,
        "plan_pending": None,
        "production_approval": None,
        "production_outcome": None,
        "budget_reason": "",
        "pending": None,
        "result_text": "",
        "receipts": [],
        "steering_ids": [],
        "peak_refinement_attempted": False,
        "whole_song_peak_attempted": False,
        "midi_refinement_attempted": False,
        "midi_refinement_outcome": None,
        "active_run_id": ctx.run_id,
        "replan": False,
        "stop": False,
    }


def repair_history(history: list[BaseMessage], current_id: str | None) -> list[BaseMessage]:
    """Answer tool calls a cancel or crash left open, and cut long tool results from earlier turns."""
    answered = {message.tool_call_id for message in history if isinstance(message, ToolMessage)}
    current = next((index for index, message in enumerate(history) if message.id == current_id), len(history))
    out: list[BaseMessage] = []
    for index, message in enumerate(history):
        if isinstance(message, ToolMessage) and index < current and isinstance(message.content, str) and len(message.content) > KEEP_TOOL_CHARS:
            message = ToolMessage(content=_shorten(message.content), tool_call_id=message.tool_call_id,
                                  name=message.name, id=message.id)
        out.append(message)
        if isinstance(message, AIMessage):
            for call in message.tool_calls or []:
                if (call_id := call.get("id")) and call_id not in answered:
                    out.append(_tool_message(call, _CUT_OFF))
                    answered.add(call_id)
    return out


def _shorten(content: str) -> str:
    try:
        return fit_json(json.loads(content), KEEP_TOOL_CHARS)
    except ValueError:
        return content[:KEEP_TOOL_CHARS] + " [cut]"


async def agent(state: AgentState) -> dict[str, Any]:
    from ...context.builder import compact_active_history, count_tokens, prompt_messages
    from ...llm.usage import UsageLimit

    cfg = _cfg()
    ctx: dispatch.JobContext = cfg["ctx"]
    if int(state.get("tool_rounds") or 0) and await _cancelled(ctx):
        text = "Stopped."
        return {"messages": [AIMessage(content=text)], "stop": True, "result_text": text, "phase": "agent"}
    steering = await _steering(ctx, state.get("steering_ids") or [])
    if steering:
        ctx.meta["steering_seen"] = steering["steering_ids"]
    task = state.get("task_plan")
    snapshot = state.get("snapshot_text") or ""
    if task:
        snapshot += "\nCurrent task plan (working notes): " + _dump(task)
    settings = get_settings()
    history, progress = compact_active_history([*(state.get("messages") or []), *steering.get("messages", [])],
                                               current_id=f"user:{state.get('active_run_id')}", token_budget=settings.agent_history_tokens)
    summary = "\n".join(item for item in (state.get("summary"), progress) if item)
    prompt = prompt_messages(cfg["system"], summary, snapshot, history)
    prompt_sections = {"snapshot_bytes": len((state.get("snapshot_text") or "").encode()),
                       "history_messages": len(history), "history_tokens_estimate": count_tokens(history),
                       "tool_result_bytes": sum(len(message.content.encode()) for message in history
                                                if isinstance(message, ToolMessage) and isinstance(message.content, str))}
    if reason := cfg["usage"].limit_reason():
        return await limit({**state, "budget_reason": reason})
    timeout = settings.agent_production_timeout_seconds if state.get("productions") else settings.agent_turn_timeout_seconds
    remaining = timeout - (time.monotonic() - cfg["started"])
    if remaining <= 0:
        return await limit({**state, "budget_reason": "The run reached its time limit."})
    try:
        async with asyncio.timeout(remaining):
            response = await _complete(cfg, prompt, stream_reply=not task, pending_plan=bool(state.get("plan_pending")),
                                       prompt_sections=prompt_sections)
    except UsageLimit as exc:
        return await limit({**state, "budget_reason": str(exc)})
    except TimeoutError:
        return await limit({**state, "budget_reason": "The model did not respond before the time limit."})
    if not isinstance(response, AIMessage):
        response = AIMessage(content=getattr(response, "content", None) or str(response))
    latest = await _steering(ctx, ctx.meta.get("steering_seen") or [], close=not response.tool_calls)
    if latest:
        return {**latest, "messages": steering.get("messages", []) + latest["messages"], "replan": True, "phase": "agent"}
    return {**steering, "messages": [*steering.get("messages", []), response], "phase": "agent", "replan": False}


async def _steering(ctx: dispatch.JobContext, seen: list[str], *, close: bool = False) -> dict[str, Any]:
    updates = await ctx.bridge.steering(seen, close_if_empty=close)
    if not updates:
        ctx.meta["steering_seen"] = seen
        return {}
    return {"steering_ids": [*seen, *(entry["id"] for entry in updates)],
            "messages": [HumanMessage(content=entry["text"], id=f"steering:{entry['id']}") for entry in updates],
            "production_approval": None}


async def _complete(cfg: dict[str, Any], prompt: list[BaseMessage], *, stream_reply: bool, pending_plan: bool,
                    prompt_sections: dict[str, int]) -> Any:
    ctx: dispatch.JobContext = cfg["ctx"]
    kit = cfg["kit"]
    tools = kit.tools
    if (ctx.payload.get("selection") or {}).get("references"):
        tools = [tool for tool in tools if kit.kind_of(tool.name) == "read" or tool.name == COMPOSE]
    model = cfg.get("chat_model")
    if model is not None:
        bound = model.bind_tools(tools) if hasattr(model, "bind_tools") else model
        if hasattr(bound, "astream"):
            return await stream_model(ctx, bound, prompt, stream_reply=stream_reply)
        return await bound.ainvoke(prompt)
    if pending_plan:
        available = {DECIDE, ASK, PLAN_READ, PLAN_UPDATE, EVALUATE_MIDI, "query_project_snapshot", "docs_search"}
        tools = [tool for tool in tools if tool.name in available]
    from ...llm.registry import get_registry
    from ...observability.tracing import langfuse_callbacks, langfuse_config_metadata
    from ...quota.service import QuotaService

    registry = get_registry()
    model_tier = QuotaService().limits_for(ctx.tier).ai_model_tier
    if model_tier == "custom":
        model_tier = "advanced"
    resolved = registry.model("agent", tier=model_tier)
    callbacks = list(cfg.get("callbacks") or [])
    trace_metadata: dict[str, Any] = {"mixroom_prompt_sections": prompt_sections}
    if not ctx.meta.get("disable_tracing"):
        tracing = langfuse_callbacks(run_id=ctx.run_id, user_id=ctx.user_id, session_id=thread_id(ctx), tags=["agent"])
        if tracing:
            callbacks.extend(tracing)
            trace_metadata.update(langfuse_config_metadata(user_id=ctx.user_id, session_id=thread_id(ctx), tags=["agent"]),
                                  run_id=ctx.run_id)
    runnable = resolved.runnable(tools=tools, callbacks=callbacks or None)
    return await stream_model(ctx, runnable, registry.prepare_messages(resolved.provider, prompt),
                              metadata=trace_metadata, stream_reply=stream_reply)


def route_after_agent(state: AgentState) -> str:
    if state.get("stop"):
        return "done"
    if state.get("replan"):
        return "agent"
    last = (state.get("messages") or [None])[-1]
    if not getattr(last, "tool_calls", None):
        return "done"
    return "tools"


async def tools(state: AgentState) -> dict[str, Any]:
    cfg = _cfg()
    ctx: dispatch.JobContext = cfg["ctx"]
    kit: AgentTools = cfg["kit"]
    last = (state.get("messages") or [None])[-1]
    if not isinstance(last, AIMessage):
        return {}
    calls = list(getattr(last, "tool_calls", None) or [])
    steering = await _steering(ctx, state.get("steering_ids") or [])
    if steering:
        discarded = _answer_calls(calls, {"ok": False, "error": "steered", "message": "The user updated the active request."})
        return {**steering, "messages": [*discarded, *steering["messages"]], "pending": None}
    rounds = int(state.get("tool_rounds") or 0) + 1
    if reason := cfg["usage"].limit_reason():
        return await limit({**state, "budget_reason": reason})
    operations = int(state.get("tool_operations") or 0) + len(calls)
    settings = get_settings()
    max_rounds = max(settings.agent_standard_rounds, settings.agent_production_rounds) if state.get("productions") else settings.agent_standard_rounds
    if rounds > max_rounds or operations > settings.agent_tool_operations:
        return await limit({**state, "budget_reason": "The run reached its action limit."})
    fingerprint = json.dumps([[call["name"], call.get("args")] for call in calls], sort_keys=True)
    repeats = (state.get("repeated_calls") or 0) + 1 if fingerprint == state.get("previous_calls") else 0
    if _failed_rounds(list(state.get("messages") or [])) >= 3:
        return await limit({**state, "budget_reason": "Several actions failed in a row. Review the errors before retrying."})
    if repeats >= 2:
        return await limit({**state, "budget_reason": "The same actions were requested repeatedly without enough progress."})
    update: dict[str, Any] = {"tool_rounds": rounds, "tool_operations": operations, "previous_calls": fingerprint,
                              "repeated_calls": repeats, "phase": "tools", "pending": None}
    if (ctx.payload.get("selection") or {}).get("references"):
        compose = [call for call in calls if call["name"] == COMPOSE]
        if (any(kit.kind_of(call["name"]) != "read" and call["name"] != COMPOSE for call in calls)
                or len(compose) > 1 or (compose and state.get("receipts"))):
            refused = {"ok": False, "error": "read_only_midi_references",
                       "message": "Attached references allow one complementary part on a new track."}
            return {**update, "messages": _answer_calls(calls, refused)}
    if first := next((call for call in calls if call["name"] == RESUME_PRODUCTION), None):
        record = state.get("production_record") or {}
        if (len(calls) != 1 or not record or state.get("plan_pending") or int(state.get("productions") or 0) > 0
                or not any(tool.name == RESUME_PRODUCTION for tool in kit.tools)):
            return {**update, "messages": _answer_calls(calls, {"ok": False, "error": "no_safe_production_continuation"})}
        outcome = await _run_goal(ctx, record["args"], resume_value=None, goal_thread=record["thread"], continuation=record)
        return {**update, **await _after_goal(state, ctx, first, outcome, args=record["args"], goal_thread=record["thread"]),
                "productions": (state.get("productions") or 0) + 1, "production_approval": None}
    if first := next((call for call in calls if call["name"] == REFINE_WHOLE_SONG_PEAK), None):
        if (len(calls) != 1 or first.get("args") or state.get("whole_song_peak_attempted") or state.get("plan_pending")
                or operations + 8 > settings.agent_tool_operations
                or not any(tool.name == REFINE_WHOLE_SONG_PEAK for tool in kit.tools)):
            return {**update, "messages": _answer_calls(calls, {"ok": False, "error": "whole_song_workflow_unavailable_or_budgeted"})}
        update.update(whole_song_peak_attempted=True, tool_operations=operations + 8)
        return {**update, **await _prepare_whole_song_peak(
            ctx, first, rounds, deadline=cfg["started"] + settings.agent_turn_timeout_seconds)}
    if first := next((call for call in calls if call["name"] == REFINE_TRUE_PEAK), None):
        if (len(calls) != 1 or state.get("peak_refinement_attempted") or operations + 7 > settings.agent_tool_operations
                or not any(tool.name == REFINE_TRUE_PEAK for tool in kit.tools)):
            return {**update, "messages": _answer_calls(calls, {"ok": False, "error": "peak_workflow_unavailable_or_budgeted"})}
        update["peak_refinement_attempted"] = True
        update["tool_operations"] = operations + 7
        timeout = settings.agent_production_timeout_seconds if state.get("productions") else settings.agent_turn_timeout_seconds
        applied = await _refine_true_peak(ctx, first, rounds, deadline=cfg["started"] + timeout)
        update["messages"] = applied["messages"]
        update["receipts"] = list(state.get("receipts") or []) + applied["receipts"]
        if applied.get("snapshot_text") is not None:
            update["snapshot_text"] = applied["snapshot_text"]
        return update
    if first := next((call for call in calls if call["name"] == VERIFY_MIDI_REFINEMENT), None):
        retry = state.get("midi_verification_retry")
        if (len(calls) != 1 or not retry or state.get("midi_refinement_attempted")
                or not any(tool.name == VERIFY_MIDI_REFINEMENT for tool in kit.tools)
                or operations + 3 > settings.agent_tool_operations):
            return {**update, "messages": _answer_calls(calls, {"ok": False, "decision": "no_read_only_verification_pending"})}
        from ...composer.midi_refinement import verify_phrase_ending

        remaining = cfg["started"] + settings.agent_turn_timeout_seconds - time.monotonic()
        try:
            async with asyncio.timeout(max(0., min(45., remaining))):
                proof = await verify_phrase_ending(ctx.bridge, retry["trial"], retry["revision"])
        except (BridgeError, TimeoutError):
            proof = {"status": "applied_verification_unavailable"}
        decision = proof["status"]
        report = {"ok": decision == "verified_applied", "decision": decision, "applied": True,
                  "receipt_ids": retry["receipt_ids"], "final": proof}
        action = _MIDI_VERIFICATION_ACTION.get(decision)
        return {**update, "messages": [_tool_message(first, report)], "tool_operations": operations + 3,
                "midi_refinement_attempted": True, "midi_refinement_outcome": report,
                "midi_verification_retry": retry if decision == "applied_verification_unavailable" else None,
                **({"stop": True, "result_text": action} if action else {})}
    if first := next((call for call in calls if call["name"] == REFINE_MIDI), None):
        if (len(calls) != 1 or state.get("plan_pending") or state.get("midi_refinement_attempted")
                or operations + 16 > settings.agent_tool_operations
                or not any(tool.name == REFINE_MIDI for tool in kit.tools)):
            return {**update, "messages": _answer_calls(calls, {"ok": False, "error": "midi_refinement_unavailable_or_budgeted"})}
        update["midi_refinement_attempted"] = True
        update["tool_operations"] = operations + 16
        timeout = settings.agent_production_timeout_seconds if state.get("productions") else settings.agent_turn_timeout_seconds
        return {**update, **await _prepare_midi_refinement(ctx, first, rounds, deadline=cfg["started"] + timeout)}
    for name, kind, why in (
        (PRODUCE, "produce", "produce handles the whole request."),
        (DECIDE, "decide", "produce_decide handles the plan."),
        (ASK, "ask", "Ask first, then call it again if the answer still needs it."),
    ):
        first = next((call for call in calls if call["name"] == name), None)
        if first is None:
            continue
        skipped = {"ok": False, "error": "not_run", "message": f"Not run. {why}"}
        update["messages"] = [_tool_message(call, skipped) for call in calls if call is not first]
        if name in (PRODUCE, DECIDE) and not any(tool.name == name for tool in kit.tools):
            update["messages"].append(_tool_message(first, {"ok": False, "error": "unavailable", "message": "Production is unavailable for this project."}))
            return update
        if kind == "decide" and not state.get("plan_pending"):
            update["messages"].append(_tool_message(first, {"ok": False, "error": "no_plan", "message": "No plan is waiting. Call produce first."}))
            return update
        update["pending"] = {"kind": kind, "call": first}
        return update
    out: list[BaseMessage] = []
    command_calls: list[dict[str, Any]] = []
    task = state.get("task_plan")
    checkpoints = list(state.get("project_checkpoints") or [])
    for call in calls:
        kind = kit.kind_of(call["name"])
        if call["name"] == PLAN_READ:
            out.append(_tool_message(call, {"ok": True, "plan": task, "available_evidence": _plan_evidence(state)}))
        elif call["name"] == PLAN_UPDATE:
            result = _revise_plan(task, call.get("args") or {}, state)
            if result["ok"]:
                task = result["plan"]
                update["task_plan"] = task
                await ctx.bridge.status("running", mode=ctx.mode, phase="task_plan", message=task["objective"], task_plan=task)
            out.append(_tool_message(call, result))
        elif call["name"] in {PROJECT_CHECKPOINT, PROJECT_COMPARE} and "project.snapshot" in (ctx.manifest.get("queries") or []):
            result = await _project_checkpoint_tool(ctx, call, checkpoints)
            update["project_checkpoints"] = checkpoints
            out.append(_tool_message(call, result))
        elif call["name"] == EVALUATE_MIDI and {"project.snapshot", "clip.notes"} <= set(ctx.manifest.get("queries") or []):
            from ...composer.project_evaluation import evaluate_project_midi

            try:
                result = await evaluate_project_midi(ctx.bridge, call.get("args") or {}, ctx.payload.get("selection"))
            except BridgeError as exc:
                if await _cancelled(ctx):
                    raise
                result = {"ok": False, "error": exc.code, "message": exc.message}
            out.append(_tool_message(call, result))
        elif kind == "read":
            out.append(ToolMessage(content=await _read(kit, call), tool_call_id=call["id"], name=call["name"]))
        elif kind == "command":
            command_calls.append(call)
        else:
            out.append(_tool_message(call, {"ok": False, "error": "unknown_tool", "message": f"There is no tool named {call['name']}."}))
    if not command_calls:
        update["messages"] = out
        return update
    prepared = await _prepare_batch(ctx, kit, command_calls, rounds, _text_of(last), truncated_reads(list(state.get("messages") or [])))
    if prepared.get("error"):
        update["messages"] = out + _answer_calls(command_calls, prepared["error"])
        return update
    if prepared["destructive"]:
        update["messages"] = out
        update["pending"] = {"kind": "confirm", **prepared}
        return update
    applied = await _apply(ctx, prepared, confirmed=False)
    update["messages"] = out + applied["messages"]
    update["receipts"] = list(state.get("receipts") or []) + applied["receipts"]
    if applied.get("snapshot_text") is not None:
        update["snapshot_text"] = applied["snapshot_text"]
    return update


def _whole_song_approval(ctx: dispatch.JobContext, call: dict[str, Any], round_no: int,
                         result: dict[str, Any], *, production: bool = False) -> dict[str, Any]:
    from ...composer.audio_evidence import MASTER_GAIN_COMMAND

    original, trial = (result[key]["loudness"] for key in ("baseline", "candidate"))
    text = (f"I rendered the whole song twice. The original measured {original['true_peak_dbtp']:.1f} dBTP "
            f"and {original['integrated_lufs']:.1f} LUFS. The isolated master gain adjustment measured "
            f"{trial['true_peak_dbtp']:.1f} dBTP and {trial['integrated_lufs']:.1f} LUFS.")
    if (target := result.get("target_lufs")) is not None:
        text += (f" This meets the {target:g} LUFS target." if abs(trial["integrated_lufs"] - target) <= 1
                 else f" This still misses the {target:g} LUFS target.")
    text += " Apply that master gain?"
    return {"kind": "confirm", "question_id": stable_id(ctx.run_id, f"whole-song-peak:{round_no}"),
            "prompt": text, "commands": [{"name": MASTER_GAIN_COMMAND, "args": result["proposal"]}],
            "digest": result["revision_before"], "label": "Apply verified master gain", "round": round_no, "calls": [call],
            "whole_song_trial": result, "production_peak": production, "expires_ms": int(time.time() * 1000) + 110_000}


async def _prepare_whole_song_peak(ctx: dispatch.JobContext, call: dict[str, Any], round_no: int, *, deadline: float) -> dict[str, Any]:
    from ...composer.peak_refinement import choose_whole_song_peak, whole_song_phase_deadline

    selection = whole_song_phase_deadline(deadline)
    result: dict[str, Any] = {"decision": "budget_exhausted"}
    if selection - time.monotonic() > 1:
        try:
            async with asyncio.timeout_at(selection):
                revision = (await ctx.bridge.snapshot("essential")).get("state_digest")
                if isinstance(revision, str) and revision:
                    result = await choose_whole_song_peak(ctx.bridge, revision, ctx.meta.get("steering_seen") or [], deadline=selection)
        except TimeoutError:
            pass
        except BridgeError as exc:
            if await _cancelled(ctx):
                raise
            result = {"decision": exc.code}
    if result.get("proposal"):
        return {"pending": _whole_song_approval(ctx, call, round_no, result)}
    return {"messages": _answer_calls([call], {"ok": result["decision"] == "already_meets_ceiling", "applied": False, **result})}


async def _commit_whole_song_peak(ctx: dispatch.JobContext, pending: dict[str, Any], *, deadline: float) -> dict[str, Any]:
    from ...composer.peak_refinement import (
        WHOLE_SONG_COMMIT_SECONDS,
        supports_whole_song_peak,
        verify_whole_song_peak,
        whole_song_commit_window,
    )

    calls = pending["calls"]
    trial = pending["whole_song_trial"]
    window = whole_song_commit_window(trial)
    if (await _cancelled(ctx) or not supports_whole_song_peak(ctx.manifest)
            or deadline - time.monotonic() < window):
        text = "The master trim was not applied. The original mix is still in the project."
        return {"messages": _answer_calls(calls, {"ok": False, "applied": False, "message": text}),
                "receipts": [], "stop": True, "result_text": text}
    verification_reserve = window - WHOLE_SONG_COMMIT_SECONDS
    applied = await _apply(ctx, pending, confirmed=True, mutation_deadline=min(deadline - verification_reserve,
                                                         time.monotonic() + WHOLE_SONG_COMMIT_SECONDS))
    if not applied["receipts"]:
        return {**applied, "stop": True, "result_text": "The approved master trim was not applied. The project may have changed while you reviewed it."}
    revision = applied.get("revision_after")
    if revision == pending["digest"]:
        text = "No master gain change was verified."
        return {**applied, "messages": _answer_calls(calls, {"ok": False, "applied": False, "message": text}),
                "stop": True, "result_text": text}
    proof: dict[str, Any] = {"decision": "applied_verification_unavailable"}
    if revision:
        try:
            async with asyncio.timeout_at(deadline):
                proof = await verify_whole_song_peak(ctx.bridge, trial, revision, deadline=deadline)
        except (TimeoutError, BridgeError):
            # The durable receipt remains authoritative even if the read-only verification stops.
            pass
    readback = (applied["receipts"][0].get("readback") or {}).get("gain_db")
    target = pending["whole_song_trial"]["proposal"]["gain_db"]
    verified = (proof["decision"] == "verified_applied" and isinstance(readback, (int, float))
                and not isinstance(readback, bool) and abs(readback - target) <= .001)
    if proof["decision"] == "verified_applied" and not verified:
        proof["decision"] = "applied_readback_unavailable"
    if verified:
        levels = proof["final"]["loudness"]
        lead = "I applied and verified the master gain"
        text = (f"{lead} at {levels['true_peak_dbtp']:.1f} dBTP "
                f"and {levels['integrated_lufs']:.1f} LUFS. The edit is available in Undo.")
        if (objective := pending["whole_song_trial"].get("target_lufs")) is not None:
            status = "met" if abs(levels["integrated_lufs"] - objective) <= 1 else "unmet"
            proof.update(loudness_status=status, target_lufs=objective, peak_status="met")
            text += f" Loudness target {status} ({objective:g} LUFS)."
    else:
        text = "The master gain was saved. The final native render could not verify the approved comparison. Review the result before keeping it."
    payload = {"ok": verified, "applied": True, "verified": verified, **proof,
               "baseline": pending["whole_song_trial"]["baseline"], "candidate": pending["whole_song_trial"]["candidate"],
               "receipt_ids": [receipt.get("command_id") for receipt in applied["receipts"]], "message": text}
    return {**applied, "messages": _answer_calls(calls, payload), "stop": True, "result_text": text,
            "whole_song_verification": {"scope": "whole_song", **{name: payload[name] for name in (
                "applied", "verified", "decision", "baseline", "candidate", "receipt_ids")},
                **{key: proof[key] for key in ("final", "loudness_status", "peak_status", "target_lufs") if key in proof}}}


async def _refine_true_peak(ctx: dispatch.JobContext, call: dict[str, Any], round_no: int, *, deadline: float) -> dict[str, Any]:
    from ...composer.peak_refinement import choose_peak_trim, render_trial
    from ...composer.technical_audio import compare_peak_safety

    args = call.get("args") or {}
    try:
        # Only selection is timed here. Once an edit is issued, its normal durable
        # receipt deadline must remain in force.
        async with asyncio.timeout(min(85., max(0., deadline - time.monotonic()))):
            result = await choose_peak_trim(ctx.bridge, args, ctx.meta.get("steering_seen") or [])
    except TimeoutError:
        result = {"ok": False, "error": "isolated_render_timeout"}
    except BridgeError as exc:
        if await _cancelled(ctx):
            raise
        result = {"ok": False, "error": exc.code, "message": exc.message}
    if "proposal" not in result:
        return {"messages": [_tool_message(call, result)], "receipts": []}
    if time.monotonic() >= deadline:
        return {"messages": [_tool_message(call, {"ok": False, "error": "run_time_limit"})], "receipts": []}

    revision = result["revision_before"]
    prepared = {"commands": [{"name": "row.set_gain_db", "args": result["proposal"]}], "digest": revision,
                "before": await _compact_now(ctx, result["snapshot"]), "label": "Reduce verified true peak",
                "round": round_no, "calls": [call]}
    applied = await _apply(ctx, prepared, confirmed=False)
    if not applied["receipts"]:
        return applied
    final_revision = applied.get("revision_after")
    proof = {}
    if final_revision:
        try:
            async with asyncio.timeout(max(0., deadline - time.monotonic())):
                active = await ctx.bridge.snapshot("essential")
                row = next((row for row in active.get("rows") or [] if row.get("row_id") == args["row_id"]), {})
                gain = row.get("gain_db")
                if (active.get("state_digest") == final_revision and isinstance(gain, (int, float))
                        and abs(gain - result["proposal"]["gain_db"]) <= .015):
                    proof = await render_trial(ctx.bridge, args, final_revision, gain)
        except (BridgeError, TimeoutError):
            # The edit already has a durable receipt. A failed verification must
            # not turn it into a candidate eligible for replay.
            pass
    verdict = compare_peak_safety(result["baseline"], proof, expected_revisions=(revision, final_revision or ""))
    summary = {"ok": verdict["choose"] == "trial", "applied": True, "verified": verdict["choose"] == "trial",
               "decision": verdict["reason"], "baseline": result["baseline"].get("loudness"),
               "trial": result["trial"].get("loudness"), "final": proof.get("loudness"),
               "artifact_hashes": [report.get("sha256") for report in (result["baseline"], result["trial"], proof)],
               "revision_before": revision, "revision_after": final_revision,
               "receipts": command_receipts([{"name": "row.set_gain_db", "command_id": applied["receipts"][0]["command_id"]}],
                                            applied["receipts"])}
    return {**applied, "messages": [_tool_message(call, summary)]}


async def _prepare_midi_refinement(ctx: dispatch.JobContext, call: dict[str, Any],
                                   round_no: int, *, deadline: float) -> dict[str, Any]:
    from pydantic import ValidationError

    from ...composer.midi_refinement import choose_refinement
    from ...composer.refinement_operators import RefinementRequest

    args = call.get("args") or {}
    clip_id = args.get("clip_id")
    if not isinstance(clip_id, str) or not 0 < len(clip_id) <= 128:
        return {"messages": [_tool_message(call, {"ok": False, "error": "invalid_clip_id"})]}
    try:
        request = RefinementRequest.model_validate(args)
        # Cap preparation separately and reserve time for commit and one final
        # native render. Background approval waiting does not buy more renders.
        preparation_deadline = min(time.monotonic() + 85., deadline - 40.)
        if preparation_deadline - time.monotonic() < 5.:
            result = {"ok": False, "decision": "budget_exhausted", "reason": "verification_reserve"}
        else:
            async with asyncio.timeout_at(preparation_deadline):
                seen = ctx.meta.get("steering_seen") or []
                result = await choose_refinement(ctx.bridge, ctx.manifest, request, seen, deadline=preparation_deadline)
    except ValidationError as exc:
        result = {"ok": False, "decision": "unsupported", "reason": exc.errors()[0]["msg"]}
    except TimeoutError:
        result = {"ok": False, "decision": "budget_exhausted", "reason": "isolated_render_timeout"}
    except BridgeError as exc:
        if await _cancelled(ctx):
            raise
        result = {"ok": False, "decision": "stale" if exc.code == "stale_state" else "unsupported",
                  "reason": exc.code, "message": exc.message}
    if "proposal" not in result:
        if result.get("render_attempts") != 0:
            await _discard_midi_auditions(ctx, clip_id)
        return _finish_unapplied_refinement(call, result)
    if deadline - time.monotonic() < 40.:
        await _discard_midi_auditions(ctx, clip_id)
        refused = {"ok": False, "decision": "budget_exhausted", "reason": "verification_reserve"}
        return _finish_unapplied_refinement(call, refused)
    return {"pending": _midi_approval(ctx, call, round_no, result)}


def _midi_approval(ctx: dispatch.JobContext, call: dict[str, Any], round_no: int,
                  result: dict[str, Any], *, production: bool = False) -> dict[str, Any]:
    label, prompt = _midi_refinement_prompt(result)
    left, right = result.get("render_window", (0., result["length_beats"]))
    preview = result["candidate"]["preview_ref"]
    options = [
        {"option_id": "confirm", "label": "Apply", "preview_ref": preview},
        {"option_id": "cancel", "label": "Keep original", "preview_ref": result["baseline"]["preview_ref"]},
    ]
    # Preserve the existing durable approval for full MIDI-note replacement.
    # Only the already compared candidate and its exact revision can be applied.
    return {
        "kind": "confirm", "question_id": stable_id(ctx.run_id, f"midi-refine:{round_no}"),
        "production_midi": production,
        "prompt": prompt, "options": options,
        "preview_expiry_ms": min(result[name]["preview_expires_at_ms"] for name in ("baseline", "candidate")),
        "commands": [{"name": "midi.replace_notes", "args": result["proposal"]}], "digest": result["revision_before"],
        "label": label, "round": round_no, "calls": [call], "midi_trial": result,
        "midi_refinement": {
            "source_fingerprint": result["baseline"]["source_fingerprint"],
            "candidate_fingerprint": result["candidate"]["render_fingerprint"],
            "start_beat": left, "end_beat": right,
            "preview_ref": preview,
        },
    }


def _finish_unapplied_refinement(call: dict[str, Any], outcome: dict[str, Any]) -> dict[str, Any]:
    reason = str(outcome.get("reason") or "")
    if reason == "already_aligned_or_locked":
        text = "The bass notes were already aligned or protected by the timing constraints. I kept the existing groove."
    elif outcome.get("decision") == "safe_no_change":
        text = "No candidate showed a supported improvement within the requested constraints. I kept the original MIDI."
    else:
        details = {
            "incomplete_or_transformed_target": "The selected clip is transformed, muted, or outside the supported note range.",
            "target_is_not_a_supported_pitched_instrument": "The selected instrument does not support isolated MIDI comparison.",
            "missing_reliable_kick_mapping": "I could not verify which notes trigger the kick in the reference clip.",
            "incomplete_midi": "The editor could not supply the complete MIDI needed for comparison.",
            "verification_reserve": "There was too little time left to compare and verify a change safely.",
            "isolated_render_timeout": "The isolated render timed out.",
        }
        detail = outcome.get("message") or details.get(reason) or "The editor could not verify this comparison."
        text = f"{detail} The original MIDI is unchanged."
    return {"messages": [_tool_message(call, outcome)], "midi_refinement_outcome": outcome, "stop": True, "result_text": text}


async def _discard_midi_auditions(ctx: dispatch.JobContext, clip_id: str) -> None:
    from ...composer.audio_evidence import MIDI_TRIAL_QUERY

    try:
        await ctx.bridge.query(MIDI_TRIAL_QUERY, {"clip_id": clip_id, "expected_state_digest": "discard",
                               "end_beat": 1, "notes": None, "operation": "discard"}, timeout_s=2.)
    except BridgeError:
        # The editor also expires its local artifacts independently.
        pass


def _midi_refinement_prompt(result: dict[str, Any]) -> tuple[str, str]:
    objective = result["objective"]
    title, preservation = {
        "phrase_development": ("Develop the phrase", "Pitches and note count stay the same."),
        "bass_kick": ("Refine bass against the kick", "Bass pitches, note count and the kick reference stay the same."),
        "harmonic_repair": ("Repair a sustained harmonic conflict", "Only the indicated pitch changes. The other notes and tracks stay the same."),
        "chord_voicing": ("Refine the chord voicing", "Chord pitch classes, attacks, durations and velocities stay the same."),
    }[objective]
    if result["musical_evidence"].get("criterion") == "simultaneous_register_overlap_semitone_beats":
        title = "Separate the registers"
        preservation += " The pitched reference stays unchanged."
    changed = len(result["musical_evidence"]["changed_note_indices"])
    return title, (f"Apply the compared MIDI variation? {title} with changes to {changed} note(s). {preservation} "
                   "The audio passed the render checks. The musical comparison is heuristic.")


async def _verify_midi_refinement(ctx: dispatch.JobContext, pending: dict[str, Any], applied: dict[str, Any],
                                  *, deadline: float) -> dict[str, Any]:
    from ...composer.midi_refinement import verify_phrase_ending

    if not applied["receipts"]:
        await _discard_midi_auditions(ctx, pending["midi_trial"]["proposal"]["clip_id"])
        message = applied["messages"][0]
        reason = json.loads(message.content) if isinstance(message.content, str) else {}
        status = ("stale" if reason.get("error") in {"stale_state", "steered"} else
                  "cancelled" if reason.get("declined") else "unsupported")
        outcome = {**reason, "decision": status, "applied": False}
        return {**applied, "messages": [_tool_message(pending["calls"][0], outcome)],
                "midi_refinement_outcome": outcome}
    result = pending["midi_trial"]
    proof: dict[str, Any] = {"status": "applied_verification_unavailable", "reason": "render_or_readback_unavailable"}
    if final_revision := applied.get("revision_after"):
        try:
            async with asyncio.timeout(max(0., deadline - time.monotonic())):
                proof = await verify_phrase_ending(ctx.bridge, result, final_revision)
        except (BridgeError, TimeoutError):
            pass
    verified = proof["status"] == "verified_applied"
    summary = {"ok": verified, "applied": True, "verified": verified,
               "decision": proof["status"],
               **{key: result[key] for key in ("objective", "observed", "constraints", "search", "evidence_limits") if key in result},
               "musical_evidence": result["musical_evidence"], "baseline": result["baseline"],
               "candidate": result["candidate"], "final": proof or None, "revision_after": final_revision,
               "receipt_ids": [receipt["command_id"] for receipt in applied["receipts"]]}
    retry = ({"trial": result, "revision": final_revision, "receipt_ids": summary["receipt_ids"]}
             if proof["status"] == "applied_verification_unavailable" and final_revision else None)
    action = _MIDI_VERIFICATION_ACTION.get(proof["status"])
    return {**applied, "messages": [_tool_message(pending["calls"][0], summary)], "midi_refinement_outcome": summary,
            "midi_verification_retry": retry,
            **({"stop": True, "result_text": action} if action else {})}


async def _project_checkpoint_tool(ctx: dispatch.JobContext, call: dict[str, Any], checkpoints: list[dict[str, Any]]) -> dict[str, Any]:
    args = call.get("args") or {}
    try:
        if call["name"] == PROJECT_COMPARE:
            saved = next((item for item in checkpoints if item["id"] == args.get("checkpoint_id")), None)
            if saved is None:
                return {"ok": False, "error": "unknown_checkpoint"}
            current = await capture(ctx.bridge, saved["clip_ids"], preview=saved["measure_preview"])
            return {"ok": True, **compare(saved["capture"], current)}
        raw_ids = args.get("clip_ids")
        clip_ids = [value for value in raw_ids[:MAX_NOTE_CLIPS] if isinstance(value, str) and 0 < len(value) <= 128] if isinstance(raw_ids, list) else []
        measure = args.get("measure_preview") is True
        saved = await capture(ctx.bridge, clip_ids, preview=measure)
        checkpoint_id = stable_id(ctx.run_id, f"checkpoint:{call['id']}")
        checkpoints.append({"id": checkpoint_id, "capture": saved, "clip_ids": clip_ids, "measure_preview": measure})
        del checkpoints[:-MAX_CHECKPOINTS]
        return {"ok": True, "checkpoint_id": checkpoint_id, "revision": saved["snapshot"]["state_digest"],
                "note_clips": list(saved["notes"]), "unmeasured_clips": saved["unmeasured_clips"], "preview": saved["preview"]}
    except BridgeError as exc:
        if await _cancelled(ctx):
            raise
        return {"ok": False, "error": exc.code, "message": exc.message}


def _failed_rounds(messages: list[BaseMessage]) -> int:
    failed = 0
    outcomes: list[bool] = []
    for message in reversed(messages[:-1]):
        if isinstance(message, ToolMessage):
            try:
                result = json.loads(str(message.content))
                outcomes.append(isinstance(result, dict) and result.get("ok") is False)
            except ValueError:
                outcomes.append(False)
        elif isinstance(message, AIMessage):
            if not outcomes or not all(outcomes):
                break
            failed += 1
            outcomes.clear()
        elif isinstance(message, HumanMessage):
            break
    return failed


def _plan_evidence(state: AgentState) -> dict[str, str]:
    available = {str(item["command_id"]): "verified command receipt" for item in state.get("receipts") or []
                 if item.get("ok") is True and item.get("command_id")}
    for message in reversed(state.get("messages") or []):
        if message.id == f"user:{state.get('active_run_id')}":
            break
        if not isinstance(message, ToolMessage) or not isinstance(message.name, str) or not isinstance(message.content, str):
            continue
        try:
            result = json.loads(message.content)
        except ValueError:
            continue
        if not isinstance(result, dict) or result.get("ok") is False or result.get("error") or result.get("truncated"):
            continue
        if (result.get("applied") or message.name.startswith("query_")
                or (message.name in {DECIDE, PROJECT_COMPARE} and result.get("ok") is True)):
            available[message.tool_call_id] = message.name
    return available


def _revise_plan(current: dict[str, Any] | None, args: dict[str, Any], state: AgentState) -> dict[str, Any]:
    try:
        plan = PlanUpdate.model_validate(args)
    except ValidationError as exc:
        return {"ok": False, "error": "invalid_plan", "message": exc.errors(include_input=False)[0]["msg"]}
    revision = int((current or {}).get("revision", 0))
    if plan.expected_revision != revision:
        return {"ok": False, "error": "stale_plan", "revision": revision}
    evidence = _plan_evidence(state)
    for step in plan.steps:
        if step.status == "completed" and (not step.evidence_refs or any(ref not in evidence for ref in step.evidence_refs)):
            return {"ok": False, "error": "unverified_step", "step_id": step.id, "available_evidence": evidence}
    result = plan.model_dump(exclude={"expected_revision"})
    result.update(revision=revision + 1, verified_receipts=len(state.get("receipts") or []),
                  tool_operations=state.get("tool_operations", 0))
    return {"ok": True, "plan": result}


def _plan_outcome(plan: dict[str, Any], text: str, *, has_receipts: bool, stopped: bool) -> tuple[str, str]:
    if stopped and text in {"Stopped.", CANCELLED}:
        return "cancelled", text
    steps = plan.get("steps") or []
    verified = [step for step in steps if step["status"] == "completed" and step.get("evidence_refs")]
    covered = {index for step in verified for index in step.get("criteria", [])}
    missing = [criterion for index, criterion in enumerate(plan["acceptance_criteria"], 1) if index not in covered]
    if not missing and len(verified) == len(steps):
        return "completed", text
    partial = bool(verified or has_receipts)
    heading = "Partially complete." if partial else "The task is blocked."
    verified_text = f" Verified {len(verified)} of {len(steps)} plan steps."
    missing_text = "\nStill to verify\n" + "\n".join(f"• {criterion}" for criterion in missing) if missing else ""
    return ("partial" if partial else "blocked"), heading + verified_text + missing_text


def route_after_tools(state: AgentState) -> str:
    if state.get("stop"):
        return "done"
    kind = (state.get("pending") or {}).get("kind")
    return kind if kind in ("confirm", "produce", "decide", "ask") else "agent"


async def ask(state: AgentState) -> dict[str, Any]:
    """Show a grounded song approval or the model's clarification question."""
    call = (state.get("pending") or {})["call"]
    args = call.get("args") or {}
    labels = [str(label).strip()[:80] for label in args.get("options") or [] if str(label).strip()][:5]
    options = [{"option_id": f"o{index + 1}", "label": label} for index, label in enumerate(labels)]
    waiting = state.get("plan_pending") or {}
    plan = waiting.get("plan") or {}
    prompt = str(args.get("question") or "").strip()
    if waiting:
        options = [{"option_id": "approve", "label": "Build it"}, {"option_id": "cancel", "label": "Cancel"}]
    if plan.get("kind") == "song":
        locale = _cfg()["ctx"].locale.split("-")[0]
        question, instrument_heading, build, cancel = {
            "ko": ("{title}을(를) {tempo:g} BPM으로 만들까요?", "악기", "만들기", "취소"),
            "ja": ("{title}を{tempo:g} BPMで作成しますか？", "楽器", "作成", "キャンセル"),
        }.get(locale, ("Build {title} at {tempo:g} BPM?", "Instruments", "Build it", "Cancel"))
        prompt = question.format(title=plan["title"], tempo=plan["project"]["tempo_bpm"])
        instruments = [f'{row["row_name"]} — {row["instrument_name"]}' for row in plan.get("rows", []) if row.get("instrument_name")]
        if instruments:
            prompt += f"\n{instrument_heading}\n" + ", ".join(instruments)
        options = [{"option_id": "approve", "label": build}, {"option_id": "cancel", "label": cancel}]
    answer = interrupt({
        "question_id": stable_id(_cfg()["ctx"].run_id, f"ask:{state.get('tool_rounds')}:{call['id']}"),
        "kind": "approve_plan" if waiting else "clarify",
        "prompt": prompt[:600],
        "options": options,
        "allow_free_text": bool(waiting) or bool(args.get("allow_free_text", True)) or not options,
        "plan": waiting.get("plan"),
    })
    approved = isinstance(answer, dict) and (
        (answer.get("kind") == "approval" and answer.get("approved") is True)
        or (answer.get("kind") == "option" and answer.get("option_id") == "approve")
    )
    result = _answer_of(answer, options)
    if waiting and approved:
        result = {"answer": "Build it", "approved": True}
    return {"messages": [_tool_message(call, result)], "pending": None, "phase": "ask",
            "production_approval": waiting.get("thread") if approved else None}


def _answer_of(answer: Any, options: list[dict[str, str]]) -> dict[str, Any]:
    if not isinstance(answer, dict) or answer.get("kind") == "cancel":
        return {"cancelled": True, "message": "The user closed the question without answering."}
    chosen = next((option["label"] for option in options if option["option_id"] == answer.get("option_id")), None)
    if chosen:
        return {"answer": chosen}
    text = str(answer.get("text") or answer.get("edits") or "").strip()
    if text:
        return {"answer": text[:1000], "typed": True}
    return {"cancelled": True, "message": "The user sent no answer."}


async def decide(state: AgentState) -> dict[str, Any]:
    call = (state.get("pending") or {})["call"]
    args = call.get("args") or {}
    waiting = dict(state.get("plan_pending") or {})
    decision = args.get("decision")
    if decision == "build":
        if not waiting.get("thread") or waiting["thread"] != state.get("production_approval"):
            denied = {"ok": False, "error": "approval_required", "message": "Ask the user to approve this production plan first."}
            return {"messages": [_tool_message(call, denied)], "pending": None, "phase": "produce"}
        answer: dict[str, Any] = {"kind": "approval", "approved": True}
    elif decision == "revise":
        answer = {"kind": "approval", "approved": False, "edits": str(args.get("note") or "Revise the plan.")[:600]}
    else:
        answer = {"kind": "cancel"}
    ctx: dispatch.JobContext = _cfg()["ctx"]
    outcome = await _run_goal(ctx, waiting.get("args") or {}, resume_value=answer, goal_thread=waiting.get("thread"))
    return {**await _after_goal(state, ctx, call, outcome, args=waiting.get("args") or {}, goal_thread=waiting.get("thread")),
            "production_approval": None}


async def confirm(state: AgentState) -> dict[str, Any]:
    pending = dict(state.get("pending") or {})
    answer = interrupt({
        "question_id": pending.get("question_id") or "confirm",
        "kind": "pick_candidate" if pending.get("preview_expiry_ms") else "confirm_destructive",
        "prompt": pending.get("prompt") or "Apply this change?",
        "options": pending.get("options") or CONFIRM_OPTIONS,
        "allow_free_text": False,
    })
    ctx: dispatch.JobContext = _cfg()["ctx"]
    expired = bool(pending.get("midi_trial") and (
        not pending.get("preview_expiry_ms") or time.time() * 1000 >= pending["preview_expiry_ms"]
    ))
    if pending.get("whole_song_trial"):
        expired = int(time.time() * 1000) >= pending.get("expires_ms", 0)
    if expired or not is_confirmed(answer):
        text = "The MIDI audition expired. The original is unchanged." if expired else CANCELLED
        if pending.get("whole_song_trial"):
            text = "The master trim was not applied. The current arrangement remains in the project."
        elif pending.get("production_midi"):
            text = "The arrangement is saved. I kept the original notes."
        declined = {"ok": False, "declined": True, "decision": "stale" if expired else "cancelled", "message": text}
        messages = _answer_calls(pending.get("calls") or [], declined) + [AIMessage(content=text)]
        return {"messages": messages, "pending": None, "stop": True, "result_text": text, "phase": "confirm",
                **({"midi_refinement_outcome": declined} if pending.get("midi_trial") else {})}
    if pending.get("midi_trial"):
        cfg = _cfg()
        settings = get_settings()
        timeout = settings.agent_production_timeout_seconds if state.get("productions") else settings.agent_turn_timeout_seconds
        deadline = cfg["started"] + timeout
        budget_reason = cfg["usage"].limit_reason()
        if deadline - time.monotonic() < 35. or budget_reason:
            return {"pending": None, **await limit({**state, "budget_reason": budget_reason or "The run reached its time limit."})}
        applied = await _apply(ctx, pending, confirmed=True)
        applied = await _verify_midi_refinement(ctx, pending, applied, deadline=deadline)
    elif pending.get("whole_song_trial"):
        settings = get_settings()
        timeout = settings.agent_production_timeout_seconds if pending.get("production_peak") else settings.agent_turn_timeout_seconds
        deadline = _cfg()["started"] + timeout
        applied = await _commit_whole_song_peak(ctx, pending, deadline=deadline)
    else:
        applied = await _apply(ctx, pending, confirmed=True)
    update: dict[str, Any] = {
        "messages": applied["messages"],
        "pending": None,
        "receipts": list(state.get("receipts") or []) + applied["receipts"],
        "phase": "confirm",
        **({"midi_verification_retry": applied["midi_verification_retry"]} if "midi_verification_retry" in applied else {}),
        **({"stop": True, "result_text": applied["result_text"]} if applied.get("stop") else {}),
        **({"midi_refinement_outcome": applied["midi_refinement_outcome"]} if applied.get("midi_refinement_outcome") else {}),
    }
    if pending.get("production_peak") and (verification := applied.get("whole_song_verification")):
        outcome = state.get("production_outcome") or {}
        complete = (verification["verified"] and (outcome.get("arrangement_verification") or {}).get("complete")
                    and verification.get("loudness_status", "met") == "met")
        update["production_outcome"] = {
            **outcome, "audio_verification": verification, "status": "completed" if complete else "partial",
            **({"verified_revision": applied["revision_after"]} if verification["verified"] else {}),
        }
    if pending.get("production_midi") and (verification := applied.get("midi_refinement_outcome")):
        production = dict(state.get("production_outcome") or {})
        if verification.get("applied"):
            production["audio_verification"] = {**(production.get("audio_verification") or {}), "stage": "before_midi_repair"}
        production["musical_refinement"] = verification
        if verification.get("verified"):
            production["verified_revision"] = applied["revision_after"]
            update["result_text"] = (
                "I built the arrangement and verified the approved pitch repair in its rendered window. "
                "The pitch edit is available in Undo."
            )
        elif verification.get("applied"):
            production["status"] = "partial"
            production.pop("verified_revision", None)
        update.update(production_outcome=production, stop=True, result_text=update.get(
            "result_text", "The arrangement is saved. I couldn't verify the proposed pitch repair."))
    if applied.get("snapshot_text") is not None:
        update["snapshot_text"] = applied["snapshot_text"]
    return update


def route_after_confirm(state: AgentState) -> str:
    return "done" if state.get("stop") else "agent"


async def produce(state: AgentState) -> dict[str, Any]:
    from ...quota.service import QuotaExceeded

    cfg = _cfg()
    ctx: dispatch.JobContext = cfg["ctx"]
    call = (state.get("pending") or {})["call"]
    if (state.get("productions") or 0) >= 2:
        refused = {"ok": False, "error": "step_limit", "message": "This turn reached its production limit. Use targeted tools to finish."}
        return {"messages": [_tool_message(call, refused)], "pending": None, "phase": "produce"}
    try:
        budget = await cfg["charge_goal"](ctx)
    except QuotaExceeded as exc:
        refused = {"ok": False, "error": exc.blocked_by, "message": "No song builds are left today. Nothing was changed."}
        return {"messages": [_tool_message(call, refused)], "pending": None, "phase": "produce"}
    if budget is not None:
        ctx.budget_usd = min(budget, 10.0)
        cfg["usage"].budget_usd = ctx.budget_usd
    args = call.get("args") or {}
    goal_thread = f"{ctx.run_id}:{call['id']}"
    outcome = await _run_goal(ctx, args, resume_value=None, goal_thread=goal_thread)
    return {**await _after_goal(state, ctx, call, outcome, args=args, goal_thread=goal_thread),
            "productions": (state.get("productions") or 0) + 1, "production_approval": None}


def route_after_goal(state: AgentState) -> str:
    if (state.get("pending") or {}).get("kind") == "confirm":
        return "confirm"
    return "done" if state.get("stop") else "agent"


async def limit(state: AgentState) -> dict[str, Any]:
    last = (state.get("messages") or [None])[-1]
    stopped = {"ok": False, "error": "step_limit", "message": "Not run. The turn reached its step limit."}
    text = state.get("budget_reason") or STEP_LIMIT
    if state.get("receipts"):
        text += " Confirmed changes are still in the project."
    messages = [_tool_message(call, stopped) for call in getattr(last, "tool_calls", None) or []]
    return {"messages": messages + [AIMessage(content=text)], "stop": True, "result_text": text, "phase": "limit"}


async def _run_goal(ctx: dispatch.JobContext, args: dict[str, Any], *, resume_value: Any, goal_thread: str | None,
                    continuation: dict[str, Any] | None = None) -> dispatch.JobOutcome:
    from ..goal.graph import invoke_goal

    payload = {
        **ctx.payload,
        "text": str(args.get("request") or ctx.payload.get("text") or ""),
        "produce": {key: args.get(key) for key in ("kind", "scope", "genre", "length_seconds", "intended_use", "reference_clip_ids")},
        "produce_original_request": ctx.payload.get("text"),
        "goal_thread_id": goal_thread or ctx.run_id,
        "ask_via_agent": True,
    }
    if resume_value is not None:
        payload["answer"] = resume_value
    if continuation is not None:
        payload["resume_production"] = continuation
    # The Goal graph opens the refinement window only after arrangement and mix.
    ctx.meta["production_turn_deadline"] = _cfg()["started"] + get_settings().agent_production_timeout_seconds
    ctx.meta.pop("goal_verified_revision", None)
    goal_ctx = dataclasses.replace(ctx, payload=payload)
    return await _detached(invoke_goal(goal_ctx, resume_value=resume_value))


async def _detached(coro: Any) -> Any:
    """Run a graph as its own top-level run, not as a subgraph of the node that called it.

    Inside a node the LangChain config context var points at this graph. Goal must
    keep its own thread and its own interrupts, so it starts with that var cleared.
    """
    from langchain_core.runnables.config import var_child_runnable_config

    context = contextvars.copy_context()
    context.run(var_child_runnable_config.set, None)
    return await asyncio.get_running_loop().create_task(coro, context=context)


async def _after_goal(state: AgentState, ctx: dispatch.JobContext, call: dict[str, Any], outcome: dispatch.JobOutcome, *,
                args: dict[str, Any], goal_thread: str | None) -> dict[str, Any]:
    question = (outcome.details or {}).get("question") if outcome.waiting_user else None
    if isinstance(question, dict):
        plan = question.get("plan") or {}
        result = {
            "ok": True,
            "status": "plan_ready",
            "plan": plan_brief(plan),
            "next": "Nothing has changed yet. Call ask_user to show the approved-plan preview, "
                    "then call produce_decide with their choice.",
        }
        return {
            "messages": [_tool_message(call, result)], "pending": None, "phase": "produce",
            "plan_pending": {"args": args, "thread": goal_thread, "plan": plan},
        }
    if outcome.waiting_user:
        failed = {"ok": False, "error": "unexpected_question", "message": "The build stopped on a question it cannot ask. Nothing changed."}
        return {"messages": [_tool_message(call, failed)], "pending": None, "plan_pending": None, "phase": "produce"}
    text = (outcome.text or "").strip() or "Done."
    details = dict(outcome.details or {})
    audio = dict(details.get("audio_verification") or {})
    if midi := audio.pop("pending_native_midi", None):
        details["audio_verification"] = audio
        if ((details.get("arrangement_verification") or {}).get("complete")
                and not await ctx.bridge.steering(ctx.meta.get("steering_seen") or [])):
            return {"pending": _midi_approval(ctx, call, int(state.get("tool_rounds") or 0), midi, production=True),
                    "plan_pending": None, "production_record": None, "phase": "produce", "midi_refinement_attempted": True,
                    "receipts": list(state.get("receipts") or []) + list(outcome.receipts), "production_outcome": details}
        await _discard_midi_auditions(ctx, midi["proposal"]["clip_id"])
    if (candidate := audio.pop("pending_native_peak", None)) and (details.get("arrangement_verification") or {}).get("complete"):
        details["audio_verification"] = audio
        if not await ctx.bridge.steering(ctx.meta.get("steering_seen") or []):
            return {"pending": _whole_song_approval(ctx, call, int(state.get("tool_rounds") or 0), candidate, production=True),
                    "plan_pending": None, "production_record": None, "phase": "produce", "whole_song_peak_attempted": True,
                    "receipts": list(state.get("receipts") or []) + list(outcome.receipts), "production_outcome": details}
    result = {
        "ok": details.get("status") == "completed",
        **details,
        "changes_applied": len(outcome.receipts),
        "result": text[:600],
    }
    snapshot = await _compact_now(ctx) if outcome.receipts else None
    production_record = state.get("production_record")
    terminal: dict[str, Any] = {}
    approved_build = details.get("kind") == "new_song" and details.get("approved")
    if approved_build:
        production_record = None
        if details.get("status") == "partial" and details.get("verified_revision") and details.get("arrangement_verification"):
            production_record = {"thread": goal_thread, "args": args, "plan_id": details["plan_id"],
                                 "verified_revision": details["verified_revision"], "title": details.get("plan_title")}
        follow_up = args.get("continue_after_build") is True or bool(state.get("task_plan"))
        # Completion comes from the build outcome. A client without measured
        # waveforms still needs a terminal message rather than a second plan.
        if (details.get("status") != "completed" or not follow_up) and not await ctx.bridge.steering(
            ctx.meta.get("steering_seen") or [], close_if_empty=True
        ):
            terminal = {"result_text": text, "stop": True}
    return {
        "messages": [_tool_message(call, result), *([AIMessage(content=text)] if terminal else [])],
        "pending": None,
        "plan_pending": None,
        "production_record": production_record,
        "receipts": list(state.get("receipts") or []) + list(outcome.receipts),
        "phase": "produce",
        **terminal,
        **({"production_outcome": details} if approved_build else {}),
        **({"snapshot_text": json.dumps(snapshot, ensure_ascii=False, sort_keys=True)} if snapshot is not None else {}),
    }


def plan_brief(plan: dict[str, Any]) -> dict[str, Any]:
    """The facts the model needs to describe a Goal plan. It writes the words."""
    project = plan.get("project") or {}
    brief: dict[str, Any] = {"kind": plan.get("kind"), "facts": plan.get("summary")}
    for key in ("tempo_bpm", "key", "scale", "meter", "length_bars"):
        if project.get(key) is not None:
            brief[key] = project[key]
    if plan.get("kind") == "song":
        brief["title"] = plan.get("title")
        brief["style"] = plan.get("style_tags") or []
        brief["mood"] = plan.get("mood_tags") or []
        brief["instruments"] = {row["row_name"]: row["instrument_name"] for row in plan.get("rows", []) if row.get("instrument_name")}
        brief["sections"] = [
            {
                "name": section.get("name"),
                "bars": section.get("length_bars"),
                "new_parts": [part["role"] for part in section.get("parts") or [] if not part.get("reuse_from_section")],
                "repeats": sorted({part["reuse_from_section"] for part in section.get("parts") or [] if part.get("reuse_from_section")}),
            }
            for section in plan.get("sections") or []
        ][:24]
    else:
        brief["changes"] = [change.get("description") for change in plan.get("changes") or []]
        brief["heard"] = plan.get("analysis_summary") or ""
        brief["works_on_a_copy"] = bool(plan.get("work_on_copy"))
    notes = (plan.get("feasibility") or {}).get("notes") or []
    if notes:
        brief["notes"] = notes[:6]
    return brief


async def _read(kit: AgentTools, call: dict[str, Any]) -> str:
    try:
        result = await kit.readers[call["name"]].ainvoke(call.get("args") or {})
    except Exception as exc:
        log.info("agent.read_failed", tool=call["name"], error=str(exc)[:200])
        return _dump({"ok": False, "error": "tool_failed", "message": str(exc)[:300]})
    target = (kit.readers[call["name"]].metadata or {}).get("target")
    return encode_query_result(target, str(result), _RESULT_CHARS)


def truncated_reads(messages: list[BaseMessage]) -> set[str]:
    """Clips whose most recent query_clip_notes result in this thread was cut short."""
    asked: dict[str, str] = {}
    for message in messages:
        for call in getattr(message, "tool_calls", None) or []:
            if call.get("name") == tool_name_for("clip.notes", "query") and isinstance((call.get("args") or {}).get("clip_id"), str):
                asked[call["id"]] = call["args"]["clip_id"]
    latest: dict[str, bool] = {}
    for message in messages:
        if isinstance(message, ToolMessage) and message.tool_call_id in asked:
            latest[asked[message.tool_call_id]] = is_truncated(message.content)
    return {clip_id for clip_id, cut in latest.items() if cut}


async def _prepare_batch(ctx: dispatch.JobContext, kit: AgentTools, calls: list[dict[str, Any]], rounds: int, said: str,
                         truncated: set[str] | None = None) -> dict[str, Any]:
    from ...composer.brief import find_clip
    from ...composer.drum_edit import hat_interval
    from ...composer.graph import realize_commands
    from ...composer.source import IncompleteSource, note_limit, replacement_limit, source_notes

    planned = [_planned_command(kit, call) for call in calls]
    blind = sorted({
        str(command["args"].get("clip_id")) for command in planned
        if command["name"] == "midi.replace_notes" and command["args"].get("clip_id") in (truncated or set())
    })
    if blind:
        return {"error": {"ok": False, "applied": False, "message": (
            f"Nothing was applied. The last query_clip_notes for {', '.join(blind)} was truncated, so midi_replace_notes "
            "would delete notes you haven't seen. Use compose with the same clip_id to rewrite from the complete source, or a supported clip-wide transformation."
        ), "code": "incomplete_source"}}
    full = await ctx.bridge.snapshot("essential")
    selection = ctx.payload.get("selection") or {}
    if selection.get("references"):
        from ...composer.context import bound_midi_references

        try:
            references = bound_midi_references(selection, ctx.project_id, full)
            if (len(planned) != 1 or planned[0]["name"] != "compose" or planned[0]["args"].get("clip_id")
                    or (planned[0]["args"].get("destination") or {}).get("row_id") is not None):
                raise ValueError("Attached references allow one complementary part on a new track.")
        except ValueError as exc:
            return {"error": {"ok": False, "applied": False, "code": "invalid_reference", "message": str(exc)}}
        args = planned[0]["args"]
        args["reference_clip_ids"] = [reference["clip_id"] for reference in references]
        args["start_beat"] = references[0]["range"]["start_beat"]
        args.pop("selected_reference", None)
        args.pop("relationships", None)
    try:
        batch = CommandBatch.from_commands(planned, reason=said[:800] or "AI changes")
    except ValueError as exc:
        return {"error": {"ok": False, "applied": False, "message": f"Nothing was applied. {str(exc)[:300]}"}}
    checked = check_batch(batch, ctx.manifest, ctx.bridge.contracts, full)
    if not checked.ok:
        return {"error": {"ok": False, "applied": False, "errors": checked.errors[:6], "message": "Nothing was applied. Fix the calls and try again."}}
    if checked.mutating and not can_mutate(ctx.manifest):
        return {"error": {"ok": False, "applied": False, "message": VIEW_ONLY}}
    commands = checked.commands
    destructive = checked.destructive
    warnings = list(checked.warnings)
    composition: list[dict[str, Any]] = []

    async def read_notes(clip_id: str) -> Any:
        return await ctx.bridge.query("clip.notes", {"clip_id": clip_id})

    reader = read_notes if "clip.notes" in (ctx.manifest.get("queries") or []) else None
    for command in commands:
        if command["name"] != "midi.replace_notes":
            continue
        clip = find_clip(full, command["args"]["clip_id"])
        try:
            if clip is None or clip.get("kind") not in (None, "midi"):
                raise IncompleteSource("the original MIDI clip is unavailable")
            original = await source_notes(clip, reader)
        except IncompleteSource as exc:
            return {"error": {"ok": False, "applied": False, "code": "incomplete_source", "message": str(exc)}}
        if len(original) > replacement_limit(ctx.manifest):
            return {"error": {"ok": False, "applied": False, "code": "unsupported_replacement",
                              "message": "The original clip exceeds the editor's full-replacement note limit."}}
        if len(original) > note_limit(ctx.manifest) or hat_interval(str(ctx.payload.get("text") or "")) is not None:
            return {"error": {"ok": False, "applied": False, "code": "use_source_composer",
                              "message": "For this scoped clip edit, call compose with the same clip_id and the requested edit. "
                                         "The composer reads the full source and applies one in-place replacement."}}
    if any(command["name"] in COMPOSE_NAMES for command in commands):
        if not full.get("state_digest"):
            return {"error": {"ok": False, "applied": False, "code": "missing_revision",
                              "message": "A current project revision is required before placing generated MIDI."}}
        await ctx.bridge.status("running", mode=ctx.mode, phase="compose", progress=0.5, message="Writing the part")
        selection = ctx.payload.get("selection")
        composition_snapshot = {**full, "selection": selection} if isinstance(selection, dict) else full
        commands, error = await realize_commands(
            commands, snapshot=composition_snapshot, manifest=ctx.manifest, user_text=str(ctx.payload.get("text") or said),
            digest=full.get("state_digest"), run_id=ctx.run_id, writer=ctx.meta.get("spec_writer"), usage=ctx.meta.get("usage"),
            read_notes=reader, evidence=composition,
            read_window=(lambda args: ctx.bridge.query("clip.reference_notes", args)) if "clip.reference_notes" in ctx.manifest.get("queries", []) else None,
        )
        if error:
            code = error.partition(":")[0]
            return {"error": {"ok": False, "applied": False, "message": error,
                              **({"code": code} if code in {"incomplete_source", "unsupported_replacement"} else {})}}
        composed_errors, composed_warnings = note_problems(commands, full, ctx.manifest)
        if composed_errors:
            return {"error": {"ok": False, "applied": False, "errors": composed_errors[:6], "message": "Nothing was applied. The composed part didn't fit."}}
        warnings = list(dict.fromkeys(warnings + composed_warnings))
        catalog = ctx.bridge.contracts.commands
        destructive = any(catalog[c["name"]].destructive for c in commands if c["name"] in catalog)
    label = _label(commands)
    return {
        "commands": commands,
        "calls": [{"id": call["id"], "name": call["name"]} for call in calls],
        "digest": full.get("state_digest"),
        "before": await _compact_now(ctx, full),
        "label": label,
        "warnings": warnings[:6],
        "composition": composition[:4],
        "destructive": destructive,
        "round": rounds,
        "question_id": f"confirm:{ctx.run_id}:{rounds}",
        "prompt": said.strip()[:800] or confirmation_prompt(said, commands),
    }


def _planned_command(kit: AgentTools, call: dict[str, Any]) -> dict[str, Any]:
    args = dict(call.get("args") or {})
    if call["name"] != COMPOSE:
        return {"name": kit.commands[call["name"]].target, "args": args}
    row_id = args.pop("row_id", None)
    new_row = args.pop("new_row_name", None)
    if args.get("clip_id"):
        return {"name": "compose", "args": args}
    if isinstance(row_id, int):
        args["destination"] = {"row_id": row_id}
    else:
        name = new_row.strip()[:80] if isinstance(new_row, str) and new_row.strip() else ""
        args["destination"] = {"new_row": {"name": name, "instrument_hint": str(args.get("instrument_id") or "")}}
    return {"name": "compose", "args": args}


async def _apply(ctx: dispatch.JobContext, prepared: dict[str, Any], *, confirmed: bool,
                 mutation_deadline: float | None = None) -> dict[str, Any]:
    if await ctx.bridge.steering(ctx.meta.get("steering_seen") or []):
        skipped = {"ok": False, "error": "steered", "message": "The user updated the active request before this edit."}
        return {"messages": _answer_calls(prepared.get("calls") or [], skipped), "receipts": []}
    round_no = int(prepared.get("round") or 0)
    commands = [
        Command(command["name"], command["args"], command_id=command.get("command_id") or stable_id(ctx.run_id, f"agent:{round_no}:{index}:{command['name']}"))
        for index, command in enumerate(prepared["commands"])
    ]
    await ctx.bridge.status("running", mode=ctx.mode, phase="execute", progress=0.7, message="Applying")
    calls = prepared.get("calls") or []
    timeout = mutation_deadline - time.monotonic() if mutation_deadline is not None else None
    if timeout is not None and timeout < 1.:
        return {"messages": _answer_calls(calls, {"ok": False, "error": "verification_reserve"}), "receipts": []}
    try:
        result = await ctx.bridge.batch(
            commands,
            label=prepared.get("label") or "AI changes",
            expected_state_digest=prepared.get("digest") or None,
            batch_id=stable_id(ctx.run_id, f"agent:batch:{round_no}"),
            already_confirmed=confirmed,
            **({"timeout_s": timeout} if timeout is not None else {}),
            **({"midi_refinement": prepared["midi_refinement"]} if "midi_refinement" in prepared else {}),
        )
    except BridgeError as exc:
        if exc.code == "unknown_outcome" or await _cancelled(ctx):
            raise
        failed = {"ok": False, "applied": False, "error": exc.code, "message": exc.message}
        return {"messages": _answer_calls(calls, failed), "receipts": []}
    if result.ok:
        # A bounded commit verifies the receipt with the native readback next.
        # A separate chat-context snapshot would consume its render reserve.
        after = await _compact_now(ctx) if mutation_deadline is None else None
        payload: dict[str, Any] = {
            "ok": True,
            "applied": command_receipts([{"name": c.name, "command_id": c.command_id} for c in commands], list(result.receipts)),
            "revision_before": prepared.get("digest"),
            "revision_after": result.state_digest,
        }
        if after is not None and isinstance(prepared.get("before"), dict):
            changes = snapshot_changes(prepared["before"], after)
            payload["changes"] = changes or "No change shows in the snapshot (effect settings and automation shapes are not listed there)."
        if prepared.get("warnings"):
            payload["warnings"] = prepared["warnings"]
        if composition := prepared.get("composition"):
            payload["composition"] = composition
            if get_settings().is_local:
                log.info("composer.compose_applied", run_id=ctx.run_id, providers=[item["provider"] for item in composition],
                         receipts=len(result.receipts))
        snapshot_text = json.dumps(after, ensure_ascii=False, sort_keys=True) if after is not None else ""
        return {"messages": _answer_calls(calls, payload), "receipts": list(result.receipts),
                "snapshot_text": snapshot_text, "revision_after": result.state_digest}
    if (result.error or {}).get("code") == "unknown_outcome" or (not result.rolled_back and not result.user_declined):
        raise BridgeError("unknown_outcome", "The DAW could not verify the edit. Check the project before retrying.")
    if result.user_declined:
        payload = {"ok": False, "declined": True, "message": "The user declined in the editor. Nothing changed."}
    else:
        detail = (result.error or {}).get("message") or result.summary()
        payload = {"ok": False, "applied": False, "error": (result.error or {}).get("code"), "message": f"Nothing was applied. {detail}"}
    return {"messages": _answer_calls(calls, payload), "receipts": []}


def _answer_calls(calls: list[dict[str, Any]], payload: dict[str, Any]) -> list[BaseMessage]:
    """Every tool call needs a result. The first one carries the batch result."""
    messages: list[BaseMessage] = []
    for index, call in enumerate(calls):
        body = payload if index == 0 else {"ok": payload.get("ok", False), "note": "Same undo step as the first command in this message."}
        messages.append(_tool_message(call, body))
    return messages


def _tool_message(call: Mapping[str, Any], payload: dict[str, Any]) -> ToolMessage:
    return ToolMessage(content=_dump(payload), tool_call_id=call["id"], name=call.get("name"))


def _label(commands: list[dict[str, Any]]) -> str:
    names = list(dict.fromkeys(command["name"] for command in commands))
    return f"AI: {', '.join(names)}"[:80]


def _dump(payload: Any) -> str:
    return fit_json(payload, _RESULT_CHARS)


def _text_of(message: BaseMessage) -> str:
    from ...context.builder import message_text

    return message_text(message).strip()


async def _snapshot_text(ctx: dispatch.JobContext) -> str:
    compact = await _compact_now(ctx)
    return "" if compact is None else json.dumps(compact, ensure_ascii=False, sort_keys=True)


async def _compact_now(ctx: dispatch.JobContext, full: dict[str, Any] | None = None) -> dict[str, Any] | None:
    if full is None:
        try:
            full = await ctx.bridge.snapshot("essential")
        except Exception as exc:
            log.info("agent.snapshot_failed", error=str(exc))
            return None
    selection = ctx.payload.get("selection")
    return compact_snapshot(full, selection if isinstance(selection, dict) else None)


async def _cancelled(ctx: dispatch.JobContext) -> bool:
    from ...bridge import relay

    return await relay.is_cancelled(ctx.bridge.redis, ctx.run_id)


def compile_graph(checkpointer: Any):
    builder = StateGraph(AgentState)
    for name, node in (
        ("prepare", prepare), ("agent", agent), ("tools", tools), ("ask", ask), ("confirm", confirm),
        ("produce", produce), ("decide", decide),
    ):
        builder.add_node(name, node)
    builder.add_edge(START, "prepare")
    builder.add_edge("prepare", "agent")
    builder.add_conditional_edges("agent", route_after_agent, {"agent": "agent", "tools": "tools", "done": END})
    builder.add_conditional_edges("tools", route_after_tools, {
        "agent": "agent", "ask": "ask", "confirm": "confirm", "produce": "produce", "decide": "decide", "done": END,
    })
    builder.add_edge("ask", "agent")
    builder.add_conditional_edges("confirm", route_after_confirm, {"agent": "agent", "done": END})
    builder.add_conditional_edges("produce", route_after_goal, {"agent": "agent", "confirm": "confirm", "done": END})
    builder.add_conditional_edges("decide", route_after_goal, {"agent": "agent", "confirm": "confirm", "done": END})
    return builder.compile(checkpointer=checkpointer)


def register_agent() -> None:
    dispatch.register("agent", run_agent, resume=resume_agent)


async def run_agent(ctx: dispatch.JobContext) -> dispatch.JobOutcome:
    return await invoke_agent(ctx, resume_value=None)


async def resume_agent(ctx: dispatch.JobContext) -> dispatch.JobOutcome:
    answer = ctx.payload.get("answer")
    return await invoke_agent(ctx, resume_value=answer if answer is not None else {"kind": "cancel"})


async def recover_agent(ctx: dispatch.JobContext, receipts: list[dict[str, Any]]) -> dispatch.JobOutcome:
    ctx.meta["recovery_receipts"] = receipts
    return await invoke_agent(ctx, resume_value=None)


async def recover_approval(ctx: dispatch.JobContext) -> dispatch.JobOutcome | None:
    """Read a saved interrupt without advancing the graph or invoking a model."""
    from ...llm.checkpointer import checkpointer

    async with checkpointer() as saver:
        checkpoint = await compile_graph(saver).aget_state({"configurable": {"thread_id": thread_id(ctx)}})
    state = checkpoint.values or {}
    if state.get("active_run_id") != ctx.run_id or tuple(checkpoint.next) not in {("ask",), ("confirm",)}:
        return None
    paused = interrupt_value({"__interrupt__": list(checkpoint.interrupts)})
    return _approval_outcome(ctx, state, paused, {}) if paused else None


def _approval_outcome(ctx: dispatch.JobContext, state: dict[str, Any], paused: dict[str, Any], usage: dict[str, Any]) -> dispatch.JobOutcome:
    frame = {"type": "ask.user", "v": 1, "run_id": ctx.run_id,
             "question_id": paused.get("question_id") or f"confirm:{ctx.run_id}",
             "kind": paused.get("kind") or "confirm_destructive",
             "prompt": paused.get("prompt") or "Apply this change?", "options": paused.get("options") or [],
             "allow_free_text": bool(paused.get("allow_free_text", False))}
    if paused.get("plan") is not None:
        frame["plan"] = paused["plan"]
    return dispatch.JobOutcome(text="", usage=usage, waiting_user=True, phase=state.get("phase") or "confirm",
                               latency_ms=dict(ctx.meta.get("latency_ms") or {}), details={"question": frame})


async def invoke_agent(ctx: dispatch.JobContext, *, resume_value: Any) -> dispatch.JobOutcome:
    supplied = ctx.meta.get("checkpointer")
    if supplied is not None:
        return await _invoke(ctx, resume_value, supplied)
    from ...llm.checkpointer import checkpointer as open_checkpointer

    async with open_checkpointer() as saver:
        # produce runs Goal on the same saver.
        ctx.meta["checkpointer"] = saver
        return await _invoke(ctx, resume_value, saver)


async def _invoke(ctx: dispatch.JobContext, resume_value: Any, saver: Any) -> dispatch.JobOutcome:
    from ...contracts import get_contracts
    from ...docs.store import PostgresDocStore
    from ...knowledge.preferences import load_preferences
    from ...llm.registry import get_registry
    from ...llm.usage import UsageCallback

    contracts = ctx.meta.get("contracts") or get_contracts()
    store = ctx.meta["doc_store"] if "doc_store" in ctx.meta else PostgresDocStore()
    preferences = ctx.meta["preferences"] if "preferences" in ctx.meta else await load_preferences(ctx.user_id)
    kit = agent_tools(ctx.manifest, contracts, ctx.bridge, store, language=ctx.locale, app_version=ctx.manifest.get("app_version"))
    settings = get_settings()
    prior = ctx.meta.get("prior_usage") or {}
    usage = UsageCallback(
        get_registry(), run_id=ctx.run_id, user_id=ctx.user_id, role="agent",
        budget_usd=min(ctx.budget_usd, 10.0) if ctx.budget_usd is not None else settings.agent_budget_usd,
        prior_cost_usd=prior.get("cost_usd", 0), prior_tokens=prior.get("tokens", 0), token_limit=settings.agent_token_budget,
        persist=bool(ctx.meta.get("persist_usage", True)),
    )
    ctx.meta["usage"] = usage
    app = compile_graph(saver)
    config: dict[str, Any] = {
        "configurable": {
            "thread_id": thread_id(ctx),
            "bridge": ctx.bridge,
            "ctx": ctx,
            "kit": kit,
            "system": system_prompt(ctx.manifest, locale=ctx.locale, preferences=preferences),
            "chat_model": ctx.meta.get("chat_model"),
            "callbacks": [usage],
            "usage": usage,
            "started": time.monotonic() - prior.get("active_ms", 0) / 1000,
            "summarizer": ctx.meta["summarizer"] if "summarizer" in ctx.meta else _model_summarizer(usage),
            "charge_goal": ctx.meta.get("charge_goal") or charge_goal_run,
        },
        "recursion_limit": 4 * max(get_settings().agent_standard_rounds, get_settings().agent_production_rounds) + 12,
    }
    graph_input: Any = {"phase": "start"} if resume_value is None else GraphCommand(resume=resume_value)
    if recovery := ctx.meta.get("recovery_receipts"):
        await _verify_recovery_boundary(ctx, app, config, recovery)
        graph_input = None
    try:
        result = await _ainvoke(app, graph_input, config)
    finally:
        await usage.flush()
    result = await _with_checkpoint(app, config, result)
    paused = interrupt_value(result)
    merged = usage.totals.to_json()
    if paused:
        waiting = _approval_outcome(ctx, result, paused, merged)
        if not ctx.meta.get("defer_approval"):
            frame = waiting.details["question"]
            await ctx.bridge.ask(frame["question_id"], frame["kind"], frame["prompt"], frame["options"],
                                 allow_free_text=frame["allow_free_text"], plan=frame.get("plan"))
        return waiting
    text = (result.get("result_text") or _last_answer(result.get("messages") or []) or NO_ANSWER).strip()
    final_plan = result.get("task_plan")
    if final_plan:
        outcome, text = _plan_outcome(final_plan, text, has_receipts=bool(result.get("receipts")), stopped=bool(result.get("stop")))
        final_plan = {**final_plan, "revision": final_plan["revision"] + 1, "outcome": outcome}
        await ctx.bridge.status("running", mode=ctx.mode, phase="task_plan", message=final_plan["objective"], task_plan=final_plan)
    already = str(ctx.meta.get("streamed_reply") or "").strip()
    if not already.endswith(text):
        await stream_text(ctx.bridge, ctx.payload.get("message_id") or ctx.run_id, text)
    return dispatch.JobOutcome(
        text=text, receipts=list(result.get("receipts") or []), summary=text.split("\n", 1)[0][:200],
        usage=merged, phase=result.get("phase") or "agent", latency_ms=dict(ctx.meta.get("latency_ms") or {}),
        details={**({"task_plan": final_plan} if final_plan else {}),
                 **({"production": result["production_outcome"]} if result.get("production_outcome") else {}),
                 **({"midi_refinement": result["midi_refinement_outcome"]} if result.get("midi_refinement_outcome") else {})},
    )


async def _verify_recovery_boundary(ctx: dispatch.JobContext, app: Any, config: dict[str, Any],
                                    receipts: list[dict[str, Any]]) -> None:
    error = BridgeError("unknown_outcome", "The assistant stopped at a step it could not verify. Check the project before retrying.")
    checkpoint = await app.aget_state(config)
    state = checkpoint.values or {}
    if state.get("active_run_id") != ctx.run_id or tuple(checkpoint.next) != ("agent",) or state.get("pending"):
        raise error
    observed = {item.get("command_id") for item in state.get("receipts", [])}
    verified = {item.get("command_id") for reply in receipts for item in reply.get("receipts", [])}
    if not verified or None in verified or observed != verified:
        raise error
    try:
        current = await ctx.bridge.snapshot("essential")
    except BridgeError as exc:
        raise error from exc
    snapshot = json.loads(state.get("snapshot_text") or "{}")
    digest = current.get("state_digest")
    if not digest or digest != snapshot.get("state_digest") or digest not in {item.get("state_digest") for item in receipts}:
        raise error


def _last_answer(messages: list[BaseMessage]) -> str:
    for message in reversed(messages):
        if isinstance(message, AIMessage) and not message.tool_calls:
            text = _text_of(message)
            if text:
                return text
    return ""


def _model_summarizer(usage: Any):
    async def summarize(previous: str, dropped: list[BaseMessage]) -> str:
        from langchain_core.messages import SystemMessage

        from ...context.builder import message_text
        from ...llm.registry import get_registry

        registry = get_registry()
        resolved = registry.model("summarizer", tier="standard")
        reply = await resolved.runnable(callbacks=[usage]).ainvoke([
            SystemMessage(content=SUMMARY_RULES),
            HumanMessage(content=summary_input(previous, dropped)),
        ])
        return message_text(reply)

    return summarize


async def charge_goal_run(ctx: dispatch.JobContext) -> float | None:
    """produce costs a goal run, not a prompt. The run gets the goal budget."""
    from ...quota.service import QuotaService
    from ...storage import db as database
    from ...storage.models import Run

    quota = QuotaService()
    async with database.session() as session:
        run = await session.get(Run, ctx.run_id, with_for_update=True)
        if run is None or run.status != "running":
            raise BridgeError("cancelled", "Run is no longer active.")
        status = await quota.move_to_goal_run(session, ctx.user_id, ctx.mode, ctx.run_id, ctx.project_id)
        budget = quota.goal_budget_usd(status.tier)
        run.budget_usd = budget
    return budget


async def _ainvoke(app: Any, graph_input: Any, config: dict[str, Any]) -> dict[str, Any]:
    try:
        result = await app.ainvoke(graph_input, config, durability="sync")
    except Exception as exc:
        if exc.__class__.__name__ != "GraphInterrupt":
            raise
        raw = exc.args[0] if exc.args else ()
        interrupts = list(raw) if isinstance(raw, (list, tuple)) else [raw]
        return {"__interrupt__": interrupts}
    return result if isinstance(result, dict) else {}


async def _with_checkpoint(app: Any, config: dict[str, Any], result: dict[str, Any]) -> dict[str, Any]:
    interrupts = result.get("__interrupt__")
    snap = None
    try:
        snap = await app.aget_state(config)
        values = dict(getattr(snap, "values", None) or {})
    except Exception:
        values = {}
    merged = {**values, **{key: value for key, value in result.items() if key != "__interrupt__"}}
    if interrupts:
        merged["__interrupt__"] = interrupts
    elif snap is not None and not merged.get("result_text"):
        pending = tuple(getattr(snap, "interrupts", ()) or ())
        if pending:
            merged["__interrupt__"] = pending
    return merged
