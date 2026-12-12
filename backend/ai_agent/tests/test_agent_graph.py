"""Agent loop against the fake DAW. The chat model, planner, and composer are scripted."""
from __future__ import annotations

import asyncio
import json
import time

import pytest

pytest.importorskip("langgraph")
pytest.importorskip("langchain_core")
pytest.importorskip("fakeredis")
from fakeredis import aioredis as fakeredis_aio  # noqa: E402
from langchain_core.messages import AIMessage, HumanMessage, ToolMessage  # noqa: E402
from langgraph.checkpoint.memory import MemorySaver  # noqa: E402

from ai_agent.bridge import relay  # noqa: E402
from ai_agent.bridge.daw_bridge import BridgeError, DawBridge  # noqa: E402
from ai_agent.contracts import get_contracts  # noqa: E402
from ai_agent.docs.chunk import load_corpus  # noqa: E402
from ai_agent.docs.search import MemoryDocStore  # noqa: E402
from ai_agent.graphs.agent.graph import recover_agent, register_agent, repair_history, resume_agent, run_agent  # noqa: E402
from ai_agent.graphs.dispatch import JobContext, handler_for  # noqa: E402
from ai_agent.quota.service import QuotaExceeded, QuotaService  # noqa: E402
from fake_daw import FakeDaw  # noqa: E402

SID = "sess-agent"


class Scripted:
    def __init__(self, steps):
        self.steps = list(steps)
        self.prompts: list[list] = []
        self.tool_names: list[str] = []

    def bind_tools(self, tools, **kwargs):
        self.tool_names = [tool.name for tool in tools]
        return self

    async def ainvoke(self, messages, **kwargs):
        self.prompts.append(list(messages))
        if not self.steps:
            raise AssertionError("the model was called more times than scripted")
        step = self.steps.pop(0)
        return step(messages) if callable(step) else step


def tool_call(name: str, args: dict, call_id: str, text: str = "") -> AIMessage:
    return AIMessage(content=text, tool_calls=[{"name": name, "args": args, "id": call_id, "type": "tool_call"}])


def tool_results(messages) -> list[ToolMessage]:
    return [message for message in messages if isinstance(message, ToolMessage)]


def _plan() -> dict:
    return {
        "title": "Lo-fi loop",
        "project": {"key": "A", "scale": "minor", "meter": {"numerator": 4, "denominator": 4}, "tempo_bpm": 80},
        "style_tags": ["lofi"],
        "sections": [
            {"name": "Loop A", "function": "loop", "start_bar": 1, "length_bars": 4, "energy": 0.4, "density": "low",
             "parts": [{"role": "drums", "row_name": "Drums"}, {"role": "bass", "row_name": "Bass"}]},
        ],
        "summary": "A 4-bar lo-fi loop.",
    }


def _spec(brief, _errors):
    if brief["role"] == "drums":
        notation = {"kind": "drums", "drums": {"steps_per_bar": 16, "lanes": {"kick": "x...x...x...x..."}}}
        instrument = "mixroom.drum_kit_lofi"
    else:
        notation = {"kind": "line", "line": {"tokens": "1/4 5/4 1/4 5/4", "octave_center": 2}}
        instrument = "mixroom.sub_bass"
    return {
        "role": brief["role"],
        "instrument": {"instrument_id": instrument, "reason": brief["role"]},
        "notation": notation,
        "performance": {"swing": 0, "velocity": "med", "humanize": 0},
        "summary": brief["role"],
        "seed": 1,
    }


@pytest.fixture
async def world():
    redis = fakeredis_aio.FakeRedis()
    daw = FakeDaw.demo_project()
    stop = asyncio.Event()
    frames: list[dict] = []

    async def gateway_sim() -> None:
        pubsub = redis.pubsub()
        await pubsub.subscribe(relay.session_channel(SID))
        try:
            while not stop.is_set():
                msg = await pubsub.get_message(ignore_subscribe_messages=True, timeout=0.05)
                if not msg:
                    await asyncio.sleep(0.005)
                    continue
                frame = json.loads(msg["data"])
                frames.append(frame)
                reply = daw.handle_frame(frame)
                if reply is not None:
                    if reply.get("type") == "command.result":
                        await relay.set_digest(redis, SID, reply["state_digest"])
                    assert await relay.publish_reply(redis, reply)
        finally:
            await pubsub.unsubscribe(relay.session_channel(SID))
            await pubsub.aclose()

    task = asyncio.create_task(gateway_sim())
    bridges: list[DawBridge] = []

    async def open_bridge(run_id: str) -> DawBridge:
        await relay.set_run_session(redis, run_id, SID)
        bridge = DawBridge(redis, SID, run_id, get_contracts(), command_timeout=3, query_timeout=3, job_timeout=3)
        await bridge.__aenter__()
        bridges.append(bridge)
        return bridge

    yield daw, frames, open_bridge, redis
    stop.set()
    for bridge in bridges:
        await bridge.__aexit__(None, None, None)
    await task
    await redis.aclose()


async def no_charge(_ctx):
    return None


def make_ctx(bridge, daw, model, run_id, saver, *, text: str = "", conversation_id: str = "conv-1", user_id: str = "user",
             budget: int | None = None, summarizer=None, charge=no_charge, planner=None, manifest: dict | None = None) -> JobContext:
    meta = {
        "checkpointer": saver, "chat_model": model, "doc_store": MemoryDocStore([]), "persist_usage": False,
        "disable_tracing": True, "preferences": {}, "charge_goal": charge, "spec_writer": _spec,
        "summarizer": summarizer,
    }
    if planner is not None:
        meta["planner"] = planner
    if budget is not None:
        meta["history_token_budget"] = budget
    return JobContext(
        run_id=run_id, session_id=SID, user_id=user_id, project_id=daw.project.project_id, mode="agent",
        locale="en", tier="producer", manifest=daw.manifest() if manifest is None else manifest,
        payload={"text": text, "message_id": f"m-{run_id}", "conversation_id": conversation_id}, bridge=bridge, meta=meta,
    )


def answer(ctx: JobContext, value: dict) -> JobContext:
    ctx.payload = {"answer": value, "conversation_id": ctx.payload["conversation_id"]}
    return ctx


async def wait_for(frames: list[dict], frame_type: str, count: int = 1) -> dict:
    for _ in range(100):
        match = [frame for frame in frames if frame.get("type") == frame_type]
        if len(match) >= count:
            return match[-1]
        await asyncio.sleep(0.02)
    raise AssertionError(f"no {frame_type} frame")


def test_agent_is_registered():
    register_agent()
    assert handler_for("agent") is run_agent


def test_every_tool_schema_has_an_object_root():
    from langchain_core.utils.function_calling import convert_to_openai_tool

    from ai_agent.graphs.agent.tools import agent_tools

    daw = FakeDaw.demo_project()
    kit = agent_tools(daw.manifest(), get_contracts(), None, None, language="en", app_version="1")
    for tool in kit.tools:
        parameters = convert_to_openai_tool(tool)["function"]["parameters"]
        assert parameters.get("type") == "object", tool.name
        assert "anyOf" not in parameters and "oneOf" not in parameters, tool.name


def test_agent_turns_spend_a_prompt():
    assert QuotaService(unlimited=False).mode_kinds["agent"] == "prompts"


async def test_a_plain_answer_changes_nothing(world):
    daw, frames, open_bridge, _ = world
    model = Scripted([AIMessage(content="Hi. I can play, edit, or build a song.")])
    bridge = await open_bridge("run-hi")
    outcome = await run_agent(make_ctx(bridge, daw, model, "run-hi", MemorySaver(), text="hi"))
    assert outcome.waiting_user is False
    assert outcome.text.startswith("Hi.")
    assert not any(frame.get("type") == "command.exec_batch" for frame in frames)
    assert {"transport_set_playing", "row_delete", "compose", "produce", "docs_search"} <= set(model.tool_names)


