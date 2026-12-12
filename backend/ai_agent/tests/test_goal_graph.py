"""Goal graph against the fake DAW. The planner and the composer are scripted."""
from __future__ import annotations

import asyncio
import json

import pytest

pytest.importorskip("langgraph")
pytest.importorskip("langchain_core")
fakeredis = pytest.importorskip("fakeredis")
from fakeredis import aioredis as fakeredis_aio  # noqa: E402
from langgraph.checkpoint.memory import MemorySaver  # noqa: E402

from ai_agent.bridge import relay  # noqa: E402
from ai_agent.bridge.daw_bridge import BridgeError, DawBridge  # noqa: E402
from ai_agent.contracts import get_contracts  # noqa: E402
from ai_agent.graphs.dispatch import JobContext, handler_for  # noqa: E402
from ai_agent.graphs.goal.graph import register_goal, resume_goal, run_goal  # noqa: E402
from fake_daw import FakeDaw  # noqa: E402

SID = "sess-goal"


def _plan() -> dict:
    return {
        "title": "Lo-fi loop",
        "project": {"key": "A", "scale": "minor", "meter": {"numerator": 4, "denominator": 4}, "tempo_bpm": 80},
        "style_tags": ["lofi"],
        "sections": [
            {"name": "Loop A", "function": "loop", "start_bar": 1, "length_bars": 4, "energy": 0.4, "density": "low",
             "parts": [{"role": "drums", "row_name": "Drums"}, {"role": "bass", "row_name": "Bass"}]},
            {"name": "Loop B", "function": "loop", "start_bar": 5, "length_bars": 4, "energy": 0.5, "density": "low",
             "parts": [{"role": "drums", "row_name": "Drums", "reuse_from_section": "Loop A"}, {"role": "bass", "row_name": "Bass"}]},
        ],
        "summary": "An 8-bar lo-fi loop.",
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

    yield daw, frames, open_bridge
    stop.set()
    for bridge in bridges:
        await bridge.__aexit__(None, None, None)
    await task
    await redis.aclose()


async def wait_for(frames: list[dict], frame_type: str) -> dict:
    for _ in range(50):
        match = [frame for frame in frames if frame.get("type") == frame_type]
        if match:
            return match[-1]
        await asyncio.sleep(0.02)
    raise AssertionError(f"no {frame_type} frame")


def ctx(bridge, daw, planner, run_id, saver, *, text: str, manifest: dict | None = None, usage=None,
        produce: dict | None = None, improver=None) -> JobContext:
    meta = {"checkpointer": saver, "planner": planner, "improver": improver, "spec_writer": _spec, "persist_usage": False, "disable_tracing": True}
    if usage is not None:
        meta["usage"] = usage
    payload = {"text": text, "message_id": "m1"}
    if produce is not None:
        payload["produce"] = produce
    return JobContext(
        run_id=run_id, session_id=SID, user_id="user", project_id=daw.project.project_id, mode="goal",
        locale="en", tier="producer", manifest=manifest or daw.manifest(),
        payload=payload, bridge=bridge, meta=meta,
    )


async def test_a_phase_status_reaches_the_client_before_the_phase_finishes(world):
    _daw, frames, open_bridge = world
    bridge = await open_bridge("run-live-status")

    async def build() -> None:
        for _ in range(50):
            visible = any(
                frame.get("type") == "run.status" and frame.get("message") == "Setting up" for frame in frames
            )
            if visible:
                return
            await asyncio.sleep(0.01)
        raise AssertionError("Setting up was still hidden when the phase work finished")

    await bridge.status("running", mode="goal", phase="setup", progress=0.45, message="Setting up")
    await build()


async def test_apply_preserves_plan_digest_and_does_not_overwrite_concurrent_changes():
    from ai_agent.bridge.daw_bridge import BatchResult
    from ai_agent.graphs.goal.graph import _apply

    class _Bridge:
        def __init__(self):
            self.digest = "mid"
            self.sent: list[str] = []

        async def snapshot(self, _profile: str) -> dict:
            return {"state_digest": self.digest}

        async def steering(self, _seen):
            return []

        async def batch(self, _commands, **kwargs):
            expected = kwargs["expected_state_digest"]
            self.sent.append(expected)
            if expected != self.digest:
                self.digest = "final"
                return BatchResult("b", False, [], "final", rolled_back=True, error={"code": "stale_state", "message": "project changed since the plan was made", "retryable": True})
            return BatchResult(kwargs["batch_id"], True, [{"ok": True}], "final")

    class _Ctx:
        run_id = "run-stale"
        payload = {}
        meta = {}
        manifest = {"limits": {"max_commands_per_batch": 16}}
        bridge = _Bridge()

    receipts, error = await _apply(_Ctx(), [{"name": "project.set_tempo", "args": {"bpm": 100}}], "Set up the song", "old", "setup")
    assert "project changed" in (error or "")
    assert _Ctx.bridge.sent == ["old"]
    assert receipts == []


def test_goal_is_registered():
    register_goal()
    assert handler_for("goal") is run_goal


async def test_rejecting_the_plan_changes_nothing(world):
    daw, frames, open_bridge = world
    bridge = await open_bridge("run-reject")
    saver = MemorySaver()

    async def planner(_request):
        return _plan()

    paused = await run_goal(ctx(bridge, daw, planner, "run-reject", saver, text="make a lofi beat"))
    assert paused.waiting_user and paused.phase == "approve"
    asked = await wait_for(frames, "ask.user")
    assert asked["kind"] == "approve_plan"
    assert asked["plan"]["project"]["tempo_bpm"] == 80
    resume = ctx(bridge, daw, planner, "run-reject", saver, text="make a lofi beat")
    resume.payload = {"answer": {"kind": "option", "option_id": "cancel"}}
    done = await resume_goal(resume)
    assert done.waiting_user is False
    assert "Cancelled" in done.text
    assert daw.project.tempo_bpm == 90
    assert len(daw.project.clips) == 4


async def test_a_produce_call_with_a_genre_skips_the_genre_question(world):
    daw, frames, open_bridge = world
    bridge = await open_bridge("run-produce")
    saver = MemorySaver()
    genres = []

    async def planner(request):
        genres.append(request.genre)
        return _plan()

    goal = ctx(bridge, daw, planner, "run-produce", saver, text="something chill")
    goal.payload["produce"] = {"kind": "new_song", "genre": "lofi"}
    paused = await run_goal(goal)
    assert paused.waiting_user and paused.phase == "approve"
    assert genres == ["lofi"]
    asked = await wait_for(frames, "ask.user")
    assert asked["kind"] == "approve_plan"
    resume = ctx(bridge, daw, planner, "run-produce", saver, text="something chill")
    resume.payload = {"answer": {"kind": "option", "option_id": "cancel"}}
    done = await resume_goal(resume)
    assert done.details["kind"] == "new_song"
    assert done.details["genre"] == "lofi"
    assert done.details["cancelled"] is True


async def test_local_produce_keeps_the_approved_direct_provider_across_a_settings_change(world, monkeypatch):
    from ai_agent.composer import direct_midi
    from ai_agent.composer.direct_midi import DirectMidiDraft
    from ai_agent.composer.models import MidiNote
    from ai_agent.config import get_settings

    daw, frames, open_bridge = world
    raw = _plan()
    harmony = {"harmonic_rhythm_beats": 4, "progression": [{"chord": "Am"}, {"chord": "F"}]}
    for section in raw["sections"]:
        section["harmony"] = harmony
    raw["sections"][1]["parts"][1].update(reuse_from_section="Loop A", reuse_variation="phrase")
    goal = ctx(await open_bridge("direct-pinned"), daw, lambda _: raw, "direct-pinned", MemorySaver(),
               text="make background music under narration")
    del goal.meta["spec_writer"]
    settings = get_settings()
    monkeypatch.setattr(settings, "env", "local")
    monkeypatch.setattr(settings, "composer_provider", "direct_midi")
    pitches = {"drums": 36, "bass": 45}
    captured = []

    async def write(request, _feedback, _usage):
        captured.append(request)
        notes = [MidiNote(pitch=pitches[request["role"]], start_beat=.125, length_beats=.5, velocity=.61)]
        if request["role"] == "bass" and request["section"]["name"] == "Loop B":
            notes.append(MidiNote(pitch=48, start_beat=1.5, length_beats=.375, velocity=.54))
        return DirectMidiDraft(
            instrument_id=request["instruments"][0]["instrument_id"], length_beats=request["length_beats"],
            musical_plan="Leave room around the downbeat.",
            notes=notes,
        ), "test:direct", {}

    monkeypatch.setattr(direct_midi, "_write", write)
    paused = await run_goal(goal)
    assert paused.waiting_user
    approved = (await wait_for(frames, "ask.user"))["plan"]
    assert approved["composer_provider"] == "direct_midi"
    assert approved["blueprint"]["intended_use"] == "background"
    assert not daw.applied_batches
    monkeypatch.setattr(settings, "composer_provider", "llm")
    goal.payload["answer"] = {"kind": "option", "option_id": "approve"}
    done = await resume_goal(goal)
    assert done.details["composer_provider"] == "direct_midi"
    assert done.details["arrangement_verification"]["complete"]
    assert {part["provider"] for part in done.details["music_evaluation"]["parts"]} == {"direct_midi"}
    bass = next(request for request in captured if request["role"] == "bass")
    drums = next(part for part in bass["musical_context"]["parts"] if part["role"] == "drums")
    assert drums["instrument_id"] == captured[0]["instruments"][0]["instrument_id"]
    assert drums["note_events"] == [{"pitch": 36, "start_beat": .125, "length_beats": .5, "velocity": .61}]
    assert bass["musical_context"]["harmony_source"] == "approved_plan"
    variation = next(request for request in captured if request["role"] == "bass" and request["section"]["name"] == "Loop B")
    source = next(part for part in variation["musical_context"]["parts"] if part.get("relationship") == "develop_source_phrase")
    assert source["start_beat"] == 0
    assert source["note_events"] == [{"pitch": 45, "start_beat": .125, "length_beats": .5, "velocity": .61}]


async def test_production_context_keeps_required_notes_and_flags_oversized_material():
    from ai_agent.composer.context import build_context, describe_part
    from ai_agent.composer.models import MidiNote

    brief = {"target": {"start_beat": 0., "length_bars": 4},
             "project": {"meter": {"numerator": 4, "denominator": 4}}}
    notes = [MidiNote(pitch=60 + (index % 12), start_beat=index / 64, length_beats=.25, velocity=.61)
             for index in range(513)]
    packet = describe_part(notes, role="chords", start_beat=0., length_beats=16., project_window=(0., 16.),
                           exact_events=True, instrument_id="keys")
    required = {**packet, "required_reference": "same-section piano"}
    result = await build_context(brief, {}, None, [required], include_note_events=True, production_context=True)
    assert result["incomplete_required_context"] == ["same-section piano"]
    assert result["omitted_note_events"] == 1
    assert result["coverage"] == "bounded"
    assert result["parts"][0]["note_events"][1] == notes[1].model_dump()


async def test_local_produce_does_not_resume_an_approval_without_a_provider(world, monkeypatch):
    from ai_agent.config import get_settings
    from ai_agent.graphs.goal import graph

    daw, _, open_bridge = world
    goal = ctx(await open_bridge("composer-unpinned"), daw, lambda _: _plan(), "composer-unpinned", MemorySaver(),
               text="make a beat")
    monkeypatch.setattr(get_settings(), "env", "local")
    build_plan = graph.build_plan

    async def legacy(state):
        result = await build_plan(state)
        result["plan"].pop("composer_provider")
        return result

    monkeypatch.setattr(graph, "build_plan", legacy)
    assert (await run_goal(goal)).waiting_user
    goal.payload["answer"] = {"kind": "option", "option_id": "approve"}
    result = await resume_goal(goal)
    assert result.details == {"status": "blocked", "error": "unpinned_composer_provider"}
    assert not daw.applied_batches


async def test_approval_sets_tempo_writes_parts_and_copies_the_loop(world):
    daw, frames, open_bridge = world
    bridge = await open_bridge("run-build")
    saver = MemorySaver()
    calls = []

    async def planner(request):
        calls.append(request.genre)
        return _plan()

    planned = await run_goal(ctx(bridge, daw, planner, "run-build", saver, text="make a beat"))
    assert planned.waiting_user and planned.phase == "approve"
    assert calls == [""]
    asked = await wait_for(frames, "ask.user")
    assert asked["kind"] == "approve_plan"
    assert asked["plan"]["style_tags"][0] == "lofi"
    resume = ctx(bridge, daw, planner, "run-build", saver, text="make a beat")
    resume.payload = {"answer": {"kind": "option", "option_id": "approve"}}
    done = await resume_goal(resume)
    assert done.waiting_user is False
    assert daw.project.tempo_bpm == 80
    drums = next(row for row in daw.project.rows.values() if row.name == "Drums")
    copied = [clip for clip in daw.project.clips.values() if clip.row_id == drums.row_id and clip.start_beat == 16]
    assert copied and any(note.pitch == 36 for note in copied[0].notes)
    assert any(effect.effect_id == "mixroom.eq" for row in daw.project.rows.values() for effect in row.effects)
    assert [label for label, _project in daw.undo_stack] == [
        "Set up the song",
        "Write the parts",
        "Arrange the sections",
        "Mix the song",
        "Master the song",
    ]
    assert done.text.startswith("Finished.")
    assert "I'll " not in done.text
    assert "LUFS" in done.text
    assert "estimate" in done.text.lower()


async def test_master_render_fallback_does_not_drive_edits_or_claim_a_preview(world, monkeypatch):
    daw, frames, open_bridge = world
    original_query = daw._run_query

    def estimate(name, args):
        if name == "analysis.master":
            return {"analysis": {"source": "estimate", "integrated_lufs_est": -2, "true_peak_dbfs": 1},
                    "preview_upload_id": "local_unrendered"}
        return original_query(name, args)

    monkeypatch.setattr(daw, "_run_query", estimate)
    bridge = await open_bridge("run-preview-failed")
    saver = MemorySaver()
    planned = await run_goal(ctx(bridge, daw, lambda _request: _plan(), "run-preview-failed", saver, text="make a beat"))
    assert planned.waiting_user
    await wait_for(frames, "ask.user")
    resume = ctx(bridge, daw, lambda _request: _plan(), "run-preview-failed", saver, text="make a beat")
    resume.payload = {"answer": {"kind": "option", "option_id": "approve"}}
    done = await resume_goal(resume)
    assert done.receipts
    master_queries = [frame for frame in frames if frame.get("name") == "analysis.master"]
    assert master_queries and all(frame["args"]["upload_preview"] is False for frame in master_queries)
    assert "Master the song" not in [label for label, _ in daw.undo_stack]
    assert "I couldn't verify the master preview" in done.text
    assert "LUFS" not in done.text and "local_unrendered" not in done.text


@pytest.mark.parametrize("final_peak", [-1.4, -.9])
async def test_live_master_peak_sequence_gets_one_verified_safety_trim(world, monkeypatch, final_peak):
    daw, frames, open_bridge = world
    run_id = "master-safety-trim"
    bridge = await open_bridge(run_id)
    manifest = daw.manifest()
    manifest["queries"].append("analysis.peak_trial")
    query = bridge.query
    sequence = [(0.1, -14.3), (0.2, -15.5), (-0.9, -16.7), (final_peak, -17.3)]
    measured = []

    async def measure(name, args, **kwargs):
        if name != "analysis.master":
            return await query(name, args, **kwargs)
        peak, lufs = sequence[len(measured)]
        start, end = args["range"]["start_beat"], args["range"]["end_beat"]
        revision = daw.project.state_digest()
        measured.append(revision)
        return {"analysis": {"waveform": {
            "project_revision": revision, "scope": "master", "range_beats": [start, end],
            "sha256": "a" * 64, "loudness": {"integrated_lufs": lufs, "true_peak_dbtp": peak},
            "sample_rate": 48000, "channels": 2, "frames": int((end - start) * 60 / 80 * 48000),
        }}}

    monkeypatch.setattr(bridge, "query", measure)
    job = ctx(bridge, daw, lambda _: _plan(), run_id, MemorySaver(), text="Make a loop", manifest=manifest)
    assert (await run_goal(job)).waiting_user
    job.payload["answer"] = {"kind": "option", "option_id": "approve"}
    outcome = await resume_goal(job)
    assert len(set(measured)) == 4
    stages = [frame["commands"] for frame in frames if frame.get("label") == "Master the song"]
    assert [{command["args"]["delta_db"] for command in stage} for stage in stages] == [{-1.2}, {-1.3}, {-.6}]
    assert outcome.details["audio_verification"]["highest_true_peak_dbtp"] == final_peak
    assert outcome.details["status"] == ("completed" if final_peak <= -1 else "partial")
    assert outcome.details["arrangement_verification"]["complete"]


async def test_two_parts_on_a_new_row_share_that_row(world):
    daw, _, open_bridge = world
    bridge = await open_bridge("run-shared-row")
    saver = MemorySaver()
    manifest = {**daw.manifest(), "commands": [name for name in daw.manifest()["commands"] if name != "row.create"]}

    def plan():
        song = _plan()
        song["sections"] = [
            {"name": "Loop A", "function": "loop", "start_bar": 1, "length_bars": 4, "energy": 0.4, "density": "low",
             "parts": [{"role": "drums", "row_name": "Kit"}]},
            {"name": "Loop B", "function": "loop", "start_bar": 5, "length_bars": 4, "energy": 0.5, "density": "low",
             "parts": [{"role": "drums", "row_name": "Kit"}]},
        ]
        return song

    paused = await run_goal(ctx(bridge, daw, lambda _request: plan(), "run-shared-row", saver, text="make a lofi beat", manifest=manifest))
    assert paused.phase == "approve"
    resume = ctx(bridge, daw, lambda _request: plan(), "run-shared-row", saver, text="make a lofi beat", manifest=manifest)
    resume.payload = {"answer": {"kind": "option", "option_id": "approve"}}
    done = await resume_goal(resume)
    assert "didn't finish" not in done.text.lower()
    kits = [row for row in daw.project.rows.values() if row.name == "Kit"]
    assert len(kits) == 1
    clips = sorted(clip.start_beat for clip in daw.project.clips.values() if clip.row_id == kits[0].row_id)
    assert clips == [0, 16]


def _rock_plan() -> dict:
    """The plan from the 3-minute rock request: 15 parts and a new row name for every part."""
    def section(name, start, parts):
        return {"name": name, "function": "verse", "start_bar": start, "length_bars": 16, "energy": 0.6, "density": "med",
                "parts": [{"role": role, "row_name": row} for role, row in parts]}

    return {
        "title": "Rock",
        "project": {"key": "C", "scale": "major", "meter": {"numerator": 4, "denominator": 4}, "tempo_bpm": 120},
        "style_tags": ["rock"],
        "sections": [
            section("Verse 1", 1, [("drums", "Tight Rock Kit"), ("bass", "Pick Bass"), ("chords", "Crunch Rhythm Guitar"), ("pad", "Subtle Organ Pad"), ("melody", "Lead Vocal Guide")]),
            section("Chorus A", 17, [("drums", "Punchy Kit (Open Hats)"), ("bass", "Driving Bass"), ("chords", "Double-Tracked Guitars"), ("lead", "Hook Lead Guitar"), ("melody", "Lead Vocal Focus")]),
            section("Bridge", 33, [("drums", "Half-Time Kit"), ("bass", "Warm Bass Sustain"), ("chords", "Clean Guitar Arpeggio"), ("pad", "Wide Synth Pad"), ("lead", "Guitar Counter-Melody")]),
        ],
        "summary": "A 64-bar rock arrangement; loop or repeat to reach 3 minutes.",
    }


def _rock_spec(brief, _errors):
    role = brief["role"]
    harmony = {"harmonic_rhythm_beats": 4, "progression": [{"chord": "C"}, {"chord": "G"}, {"chord": "Am"}, {"chord": "F"}]}
    if role == "drums":
        notation = {"kind": "drums", "drums": {"steps_per_bar": 16, "lanes": {"kick": "x...x...x...x...", "snare": "....x.......x...", "hat_closed": "x.x...x.x.x...x."}}}
    elif role in ("chords", "pad"):
        notation = {"kind": "chords", "chords": {"harmony": harmony, "voicing": "pad" if role == "pad" else "close", "rhythm": "x-------x-------", "octave_center": 4}}
    elif role == "bass":
        notation = {"kind": "line", "line": {"tokens": "1/8 1/8 5/8 1/8 1/8 1/8 5/8 1/8", "octave_center": 2}}
    else:
        notation = {"kind": "line", "line": {"tokens": "3/4 5/8 6/8 5/4 3/2", "octave_center": 4}}
    return {
        "role": role,
        "instrument": {"instrument_id": brief["constraints"]["instrument_id"], "reason": role},
        "notation": notation,
        "performance": {"swing": 0, "velocity": "med", "humanize": 0},
        "summary": role,
        "seed": 1,
    }


def _rock_ctx(bridge, daw, run_id, saver):
    goal = ctx(bridge, daw, lambda _request: _rock_plan(), run_id, saver, text="make a nice 3min rock bg music for my youtube video")
    goal.meta["spec_writer"] = _rock_spec
    goal.payload["produce"] = {"kind": "new_song", "genre": "rock", "length_seconds": 180}
    return goal


async def test_a_three_minute_rock_song_with_fifteen_parts_is_built(world):
    daw, frames, open_bridge = world
    daw.max_batch_bytes = 64000
    bridge = await open_bridge("run-rock")
    saver = MemorySaver()
    paused = await run_goal(_rock_ctx(bridge, daw, "run-rock", saver))
    assert paused.phase == "approve"
    asked = await wait_for(frames, "ask.user")
    assert asked["plan"]["project"]["length_bars"] == 90
    assert "about 3:00" in asked["prompt"]
    resume = _rock_ctx(bridge, daw, "run-rock", saver)
    resume.payload["answer"] = {"kind": "option", "option_id": "approve"}
    done = await resume_goal(resume)

    assert "didn't finish" not in done.text.lower(), done.text
    names = {row.name for row in daw.project.rows.values()}
    assert {"Tight Rock Kit", "Pick Bass", "Crunch Rhythm Guitar", "Subtle Organ Pad", "Lead Vocal Guide", "Hook Lead Guitar"} <= names
    assert not names & {"Punchy Kit (Open Hats)", "Driving Bass", "Half-Time Kit", "Wide Synth Pad"}
    assert len(daw.project.rows) == 4 + 6
    kit = next(row for row in daw.project.rows.values() if row.name == "Tight Rock Kit")
    starts = sorted(clip.start_beat for clip in daw.project.clips.values() if clip.row_id == kit.row_id)
    assert starts == [0, 60, 120, 180, 240, 300]
    labels = [label for label, _project in daw.undo_stack]
    assert labels.count("Write the parts") >= 2
    assert "Arrange the sections" in labels
    checks = [frame["args"] for frame in frames if frame.get("type") == "query.exec" and frame.get("name") == "analysis.master"]
    assert checks and all(args["range"] == {"start_beat": 0.0, "end_beat": 60.0} for args in checks)
    assert done.details["arrangement_verification"]["duration_seconds"] == 180


async def test_parts_are_written_at_the_same_time_and_report_progress(world):
    daw, frames, open_bridge = world
    bridge = await open_bridge("run-parallel")
    saver = MemorySaver()
    running = 0
    most = 0
    wave_ready = asyncio.Event()

    async def writer(brief, errors):
        nonlocal running, most
        running += 1
        most = max(most, running)
        if running == 6:
            wave_ready.set()
        await asyncio.wait_for(wave_ready.wait(), timeout=2)
        running -= 1
        return _rock_spec(brief, errors)

    plan = _rock_plan()
    parts = [part for section in plan["sections"] for part in section["parts"]]
    plan["sections"] = [{"name": f"Independent {index}", "start_bar": 1 + index * 4, "length_bars": 4,
                         "parts": parts[index::6]} for index in range(6)]
    await run_goal(ctx(bridge, daw, lambda _request: plan, "run-parallel", saver, text="Build independent sections"))
    resume = ctx(bridge, daw, lambda _request: plan, "run-parallel", saver, text="Build independent sections")
    resume.meta["spec_writer"] = writer
    resume.payload["answer"] = {"kind": "option", "option_id": "approve"}
    done = await resume_goal(resume)
    assert done.text.startswith("Finished."), done.text
    assert most == 6
    progress = [frame.get("message") for frame in frames if frame.get("type") == "run.status" and frame.get("phase") == "composition"]
    assert progress[0] == "Writing 15 parts" and progress[-1] == "Validated 15 of 15 parts (15 checked)"


async def test_a_run_stopped_mid_build_says_what_it_kept(world):
    daw, _, open_bridge = world
    bridge = await open_bridge("run-stop")
    saver = MemorySaver()

    async def writer(brief, errors):
        await relay.set_cancel(bridge.redis, "run-stop")
        return _rock_spec(brief, errors)

    await run_goal(_rock_ctx(bridge, daw, "run-stop", saver))
    resume = _rock_ctx(bridge, daw, "run-stop", saver)
    resume.meta["spec_writer"] = writer
    resume.payload["answer"] = {"kind": "option", "option_id": "approve"}
    done = await resume_goal(resume)
    assert done.text == "Stopped before the composition step. What I finished stays in the project: setup."


async def test_an_unrepairable_part_is_partial_and_can_resume_without_copying_verified_clips(world, monkeypatch):
    from ai_agent.composer.graph import RulesProvider

    daw, _, open_bridge = world
    bridge = await open_bridge("run-skip")
    saver = MemorySaver()
    generate = RulesProvider.generate

    async def unavailable_pad(self, brief, manifest, **kwargs):
        if brief["role"] == "pad":
            raise ValueError("Injected failure in deterministic repair")
        return await generate(self, brief, manifest, **kwargs)

    monkeypatch.setattr(RulesProvider, "generate", unavailable_pad)

    def writer(brief, errors):
        if brief["role"] == "pad":
            return {**_rock_spec(brief, errors), "notation": {"kind": "line", "line": {"tokens": "1/4", "octave_center": 4}}}
        return _rock_spec(brief, errors)

    await run_goal(_rock_ctx(bridge, daw, "run-skip", saver))
    resume = _rock_ctx(bridge, daw, "run-skip", saver)
    resume.meta["spec_writer"] = writer
    resume.payload["answer"] = {"kind": "option", "option_id": "approve"}
    done = await resume_goal(resume)

    assert done.text.startswith("The arrangement is partial."), done.text
    assert done.details["status"] == "partial"
    assert "I left out the pad in Verse 1, the pad in Bridge because I couldn't write them safely." in done.text
    names = {row.name for row in daw.project.rows.values()}
    assert "Tight Rock Kit" in names
    assert "Subtle Organ Pad" not in names
    prior_clips = set(daw.project.clips)
    reference = {key: done.details[key] for key in ("plan_id", "verified_revision")}
    new_bridge = await open_bridge("run-continue")
    follow_up = _rock_ctx(new_bridge, daw, "run-continue", saver)
    follow_up.payload.update(goal_thread_id="run-skip", resume_production={**reference, "verified_revision": "stale"})
    refused = await run_goal(follow_up)
    assert refused.details["status"] == "blocked" and set(daw.project.clips) == prior_clips
    follow_up.payload["resume_production"] = reference
    repaired = await run_goal(follow_up)
    assert repaired.details["status"] == "completed", repaired.text
    assert repaired.details["arrangement_verification"]["complete"]
    assert prior_clips < set(daw.project.clips)
    pad_rows = [row for row in daw.project.rows.values() if row.name == "Subtle Organ Pad"]
    assert len(pad_rows) == 1
    assert all(daw.project.clips[item].row_id == pad_rows[0].row_id for item in set(daw.project.clips) - prior_clips)


@pytest.mark.parametrize("meter_failure", ["unavailable", "stale", "export_failed"])
async def test_failed_waveform_verification_keeps_an_arranged_song_partial(world, monkeypatch, meter_failure):
    daw, _, open_bridge = world
    run_id = "run-preview"
    bridge = await open_bridge(run_id)
    saver = MemorySaver()
    manifest = daw.manifest()
    manifest["queries"].append("analysis.peak_trial")
    query = bridge.query

    async def measure(name, args, **kwargs):
        if name == "analysis.master" and meter_failure == "export_failed":
            raise BridgeError("render_failed", "The native master export failed.")
        response = await query(name, args, **kwargs)
        if name == "analysis.master" and meter_failure == "stale":
            response["analysis"]["waveform"] = {"project_revision": "stale", "scope": "old", "range_beats": [0, 32]}
        return response

    monkeypatch.setattr(bridge, "query", measure)
    job = ctx(bridge, daw, lambda _: _plan(), run_id, saver, text="Make a loop", manifest=manifest)
    assert (await run_goal(job)).waiting_user
    job.payload["answer"] = {"kind": "option", "option_id": "approve"}
    outcome = await resume_goal(job)
    assert outcome.details["status"] == "partial"
    assert outcome.details["stopped_at"] == "master"
    assert outcome.details["arrangement_verification"]["complete"]
    if meter_failure == "export_failed":
        assert "The native master export failed." in outcome.text
        assert outcome.details["audio_verification"] is None
    else:
        assert outcome.details["audio_verification"]["scope"] == "incomplete_windows"
        assert "couldn't verify the planned master windows" in outcome.text
    assert "Master the song" not in [label for label, _ in daw.undo_stack]


async def test_required_instrument_without_a_mapping_blocks_approval(world):
    daw, frames, open_bridge = world
    run_id = "unavailable-instrument"
    bridge = await open_bridge(run_id)
    manifest = daw.manifest()
    manifest["instruments"] = []
    plan = _plan()
    plan["sections"] = [{**plan["sections"][0], "parts": [{"role": "arp", "row_name": "Required Arp"}]}]
    job = ctx(bridge, daw, lambda _: plan, run_id, MemorySaver(), text="Write an arpeggio", manifest=manifest)
    outcome = await run_goal(job)
    assert outcome.details["status"] == "blocked"
    assert "No compatible instrument is available for Required Arp." in outcome.text
    assert not any(frame["type"] in {"ask.user", "command.exec_batch"} for frame in frames)


async def test_a_failed_part_removes_the_empty_rows_it_added(world):
    daw, _, open_bridge = world
    daw.max_batch_bytes = 2500
    bridge = await open_bridge("run-too-big")
    saver = MemorySaver()
    await run_goal(_rock_ctx(bridge, daw, "run-too-big", saver))
    resume = _rock_ctx(bridge, daw, "run-too-big", saver)
    resume.payload["answer"] = {"kind": "option", "option_id": "approve"}
    done = await resume_goal(resume)

    assert "too big for the editor" in done.text
    assert "removed the empty rows" in done.text
    assert sorted(row.name for row in daw.project.rows.values()) == ["Bass", "Drums", "Keys", "Vocal"]
    assert [label for label, _project in daw.undo_stack] == ["Set up the song", "Remove the empty rows"]


async def test_a_rebuilt_worker_resumes_the_same_checkpoint(world):
    daw, _, open_bridge = world
    bridge = await open_bridge("run-restart")
    saver = MemorySaver()
    paused = await run_goal(ctx(bridge, daw, lambda _request: _plan(), "run-restart", saver, text="make a lofi beat"))
    assert paused.waiting_user and paused.phase == "approve"
    # A new worker process compiles a new graph. The checkpoint store is what survives.
    resumed = ctx(bridge, daw, lambda _request: _plan(), "run-restart", saver, text="make a lofi beat")
    resumed.payload = {"answer": {"kind": "option", "option_id": "cancel"}}
    done = await resume_goal(resumed)
    assert done.waiting_user is False
    assert "Cancelled" in done.text
    assert daw.project.tempo_bpm == 90


async def test_budget_stops_before_setup(world):
    daw, _, open_bridge = world
    bridge = await open_bridge("run-budget")
    saver = MemorySaver()

    class _Usage:
        exhausted = False

        def over_budget(self):
            return self.exhausted

        class totals:
            @staticmethod
            def to_json():
                return {"input_tokens": 0, "output_tokens": 0, "cached_tokens": 0, "cost_usd": 3.0}

    usage = _Usage()
    paused = await run_goal(ctx(bridge, daw, lambda _request: _plan(), "run-budget", saver, text="make a lofi beat", usage=usage))
    assert paused.waiting_user
    usage.exhausted = True
    resume = ctx(bridge, daw, lambda _request: _plan(), "run-budget", saver, text="make a lofi beat", usage=usage)
    resume.payload = {"answer": {"kind": "approval", "approved": True}}
    done = await resume_goal(resume)
    assert "budget" in done.text
    assert daw.project.tempo_bpm == 90
    assert daw.undo_stack == []


async def test_mixing_an_open_project_keeps_the_clips_and_the_tempo(world):
    daw, frames, open_bridge = world
    bridge = await open_bridge("run-mix")
    saver = MemorySaver()
    calls = []

    async def planner(_request):
        calls.append("planned")
        return _plan()

    paused = await run_goal(ctx(bridge, daw, planner, "run-mix", saver, text="mix this lofi", produce={"kind": "improve", "genre": "lofi"}))
    assert paused.phase == "approve"
    assert calls == []
    asked = await wait_for(frames, "ask.user")
    assert asked["plan"]["kind"] == "diff"
    assert asked["plan"]["work_on_copy"] is False
    resume = ctx(bridge, daw, planner, "run-mix", saver, text="mix this lofi")
    resume.payload = {"answer": {"kind": "option", "option_id": "approve"}}
    done = await resume_goal(resume)
    assert daw.project.tempo_bpm == 90
    assert len(daw.project.clips) == 4
    assert any(effect.effect_id == "mixroom.eq" for row in daw.project.rows.values() for effect in row.effects)
    assert "LUFS" in done.text
    assert daw.project.ab_label == ""


async def test_an_improve_plan_rewrites_the_clip_it_names_and_reports_it(world):
    daw, _, open_bridge = world
    bridge = await open_bridge("run-improve")
    saver = MemorySaver()
    seen = []

    def improver(request):
        seen.append(request)
        return {
            "summary": "I'll rework the bass and mix it.",
            "tempo_bpm": None,
            "changes": [{"kind": "replace_part", "targets": [{"clip_id": "clip_bass_1"}], "role": "bass",
                         "brief": "Root notes on the beat, an octave jump at the end of the bar."}],
        }

    before = [(note.pitch, note.start_beat) for note in daw.project.clips["clip_bass_1"].notes]
    paused = await run_goal(ctx(bridge, daw, lambda _request: _plan(), "run-improve", saver, text="the bass is boring",
                                produce={"kind": "improve"}, improver=improver))
    assert paused.phase == "approve"
    assert seen and "analysis.roles" in seen[0].analysis
    resume = ctx(bridge, daw, lambda _request: _plan(), "run-improve", saver, text="the bass is boring", improver=improver)
    resume.payload = {"answer": {"kind": "option", "option_id": "approve"}}
    done = await resume_goal(resume)
    after = [(note.pitch, note.start_beat) for note in daw.project.clips["clip_bass_1"].notes]
    assert len(daw.project.clips) == 4
    assert after and after != before
    assert "rewrote 1 part" in done.text
    assert daw.project.tempo_bpm == 90


async def test_a_restyle_mixes_a_copy(world):
    daw, _, open_bridge = world
    daw.extra_commands.add("project.duplicate")
    bridge = await open_bridge("run-convert")
    saver = MemorySaver()
    paused = await run_goal(ctx(bridge, daw, lambda _request: _plan(), "run-convert", saver, text="convert this to house",
                                 produce={"kind": "improve", "scope": "restyle", "genre": "house"}))
    assert paused.phase == "approve"
    resume = ctx(bridge, daw, lambda _request: _plan(), "run-convert", saver, text="convert this to house")
    resume.payload = {"answer": {"kind": "option", "option_id": "approve"}}
    done = await resume_goal(resume)
    assert daw.project.tempo_bpm == 124
    assert daw.project.project_id.endswith("_b")
    assert daw.project.ab_label == "Original"
    assert len(daw.project.clips) == 4
    assert any(effect.effect_id == "mixroom.compressor" for row in daw.project.rows.values() for effect in row.effects)
    assert "copy" in done.text.lower()


async def test_a_device_without_midi_insert_does_not_ask_for_approval(world):
    daw, frames, open_bridge = world
    manifest = daw.manifest()
    manifest["commands"] = [name for name in manifest["commands"] if name != "midi.create_clip"]
    bridge = await open_bridge("run-nomidi")
    outcome = await run_goal(ctx(bridge, daw, lambda _request: _plan(), "run-nomidi", MemorySaver(), text="make a lofi beat", manifest=manifest))
    assert outcome.waiting_user is False
    assert "MIDI" in outcome.text
    assert not any(frame.get("type") == "ask.user" for frame in frames)
    assert daw.project.tempo_bpm == 90


async def test_production_passes_shared_half_bar_harmony_and_staged_parts_to_dependents(world):
    daw, frames, open_bridge = world
    bridge = await open_bridge("shared-harmony")
    saver = MemorySaver()
    harmony = {"harmonic_rhythm_beats": 2, "progression": [{"chord": "C"}, {"chord": "G/B"}]}
    plan = _rock_plan()
    plan["sections"] = [{"name": "Shared", "start_bar": 3, "length_bars": 1, "harmony": harmony,
                         "parts": [{"role": role, "row_name": f"Shared {role}"} for role in ("drums", "bass", "chords", "melody")]}]
    seen = {}

    def writer(brief, errors):
        role = brief["role"]
        assert brief["harmony"] == harmony
        assert brief["musical_context"]["harmony_spans"] == [
            {"start_beat": 0, "end_beat": 2, "chord": "C"}, {"start_beat": 2, "end_beat": 4, "chord": "G/B"},
        ]
        seen[role] = {part["role"]: part for part in brief["musical_context"]["parts"] if part["role"]}
        spec = _rock_spec(brief, errors)
        if role == "bass":
            assert seen[role]["drums"]["onsets"][0] == 0
            spec["notation"]["line"]["tokens"] = "C2/8 G2/8"
        elif role == "chords":
            assert seen[role]["bass"]["pitch_classes"] == [0, 7]
            spec["notation"]["chords"]["rhythm"] = "x---------------"
        elif role == "melody":
            assert {"drums", "bass", "chords"} <= seen[role].keys()
            spec["notation"]["line"]["tokens"] = "E4/8 D4/8"
        return spec

    goal = ctx(bridge, daw, lambda _request: plan, "shared-harmony", saver, text="Build the shared section")
    assert (await run_goal(goal)).waiting_user
    assert (await wait_for(frames, "ask.user"))["plan"]["sections"][0]["harmony"] == harmony
    goal.meta["spec_writer"] = writer
    goal.payload["answer"] = {"kind": "option", "option_id": "approve"}
    result = await resume_goal(goal)
    assert result.text.startswith("Finished."), result.text
    assert set(seen) == {"drums", "bass", "chords", "melody"}
    evaluated = result.details["music_evaluation"]
    assert evaluated["expected_parts"] == evaluated["evaluated_parts"] == evaluated["verified_placed_parts"] == 4
    assert evaluated["sections"][0]["roles"] == ["bass", "chords", "drums", "melody"]
    assert all(part["provider"] == "llm" and part["candidate_id"] for part in evaluated["parts"])
    bass_review = next(part for part in evaluated["parts"] if part["role"] == "bass")
    assert bass_review["metrics"]["harmonic_duration"]["chord_tone_duration_ratio"] == 1.
    chord_row = next(row.row_id for row in daw.project.rows.values() if row.name == "Shared chords")
    clip = next(clip for clip in daw.project.clips.values() if clip.row_id == chord_row)
    assert clip.start_beat == 8
    assert {note.pitch % 12 for note in clip.notes if note.start_beat == 0} == {0, 4, 7}
    assert {note.pitch % 12 for note in clip.notes if note.start_beat == 2} == {7, 11, 2}


async def test_returning_section_changes_last_phrase_without_replacing_source(world):
    daw, _, open_bridge = world
    saver = MemorySaver()
    bridge = await open_bridge("varied-return")
    plan = _plan()
    plan["sections"][1]["parts"][0]["reuse_variation"] = "phrase"
    goal = ctx(bridge, daw, lambda _request: plan, "varied-return", saver, text="Return with a small drum variation")
    assert (await run_goal(goal)).waiting_user
    goal.payload["answer"] = {"kind": "option", "option_id": "approve"}
    assert (await resume_goal(goal)).text.startswith("Finished.")
    row = next(row.row_id for row in daw.project.rows.values() if row.name == "Drums")
    source, returned = sorted((clip for clip in daw.project.clips.values() if clip.row_id == row and clip.instrument_id),
                              key=lambda clip: clip.start_beat)[-2:]
    assert (source.start_beat, returned.start_beat) == (0, 16)
    assert [note.pitch for note in source.notes] == [note.pitch for note in returned.notes]
    assert any(a.velocity != b.velocity for a, b in zip(source.notes, returned.notes, strict=True))


def _dense_parts(brief, errors):
    spec = _rock_spec(brief, errors)
    if brief["role"] == "drums":
        spec["notation"]["drums"]["lanes"]["hat_closed"] = "xxx.xxx.xxx.xxx."
    else:
        spec["notation"]["chords"]["rhythm"] = "x---x---x---x---"
    return spec


def _dense_song():
    plan = _plan()
    harmony = {"harmonic_rhythm_beats": 4, "progression": [{"chord": "Cmaj9"}]}
    parts = [{"role": "chords", "row_name": "Dense Piano"}, {"role": "drums", "row_name": "Dense Kit"}]
    plan["sections"] = [
        {"name": "Verse", "start_bar": 1, "length_bars": 16, "harmony": harmony, "density": "high", "parts": parts},
        {"name": "Chorus", "start_bar": 17, "length_bars": 16, "parts": [
            {**part, "reuse_from_section": "Verse"} for part in parts]},
        {"name": "Chorus Return", "start_bar": 33, "length_bars": 16, "parts": [
            {**part, "reuse_from_section": "Verse", "reuse_variation": "phrase"} for part in parts]},
    ]
    return plan


async def test_dense_piano_and_drums_reuse_all_segments_and_undo(world):
    daw, _, open_bridge = world
    manifest = daw.manifest()
    manifest["commands"] = [name for name in manifest["commands"] if name != "row.create"]
    goal = ctx(await open_bridge("dense-reuse"), daw, lambda _request: _dense_song(), "dense-reuse",
               MemorySaver(), text="Write two dense parts and two returns", manifest=manifest)
    goal.meta["spec_writer"] = _dense_parts
    assert (await run_goal(goal)).waiting_user
    goal.payload["answer"] = {"kind": "option", "option_id": "approve"}
    outcome = await resume_goal(goal)
    assert outcome.text.startswith("Finished."), outcome.text
    assert not outcome.details["skipped"], outcome.text
    reuse = outcome.details["music_evaluation"]["arranged_reuse"]
    assert reuse["evidence_origin"] == "production_plan_and_placement_receipts"
    assert reuse["project_revision"] and reuse["verified_segments"] == 8 and not reuse["partial"]
    assert [(item["from_section"], item["to_section"], item["at_beat"], item["planned_gap_beats"])
            for item in reuse["transitions"]] == [("Verse", "Chorus", 64, 0), ("Chorus", "Chorus Return", 128, 0)]
    for transition, mode in zip(reuse["transitions"], ("repeat", "phrase_variation"), strict=True):
        assert {(item["source_section"], item["mode"], item["role"], item["verified_segments"])
                for item in transition["verified_reuse"]} == {("Verse", mode, "chords", 2), ("Verse", mode, "drums", 2)}
    for row_name, note_count in [("Dense Piano", 320), ("Dense Kit", 288)]:
        rows = [row.row_id for row in daw.project.rows.values() if row.name.startswith(row_name)]
        assert len(rows) == 1
        clips = sorted((clip for clip in daw.project.clips.values() if clip.row_id == rows[0]), key=lambda clip: clip.start_beat)
        parts = [[clip for clip in clips if start <= clip.start_beat < start + 64] for start in (0, 64, 128)]
        for index, segment_list in enumerate(parts):
            assert len(segment_list) == 2
            assert sum(len(clip.notes) for clip in segment_list) == note_count
            assert [(clip.start_beat - index * 64, clip.length_beats) for clip in segment_list] == [
                (clip.start_beat, clip.length_beats) for clip in parts[0]]
            assert segment_list[-1].start_beat + segment_list[-1].length_beats == (index + 1) * 64
        for source, copied, varied in zip(*parts, strict=True):
            assert source.notes == copied.notes
            for original, changed in zip(source.notes, varied.notes, strict=True):
                assert original.pitch == changed.pitch
                if source.start_beat + original.start_beat < 60:
                    assert original == changed
        assert parts[0][-1].notes != parts[2][-1].notes
    while daw.undo_stack[-1][0] != "Arrange the sections":
        daw.undo()
    assert daw.undo() == "Arrange the sections"
    assert all(clip.start_beat < 64 for clip in daw.project.clips.values())


async def test_segment_waves_stop_after_the_project_changes(world, monkeypatch):
    daw, frames, open_bridge = world
    original = daw.handle_frame
    changed = False

    def handle(frame):
        nonlocal changed
        reply = original(frame)
        if frame.get("type") == "command.exec_batch" and not changed and any(
            command["name"] == "midi.create_clip" for command in frame["commands"]
        ):
            daw.project.tempo_bpm = 123
            changed = True
        return reply

    monkeypatch.setattr(daw, "handle_frame", handle)
    manifest = daw.manifest()
    manifest["commands"] = ["midi.create_clip", "clip.duplicate_to"]
    goal = ctx(await open_bridge("dense-stale"), daw, lambda _request: _dense_song(), "dense-stale",
               MemorySaver(), text="Write dense parts", manifest=manifest)
    goal.meta["spec_writer"] = _dense_parts
    assert (await run_goal(goal)).waiting_user
    goal.payload["answer"] = {"kind": "option", "option_id": "approve"}
    result = await resume_goal(goal)
    assert changed and daw.project.tempo_bpm == 123
    writes = [frame for frame in frames if frame.get("type") == "command.exec_batch"]
    assert len(writes) == 1
    assert "remaining generated parts were held" in result.text.lower()
    assert result.details["status"] == "partial"
    assert all(clip.start_beat < 64 for clip in daw.project.clips.values())


@pytest.mark.parametrize("label", ["Write the parts", "Arrange the sections"])
async def test_stopped_segmented_part_cannot_be_duplicated_by_continuation(world, monkeypatch, label):
    from ai_agent.graphs.goal import graph as goal_graph

    daw, frames, open_bridge = world
    plan = _dense_song()
    plan["sections"] = plan["sections"][:2]
    for section in plan["sections"]:
        section["parts"] = section["parts"][:1]
    committed = 0
    handle = daw.handle_frame

    def fail_second_batch(frame):
        nonlocal committed
        if frame.get("type") == "command.exec_batch" and frame.get("label") == label:
            if committed == 1:
                return handle({**frame, "expected_state_digest": "injected stale edit"})
            committed += 1
        return handle(frame)

    monkeypatch.setattr(daw, "handle_frame", fail_second_batch)
    split = goal_graph.split_batches
    monkeypatch.setattr(goal_graph, "split_batches", lambda commands, *, max_commands, max_bytes:
                        split(commands, max_commands=1, max_bytes=max_bytes))
    manifest = daw.manifest()
    saver = MemorySaver()
    goal = ctx(await open_bridge("fault-segment"), daw, lambda _: plan, "fault-segment", saver,
               text="Make a segmented piano part and repeat it", manifest=manifest)
    goal.meta["spec_writer"] = _dense_parts
    assert (await run_goal(goal)).waiting_user
    goal.payload["answer"] = {"kind": "option", "option_id": "approve"}
    result = await resume_goal(goal)
    assert result.details["status"] == "partial", result.text
    row = next(row for row in daw.project.rows.values() if row.name == "Dense Piano")
    start = 0 if label == "Write the parts" else 64
    segments = [clip for clip in daw.project.clips.values() if clip.row_id == row.row_id and start <= clip.start_beat < start + 64]
    assert len(segments) == 1 and 0 < len(segments[0].notes) < 320
    assert result.details["verified_revision"]
    saved = dict(daw.project.clips)
    prior_batches = sum(frame["type"] == "command.exec_batch" for frame in frames)
    follow_up = ctx(await open_bridge("continue-segment"), daw, lambda _: plan, "continue-segment", saver,
                    text="Continue", manifest=manifest)
    follow_up.payload.update(goal_thread_id="fault-segment", resume_production={
        key: result.details[key] for key in ("plan_id", "verified_revision")
    })
    refused = await run_goal(follow_up)
    assert refused.details["error"] == "partial_clip_placement", refused.text
    assert dict(daw.project.clips) == saved
    assert sum(frame["type"] == "command.exec_batch" for frame in frames) == prior_batches


async def test_repeated_sections_copy_each_layer_of_the_same_role_once(world):
    daw, _, open_bridge = world
    plan = _dense_song()
    source, *repeats = plan["sections"]
    source["parts"] = [{"role": "chords", "row_name": name} for name in ("Layer One", "Layer Two")]
    for section in repeats:
        section["parts"] = [{**part, "reuse_from_section": "Verse"} for part in source["parts"]]
    goal = ctx(await open_bridge("layered-reuse"), daw, lambda _request: plan, "layered-reuse",
               MemorySaver(), text="Repeat both layers of piano")
    goal.meta["spec_writer"] = _dense_parts
    assert (await run_goal(goal)).waiting_user
    goal.payload["answer"] = {"kind": "option", "option_id": "approve"}
    outcome = await resume_goal(goal)
    assert outcome.details["status"] == "completed", outcome.text
    for name in ("Layer One", "Layer Two"):
        row = next(row.row_id for row in daw.project.rows.values() if row.name == name)
        starts = sorted(clip.start_beat for clip in daw.project.clips.values() if clip.row_id == row)
        assert len(starts) == 6
        assert starts[:2] == [start - 64 for start in starts[2:4]] == [start - 128 for start in starts[4:6]]


async def test_vlog_contrast_from_copied_piano_can_resume_before_mastering(world, monkeypatch):
    from unittest.mock import AsyncMock

    from ai_agent.composer import direct_midi
    from ai_agent.composer.models import MidiNote
    from ai_agent.config import get_settings
    from ai_agent.graphs.goal import graph

    daw, frames, open_bridge = world
    saver = MemorySaver()
    names = ("Opening", "Main Phrase", "Phrase Variation A", "First Return",
             "Open Contrast", "Second Return", "Final Phrase Variation", "Gentle Outro")
    raw = _plan()
    raw["project"].update(key="C", tempo_bpm=120)
    raw["sections"] = []
    for index, name in enumerate(names):
        parts = [{"row_name": "Warm Piano", "role": "chords"}, {"row_name": "Soft Bass", "role": "bass"}]
        if index in (1, 2, 3, 5, 6):
            for part in parts:
                part["reuse_from_section"] = "Opening"
            if index in (2, 6):
                parts[0]["reuse_variation"] = "phrase"
        raw["sections"].append({"name": name, "function": "outro" if index == 7 else "other",
                                "length_bars": 4 if index == 7 else 8, "start_bar": index * 8 + 1,
                                "harmony": {"harmonic_rhythm_beats": 8, "progression": [
                                    {"chord": c} for c in (("Bb", "Cm") if index == 7 else ("Cm", "Ab", "Eb", "Bb"))]},
                                "parts": parts})
    settings = get_settings()
    monkeypatch.setattr(settings, "env", "local")
    monkeypatch.setattr(settings, "composer_provider", "direct_midi")
    monkeypatch.setattr(settings, "composer_joint_core_enabled", True)
    monkeypatch.setattr(graph, "critique", AsyncMock(return_value=None))
    mix = AsyncMock(wraps=graph._mix_batch)
    master = AsyncMock(wraps=graph._master_batch)
    monkeypatch.setattr(graph, "_mix_batch", mix)
    monkeypatch.setattr(graph, "_master_batch", master)
    references = []

    def draft(role, instrument, length, offset=0.):
        return direct_midi.DirectMidiDraft(instrument_id=instrument, length_beats=length, musical_plan="Call and answer.",
            notes=[MidiNote(pitch=60 if role == "chords" else 48, start_beat=offset, length_beats=1., velocity=.60)])

    async def joint(request, _usage):
        return {p["row_name"]: (draft(p["role"], p["instrument_id"], p["length_beats"]), "test:joint", {})
                for p in request["parts"]}

    async def write(request, _feedback, _usage):
        offset = .5 if request.get("variation_dimension") else 0.
        if request["section"]["name"] == "Open Contrast":
            references.append((request["role"], request["musical_context"]["parts"]))
        return draft(request["role"], request["instruments"][0]["instrument_id"], request["length_beats"], offset), "test:midi", {}

    monkeypatch.setattr(graph, "write_ensemble", AsyncMock(side_effect=joint))
    monkeypatch.setattr(direct_midi, "_write", write)
    real_write = graph._one_part

    async def missing_chords(job, *args):
        if (job["section"], job["role"]) == ("Open Contrast", "chords"):
            return job, [], "Could not write the piano.", []
        return await real_write(job, *args)

    monkeypatch.setattr(graph, "_one_part", missing_chords)

    def context(bridge, run):
        job = ctx(bridge, daw, lambda _: raw, run, saver, text="Create 120 seconds of relaxed lo-fi for my vlog.",
                  produce={"kind": "new_song", "genre": "lofi", "length_seconds": 120, "intended_use": "background"})
        del job.meta["spec_writer"]
        return job

    goal = context(await open_bridge("vlog"), "vlog")
    assert (await run_goal(goal)).waiting_user
    goal.payload["answer"] = {"kind": "option", "option_id": "approve"}
    partial = await resume_goal(goal)
    arrangement = partial.details["arrangement_verification"]
    assert partial.details["status"] == "partial" and arrangement["verified_parts"] == 14, partial.text
    assert arrangement["safe_missing_retry"] and "Open Contrast (Warm Piano, Soft Bass)" in partial.text
    mix.assert_not_awaited()
    master.assert_not_awaited()
    graph.write_ensemble.assert_awaited_once()
    old_clips = set(daw.project.clips)

    monkeypatch.setattr(graph, "_one_part", real_write)
    followup = context(await open_bridge("vlog-continue"), "vlog-continue")
    followup.payload.update(goal_thread_id="vlog", resume_production={
        k: partial.details[k] for k in ("verified_revision", "plan_id")})
    result = await run_goal(followup)
    verified = result.details["arrangement_verification"]
    assert verified["verified_parts"] == 16 and verified["complete"] and verified["duration_seconds"] == 120, result.text
    added = set(daw.project.clips) - old_clips
    assert old_clips <= daw.project.clips.keys() and len(added) == 2
    assert all(daw.project.clips[c].start_beat == 128 for c in added)
    origin = next(p for role, refs in references if role == "chords" for p in refs if p.get("relationship") == "develop_source_phrase")
    assert origin["start_beat"] == 96 and origin["event_window_beats"] == [96, 128]
    assert origin["note_events"][0]["start_beat"] == 0
    bed = next(p for role, refs in references if role == "bass" for p in refs if p.get("required_reference") == "same-section Warm Piano")
    assert bed["start_beat"] == 128 and bed["note_events"][0]["start_beat"] == .5
    mix.assert_awaited_once()
    master.assert_awaited_once()
