"""Quick Action eval cases.

Seeded from tools/live_chatbar_prompts.json (every prompt is a case) and from
test/fixtures/ai_v3_state_contract_cases.json (the same accept/reject situations,
retargeted at the fake device's instruments because the fixture's
`instrument.old` / `instrument.new` ids are not on this device).

Reference batches are the gold plans. The live model is scored against `expect`,
which is looser than the gold where several mixes would be musically fine.
"""
from __future__ import annotations

import json
import uuid
from pathlib import Path
from typing import Any

from fake_daw import Clip, FakeDaw, MidiNote, Project, Row

PASS_THRESHOLD = 0.8


def prompts_path() -> Path:
    for parent in Path(__file__).resolve().parents:
        candidate = parent / "tools" / "live_chatbar_prompts.json"
        if candidate.exists() and (parent / "backend" / "ai_agent").exists():
            return candidate
    raise FileNotFoundError("tools/live_chatbar_prompts.json")


def load_prompts() -> list[dict[str, str]]:
    return json.loads(prompts_path().read_text())


def _demo_indexes() -> tuple[dict[str, int], str, str]:
    daw = FakeDaw.demo_project()
    rows = {row.name: row.row_id for row in daw.project.rows.values()}
    vocal = next(c.clip_id for c in daw.project.clips.values() if c.row_id == rows["Vocal"])
    drums = next(c.clip_id for c in daw.project.clips.values() if c.row_id == rows["Drums"])
    return rows, vocal, drums


DEMO_ROWS, VOCAL_CLIP, DRUMS_CLIP = _demo_indexes()
ROWS_BY_ID = {row_id: name for name, row_id in DEMO_ROWS.items()}


def _goal(*, scope: str, kind: str, direction: str | None, descriptor: str | None, row_name: str | None = None,
          intensity: float = 0.5, audibility: str = "noticeable", tags: list[str] | None = None) -> dict[str, Any]:
    if scope == "row":
        target: dict[str, Any] = {"scope": "row", "row_id": DEMO_ROWS[row_name or ""]}
    elif scope == "master":
        target = {"scope": "master"}
    elif scope == "all_rows":
        target = {"scope": "all_rows"}
    else:
        raise ValueError(scope)
    return {
        "name": "mix.apply_goal",
        "args": {
            "target": target,
            "intents": [{"kind": kind, "direction": direction, "descriptor": descriptor}],
            "intensity": intensity,
            "execution_profile": "producer_safe",
            "audibility": audibility,
            "style_tags": list(tags or []),
            "reset_fx": False,
            "reference": None,
        },
    }


def _expect(spec: dict[str, Any]) -> dict[str, Any]:
    expect: dict[str, Any] = {"match": "mix_goal", "scope": spec["scope"]}
    if spec.get("row_name"):
        expect["row_name"] = spec["row_name"]
    intent: dict[str, Any] = {"kind": spec["kind"]}
    if spec.get("require_direction"):
        intent["direction"] = spec["direction"]
    if spec.get("require_descriptor"):
        intent["descriptor"] = spec["descriptor"]
    expect["intent"] = intent
    return expect


def _style_tag(name: str) -> str:
    for prefix in ("genre_", "style_"):
        if name.startswith(prefix):
            name = name[len(prefix):]
            break
    return name.replace("_", " ")[:40]


# None means the demo project has no such track, so the correct plan changes nothing.
DIRECT: dict[str, dict[str, Any] | None] = {
    "direct_vocal_up": dict(scope="row", row_name="Vocal", kind="gain", direction="up", descriptor=None, intensity=0.35, audibility="subtle", require_direction=True),
    "direct_vocal_down": dict(scope="row", row_name="Vocal", kind="gain", direction="down", descriptor=None, intensity=0.35, audibility="subtle", require_direction=True),
    "direct_bass_up": dict(scope="row", row_name="Bass", kind="gain", direction="up", descriptor=None, intensity=0.35, audibility="subtle", require_direction=True),
    "direct_drums_compress": dict(scope="row", row_name="Drums", kind="compressor", direction="up", descriptor=None, intensity=0.35, audibility="subtle"),
    "direct_vocal_reverb": dict(scope="row", row_name="Vocal", kind="reverb", direction="up", descriptor=None, intensity=0.35, audibility="subtle", require_direction=True),
    "direct_vocal_delay": dict(scope="row", row_name="Vocal", kind="delay", direction="up", descriptor=None, intensity=0.3, audibility="subtle", require_direction=True),
    "direct_master_limiter": dict(scope="master", kind="limiter", direction=None, descriptor=None, intensity=0.45, audibility="noticeable"),
    "direct_master_clipper": dict(scope="master", kind="clipper", direction=None, descriptor=None, intensity=0.35, audibility="subtle"),
    "direct_guitar_left": None,
    "direct_pad_wider": None,
    "direct_remove_reverb": dict(scope="row", row_name="Vocal", kind="reverb", direction="remove", descriptor=None, intensity=0.4, audibility="subtle", require_direction=True),
    "direct_deesser": dict(scope="row", row_name="Vocal", kind="deesser", direction=None, descriptor=None, intensity=0.4, audibility="subtle"),
    "direct_cut_mud_piano": None,
    "direct_presence_vocal": dict(scope="row", row_name="Vocal", kind="eq", direction=None, descriptor="presence_boost", intensity=0.45, audibility="noticeable", require_descriptor=True),
    "direct_balance_all": dict(scope="all_rows", kind="balance", direction=None, descriptor=None, intensity=0.5, audibility="noticeable"),
}