@pytest.mark.parametrize("project_changed", [False, True])
async def test_crash_continues_only_from_a_verified_agent_checkpoint(world, project_changed):
    daw, frames, open_bridge, _ = world
    bridge = await open_bridge("crashed-turn")
    saver = MemorySaver()
    after_edit = asyncio.Event()

    class CrashingModel:
        async def ainvoke(self, messages):
            if tool_results(messages):
                after_edit.set()
                await asyncio.Future()
            return tool_call("project_set_tempo", {"bpm": 112, "time_stretch_audio": False, "preserve_pitch": True}, "tempo")

    task = asyncio.create_task(run_agent(make_ctx(bridge, daw, CrashingModel(), "crashed-turn", saver, text="tempo 112")))
    try:
        await asyncio.wait_for(after_edit.wait(), timeout=4)
    finally:
        task.cancel()
        await asyncio.gather(task, return_exceptions=True)
    recorded, = daw.applied_batches.values()
    assert recorded["ok"] and len(daw.undo_stack) == 1
    if project_changed:
        daw.project.tempo_bpm = 100
    ctx = make_ctx(bridge, daw, Scripted([AIMessage(content="Verified 112 BPM.")]), "crashed-turn", saver, text="tempo 112")
    if project_changed:
        with pytest.raises(BridgeError) as failed:
            await recover_agent(ctx, [recorded])
        assert failed.value.code == "unknown_outcome"
    else:
        assert (await recover_agent(ctx, [recorded])).text == "Verified 112 BPM."
    assert len([frame for frame in frames if frame["type"] == "command.exec_batch"]) == 1
    assert len(daw.undo_stack) == 1


async def test_can_you_play_calls_the_transport_tool(world):
    daw, frames, open_bridge, _ = world

    def reply(messages):
        result = json.loads(tool_results(messages)[-1].content)
        assert result["ok"] is True
        return AIMessage(content="Playing.")

    model = Scripted([tool_call("transport_set_playing", {"playing": True}, "c-play"), reply])
    bridge = await open_bridge("run-play")
    outcome = await run_agent(make_ctx(bridge, daw, model, "run-play", MemorySaver(), text="can you play"))
    assert outcome.text == "Playing."
    assert daw.project.transport.playing is True
    names = [command["name"] for frame in frames if frame.get("type") == "command.exec_batch" for command in frame["commands"]]
    assert names == ["transport.set_playing"]


async def test_bad_arguments_come_back_and_the_model_fixes_them(world):
    daw, _, open_bridge, _ = world

    def retry(messages):
        result = json.loads(tool_results(messages)[-1].content)
        assert result["ok"] is False and result["errors"]
        return tool_call("project_set_tempo", {"bpm": 100, "time_stretch_audio": False, "preserve_pitch": True}, "c-good")

    model = Scripted([
        tool_call("project_set_tempo", {"bpm": 5000, "time_stretch_audio": False, "preserve_pitch": True}, "c-bad"),
        retry,
        AIMessage(content="Tempo is 100 BPM."),
    ])
    bridge = await open_bridge("run-tempo")
    outcome = await run_agent(make_ctx(bridge, daw, model, "run-tempo", MemorySaver(), text="tempo 100"))
    assert daw.project.tempo_bpm == 100
    assert len(daw.undo_stack) == 1
    assert "100" in outcome.text


async def test_a_view_only_project_refuses_an_edit(world):
    daw, frames, open_bridge, _ = world
    manifest = daw.manifest()
    manifest["access"] = {**manifest["access"], "can_mutate": False}

    def reply(messages):
        result = json.loads(tool_results(messages)[-1].content)
        assert result["ok"] is False
        return AIMessage(content="This project is view-only.")

    model = Scripted([
        tool_call("project_set_tempo", {"bpm": 100, "time_stretch_audio": False, "preserve_pitch": True}, "c-tempo"),
        reply,
    ])
    bridge = await open_bridge("run-view")
    outcome = await run_agent(make_ctx(bridge, daw, model, "run-view", MemorySaver(), text="set the tempo to 100", manifest=manifest))
    assert daw.project.tempo_bpm == 90
    assert "view-only" in outcome.text
    assert "project_set_tempo" not in model.tool_names
    assert not any(frame.get("type") == "command.exec_batch" for frame in frames)


async def test_a_project_changed_before_the_batch_is_left_alone(world):
    daw, _, open_bridge, _ = world
    original = daw.handle_frame
    seen = {"snapshots": 0}

    def handle(frame):
        reply = original(frame)
        if frame.get("type") == "query.exec" and frame.get("name") == "project.snapshot":
            seen["snapshots"] += 1
            if seen["snapshots"] == 2:
                daw.project.tempo_bpm = 77
        return reply

    daw.handle_frame = handle

    def reply(messages):
        result = json.loads(tool_results(messages)[-1].content)
        assert result["ok"] is False
        return AIMessage(content="The project changed, so I left the tempo alone.")

    model = Scripted([
        tool_call("project_set_tempo", {"bpm": 100, "time_stretch_audio": False, "preserve_pitch": True}, "c-tempo"),
        reply,
    ])
    bridge = await open_bridge("run-stale")
    outcome = await run_agent(make_ctx(bridge, daw, model, "run-stale", MemorySaver(), text="tempo 100"))
    assert daw.project.tempo_bpm == 77
    assert "left the tempo alone" in outcome.text
    assert daw.undo_stack == []


async def test_an_unplayable_note_is_caught_before_anything_applies(world):
    daw, _, open_bridge, _ = world
    drums = next(row for row in daw.project.rows.values() if row.name == "Drums")
    clip_id = next(clip.clip_id for clip in daw.project.clips.values() if clip.row_id == drums.row_id)
    saver = MemorySaver()
    model = Scripted([
        AIMessage(content="I'll lower the drums and rewrite the hits.", tool_calls=[
            {"name": "row_set_gain_db", "args": {"row_id": drums.row_id, "gain_db": -6}, "id": "c-gain", "type": "tool_call"},
            {"name": "midi_replace_notes", "args": {"clip_id": clip_id, "notes": [{"pitch": 72, "start_beat": 0, "length_beats": 1, "velocity": 0.8}]}, "id": "c-notes", "type": "tool_call"},
        ]),
        AIMessage(content="That didn't apply, so the drums are unchanged."),
    ])
    bridge = await open_bridge("run-rollback")
    done = await run_agent(make_ctx(bridge, daw, model, "run-rollback", saver, text="lower the drums and rewrite the hits"))
    assert not done.waiting_user
    assert daw.project.rows[drums.row_id].gain_db == 0
    assert daw.undo_stack == []
    checked = json.loads(next(m.content for m in model.prompts[-1] if isinstance(m, ToolMessage) and m.tool_call_id == "c-gain"))
    assert "pitch 72 is above Lo-fi Kit range 36-56" in " ".join(checked["errors"])
    assert "didn't apply" in done.text


@pytest.mark.parametrize('question', ['How do I export?', 'WAV로 내보내는 방법은?', '音声を書き出す方法を教えて'])
async def test_docs_search_reads_the_manual_and_changes_nothing(world, question):
    daw, frames, open_bridge, _ = world

    def reply(messages):
        result = json.loads(tool_results(messages)[-1].content)
        assert result['status'] == 'found'
        assert any('WAV' in hit['text'] for hit in result['results'])
        assert 'semantic search accepts Korean, Japanese' in str(messages[0].content)
        return AIMessage(content="Export is in the manual.")

    model = Scripted([tool_call("docs_search", {"query": "export"}, "c-docs"), reply])
    bridge = await open_bridge("run-docs")
    ctx = make_ctx(bridge, daw, model, "run-docs", MemorySaver(), text=question)
    ctx.meta["doc_store"] = MemoryDocStore(load_corpus()[0])
    outcome = await run_agent(ctx)
    assert outcome.text == "Export is in the manual."
    assert daw.project.tempo_bpm == 90
    assert not any(frame.get("type") == "command.exec_batch" for frame in frames)


async def test_a_query_reads_the_project_tempo(world):
    daw, frames, open_bridge, _ = world

    def reply(messages):
        blob = " ".join(message.content for message in tool_results(messages))
        assert "90" in blob
        return AIMessage(content="The project is at 90 BPM.")

    model = Scripted([tool_call("query_project_snapshot", {"profile": "essential"}, "c-snap"), reply])
    bridge = await open_bridge("run-query")
    outcome = await run_agent(make_ctx(bridge, daw, model, "run-query", MemorySaver(), text="What is the tempo?"))
    assert outcome.text == "The project is at 90 BPM."
    queries = [frame for frame in frames if frame.get("type") == "query.exec" and frame.get("name") == "project.snapshot"]
    assert queries
    assert not any(frame.get("type") == "command.exec_batch" for frame in frames)


async def test_two_commands_in_one_message_are_one_undo_step(world):
    daw, _, open_bridge, _ = world
    model = Scripted([
        AIMessage(content="", tool_calls=[
            {"name": "project_set_tempo", "args": {"bpm": 120, "time_stretch_audio": False, "preserve_pitch": True}, "id": "c1", "type": "tool_call"},
            {"name": "row_set_muted", "args": {"row_id": 3, "muted": True}, "id": "c2", "type": "tool_call"},
        ]),
        AIMessage(content="Done."),
    ])
    bridge = await open_bridge("run-two")
    await run_agent(make_ctx(bridge, daw, model, "run-two", MemorySaver(), text="120 and mute vocals"))
    assert daw.project.tempo_bpm == 120
    assert daw.project.rows[3].muted is True
    assert len(daw.undo_stack) == 1


