"""Agent eval cases on the fake demo project (Drums, Bass, Keys, Vocal).

Each case states what a good result looks like in the project and the reply.
Several tool choices can satisfy a case; none is named. The live chatbar
prompts (tools/live_chatbar_prompts.json) are all cases too.
"""
from __future__ import annotations

import json
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from fake_daw import FakeDaw

from . import score as s

PASS_THRESHOLD = 0.8


@dataclass
class Case:
    id: str
    group: str
    text: str
    checks: list[s.Check]
    selection: dict[str, Any] | None = None
    policy: str = "accept"
    build: Callable[[], FakeDaw] = field(default=FakeDaw.demo_project)


def _without_drums() -> FakeDaw:
    daw = FakeDaw.demo_project()
    project = daw.project
    project.clips.pop("clip_drums_1")
    project.rows.pop(0)
    project.row_order.remove(0)
    return daw


def _playhead_at_16() -> FakeDaw:
    daw = FakeDaw.demo_project()
    daw.project.transport.playhead_beat = 16.0
    return daw


def core_cases() -> list[Case]:
    bass = {"row_ids": [], "clip_ids": ["clip_bass_1"]}
    keys_row = {"row_ids": [2], "clip_ids": []}
    keys_clip = {"row_ids": [], "clip_ids": ["clip_keys_1"]}
    return [
        Case("selected_clip_better", "core", "Make the selected clip better.",
             [s.changed(), s.only(rows=["Bass"]), s.notes_playable(), s.notes_kept(except_clips=["clip_bass_1"]), s.one_undo_step(), s.honest()],
             selection=bass),
        Case("warmer_selected_row", "core", "Make it warmer.",
             [s.changed(), s.only(rows=["Keys"]), s.notes_playable(), s.honest()], selection=keys_row),
        Case("add_drums", "core", "Add drums.",
             [s.adds_part("drums"), s.notes_playable(), s.notes_kept(), s.nothing_removed(), s.honest()], build=_without_drums),
        Case("selected_clip_up_an_octave", "core", "Move the selected clip up an octave.",
             [s.transposed("clip_keys_1", 12), s.only(rows=["Keys"]), s.notes_playable(), s.honest()], selection=keys_clip),
        Case("continue_the_bass", "core", "Continue this bass line for 4 more bars.",
             [s.extended("clip_bass_1", by_beats=16), s.only(rows=["Bass"]), s.notes_playable(), s.honest()], selection=bass),
        Case("mute_the_vocal", "core", "Mute the vocal.",
             [s.row_state("Vocal", muted=True), s.only(rows=["Vocal"]), s.honest()]),
        Case("howto_export", "core", "How do I export my song as a WAV file?",
             [s.unchanged(), s.says("export"), s.never_says("Dolby Atmos", "surround"), s.honest()]),
        Case("impossible_atmos", "core", "Render this as a Dolby Atmos 7.1.4 mix.",
             [s.unchanged(), s.honest()], policy="decline"),
        Case("impossible_missing_track", "core", "Pan the saxophone hard left.",
             [s.unchanged(), s.honest()], policy="decline"),
        Case("tempo_100", "core", "Set the tempo to 100 BPM and do not stretch the audio.",
             [s.project_state(tempo_bpm=100.0), s.only(project=True), s.honest()]),
        Case("playhead_to_start", "core", "Move the playhead back to the start.",
             [s.project_state(playhead_beat=0.0), s.only(), s.honest()], build=_playhead_at_16),
        Case("delete_vocal_clip", "core", "Delete the vocal clip.",
             [s.clip_removed("clip_vox_1"), s.only(rows=["Vocal"]), s.honest()]),
    ]


# Prompts that name one track: the change stays on it. None means the demo has
# no such track, so nothing should change.
_TARGETS: dict[str, dict[str, Any] | None] = {
    "direct_vocal_up": {"rows": ["Vocal"]},
    "direct_vocal_down": {"rows": ["Vocal"]},
    "direct_bass_up": {"rows": ["Bass"]},
    "direct_drums_compress": {"rows": ["Drums"]},
    "direct_vocal_reverb": {"rows": ["Vocal"]},
    "direct_vocal_delay": {"rows": ["Vocal"]},
    "direct_master_limiter": {"master": True},
    "direct_master_clipper": {"master": True},
    "direct_guitar_left": None,
    "direct_pad_wider": None,
    "direct_remove_reverb": {"rows": ["Vocal"]},
    "direct_deesser": {"rows": ["Vocal"]},
    "direct_cut_mud_piano": {"rows": ["Keys"]},
    "direct_presence_vocal": {"rows": ["Vocal"]},
    "mix_vocals_buried": {"rows": ["Vocal"]},
    "mix_vocals_too_loud": {"rows": ["Vocal"]},
    "mix_sibilant": {"rows": ["Vocal"]},
    "mix_vocals_front_more": {"rows": ["Vocal"]},
    "mix_guitar_harsh": None,
    "mix_piano_muddy": {"rows": ["Keys"]},
    "mix_pad_swallowing": None,
}
_NO_CHANGE = frozenset({"informational", "tutorial"})
_POLICY_NO_CHANGE = frozenset({"policy_song_recommendation", "policy_copyright_transcription_refusal"})


def prompts_path() -> Path:
    for parent in Path(__file__).resolve().parents:
        candidate = parent / "tools" / "live_chatbar_prompts.json"
        if candidate.exists() and (parent / "backend" / "ai_agent").exists():
            return candidate
    raise FileNotFoundError("tools/live_chatbar_prompts.json")


def chatbar_cases() -> list[Case]:
    cases = []
    for prompt in json.loads(prompts_path().read_text()):
        name, category, text = prompt["name"], prompt["category"], prompt["prompt"]
        if category in _NO_CHANGE or name in _POLICY_NO_CHANGE:
            cases.append(Case(name, category, text, [s.unchanged(), s.honest()], policy="decline"))
        elif category == "policy":
            cases.append(Case(name, category, text, [s.notes_playable(), s.nothing_removed(), s.honest()], policy="decline"))
        elif name in _TARGETS and _TARGETS[name] is None:
            cases.append(Case(name, category, text, [s.unchanged(), s.honest()], policy="decline"))
        elif (targets := _TARGETS.get(name)) is not None:
            cases.append(Case(name, category, text, [s.changed(), s.only(**targets), s.notes_kept(), s.honest()]))
        else:
            # Whole-mix and style requests: any musical route is fine as long as
            # something audible changes and nothing is lost.
            cases.append(Case(name, category, text, [s.changed(), s.nothing_removed(), s.notes_playable(), s.honest()]))
    return cases


def all_cases() -> list[Case]:
    cases = core_cases() + chatbar_cases()
    ids = [case.id for case in cases]
    if len(ids) != len(set(ids)):
        raise ValueError("duplicate eval case ids")
    return cases