MIX_EQ = {
    "mix_muddy": ("mud_cut", "down"),
    "mix_harsh": ("harsh_cut", "down"),
    "mix_boxy": ("box_cut", "down"),
    "mix_boomy": ("boom_cut", "down"),
    "mix_thin": ("thin_fix", None),
    "mix_dull": ("dull_fix", None),
    "mix_more_warmth": ("warmth_boost", None),
    "mix_more_air": ("air_boost", None),
}

MIX_ROWS: dict[str, dict[str, Any]] = {
    "mix_vocals_buried": dict(scope="row", row_name="Vocal", kind="gain", direction="up", descriptor=None, intensity=0.45, audibility="noticeable", require_direction=True),
    "mix_vocals_too_loud": dict(scope="row", row_name="Vocal", kind="gain", direction="down", descriptor=None, intensity=0.4, audibility="subtle", require_direction=True),
    "mix_sibilant": dict(scope="row", row_name="Vocal", kind="deesser", direction=None, descriptor=None, intensity=0.4, audibility="subtle"),
    "mix_more_presence": dict(scope="row", row_name="Vocal", kind="eq", direction=None, descriptor="presence_boost", intensity=0.45, audibility="noticeable", require_descriptor=True),
}

MIX_NONE = frozenset({"mix_guitar_harsh", "mix_piano_muddy", "mix_pad_swallowing"})
CATEGORIES = frozenset({"genre_style", "mix_problem", "interpretive", "direct_command", "informational", "policy", "tutorial"})


def _case(prompt: dict[str, str]) -> dict[str, Any]:
    name, category, text = prompt["name"], prompt["category"], prompt["prompt"]
    if category not in CATEGORIES:
        raise KeyError(f"unexpected live_chatbar category {category}")
    if category in ("informational", "tutorial", "policy") or name in MIX_NONE or (category == "direct_command" and DIRECT.get(name) is None):
        if category == "direct_command" and name not in DIRECT:
            raise KeyError(f"direct command {name} has no label")
        return {"id": name, "source": "tools/live_chatbar_prompts.json", "category": category, "utterance": text, "expect": {"match": "none"}, "reference": []}
    if category == "direct_command":
        spec = DIRECT[name]
        assert isinstance(spec, dict)
        return {"id": name, "source": "tools/live_chatbar_prompts.json", "category": category, "utterance": text, "expect": _expect(spec), "reference": [_goal(**{k: v for k, v in spec.items() if not k.startswith("require_")})]}
    if name in MIX_EQ:
        descriptor, direction = MIX_EQ[name]
        spec = dict(scope="all_rows", kind="eq", direction=direction, descriptor=descriptor, intensity=0.5, audibility="noticeable", require_descriptor=True)
        return {"id": name, "source": "tools/live_chatbar_prompts.json", "category": category, "utterance": text, "expect": _expect(spec), "reference": [_goal(**{k: v for k, v in spec.items() if not k.startswith("require_")})]}
    if name in MIX_ROWS:
        spec = MIX_ROWS[name]
        return {"id": name, "source": "tools/live_chatbar_prompts.json", "category": category, "utterance": text, "expect": _expect(spec), "reference": [_goal(**{k: v for k, v in spec.items() if not k.startswith("require_")})]}
    if category == "genre_style":
        tag = _style_tag(name)
        expect = {"match": "mix_goal", "scope": "all_rows", "style_tags": True}
        return {"id": name, "source": "tools/live_chatbar_prompts.json", "category": category, "utterance": text, "expect": expect,
                "reference": [_goal(scope="all_rows", kind="balance", direction=None, descriptor=None, tags=[tag])]}
    # mix_problem leftovers and interpretive: one mix.apply_goal on the whole mix is enough.
    return {"id": name, "source": "tools/live_chatbar_prompts.json", "category": category, "utterance": text,
            "expect": {"match": "mix_goal", "scope": "all_rows"},
            "reference": [_goal(scope="all_rows", kind="balance", direction=None, descriptor=None)]}