async def test_checkpoint_compares_verified_preview_and_targeted_midi_refinement(world):
    daw, frames, open_bridge, _ = world
    clip = next(item for item in daw.project.clips.values() if item.notes)
    original = min(note.pitch for note in clip.notes)
    captured = None
    bridge = await open_bridge("run-refine")

    def adjust(messages):
        nonlocal captured
        before = _result(messages, "capture")
        assert before["ok"] and before["note_clips"] == [clip.clip_id] and before["preview"]
        captured = before["checkpoint_id"]
        return AIMessage(content="", tool_calls=[
            {"name": "midi_transpose", "args": {"clip_id": clip.clip_id, "semitones": 1}, "id": "adjust"},
            {"name": "effect_ensure_configured", "args": {
                "row_id": clip.row_id, "effect_id": "mixroom.eq", "parameters": [],
            }, "id": "effect"},
        ])

    def verify(messages):
        assert _result(messages, "adjust")["ok"]
        return tool_call("project_compare", {"checkpoint_id": captured}, "difference")

    def finish(messages):
        change = _result(messages, "difference")
        assert change["revision_after"] != change["revision_before"]
        midi = change["midi"][clip.clip_id]
        assert len(change["effects"][str(clip.row_id)]["added"]) == 1
        assert midi["added_count"] and midi["removed_count"]
        assert min(note[0] for note in midi["added"]) == original + 1
        assert change["preview_before"] and change["preview_after"]
        return AIMessage(content="Verified the selected MIDI edit and compared both rendered previews.")

    script = Scripted([tool_call("project_checkpoint", {"clip_ids": [clip.clip_id], "measure_preview": True}, "capture"),
                       adjust, verify, finish])
    result = await run_agent(make_ctx(bridge, daw, script, "run-refine", MemorySaver(), text="Compare the mix after a semitone up."))
    assert "Verified" in result.text and len(daw.undo_stack) == 1
    assert sum(frame.get("name") == "analysis.master" for frame in frames) == 2


@pytest.mark.parametrize("retry_matches", [True, False])
async def test_midi_verification_timeout_retains_edit_and_retry_never_writes(world, monkeypatch, retry_matches):
    from ai_agent.composer import midi_refinement

    daw, frames, open_bridge, _ = world
    manifest = daw.manifest()
    manifest["queries"] = [*manifest["queries"], midi_refinement.MIDI_TRIAL_QUERY]
    clip_id = "clip_bass_1"
    saver = MemorySaver()
    first_bridge = await open_bridge("midi-before-timeout")

    async def prepare_candidate(bridge, *_args, **_kwargs):
        before = await bridge.snapshot("essential")
        return {
            "proposal": {"clip_id": clip_id, "notes": [
                {"pitch": 48, "start_beat": 0, "length_beats": 1, "velocity": .6},
            ]},
            "objective": "phrase_development", "musical_evidence": {"changed_note_indices": [0]},
            "revision_before": before["state_digest"], "length_beats": 8,
            "baseline": {"source_fingerprint": "before", "preview_ref": "original", "preview_expires_at_ms": time.time() * 1000 + 60_000},
            "candidate": {"render_fingerprint": "candidate", "preview_ref": "selected", "preview_expires_at_ms": time.time() * 1000 + 60_000},
        }

    verified_revisions = []

    async def verify(bridge, trial, revision):
        assert trial["proposal"]["clip_id"] == clip_id
        verified_revisions.append(revision)
        if len(verified_revisions) == 1:
            raise TimeoutError
        assert (await bridge.snapshot("essential"))["state_digest"] == revision
        return {"status": "verified_applied" if retry_matches else "applied_verification_mismatch"}

    monkeypatch.setattr(midi_refinement, "choose_refinement", prepare_candidate)
    monkeypatch.setattr(midi_refinement, "verify_phrase_ending", verify)
    initial_model = Scripted([tool_call("refine_midi", {
        "clip_id": clip_id, "objective": "phrase_development", "editable": ["velocity"],
    }, "refine")])
    initial_ctx = make_ctx(first_bridge, daw, initial_model, "midi-before-timeout", saver,
                           text="Vary the clip's accents.", manifest=manifest)
    paused = await run_agent(initial_ctx)
    assert paused.waiting_user and not daw.undo_stack
    committed = await resume_agent(answer(initial_ctx, {"kind": "option", "option_id": "confirm"}))
    assert "Audio verification is still pending" in committed.text
    receipt, = committed.receipts
    assert receipt["ok"] and len(daw.undo_stack) == 1

    def finish(messages):
        retry = _result(messages, "retry")
        assert retry["decision"] == "verified_applied" and retry["receipt_ids"] == [receipt["command_id"]]
        return AIMessage(content="The saved MIDI edit now verifies.")

    retry_model = Scripted([tool_call("verify_midi_refinement", {}, "retry"), *([finish] if retry_matches else [])])
    retry_bridge = await open_bridge("verification-only")
    outcome = await run_agent(make_ctx(retry_bridge, daw, retry_model, "verification-only", saver,
                                      text="Verify the saved edit.", manifest=manifest))
    assert ("now verifies" if retry_matches else "use Undo if the edit is still your latest action") in outcome.text
    assert len(verified_revisions) == 2 and verified_revisions[0] == verified_revisions[1]
    assert not outcome.receipts and len(daw.undo_stack) == 1
    assert sum(frame.get("type") == "command.exec_batch" for frame in frames) == 1


async def test_project_comparison_reports_project_and_group_changes(world):
    from ai_agent.graphs.agent.project_checkpoints import capture, compare

    daw, _, open_bridge, _ = world
    bridge = await open_bridge("project-comparison")
    before = await capture(bridge, [], preview=False)
    daw.project.tempo_bpm = 103
    daw.project.key_tonic, daw.project.key_mode = "D", "minor"
    daw.project.meter_numerator = 3
    result = await bridge.command("group.create", {"name": "Rhythm", "row_ids": [1, 2]}, already_confirmed=True)
    assert result.ok
    after = await capture(bridge, [], preview=False)
    difference = compare(before, after)
    assert difference["project"]["changed"]["tempo_bpm"]["after"] == 103
    assert difference["project"]["changed"]["key"]["after"] == "D minor"
    assert difference["project"]["changed"]["meter"]["after"] == {"numerator": 3, "denominator": 4}
    assert difference["groups"]["coverage"] == "complete"
    assert len(difference["groups"]["added"]) == 1
    after["snapshot"]["groups_coverage"] = "bounded"
    assert compare(before, after)["groups"] == {"coverage": "bounded", "changed": [], "complete": False}
    del before["snapshot"]["groups_coverage"]
    assert compare(before, after)["groups"] == {"coverage": "unavailable"}


async def test_a_destructive_call_asks_and_yes_applies(world):
    daw, frames, open_bridge, _ = world
    daw.auto_confirm = False
    saver = MemorySaver()
    model = Scripted([tool_call("row_delete", {"row_id": 3}, "c-del"), AIMessage(content="Deleted the vocal row.")])
    bridge = await open_bridge("run-del")
    paused = await run_agent(make_ctx(bridge, daw, model, "run-del", saver, text="delete the vocal row"))
    assert paused.waiting_user
    assert 3 in daw.project.rows
    asked = await wait_for(frames, "ask.user")
    assert asked["kind"] == "confirm_destructive"
    done = await resume_agent(answer(make_ctx(bridge, daw, model, "run-del", saver), {"kind": "option", "option_id": "confirm"}))
    assert done.waiting_user is False
    assert 3 not in daw.project.rows
    assert done.text == "Deleted the vocal row."


async def test_a_destructive_call_and_no_changes_nothing(world):
    daw, _, open_bridge, _ = world
    daw.auto_confirm = False
    saver = MemorySaver()
    model = Scripted([tool_call("row_delete", {"row_id": 3}, "c-del")])
    bridge = await open_bridge("run-no")
    paused = await run_agent(make_ctx(bridge, daw, model, "run-no", saver, text="delete the vocal row"))
    assert paused.waiting_user
    done = await resume_agent(answer(make_ctx(bridge, daw, model, "run-no", saver), {"kind": "cancel"}))
    assert "Cancelled" in done.text
    assert 3 in daw.project.rows
    assert daw.undo_stack == []


