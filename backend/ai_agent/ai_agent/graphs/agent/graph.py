"""Agent loop: one model sees the message, the chat, and every tool.

    START → prepare → agent ─┬─ answer ─────────────────────────────► END
                             ├─ tool calls ► tools ─┬─► agent
                             │                      ├─► ask ⇄ user ─► agent
                             │                      ├─► confirm ⇄ user ─► agent | END
                             │                      ├─► produce ─► agent (plan_ready) | END
                             │                      └─► decide ─► agent (plan_ready) | END
                             └─ step limit ► limit ─────────────────► END

The thread is `agent:{user_id}:{conversation_id}`, so the next message in the
same chat sees earlier requests, replies, tool calls, and tool results. Command
calls from one model message are checked and applied as one undo step. Every
question the user sees is written by the model through ask_user; only the
destructive confirm is fixed, because the server enforces it. produce runs the
Goal graph on its own checkpoint until Goal has a plan, hands the plan to the
model, and produce_decide resumes that checkpoint with the user's choice.
"""
from __future__ import annotations

import asyncio
import contextvars
import dataclasses
import json
from typing import Annotated, Any, TypedDict

from langchain_core.messages import AIMessage, BaseMessage, HumanMessage, RemoveMessage, ToolMessage
from langgraph.config import get_config
from langgraph.graph import END, START, StateGraph
from langgraph.graph.message import REMOVE_ALL_MESSAGES, add_messages
from langgraph.types import Command as GraphCommand
from langgraph.types import interrupt

from ...bridge.daw_bridge import BridgeError, Command
from ...config import get_settings
from ...observability.logging import get_logger
from ...tools.results import encode_query_result, fit_json, is_truncated
from ...tools.specs import tool_name_for
from .. import dispatch
from ..common import interrupt_value, merge_usage, stable_id, stream_model, stream_text
from .batch import CommandBatch
from .check import COMPOSE_NAMES, VIEW_ONLY, can_mutate, check_batch
from .confirm import CONFIRM_OPTIONS, confirmation_prompt, is_confirmed
from .notes_check import note_problems
from .prompt import SUMMARY_RULES, summary_input, system_prompt
from .receipts import command_receipts, snapshot_changes
from .snapshot import compact_snapshot
from .tools import ASK, COMPOSE, DECIDE, PRODUCE, AgentTools, agent_tools

log = get_logger("agent")
NO_ANSWER = "I couldn't answer that."
CANCELLED = "Cancelled. I didn't change the project."
STEP_LIMIT = "I stopped after several steps without finishing. Tell me what to try next."
MAX_TOOL_ROUNDS = 8
KEEP_TOOL_CHARS = 1500
_RESULT_CHARS = 12_000
_CUT_OFF = {"ok": False, "error": "cancelled", "message": "This step was cut off before it finished. Nothing more was applied."}


class AgentState(TypedDict, total=False):
    messages: Annotated[list[BaseMessage], add_messages]
    summary: str
    snapshot_text: str
    phase: str
    tool_rounds: int
    pending: dict[str, Any] | None
    plan_pending: dict[str, Any] | None
    result_text: str
    receipts: list[dict[str, Any]]
    usage: dict[str, Any]
    stop: bool


def _cfg() -> dict[str, Any]:
    return get_config()["configurable"]


def thread_id(ctx: dispatch.JobContext) -> str:
    """Per user and chat. A shared project carries one chat id for everyone who opens it."""
    return f"agent:{ctx.user_id}:{ctx.payload.get('conversation_id') or ctx.run_id}"


