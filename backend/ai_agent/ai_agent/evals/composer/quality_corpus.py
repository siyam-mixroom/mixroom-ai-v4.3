"""Versioned music requests and reproducible in-memory editor fixtures."""
from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from fake_daw import FakeDaw
from fake_daw.model import Clip, MidiNote, Project, Row

from ...composer.context import default_harmony, harmony_spans
from ...composer.theory import beats_per_bar, chord_classes
from ...composer.voice_leading import voice

CORPUS = Path(__file__).with_name("corpora") / "quality_v1.json"
PALETTE = {"chords": "sfz.vsco_piano", "pad": "mixroom.warm_pad", "bass": "mixroom.sub_bass",
           "drums": "mixroom.drum_kit_lofi", "melody": "mixroom.pluck"}
LAYOUTS = {
    "vlog": [("intro", "chords pad"), ("verse", "chords pad bass drums melody"), ("bridge", "chords pad bass drums"),
             ("outro", "chords pad")],
    "sparse": [("intro", "chords pad"), ("verse", "chords pad melody"), ("outro", "chords pad")],
    "arc": [("intro", "chords"), ("verse", "chords pad melody"), ("chorus", "chords pad bass melody"),
            ("outro", "chords pad")],
    "club": [("intro", "chords drums"), ("drop", "chords drums bass melody"), ("breakdown", "chords pad"),
             ("chorus", "chords pad drums bass")],
    "loop": [("loop", "chords bass drums melody"), ("loop", "chords bass drums melody")],
    "beat": [("intro", "chords melody"), ("verse", "chords bass drums melody"), ("outro", "chords bass drums")],
}
NEW_TARGET = {"continue": "melody", "add_bass": "bass", "add_drums": "drums", "add_pad": "pad", "add_chords": "chords"}
EDIT_TARGET = {"edit_bass": "bass", "edit_drums": "drums"}


@dataclass(frozen=True)
class Case:
    id: str
    split: str
    category: str
    title: str
    prompt: str
    fixture: str
    layout: str
    scope: str
    tempo: float
    key: str
    scale: str
    meter: list[int]
    section_bars: list[int]
    duration_seconds: list[float]
    seed: int

    @property
    def project(self) -> dict[str, Any]:
        return {"tempo_bpm": self.tempo, "key": self.key, "scale": self.scale,
                "meter": dict(zip(("numerator", "denominator"), self.meter, strict=True))}

    @property
    def bar(self) -> float:
        return beats_per_bar(self.project["meter"])

    @property
    def genre(self) -> str:
        return {"background": "ambient", "cinematic": "ambient", "electronic": "house", "chill": "lofi",
                "existing": "lofi"}[self.category]


def load_corpus() -> tuple[str, dict[str, Any], list[Case]]:
    data = json.loads(CORPUS.read_text())
    cases = [Case(**value) for value in data["cases"]]
    if len(cases) < 50 or len({item.id for item in cases}) != len(cases):
        raise ValueError("The quality corpus requires at least 50 distinct case IDs.")
    for case in cases:
        if case.layout not in LAYOUTS | NEW_TARGET | EDIT_TARGET or case.split not in {"development", "held_out"}:
            raise ValueError(f"Unknown layout or split for {case.id}.")
        expected = (sum(case.section_bars) + (8 if case.layout == "continue" else 0)) * case.bar * 60 / case.tempo
        low, high = case.duration_seconds
        if not low <= expected <= high or any(not 1 <= bars <= 16 for bars in case.section_bars):
            raise ValueError(f"The required duration or section lengths are inconsistent for {case.id}.")
    return data["version"], data["defaults"], cases


def build_plan(case: Case) -> dict[str, Any]:
    if case.layout in NEW_TARGET:
        outlines = [("verse", NEW_TARGET[case.layout])]
    elif case.layout == "vlog" and len(case.section_bars) == 3:
        outlines = [LAYOUTS["vlog"][index] for index in (0, 1, 3)]
    else:
        outlines = LAYOUTS[case.layout]
    use = "background" if case.category == "background" else (
        "loop" if case.layout == "loop" else "accompaniment" if case.scope == "add_only" else "featured")
    start = 9 if case.layout == "continue" else 1
    sections = []
    for index, ((function, roles), bars) in enumerate(zip(outlines, case.section_bars, strict=True)):
        energy = {"intro": .25, "verse": .55, "chorus": .8, "drop": .9, "outro": .25, "loop": .65,
                  "breakdown": .3, "bridge": .7}[function]
        parts = [{"role": role, "row_name": role.title(), "instrument_hint": PALETTE[role],
                  "density": "med" if role in {"chords", "drums"} or case.category == "electronic" else "low"}
                 for role in roles.split()]
        sections.append({"name": f"{function.title()} {index + 1}", "function": function, "start_bar": start,
                         "length_bars": bars, "energy": energy, "parts": parts, "harmony": default_harmony(case.project)})
        start += bars
    return {"title": case.title, "project": case.project, "style_tags": [case.genre], "sections": sections,
            "blueprint": {"objective": case.prompt, "intended_use": use, "theme": "Keep the main idea recognizable",
                          "phrase_bars": 4, "constraints": [case.scope]}}


def editor_fixture(case: Case) -> FakeDaw:
    project = Project(project_id=case.id, tempo_bpm=case.tempo, key_tonic=case.key, key_mode=case.scale,
                      meter_numerator=case.meter[0], meter_denominator=case.meter[1])
    if case.fixture != "empty":
        spans = harmony_spans(default_harmony(case.project), 8 * case.bar)
        roles = [("reference", "melody")]
        if role := EDIT_TARGET.get(case.layout):
            roles.append(("target", role))
        if case.fixture == "dense_melody":
            roles.append(("reference-keys", "chords"))
        for clip_id, role in roles:
            row = Row(project.new_row_id(), clip_id, "midi", PALETTE[role], role_override=role)
            project.rows[row.row_id] = row
            project.row_order.append(row.row_id)
            notes = []
            for start, end, chord in spans:
                pcs = chord_classes(chord, case.key, case.scale)
                pitches = [36, 42] if role == "drums" else voice(pcs, 2 if role == "bass" else 4, "close",
                                                              [(24, 56)] if role == "bass" else [(48, 84)], [])
                chosen = pitches if role in {"chords", "drums"} else pitches[:1]
                notes.extend(MidiNote(pitch, start, min(end - start, .25 if role == "drums" else 1.), .65) for pitch in chosen)
            project.clips[clip_id] = Clip(clip_id, row.row_id, "midi", 0., 8 * case.bar, clip_id,
                                         instrument_id=row.instrument_id, notes=notes)
    return FakeDaw(project, extra_commands=("project.set_key", "project.set_time_signature"))