async def test_replacing_a_part_deletes_the_old_clip_and_composes_in_one_step(world):
    daw, frames, open_bridge, _ = world
    daw.auto_confirm = False
    saver = MemorySaver()
    model = Scripted([
        AIMessage(content="", tool_calls=[
            {"name": "clip_delete", "args": {"clip_id": "clip_bass_1"}, "id": "c-del", "type": "tool_call"},
            {"name": "compose", "args": {"role": "bass", "length_bars": 2, "start_beat": 0, "row_id": 1}, "id": "c-new", "type": "tool_call"},
        ]),
        AIMessage(content="Replaced the bassline."),
    ])
    bridge = await open_bridge("run-replace")
    paused = await run_agent(make_ctx(bridge, daw, model, "run-replace", saver, text="replace the bassline"))
    assert paused.waiting_user
    assert (await wait_for(frames, "ask.user"))["kind"] == "confirm_destructive"
    done = await resume_agent(answer(make_ctx(bridge, daw, model, "run-replace", saver), {"kind": "option", "option_id": "confirm"}))
    assert done.text == "Replaced the bassline."
    assert "clip_bass_1" not in daw.project.clips
    assert [clip for clip in daw.project.clips.values() if clip.row_id == 1 and clip.notes]
    assert len(daw.undo_stack) == 1


async def test_the_snapshot_shows_each_row_instrument(world):
    daw, _, open_bridge, _ = world

    def check(messages):
        blob = "\n".join(str(m.content) for m in messages)
        assert "mixroom.sub_bass" in blob
        return AIMessage(content="The bass uses Sub Bass.")

    bridge = await open_bridge("run-inst")
    outcome = await run_agent(make_ctx(bridge, daw, Scripted([check]), "run-inst", MemorySaver(), text="what is the bass sound?"))
    assert outcome.text == "The bass uses Sub Bass."


def _result(messages, call_id: str) -> dict:
    found = [message for message in tool_results(messages) if message.tool_call_id == call_id]
    assert len(found) == 1
    return json.loads(found[0].content)


def test_active_history_retains_snapshot_identity_after_removing_large_note_payload():
    from ai_agent.context.builder import compact_active_history

    call = tool_call("query_project_snapshot", {}, "clip-snapshot")
    revision = "verified-project-revision"
    raw = {"state_digest": revision, "clips": [{"clip_id": "piano", "row_id": 7, "start_beat": 0,
                                                "midi_notes": [[60, i / 4, .25, .7] for i in range(300)]}]}
    result = ToolMessage(name="query_project_snapshot", tool_call_id="clip-snapshot", content=json.dumps(raw))
    original = HumanMessage(id="user:run", content="Make a two-minute backing track.")
    steering = HumanMessage(id="steering:1", content="Keep the lead soft.")
    recent = [HumanMessage(content=f"Follow-up {i}") for i in range(3)]
    compacted, _ = compact_active_history([original, steering, call, result, *recent], current_id=original.id or "", token_budget=4096)

    compact_result = _result(compacted, "clip-snapshot")
    assert compact_result["state_digest"] == revision
    assert compact_result["clips"] == [{"clip_id": "piano", "row_id": 7, "start_beat": 0}]
    assert compacted[:3] == [original, steering, call]
    assert json.loads(result.content)["clips"][0]["midi_notes"] == raw["clips"][0]["midi_notes"]


@pytest.mark.parametrize("follow_up", [False, True])
@pytest.mark.parametrize("audio_verification", [{"scope": "one_preview_window", "windows": []}, {"windows": [{"sha256": "fixture"}]}])
async def test_production_retains_agent_control_only_for_requested_followup(world, follow_up, audio_verification):
    from ai_agent.graphs.agent.graph import _after_goal
    from ai_agent.graphs.dispatch import JobOutcome

    daw, _, open_bridge, _ = world
    bridge = await open_bridge("waveform-finish")
    job = make_ctx(bridge, daw, Scripted([]), "waveform-finish", MemorySaver())
    outcome = JobOutcome(text="Built the song", details={"kind": "new_song", "approved": True, "status": "completed",
                                                        "audio_verification": audio_verification})
    result = await _after_goal({}, job, {"name": "produce_decide", "id": "approved"}, outcome,
                               args={"continue_after_build": follow_up}, goal_thread="approved")
    assert bool(result.get("stop")) is not follow_up
    assert result["plan_pending"] is None
    assert json.loads(result["messages"][0].content)["status"] == "completed"
    if not follow_up:
        assert result["result_text"] == "Built the song"


async def test_produce_approval_uses_the_session_language_and_bound_instruments(world):
    daw, frames, open_bridge, _ = world
    saver = MemorySaver()
    genres: list[str] = []

    async def planner(request):
        genres.append(request.genre)
        return _plan()

    def show_plan(messages):
        body = _result(messages, "c-produce")
        assert body["status"] == "plan_ready"
        assert body["plan"]["tempo_bpm"] == 80 and body["plan"]["style"][0] == "lofi"
        assert body["plan"]["sections"] == [{"name": "Loop A", "bars": 4, "new_parts": ["drums", "bass"], "repeats": []}]
        assert not [frame for frame in frames if frame.get("type") == "ask.user"]
        return tool_call("ask_user", {"question": "Собрать этот план?",
                                      "options": ["Build it", "Make it slower", "Cancel"]}, "c-ask")

    def build(messages):
        assert _result(messages, "c-ask") == {"answer": "Build it", "approved": True}
        return tool_call("produce_decide", {"decision": "build"}, "c-decide")

    def inspect_result(messages):
        result = _result(messages, "c-decide")
        assert result["status"] == "completed" and result["changes_applied"] > 0
        assert daw.project.tempo_bpm == 80
        return tool_call("query_project_snapshot", {"profile": "essential"}, "c-inspect")

    bass_clip = None

    def checkpoint(messages):
        nonlocal bass_clip
        assert _result(messages, "c-inspect")
        bass_row = next(row.row_id for row in daw.project.rows.values() if row.name == "Bass")
        bass_clip = next(clip.clip_id for clip in daw.project.clips.values() if clip.row_id == bass_row)
        return tool_call("project_checkpoint", {"clip_ids": [bass_clip], "measure_preview": True}, "c-before")

    def refine(messages):
        before = _result(messages, "c-before")
        assert before["preview"] and before["note_clips"] == [bass_clip]
        return tool_call("midi_transpose", {"clip_id": bass_clip, "semitones": 1}, "c-refine",
                         "Raise the generated bass a semitone and check the new notes and preview.")

    def verify(messages):
        assert _result(messages, "c-refine")["ok"] is True
        return tool_call("project_compare", {"checkpoint_id": _result(messages, "c-before")["checkpoint_id"]}, "c-verify")

    def finish(messages):
        verified = _result(messages, "c-verify")
        assert verified["ok"] and verified["preview_after"]
        assert verified["midi"][bass_clip]["added_count"] > 0
        return AIMessage(content="Finished. I verified the bass adjustment and compared both rendered measurements.")

    model = Scripted([tool_call("produce", {"request": "make a beat", "kind": "new_song", "continue_after_build": True}, "c-produce"),
                      show_plan, build, inspect_result, checkpoint, refine, verify, finish])
    bridge = await open_bridge("run-build")
    paused = await run_agent(make_ctx(bridge, daw, model, "run-build", saver, text="make a beat", planner=planner))
    assert paused.waiting_user
    assert genres == [""]
    asked = await wait_for(frames, "ask.user")
    assert asked["kind"] == "approve_plan"
    assert asked["prompt"] == "Build Lo-fi loop at 80 BPM?\nInstruments\nDrums — Lo-fi Kit, Bass — Sub Bass"
    assert [option["option_id"] for option in asked["options"]] == ["approve", "cancel"]
    assert asked["allow_free_text"] is True
    assert asked["plan"]["title"] == "Lo-fi loop"
    assert daw.project.tempo_bpm == 90
    done = await resume_agent(answer(make_ctx(bridge, daw, model, "run-build", saver, planner=planner), {"kind": "approval", "approved": True}))
    assert done.waiting_user is False
    assert done.text.startswith("Finished.")
    assert daw.project.tempo_bpm == 80
    assert len([frame for frame in frames if frame.get("type") == "ask.user"]) == 1

    def follow_up(messages):
        body = _result(messages, "c-decide")
        assert body["ok"] is True and body["genre"] == "lofi" and body["changes_applied"] > 0
        assert any(isinstance(m, HumanMessage) and m.content == "make a beat" for m in messages)
        assert _result(messages, "c-refine")["ok"] is True
        return AIMessage(content="It was the lo-fi loop at 80 BPM with the adjusted bass.")

    model.steps = [follow_up]
    bridge2 = await open_bridge("run-follow")
    again = await run_agent(make_ctx(bridge2, daw, model, "run-follow", saver, text="what did you just make?"))
    assert again.text == "It was the lo-fi loop at 80 BPM with the adjusted bass."