async def prepare(state: AgentState) -> dict[str, Any]:
    from ...context.builder import rolling_summary, trim_history

    cfg = _cfg()
    ctx: dispatch.JobContext = cfg["ctx"]
    await ctx.bridge.status("running", mode=ctx.mode, phase="build_context", progress=0.15, message="Reading the project")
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
    return {
        "messages": [RemoveMessage(id=REMOVE_ALL_MESSAGES), *kept],
        "summary": summary,
        "snapshot_text": snapshot_text,
        "phase": "build_context",
        "tool_rounds": 0,
        "pending": None,
        "result_text": "",
        "receipts": [],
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
                if call.get("id") and call["id"] not in answered:
                    out.append(_tool_message(call, _CUT_OFF))
                    answered.add(call["id"])
    return out


def _shorten(content: str) -> str:
    try:
        return fit_json(json.loads(content), KEEP_TOOL_CHARS)
    except ValueError:
        return content[:KEEP_TOOL_CHARS] + " [cut]"


async def agent(state: AgentState) -> dict[str, Any]:
    from ...context.builder import prompt_messages

    cfg = _cfg()
    ctx: dispatch.JobContext = cfg["ctx"]
    if int(state.get("tool_rounds") or 0) and await _cancelled(ctx):
        text = "Stopped."
        return {"messages": [AIMessage(content=text)], "stop": True, "result_text": text, "phase": "agent"}
    prompt = prompt_messages(cfg["system"], state.get("summary"), state.get("snapshot_text"), state.get("messages") or [])
    response = await _complete(cfg, prompt)
    if not isinstance(response, AIMessage):
        response = AIMessage(content=getattr(response, "content", None) or str(response))
    return {"messages": [response], "phase": "agent"}


async def _complete(cfg: dict[str, Any], prompt: list[BaseMessage]) -> Any:
    ctx: dispatch.JobContext = cfg["ctx"]
    tools = cfg["kit"].tools
    model = cfg.get("chat_model")
    if model is not None:
        bound = model.bind_tools(tools) if hasattr(model, "bind_tools") else model
        if hasattr(bound, "astream"):
            return await stream_model(ctx, bound, prompt)
        return await bound.ainvoke(prompt)
    from ...llm.registry import get_registry
    from ...observability.tracing import langfuse_callbacks
    from ...quota.service import QuotaService

    registry = get_registry()
    model_tier = QuotaService().limits_for(ctx.tier).ai_model_tier
    if model_tier == "custom":
        model_tier = "advanced"
    resolved = registry.model("agent", tier=model_tier)
    callbacks = list(cfg.get("callbacks") or [])
    if not ctx.meta.get("disable_tracing"):
        callbacks.extend(langfuse_callbacks(run_id=ctx.run_id, user_id=ctx.user_id, session_id=thread_id(ctx), tags=["agent"]))
    runnable = resolved.runnable(tools=tools, callbacks=callbacks or None)
    return await stream_model(ctx, runnable, registry.prepare_messages(resolved.provider, prompt))


def route_after_agent(state: AgentState) -> str:
    if state.get("stop"):
        return "done"
    last = (state.get("messages") or [None])[-1]
    if not getattr(last, "tool_calls", None):
        return "done"
    return "tools" if int(state.get("tool_rounds") or 0) < MAX_TOOL_ROUNDS else "limit"


async def tools(state: AgentState) -> dict[str, Any]:
    cfg = _cfg()
    ctx: dispatch.JobContext = cfg["ctx"]
    kit: AgentTools = cfg["kit"]
    last = state["messages"][-1]
    calls = list(getattr(last, "tool_calls", None) or [])
    rounds = int(state.get("tool_rounds") or 0) + 1
    update: dict[str, Any] = {"tool_rounds": rounds, "phase": "tools", "pending": None}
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
        if kind == "decide" and not state.get("plan_pending"):
            update["messages"].append(_tool_message(first, {"ok": False, "error": "no_plan", "message": "No plan is waiting. Call produce first."}))
            return update
        update["pending"] = {"kind": kind, "call": first}
        return update
    out: list[BaseMessage] = []
    command_calls: list[dict[str, Any]] = []
    for call in calls:
        kind = kit.kind_of(call["name"])
        if kind == "read":
            out.append(ToolMessage(content=await _read(kit, call), tool_call_id=call["id"], name=call["name"]))
        elif kind == "command":
            command_calls.append(call)
        else:
            out.append(_tool_message(call, {"ok": False, "error": "unknown_tool", "message": f"There is no tool named {call['name']}."}))
    if not command_calls:
        update["messages"] = out
        return update
    prepared = await _prepare_batch(ctx, kit, command_calls, rounds, _text_of(last), truncated_reads(list(state["messages"])))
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


def route_after_tools(state: AgentState) -> str:
    kind = (state.get("pending") or {}).get("kind")
    return kind if kind in ("confirm", "produce", "decide", "ask") else "agent"


async def ask(state: AgentState) -> dict[str, Any]:
    """Show the model's own question and answers; the user taps one, types one, or cancels."""
    call = (state.get("pending") or {})["call"]
    args = call.get("args") or {}
    labels = [str(label).strip()[:80] for label in args.get("options") or [] if str(label).strip()][:5]
    options = [{"option_id": f"o{index + 1}", "label": label} for index, label in enumerate(labels)]
    answer = interrupt({
        "question_id": f"ask:{call['id']}",
        "kind": "clarify",
        "prompt": str(args.get("question") or "").strip()[:600],
        "options": options,
        "allow_free_text": bool(args.get("allow_free_text", True)) or not options,
    })
    return {"messages": [_tool_message(call, _answer_of(answer, options))], "pending": None, "phase": "ask"}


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
        answer: dict[str, Any] = {"kind": "approval", "approved": True}
    elif decision == "revise":
        answer = {"kind": "approval", "approved": False, "edits": str(args.get("note") or "Revise the plan.")[:600]}
    else:
        answer = {"kind": "cancel"}
    ctx: dispatch.JobContext = _cfg()["ctx"]
    outcome = await _run_goal(ctx, waiting.get("args") or {}, resume_value=answer, goal_thread=waiting.get("thread"))
    return _after_goal(state, ctx, call, outcome, args=waiting.get("args") or {}, goal_thread=waiting.get("thread"))


async def confirm(state: AgentState) -> dict[str, Any]:
    pending = dict(state.get("pending") or {})
    answer = interrupt({
        "question_id": pending.get("question_id") or "confirm",
        "kind": "confirm_destructive",
        "prompt": pending.get("prompt") or "Apply this change?",
        "options": CONFIRM_OPTIONS,
        "allow_free_text": False,
    })
    ctx: dispatch.JobContext = _cfg()["ctx"]
    if not is_confirmed(answer):
        declined = {"ok": False, "declined": True, "message": "The user said no. Nothing changed."}
        messages = _answer_calls(pending.get("calls") or [], declined) + [AIMessage(content=CANCELLED)]
        return {"messages": messages, "pending": None, "stop": True, "result_text": CANCELLED, "phase": "confirm"}
    applied = await _apply(ctx, pending, confirmed=True)
    update: dict[str, Any] = {
        "messages": applied["messages"],
        "pending": None,
        "receipts": list(state.get("receipts") or []) + applied["receipts"],
        "phase": "confirm",
    }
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
    try:
        budget = await cfg["charge_goal"](ctx)
    except QuotaExceeded as exc:
        refused = {"ok": False, "error": exc.blocked_by, "message": "No song builds are left today. Nothing was changed."}
        return {"messages": [_tool_message(call, refused)], "pending": None, "phase": "produce"}
    if budget is not None:
        ctx.budget_usd = budget
    args = call.get("args") or {}
    goal_thread = f"{ctx.run_id}:{call['id']}"
    outcome = await _run_goal(ctx, args, resume_value=None, goal_thread=goal_thread)
    return _after_goal(state, ctx, call, outcome, args=args, goal_thread=goal_thread)


def route_after_goal(state: AgentState) -> str:
    return "done" if state.get("stop") else "agent"


async def limit(state: AgentState) -> dict[str, Any]:
    last = state["messages"][-1]
    stopped = {"ok": False, "error": "step_limit", "message": "Not run. The turn reached its step limit."}
    messages = [_tool_message(call, stopped) for call in getattr(last, "tool_calls", None) or []]
    return {"messages": messages + [AIMessage(content=STEP_LIMIT)], "stop": True, "result_text": STEP_LIMIT, "phase": "limit"}


async def _run_goal(ctx: dispatch.JobContext, args: dict[str, Any], *, resume_value: Any, goal_thread: str | None) -> dispatch.JobOutcome:
    from ..goal.graph import invoke_goal

    payload = {
        **ctx.payload,
        "text": str(args.get("request") or ctx.payload.get("text") or ""),
        "produce": {"kind": args.get("kind"), "scope": args.get("scope"), "genre": args.get("genre"), "length_seconds": args.get("length_seconds")},
        "goal_thread_id": goal_thread or ctx.run_id,
        "ask_via_agent": True,
    }
    if resume_value is not None:
        payload["answer"] = resume_value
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


def _after_goal(state: AgentState, ctx: dispatch.JobContext, call: dict[str, Any], outcome: dispatch.JobOutcome, *,
                args: dict[str, Any], goal_thread: str | None) -> dict[str, Any]:
    usage = merge_usage(state.get("usage"), outcome.usage)
    question = (outcome.details or {}).get("question") if outcome.waiting_user else None
    if isinstance(question, dict):
        plan = question.get("plan") or {}
        result = {
            "ok": True,
            "status": "plan_ready",
            "plan": plan_brief(plan),
            "next": "Nothing has changed yet. Show this plan to the user with ask_user in your own words, with answers that fit it, "
                    "then call produce_decide with their choice.",
        }
        return {
            "messages": [_tool_message(call, result)], "pending": None, "usage": usage, "phase": "produce",
            "plan_pending": {"args": args, "thread": goal_thread, "plan": plan},
        }
    if outcome.waiting_user:
        failed = {"ok": False, "error": "unexpected_question", "message": "The build stopped on a question it cannot ask. Nothing changed."}
        return {"messages": [_tool_message(call, failed)], "pending": None, "plan_pending": None, "usage": usage, "phase": "produce"}
    text = (outcome.text or "").strip() or "Done."
    details = dict(outcome.details or {})
    result = {
        "ok": bool(details.get("approved")) and not details.get("cancelled"),
        **details,
        "changes_applied": len(outcome.receipts),
        "result": text[:600],
    }
    # Goal already streamed its final text to the bubble.
    ctx.meta["streamed_reply"] = f"{ctx.meta.get('streamed_reply') or ''}{text}"
    return {
        "messages": [_tool_message(call, result), AIMessage(content=text)],
        "pending": None,
        "plan_pending": None,
        "stop": True,
        "result_text": text,
        "receipts": list(state.get("receipts") or []) + list(outcome.receipts),
        "usage": usage,
        "phase": "produce",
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
    from ...composer.graph import realize_commands

    planned = [_planned_command(kit, call) for call in calls]
    blind = sorted({
        str(command["args"].get("clip_id")) for command in planned
        if command["name"] == "midi.replace_notes" and command["args"].get("clip_id") in (truncated or set())
    })
    if blind:
        return {"error": {"ok": False, "applied": False, "message": (
            f"Nothing was applied. The last query_clip_notes for {', '.join(blind)} was truncated, so midi_replace_notes "
            "would delete notes you haven't seen. Use compose with clip_id to rewrite the whole part, or keep the edit to notes you read."
        )}}
    full = await ctx.bridge.snapshot("essential")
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
    if any(command["name"] in COMPOSE_NAMES for command in commands):
        await ctx.bridge.status("running", mode=ctx.mode, phase="compose", progress=0.5, message="Writing the part")

        async def read_notes(clip_id: str) -> Any:
            return await ctx.bridge.query("clip.notes", {"clip_id": clip_id})

        commands, error = await realize_commands(
            commands, snapshot=full, manifest=ctx.manifest, user_text=said,
            digest=full.get("state_digest"), run_id=ctx.run_id, writer=ctx.meta.get("spec_writer"),
            read_notes=read_notes if "clip.notes" in (ctx.manifest.get("queries") or []) else None,
        )
        if error:
            return {"error": {"ok": False, "applied": False, "message": error}}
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


async def _apply(ctx: dispatch.JobContext, prepared: dict[str, Any], *, confirmed: bool) -> dict[str, Any]:
    round_no = int(prepared.get("round") or 0)
    commands = [
        Command(command["name"], command["args"], command_id=stable_id(ctx.run_id, f"agent:{round_no}:{index}:{command['name']}"))
        for index, command in enumerate(prepared["commands"])
    ]
    await ctx.bridge.status("running", mode=ctx.mode, phase="execute", progress=0.7, message="Applying")
    calls = prepared.get("calls") or []
    try:
        result = await ctx.bridge.batch(
            commands,
            label=prepared.get("label") or "AI changes",
            expected_state_digest=prepared.get("digest") or None,
            batch_id=stable_id(ctx.run_id, f"agent:batch:{round_no}"),
            already_confirmed=confirmed,
        )
    except BridgeError as exc:
        if await _cancelled(ctx):
            raise
        failed = {"ok": False, "applied": False, "error": exc.code, "message": exc.message}
        return {"messages": _answer_calls(calls, failed), "receipts": []}
    if result.ok:
        after = await _compact_now(ctx)
        payload: dict[str, Any] = {
            "ok": True,
            "applied": command_receipts([{"name": c.name, "command_id": c.command_id} for c in commands], list(result.receipts)),
        }
        if after is not None and isinstance(prepared.get("before"), dict):
            changes = snapshot_changes(prepared["before"], after)
            payload["changes"] = changes or "No change shows in the snapshot (effect settings and automation shapes are not listed there)."
        if prepared.get("warnings"):
            payload["warnings"] = prepared["warnings"]
        snapshot_text = json.dumps(after, ensure_ascii=False, sort_keys=True) if after is not None else ""
        return {"messages": _answer_calls(calls, payload), "receipts": list(result.receipts), "snapshot_text": snapshot_text}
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


def _tool_message(call: dict[str, Any], payload: dict[str, Any]) -> ToolMessage:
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
        ("produce", produce), ("decide", decide), ("limit", limit),
    ):
        builder.add_node(name, node)
    builder.add_edge(START, "prepare")
    builder.add_edge("prepare", "agent")
    builder.add_conditional_edges("agent", route_after_agent, {"tools": "tools", "limit": "limit", "done": END})
    builder.add_conditional_edges("tools", route_after_tools, {
        "agent": "agent", "ask": "ask", "confirm": "confirm", "produce": "produce", "decide": "decide",
    })
    builder.add_edge("ask", "agent")
    builder.add_conditional_edges("confirm", route_after_confirm, {"agent": "agent", "done": END})
    builder.add_conditional_edges("produce", route_after_goal, {"agent": "agent", "done": END})
    builder.add_conditional_edges("decide", route_after_goal, {"agent": "agent", "done": END})
    builder.add_edge("limit", END)
    return builder.compile(checkpointer=checkpointer)


def register_agent() -> None:
    dispatch.register("agent", run_agent, resume=resume_agent)


async def run_agent(ctx: dispatch.JobContext) -> dispatch.JobOutcome:
    return await invoke_agent(ctx, resume_value=None)


async def resume_agent(ctx: dispatch.JobContext) -> dispatch.JobOutcome:
    answer = ctx.payload.get("answer")
    return await invoke_agent(ctx, resume_value=answer if answer is not None else {"kind": "cancel"})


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
    usage = UsageCallback(
        get_registry(), run_id=ctx.run_id, user_id=ctx.user_id, role="agent",
        budget_usd=ctx.budget_usd, persist=bool(ctx.meta.get("persist_usage", True)),
    )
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
            "summarizer": ctx.meta["summarizer"] if "summarizer" in ctx.meta else _model_summarizer(usage),
            "charge_goal": ctx.meta.get("charge_goal") or charge_goal_run,
        },
        "recursion_limit": 4 * MAX_TOOL_ROUNDS + 12,
    }
    graph_input: Any = {"phase": "start"} if resume_value is None else GraphCommand(resume=resume_value)
    try:
        result = await _ainvoke(app, graph_input, config)
    finally:
        await usage.flush()
    result = await _with_checkpoint(app, config, result)
    paused = interrupt_value(result)
    merged = merge_usage(result.get("usage"), usage.totals.to_json())
    if paused:
        await ctx.bridge.ask(
            paused.get("question_id") or f"confirm:{ctx.run_id}",
            paused.get("kind") or "confirm_destructive",
            paused.get("prompt") or "Apply this change?",
            paused.get("options") or [],
            allow_free_text=bool(paused.get("allow_free_text", False)),
            plan=paused.get("plan"),
        )
        return dispatch.JobOutcome(text="", usage=merged, waiting_user=True, phase=result.get("phase") or "confirm")
    text = (result.get("result_text") or _last_answer(result.get("messages") or []) or NO_ANSWER).strip()
    already = str(ctx.meta.get("streamed_reply") or "").strip()
    if not already.endswith(text):
        await stream_text(ctx.bridge, ctx.payload.get("message_id") or ctx.run_id, text)
    return dispatch.JobOutcome(
        text=text, receipts=list(result.get("receipts") or []), summary=text.split("\n", 1)[0][:200],
        usage=merged, phase=result.get("phase") or "agent",
    )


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
        status = await quota.move_to_goal_run(session, ctx.user_id, ctx.mode, ctx.run_id, ctx.project_id)
        budget = quota.goal_budget_usd(status.tier)
        run = await session.get(Run, ctx.run_id)
        if run is not None:
            run.budget_usd = budget
    return budget


async def _ainvoke(app: Any, graph_input: Any, config: dict[str, Any]) -> dict[str, Any]:
    try:
        result = await app.ainvoke(graph_input, config)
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