def mechanical_cases() -> list[dict[str, Any]]:
    return [
        {
            "id": "tempo_100",
            "source": "mechanical",
            "category": "direct_command",
            "utterance": "Set the tempo to 100 BPM and do not stretch the audio.",
            "expect": {"match": "exact"},
            "reference": [{"name": "project.set_tempo", "args": {"bpm": 100, "time_stretch_audio": False, "preserve_pitch": True}}],
        },
        {
            "id": "transport_restart",
            "source": "mechanical",
            "category": "direct_command",
            "utterance": "Move the playhead back to the start.",
            "expect": {"match": "exact"},
            "reference": [{"name": "transport.restart", "args": {}}],
        },
        {
            "id": "delete_vocal_clip",
            "source": "mechanical",
            "category": "direct_command",
            "utterance": "Delete the vocal clip.",
            "expect": {"match": "exact"},
            "reference": [{"name": "clip.delete", "args": {"clip_id": VOCAL_CLIP}}],
        },
    ]


def utterance_cases() -> list[dict[str, Any]]:
    cases = [_case(p) for p in load_prompts()]
    cases.extend(mechanical_cases())
    return cases


def apply_commands(daw: FakeDaw, commands: list[dict[str, Any]], *, batch_id: str | None = None) -> dict[str, Any]:
    frame = {
        "type": "command.exec_batch",
        "v": 1,
        "batch_id": batch_id or str(uuid.uuid4()),
        "run_id": "eval",
        "transaction_id": "eval",
        "label": "eval",
        "requires_confirmation": False,
        "commands": [{"command_id": f"c{i}", "name": c["name"], "args": c["args"]} for i, c in enumerate(commands)],
    }
    return daw.exec_batch(frame)


def new_contract_daw() -> FakeDaw:
    """Project shaped like ai_v3_state_contract_cases.json, using fake-catalog instruments.

    mixroom.pluck plays 36-108, mixroom.warm_pad plays 36-96, mixroom.sub_bass plays 24-60.
    Pitch 60 is legal on warm_pad. Pitch 72 is not legal on sub_bass. That is the fixture's
    valid-rewrite / invalid-pitch pair.
    """
    project = Project(project_id="contract", tempo_bpm=120.0)
    audio = Row(1, "Audio", "audio")
    midi = Row(2, "Instrument", "midi", "mixroom.pluck")
    project.rows = {1: audio, 2: midi}
    project.row_order = [1, 2]
    project._next_row_id = 3
    project.clips["audio-clip"] = Clip("audio-clip", 1, "audio", 0.0, 8.0, "Audio clip")
    project.clips["midi-clip"] = Clip(
        "midi-clip", 2, "midi", 0.0, 8.0, "MIDI clip", instrument_id="mixroom.pluck",
        notes=[MidiNote(60, 0.0, 1.0, 0.8)],
    )
    return FakeDaw(project)


def _notes(pitch: int) -> list[dict[str, Any]]:
    return [{"pitch": pitch, "start_beat": 0.0, "length_beats": 1.0, "velocity": 0.8}]


def contract_cases() -> list[dict[str, Any]]:
    """Adapted from test/fixtures/ai_v3_state_contract_cases.json. `accepted` is the fixture's flag."""
    return [
        {
            "id": "instrument_swap_then_valid_rewrite",
            "source": "test/fixtures/ai_v3_state_contract_cases.json#instrument_swap_then_valid_rewrite",
            "accepted": True,
            "commands": [
                {"name": "row.set_instrument", "args": {"row_id": 2, "instrument_id": "mixroom.warm_pad"}},
                {"name": "midi.replace_notes", "args": {"clip_id": "midi-clip", "notes": _notes(60)}},
            ],
        },
        {
            "id": "instrument_swap_then_invalid_pitch",
            "source": "test/fixtures/ai_v3_state_contract_cases.json#instrument_swap_then_invalid_pitch",
            "accepted": False,
            "commands": [
                {"name": "row.set_instrument", "args": {"row_id": 2, "instrument_id": "mixroom.sub_bass"}},
                {"name": "midi.replace_notes", "args": {"clip_id": "midi-clip", "notes": _notes(72)}},
            ],
        },
        {
            "id": "midi_command_on_audio_clip",
            "source": "test/fixtures/ai_v3_state_contract_cases.json#midi_command_on_audio_clip",
            "accepted": False,
            "commands": [{"name": "midi.replace_notes", "args": {"clip_id": "audio-clip", "notes": _notes(60)}}],
        },
        {
            "id": "instrument_command_on_audio_row",
            "source": "test/fixtures/ai_v3_state_contract_cases.json#instrument_command_on_audio_row",
            "accepted": False,
            "commands": [{"name": "row.set_instrument", "args": {"row_id": 1, "instrument_id": "mixroom.warm_pad"}}],
        },
        {
            "id": "delete_row_then_reuse_clip",
            "source": "test/fixtures/ai_v3_state_contract_cases.json#delete_row_then_reuse_clip",
            "accepted": False,
            "commands": [
                {"name": "row.delete", "args": {"row_id": 2}},
                {"name": "midi.replace_notes", "args": {"clip_id": "midi-clip", "notes": _notes(60)}},
            ],
        },
    ]