async def test_produce_passes_the_requested_length_to_the_plan(world):
    daw, frames, open_bridge, _ = world
    lengths: list[float | None] = []

    async def planner(request):
        lengths.append(request.length_seconds)
        return _plan()

    def read_plan(messages):
        assert "about 1:" in _result(messages, "c-len")["plan"]["facts"]
        return AIMessage(content="Here is the plan.")

    model = Scripted([tool_call("produce", {"request": "a 1 min lofi beat", "kind": "new_song", "genre": "lofi", "length_seconds": 60}, "c-len"), read_plan])
    bridge = await open_bridge("run-length")
    await run_agent(make_ctx(bridge, daw, model, "run-length", MemorySaver(), text="a 1 min lofi beat", planner=planner))
    assert lengths == [60]
    assert not model.steps


async def test_a_typed_change_revises_the_plan_and_closing_the_question_cancels(world):
    daw, frames, open_bridge, _ = world
    saver = MemorySaver()
    revisions: list[str] = []

    async def planner(request):
        revisions.append(request.revision)
        plan = _plan()
        if request.revision:
            plan["sections"][0]["parts"].append({"role": "chords", "row_name": "Keys", "instrument_hint": "Electric Piano"})
        return plan

    def ask_first(messages):
        assert _result(messages, "c-produce")["status"] == "plan_ready"
        return tool_call("ask_user", {"question": "Build this lo-fi loop?", "options": ["Build it", "Cancel"]}, "c-ask")

    def revise(messages):
        assert _result(messages, "c-ask") == {"answer": "add a piano", "typed": True}
        return tool_call("produce_decide", {"decision": "revise", "note": "add a piano"}, "c-revise")

    def ask_again(messages):
        assert _result(messages, "c-revise")["status"] == "plan_ready"
        return tool_call("ask_user", {"question": "Now with a piano. Build it?", "options": ["Build it", "Cancel"]}, "c-ask2")

    def cancel(messages):
        assert _result(messages, "c-ask2")["cancelled"] is True
        return tool_call("produce_decide", {"decision": "cancel"}, "c-cancel")

    model = Scripted([tool_call("produce", {"request": "a lofi beat", "kind": "new_song", "genre": "lofi"}, "c-produce"),
                      ask_first, revise, ask_again, cancel, AIMessage(content="Cancelled.")])
    bridge = await open_bridge("run-revise")
    await run_agent(make_ctx(bridge, daw, model, "run-revise", saver, text="a lofi beat", planner=planner))
    await resume_agent(answer(make_ctx(bridge, daw, model, "run-revise", saver, planner=planner), {"kind": "text", "text": "add a piano"}))
    asked = await wait_for(frames, "ask.user", count=2)
    assert asked["prompt"] == "Build Lo-fi loop at 80 BPM?\nInstruments\nDrums — Lo-fi Kit, Bass — Sub Bass, Keys — Electric Piano"
    done = await resume_agent(answer(make_ctx(bridge, daw, model, "run-revise", saver, planner=planner), {"kind": "cancel"}))
    assert revisions == ["", "add a piano"]
    assert done.text.startswith("Cancelled.")
    assert daw.project.tempo_bpm == 90


async def test_ask_user_shows_the_model_question_and_returns_the_answer(world):
    daw, frames, open_bridge, _ = world
    saver = MemorySaver()

    def use_answer(messages):
        assert _result(messages, "c-ask") == {"answer": "Only the chorus"}
        return AIMessage(content="Okay, just the chorus.")

    model = Scripted([
        tool_call("ask_user", {"question": "Which part should get the reverb?", "options": ["The whole song", "Only the chorus"],
                               "allow_free_text": False}, "c-ask"),
        use_answer,
    ])
    bridge = await open_bridge("run-ask")
    paused = await run_agent(make_ctx(bridge, daw, model, "run-ask", saver, text="add reverb"))
    assert paused.waiting_user
    asked = await wait_for(frames, "ask.user")
    assert asked["prompt"] == "Which part should get the reverb?"
    assert asked["options"] == [{"option_id": "o1", "label": "The whole song"}, {"option_id": "o2", "label": "Only the chorus"}]
    assert asked["allow_free_text"] is False
    assert "plan" not in asked or not asked["plan"]
    done = await resume_agent(answer(make_ctx(bridge, daw, model, "run-ask", saver), {"kind": "option", "option_id": "o2"}))
    assert done.text == "Okay, just the chorus."


async def test_produce_decide_without_a_plan_tells_the_model(world):
    daw, _, open_bridge, _ = world

    def reply(messages):
        assert _result(messages, "c-d")["error"] == "no_plan"
        return AIMessage(content="There is no plan yet.")

    model = Scripted([tool_call("produce_decide", {"decision": "build"}, "c-d"), reply])
    bridge = await open_bridge("run-noplan")
    outcome = await run_agent(make_ctx(bridge, daw, model, "run-noplan", MemorySaver(), text="build it"))
    assert outcome.text == "There is no plan yet."


async def test_produce_without_goal_runs_left_tells_the_model(world):
    daw, _, open_bridge, _ = world

    async def refuse(_ctx):
        raise QuotaExceeded("daily_goal_run_limit", None)

    def reply(messages):
        body = json.loads(tool_results(messages)[-1].content)
        assert body["error"] == "daily_goal_run_limit"
        return AIMessage(content="You're out of song builds for today.")

    model = Scripted([tool_call("produce", {"request": "make a beat", "kind": "new_song", "genre": "lofi"}, "c-p"), reply])
    bridge = await open_bridge("run-out")
    outcome = await run_agent(make_ctx(bridge, daw, model, "run-out", MemorySaver(), text="make a lofi beat", charge=refuse))
    assert outcome.text.startswith("You're out")
    assert daw.project.tempo_bpm == 90


async def test_the_next_turn_sees_the_last_request_and_tool_result(world):
    daw, _, open_bridge, _ = world
    saver = MemorySaver()

    def second(messages):
        assert any(isinstance(m, HumanMessage) and m.content == "can you play" for m in messages)
        assert any(isinstance(m, ToolMessage) and m.tool_call_id == "c-play" for m in messages)
        return tool_call("transport_set_playing", {"playing": False}, "c-stop")

    model = Scripted([
        tool_call("transport_set_playing", {"playing": True}, "c-play"),
        AIMessage(content="Playing."),
        second,
        AIMessage(content="Stopped."),
    ])
    bridge = await open_bridge("run-1")
    await run_agent(make_ctx(bridge, daw, model, "run-1", saver, text="can you play"))
    bridge2 = await open_bridge("run-2")
    outcome = await run_agent(make_ctx(bridge2, daw, model, "run-2", saver, text="stop it"))
    assert outcome.text == "Stopped."
    assert daw.project.transport.playing is False


async def test_another_user_on_the_same_chat_id_starts_empty(world):
    daw, _, open_bridge, _ = world
    saver = MemorySaver()

    def fresh(messages):
        assert not any(isinstance(m, HumanMessage) and m.content == "secret plan" for m in messages)
        return AIMessage(content="Hello.")

    model = Scripted([AIMessage(content="Noted."), fresh])
    bridge = await open_bridge("run-a")
    await run_agent(make_ctx(bridge, daw, model, "run-a", saver, text="secret plan", user_id="alice"))
    bridge2 = await open_bridge("run-b")
    outcome = await run_agent(make_ctx(bridge2, daw, model, "run-b", saver, text="hi", user_id="bob"))
    assert outcome.text == "Hello."


async def test_old_turns_are_summarized_by_the_summarizer(world):
    daw, _, open_bridge, _ = world
    saver = MemorySaver()
    seen: list[str] = []

    async def summarizer(previous, dropped):
        seen.append(" ".join(str(m.content) for m in dropped))
        return "User asked about alpha-export earlier."

    model = Scripted([AIMessage(content="Noted the first part."), AIMessage(content="Noted the latest.")])
    bridge = await open_bridge("run-old")
    await run_agent(make_ctx(bridge, daw, model, "run-old", saver, text="alpha-export " + "detail " * 80, budget=40, summarizer=summarizer))
    bridge2 = await open_bridge("run-new")
    await run_agent(make_ctx(bridge2, daw, model, "run-new", saver, text="How do I export?", budget=40, summarizer=summarizer))
    blob = "\n".join(str(m.content) for m in model.prompts[-1])
    assert seen and "alpha-export" in seen[0]
    assert "User asked about alpha-export earlier." in blob
    assert any(isinstance(m, HumanMessage) and m.content == "How do I export?" for m in model.prompts[-1])


async def test_a_new_message_after_an_unanswered_confirm_repairs_the_thread(world):
    daw, _, open_bridge, _ = world
    daw.auto_confirm = False
    saver = MemorySaver()

    def after_cut(messages):
        cut = [m for m in tool_results(messages) if m.tool_call_id == "c-del"]
        assert len(cut) == 1 and "cut off" in cut[0].content
        return tool_call("project_set_tempo", {"bpm": 110, "time_stretch_audio": False, "preserve_pitch": True}, "c-tempo")

    model = Scripted([tool_call("row_delete", {"row_id": 3}, "c-del"), after_cut, AIMessage(content="Tempo is 110.")])
    bridge = await open_bridge("run-cut")
    paused = await run_agent(make_ctx(bridge, daw, model, "run-cut", saver, text="delete vocals"))
    assert paused.waiting_user
    bridge2 = await open_bridge("run-next")
    outcome = await run_agent(make_ctx(bridge2, daw, model, "run-next", saver, text="never mind, tempo 110"))
    assert outcome.waiting_user is False
    assert outcome.text == "Tempo is 110."
    assert 3 in daw.project.rows
    assert daw.project.tempo_bpm == 110


def test_repair_answers_open_calls_and_cuts_long_old_results():
    old = AIMessage(content="", tool_calls=[{"name": "query_project_snapshot", "args": {}, "id": "q1", "type": "tool_call"}], id="a1")
    long_result = ToolMessage(content="x" * 5000, tool_call_id="q1", name="query_project_snapshot", id="t1")
    open_call = AIMessage(content="", tool_calls=[{"name": "row_delete", "args": {"row_id": 1}, "id": "d1", "type": "tool_call"}], id="a2")
    current = HumanMessage(content="next", id="user:run")
    repaired = repair_history([HumanMessage(content="first", id="h1"), old, long_result, open_call, current], "user:run")
    results = {m.tool_call_id: m for m in repaired if isinstance(m, ToolMessage)}
    assert len(results["q1"].content) < 1600
    assert "cut off" in results["d1"].content
    assert repaired[-1].id == "user:run"


async def test_one_turn_per_chat():
    redis = fakeredis_aio.FakeRedis()
    assert await relay.claim_turn(redis, "u", "c", "run-1", ttl_seconds=60) is None
    assert await relay.claim_turn(redis, "u", "c", "run-2", ttl_seconds=60) == "run-1"
    assert await relay.claim_turn(redis, "u", "other", "run-3", ttl_seconds=60) is None
    await relay.release_turn(redis, "u", "c", "run-2")
    assert await relay.claim_turn(redis, "u", "c", "run-4", ttl_seconds=60) == "run-1"
    await relay.release_turn(redis, "u", "c", "run-1")
    assert await relay.claim_turn(redis, "u", "c", "run-5", ttl_seconds=60) is None
    assert not await relay.take_turn(redis, "u", "c", "run-6", holder="run-1", ttl_seconds=60)
    assert await relay.take_turn(redis, "u", "c", "run-6", holder="run-5", ttl_seconds=60)
    assert await relay.claim_turn(redis, "u", "c", "run-7", ttl_seconds=60) == "run-6"
    await redis.aclose()


async def test_task_plan_is_checkpointed_and_revision_checked(world):
    daw, frames, open_bridge, _ = world
    saver = MemorySaver()
    plan = {
        "objective": "Build a beat",
        "expected_revision": 0,
        "acceptance_criteria": ["Tempo reads back at 105 BPM"],
        "steps": [{"id": "tempo", "description": "Set tempo"}],
    }
    bridge = await open_bridge("run-plan")
    done_step = {"id": "tempo", "description": "Set tempo", "status": "completed",
                 "evidence": "Tempo readback", "criteria": [1]}
    def reject_unverified(messages):
        assert _result(messages, "invented")["error"] == "unverified_step"
        return tool_call("project_set_tempo", {"bpm": 105, "time_stretch_audio": False, "preserve_pitch": True}, "verify-tempo")

    def inspect_stale(messages):
        assert _result(messages, "stale") == {"ok": False, "error": "stale_plan", "revision": 1}
        return tool_call("plan_update", {**plan, "expected_revision": 1,
                                        "steps": [{**done_step, "evidence_refs": ["verify-tempo"]}]}, "completed")

    model = Scripted([tool_call("plan_update", plan, "create-plan"),
                      tool_call("plan_update", {**plan, "expected_revision": 1,
                                                "steps": [{**done_step, "evidence_refs": ["fake-receipt"]}]}, "invented"),
                      reject_unverified, tool_call("plan_update", plan, "stale"), inspect_stale,
                      AIMessage(content="Verified the tempo change.")])
    first = await run_agent(make_ctx(bridge, daw, model, "run-plan", saver, text="Make a production plan"))
    assert first.details["task_plan"]["outcome"] == "completed"
    assert daw.project.tempo_bpm == 105 and len(daw.undo_stack) == 1
    await wait_for(frames, "run.status", count=2)
    progress = next(frame for frame in frames if "task_plan" in frame)
    assert progress["task_plan"]["revision"] == 1

    def inspect_new_turn(messages):
        assert _result(messages, "read") == {"ok": True, "plan": None, "available_evidence": {}}
        return AIMessage(content="This is a separate question.")

    model.steps = [tool_call("plan_read", {}, "read"), inspect_new_turn]
    bridge = await open_bridge("run-plan-next")
    result = await run_agent(make_ctx(bridge, daw, model, "run-plan-next", saver, text="What is a beat?"))
    assert result.text == "This is a separate question." and "task_plan" not in result.details
    assert len(daw.undo_stack) == 1


async def test_open_acceptance_criteria_override_an_unverified_completion_claim(world):
    daw, _, open_bridge, _ = world
    plan = {"objective": "Build a loop", "expected_revision": 0, "acceptance_criteria": ["A new MIDI clip exists"],
            "steps": [{"id": "clip", "description": "Create a MIDI clip"}]}
    script = Scripted([tool_call("plan_update", plan, "plan"), AIMessage(content="Everything is complete.")])
    result = await run_agent(make_ctx(await open_bridge("not-finished"), daw, script, "not-finished", MemorySaver()))
    assert result.details["task_plan"]["outcome"] == "blocked"
    assert "A new MIDI clip exists" in result.text and "Everything is complete." not in result.text


async def test_a_model_cannot_approve_its_own_production_plan(world):
    daw, frames, open_bridge, _ = world
    bridge = await open_bridge("no-model-approval")

    def rejected(messages):
        assert _result(messages, "fabricated-approval")["error"] == "approval_required"
        return AIMessage(content="Waiting for you to approve the plan.")

    model = Scripted([
        tool_call("produce", {"request": "make a beat", "kind": "new_song"}, "production"),
        tool_call("produce_decide", {"decision": "build"}, "fabricated-approval"),
        rejected,
    ])
    result = await run_agent(make_ctx(bridge, daw, model, "no-model-approval", MemorySaver(), text="make a beat", planner=lambda _: _plan()))
    assert "approve the plan" in result.text
    assert daw.project.tempo_bpm == 90 and not daw.undo_stack
    assert not any(frame["type"] == "command.exec_batch" for frame in frames)


async def test_repeated_identical_calls_stop_before_a_third_mutation(world):
    daw, frames, open_bridge, _ = world
    bridge = await open_bridge("repeated")
    model = Scripted([tool_call("project_set_tempo", {"bpm": 101, "time_stretch_audio": False, "preserve_pitch": True}, f"t{index}")
                      for index in range(3)])
    result = await run_agent(make_ctx(bridge, daw, model, "repeated", MemorySaver(), text="set the tempo"))
    assert "repeatedly" in result.text
    assert len([frame for frame in frames if frame["type"] == "command.exec_batch"]) <= 2


async def test_production_approval_rejects_a_changed_daw_revision(world):
    daw, frames, open_bridge, _ = world
    bridge = await open_bridge("stale-approved-plan")
    saver = MemorySaver()

    def report(messages):
        result = _result(messages, "apply")
        assert not result["ok"]
        assert "project changed" in result["result"]
        return AIMessage(content="Review the updated project before building.")

    model = Scripted([
        tool_call("produce", {"request": "make a loop", "kind": "new_song"}, "plan"),
        tool_call("ask_user", {"question": "Build the loop?", "options": ["Build it", "Cancel"]}, "question"),
        tool_call("produce_decide", {"decision": "build"}, "apply"),
        report,
    ])
    ctx = make_ctx(bridge, daw, model, "stale-approved-plan", saver, text="make a loop", planner=lambda _: _plan())
    paused = await run_agent(ctx)
    assert paused.waiting_user
    daw.project.tempo_bpm = 95
    done = await resume_agent(answer(ctx, {"kind": "approval", "approved": True}))
    assert done.text.startswith("Review the updated project")
    assert daw.project.tempo_bpm == 95 and not daw.undo_stack
    assert not any(frame["type"] == "command.exec_batch" for frame in frames)


async def test_failed_rollback_stops_the_agent_before_another_edit(world):
    from ai_agent.bridge.daw_bridge import BridgeError

    daw, frames, open_bridge, _ = world
    handle = daw.handle_frame

    def incomplete(frame):
        if frame["type"] != "command.exec_batch":
            return handle(frame)
        daw.project.tempo_bpm = 101
        return {"type": "command.result", "v": 1, "batch_id": frame["batch_id"], "ok": False,
                "receipts": [], "state_digest": daw.project.state_digest(),
                "rolled_back": False, "error": {"code": "apply_failed", "message": "Rollback incomplete."}}

    daw.handle_frame = incomplete
    bridge = await open_bridge("incomplete-rollback")
    model = Scripted([
        tool_call("project_set_tempo", {"bpm": 101, "time_stretch_audio": False, "preserve_pitch": True}, "first"),
        tool_call("project_set_tempo", {"bpm": 102, "time_stretch_audio": False, "preserve_pitch": True}, "retry"),
    ])
    ctx = make_ctx(bridge, daw, model, "incomplete-rollback", MemorySaver(), text="set tempo")
    with pytest.raises(BridgeError, match="Check the project") as raised:
        await run_agent(ctx)
    assert raised.value.code == "unknown_outcome"
    assert daw.project.tempo_bpm == 101 and len(model.steps) == 1
    assert len([frame for frame in frames if frame["type"] == "command.exec_batch"]) == 1


async def test_a_revision_changed_during_composition_refuses_generated_notes(world):
    daw, _, open_bridge, _ = world
    before = set(daw.project.clips)

    def written(brief, _errors):
        daw.project.tempo_bpm = 77
        return {"role": "bass", "instrument": {"instrument_id": "mixroom.sub_bass", "reason": "fixture"},
                "notation": {"kind": "line", "line": {"tokens": "A2/4 E2/4", "octave_center": 2}},
                "performance": {}, "summary": "Verified source fixture."}

    def respond(messages):
        result = _result(messages, "generated")
        assert not result["ok"] and result["error"] == "stale_state", result
        return AIMessage(content="The project changed before placement.")

    model = Scripted([tool_call("compose", {"role": "bass", "brief": "New bass", "length_bars": 1}, "generated"), respond])
    bridge = await open_bridge("compose-stale")
    job = make_ctx(bridge, daw, model, "compose-stale", MemorySaver(), text="Write bass")
    job.meta["spec_writer"] = written
    result = await run_agent(job)
    assert result.text == "The project changed before placement."
    assert set(daw.project.clips) == before and not daw.undo_stack


async def test_segmented_direct_composition_is_one_row_and_one_undo(world):
    daw, frames, open_bridge, _ = world
    before = set(daw.project.rows), set(daw.project.clips)
    args = {"role": "chords", "brief": "Dense piano chords", "length_bars": 16, "density": "high",
            "new_row_name": "Dense Piano", "instrument_id": "mixroom.ep_keys",
            "harmony": {"harmonic_rhythm_beats": 4, "progression": [{"chord": "Cmaj9"}]}}

    def writer(brief, _errors):
        return {"role": "chords", "instrument": {"instrument_id": "mixroom.ep_keys", "reason": "fixture"},
                "notation": {"kind": "chords", "chords": {"harmony": brief["harmony"], "voicing": "close",
                                                         "rhythm": "x---x---x---x---", "octave_center": 4}},
                "performance": {}, "summary": "Dense piano"}

    def respond(messages):
        assert _result(messages, "dense")["ok"]
        return AIMessage(content="Piano placed.")

    model = Scripted([tool_call("compose", args, "dense"), respond])
    job = make_ctx(await open_bridge("compose-dense"), daw, model, "compose-dense", MemorySaver(), text=args["brief"])
    job.meta["spec_writer"] = writer
    assert (await run_agent(job)).text == "Piano placed."
    [batch] = [frame for frame in frames if frame["type"] == "command.exec_batch"]
    row, *placements = batch["commands"]
    assert row["name"] == "row.create" and len(placements) == 2
    assert all(item["args"]["destination"]["row_ref"]["command_id"] == row["command_id"] for item in placements)
    [row_id] = set(daw.project.rows) - before[0]
    clips = [clip for clip in daw.project.clips.values() if clip.row_id == row_id]
    assert len(clips) == 2 and sum(len(clip.notes) for clip in clips) == 320
    assert len(daw.undo_stack) == 1 and daw.undo()
    assert (set(daw.project.rows), set(daw.project.clips)) == before


async def test_compose_applies_explicit_harmony_and_performance_over_model_defaults(world):
    daw, _, open_bridge, _ = world
    harmony = {"harmonic_rhythm_beats": 1, "progression": [
        {"chord": "Am7"}, {"chord": "Dm7"}, {"chord": "G7"}, {"chord": "Cmaj7"}]}
    args = {"role": "bass", "new_row_name": "Chordal Bass", "brief": "Soft bass over these sevenths",
            "length_bars": 1, "harmony": harmony, "performance": {"velocity": "soft", "velocity_curve": "crescendo"}}
    repaired = []

    def writer(brief, errors):
        assert brief["musical_context"]["harmony_source"] == "explicit"
        repaired.append(errors)
        tokens = "A2/4 D2/4 G2/4 C3/4" if errors else "A2/4 E2/4 G2/4 C3/4"
        return {"role": "bass", "instrument": {"instrument_id": "mixroom.sub_bass", "reason": "fixture"},
                "notation": {"kind": "line", "line": {"tokens": tokens, "octave_center": 2}},
                "performance": {"velocity": "hard"}, "summary": "Sevenths"}

    def check_evidence(messages):
        result = _result(messages, "bass")
        assert result["ok"] and result["applied"]
        evidence = result["composition"][0]["evaluation"]
        assert evidence["metrics"]["harmonic_duration"]["chord_tone_duration_ratio"] == 1.
        return AIMessage(content="Bass placed.")

    model = Scripted([tool_call("compose", args, "bass"), check_evidence])
    job = make_ctx(await open_bridge("compose-controls"), daw, model, "compose-controls", MemorySaver(), text=args["brief"])
    job.meta["spec_writer"] = writer
    assert (await run_agent(job)).text == "Bass placed."
    assert len(repaired) == 2 and "Dm7" in repaired[1][0]
    row = next(row for row in daw.project.rows.values() if row.name == "Chordal Bass")
    clip = next(clip for clip in daw.project.clips.values() if clip.row_id == row.row_id)
    assert [note.pitch % 12 for note in clip.notes] == [9, 2, 7, 0]
    assert clip.notes[0].velocity < clip.notes[-1].velocity < .7


async def test_compose_selected_groove_and_unknown_reference(world):
    daw, _, open_bridge, _ = world
    before = list(daw.project.clips["clip_drums_1"].notes)
    args = {"role": "bass", "new_row_name": "Groove Bass", "brief": "Match the selected groove", "length_bars": 1,
            "selected_reference": "lock_to_groove"}

    def retry(messages):
        assert not _result(messages, "invented")["ok"]
        return tool_call("compose", args, "selected")

    def writer(brief, errors):
        assert not errors
        part = next(item for item in brief["musical_context"]["parts"] if item["clip_id"] == "clip_drums_1")
        assert part["kick_onsets"] == [0, 2]
        assert len(part["onsets"]) > 2
        return {**_spec(brief, errors), "notation": {"kind": "line", "line": {"tokens": "A2/4 r/4 E2/4 r/4"}}}

    model = Scripted([tool_call("compose", {**args, "reference_clip_ids": ["invented"]}, "invented"),
                      retry, AIMessage(content="Groove bass placed.")])
    job = make_ctx(await open_bridge("compose-groove"), daw, model, "compose-groove", MemorySaver(), text=args["brief"])
    job.payload["selection"] = {"clip_ids": ["clip_drums_1"]}
    job.meta["spec_writer"] = writer
    assert (await run_agent(job)).text == "Groove bass placed."
    row = next(row for row in daw.project.rows.values() if row.name == "Groove Bass")
    clip = next(clip for clip in daw.project.clips.values() if clip.row_id == row.row_id)
    assert [note.start_beat for note in clip.notes] == [0, 2]
    assert daw.project.clips["clip_drums_1"].notes == before


@pytest.mark.parametrize("problem", [None, "stale", "deleted", "scope", "expired", "write_source"])
async def test_typed_midi_reference_remains_read_only_and_revision_bound(world, problem):
    daw, _, open_bridge, _ = world
    source = daw.project.clips["clip_drums_1"]
    original = list(source.notes)
    args = {"role": "bass", "new_row_name": "Companion", "brief": "Complement the attached MIDI",
            "length_bars": 1, "selected_reference": "lock_to_groove"}
    if problem == "write_source":
        args["clip_id"] = source.clip_id
    model = Scripted([tool_call("compose", args, "attached"), AIMessage(content="Done.")])
    job = make_ctx(await open_bridge("bound-reference"), daw, model, "bound-reference", MemorySaver())
    job.payload["selection"] = {"clip_ids": ["different_selection"],
        "reference_revision": "old" if problem == "stale" else daw.project.state_digest(),
        "reference_expires_at_ms": 0 if problem == "expired" else int(time.time() * 1000) + 60_000,
        "references": [{"clip_id": "deleted" if problem == "deleted" else "clip_drums_1",
                        "project_id": "different_project" if problem == "scope" else job.project_id,
                        "fingerprint": "b" * 64, "role": "drums", "read_only": True,
                        "range": {"start_beat": 0., "end_beat": 4.}}]}
    seen = []

    def writer(brief, errors):
        assert not errors
        part = next(item for item in brief["musical_context"]["parts"] if item["clip_id"] == "clip_drums_1")
        assert part["role"] == "drums"
        seen.append(part)
        return {**_spec(brief, errors), "notation": {"kind": "line", "line": {"tokens": "A2/4 r/4 E2/4 r/4"}}}

    job.meta["spec_writer"] = writer
    result = await run_agent(job)
    assert bool(result.receipts) is (problem is None)
    assert bool(seen) is (problem is None)
    assert source.notes == original


async def test_evaluate_midi_is_read_only_and_limits_measurement_to_requested_window(world):
    daw, frames, open_bridge, _ = world
    original = daw.project.state_digest()

    def result(messages):
        evidence = _result(messages, "inspect")
        assert evidence["ok"] and evidence["scope"] == "section"
        assert evidence["window_quarter_beats"] == [1, 2]
        assert evidence["evaluated_parts"] == 3
        # The bass has one note held into the range with no attack in the window.
        bass = next(part for part in evidence["parts"] if part["clip_id"] == "clip_bass_1")
        assert bass["length_beats"] == 1 and bass["metrics"]["note_count"] == 1
        return AIMessage(content="Measured the three MIDI parts in the requested range.")

    model = Scripted([tool_call("evaluate_midi", {"scope": "section", "start_beat": 1, "end_beat": 2}, "inspect"), result])
    manifest = daw.manifest()
    manifest["access"]["can_mutate"] = False
    job = make_ctx(await open_bridge("midi-readonly"), daw, model, "midi-readonly", MemorySaver(),
                   text="Evaluate this one-beat section", manifest=manifest)
    assert (await run_agent(job)).text.startswith("Measured")
    assert daw.project.state_digest() == original and not daw.undo_stack
    assert not any(frame["type"] == "command.exec_batch" for frame in frames)


async def test_new_accompaniment_follows_verified_piano_without_touching_the_source(world):
    daw, _, open_bridge, _ = world
    notes_before = list(daw.project.clips["clip_keys_1"].notes)
    args = {"role": "chords", "brief": "Follow the piano harmony and keep the original",
            "instrument_id": "mixroom.ep_keys", "new_row_name": "Accompaniment", "length_bars": 1,
            "relationships": [{"target": {"clip_id": "clip_keys_1"}, "relation": "follow_harmony"}]}

    def writer(_brief, _errors):
        unrelated = {"harmonic_rhythm_beats": 4, "progression": [{"chord": "G"}]}
        return {"role": "chords", "instrument": {"instrument_id": "mixroom.ep_keys", "reason": "fixture"},
                "notation": {"kind": "chords", "chords": {"harmony": unrelated, "voicing": "close",
                                                         "rhythm": "x---------------", "octave_center": 4}},
                "performance": {}, "summary": "Accompaniment"}

    model = Scripted([tool_call("compose", args, "follow"), AIMessage(content="Placed accompaniment.")])
    job = make_ctx(await open_bridge("compose-follow"), daw, model, "compose-follow", MemorySaver(), text=args["brief"])
    job.meta["spec_writer"] = writer
    assert (await run_agent(job)).text == "Placed accompaniment."
    assert daw.project.clips["clip_keys_1"].notes == notes_before
    row = next(row for row in daw.project.rows.values() if row.name == "Accompaniment")
    clip = next(clip for clip in daw.project.clips.values() if clip.row_id == row.row_id)
    assert {note.pitch % 12 for note in clip.notes if note.start_beat == 0} == {9, 0, 4}
    assert {note.pitch % 12 for note in clip.notes if note.start_beat == 2} == {5, 9, 0}


@pytest.mark.parametrize(("decision", "reason", "terminal_text"), [
    ("unsupported", "context_and_tail_exceed_native_budget", "The original MIDI is unchanged."),
    ("safe_no_change", "already_aligned_or_locked", "I kept the existing groove."),
])
async def test_unapplied_verified_refinement_cannot_fall_through_to_replacement(world, monkeypatch, decision, reason, terminal_text):
    from ai_agent.composer import midi_refinement

    daw, frames, open_bridge, _ = world
    manifest = daw.manifest()
    manifest["queries"] = [*manifest["queries"], midi_refinement.MIDI_TRIAL_QUERY]

    async def closed_comparison(*_args, **_kwargs):
        return {"ok": decision == "safe_no_change", "applied": False, "decision": decision, "reason": reason, "render_attempts": 0}

    monkeypatch.setattr(midi_refinement, "choose_refinement", closed_comparison)
    script = Scripted([
        tool_call("refine_midi", {"clip_id": "clip_bass_1", "objective": "phrase_development", "editable": ["velocity"]}, "refine"),
        tool_call("midi_replace_notes", {"clip_id": "clip_bass_1", "notes": [{"pitch": 48, "start_beat": 0,
                                                                            "length_beats": 1, "velocity": .7}]}, "replace"),
    ])
    before = daw.project.state_digest()
    bridge = await open_bridge("refinement-closed")
    result = await run_agent(make_ctx(bridge, daw, script, "refinement-closed", MemorySaver(),
                                      text="Try an audio-verified MIDI improvement.", manifest=manifest))
    assert terminal_text in result.text
    assert result.details["midi_refinement"]["decision"] == decision
    assert len(script.prompts) == 1 and not any(frame["type"] == "command.exec_batch" for frame in frames)
    assert daw.project.state_digest() == before and not daw.undo_stack


async def test_unread_dense_clip_routes_to_single_approved_source_edit(world):
    from fake_daw.model import MidiNote

    daw, frames, open_bridge, _ = world
    clip = daw.project.clips["clip_bass_1"]
    clip.length_beats = 240
    clip.notes = [MidiNote(48, i * .265, .03125, .73) for i in range(905)]
    original = list(clip.notes)
    model = Scripted([
        tool_call("midi_replace_notes", {"clip_id": clip.clip_id, "notes": [
            {"pitch": 48, "start_beat": 0, "length_beats": 1, "velocity": .7}]}, "guess"),
        tool_call("compose", {"clip_id": clip.clip_id, "role": "bass", "operation": "variation"}, "from-source"),
        AIMessage(content="Varied the selected clip."),
    ])
    ctx = make_ctx(await open_bridge("dense-source"), daw, model, "dense-source", MemorySaver(), text="Vary this clip.")
    paused = await run_agent(ctx)
    assert "use_source_composer" in str(tool_results(model.prompts[1])[-1].content)
    assert paused.waiting_user and clip.notes == original and not daw.undo_stack
    await resume_agent(answer(ctx, {"kind": "option", "option_id": "confirm"}))
    edited = daw.project.clips[clip.clip_id].notes
    assert len(edited) == 905 and edited != original
    assert [(n.pitch, n.start_beat) for n in edited] == [(n.pitch, n.start_beat) for n in original]
    batches = [frame for frame in frames if frame["type"] == "command.exec_batch"]
    assert len(batches) == 1 and [cmd["name"] for cmd in batches[0]["commands"]] == ["midi.replace_notes"]
