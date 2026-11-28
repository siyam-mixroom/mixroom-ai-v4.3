"""Deterministic composition and source-preserving transformations."""
from __future__ import annotations

import time
from typing import Any

from ..graphs.common import stable_id
from .brief import ROLES
from .context import brief_length, default_harmony, harmonize_motif, harmony_spans
from .models import Candidate, Finding, MidiNote, MidiTrack
from .motifs import transform
from .performance import humanize
from .providers import ProviderCapabilities, ProviderError
from .render import drum_lane_pitches
from .source import parse_notes
from .theory import beats_per_bar, chord_classes, midi_pitch


class RulesProvider:
    def capabilities(self) -> ProviderCapabilities:
        return ProviderCapabilities(roles=ROLES, exact_harmony=True, source_editing=True, max_bars=32)

    async def health(self) -> dict[str, Any]:
        return {"status": "ready"}

    async def generate(self, brief: dict[str, Any], manifest: dict[str, Any], *, time_budget: float) -> Candidate:
        started = time.monotonic()
        role = brief["role"]
        project, target = brief["project"], brief["target"]
        source = brief.get("source")
        length = brief_length(brief)
        bar = beats_per_bar(project["meter"])
        seed = brief.get("seed") or 0
        instrument_id = (brief.get("constraints") or {}).get("instrument_id")
        instrument = next((item for item in manifest.get("instruments") or [] if item.get("instrument_id") == instrument_id), None)
        if instrument is None:
            raise ProviderError("instrument_unavailable", "Rules composition needs an available instrument matching the target role.")
        editing = brief.get("operation")
        findings = []
        if editing in {"harmonize", "reharmonize"} and role not in {"chords", "pad"}:
            raise ProviderError("unsupported", "Harmonization needs a chord or pad target.")
        if source and editing not in {"humanize", "variation"}:
            raise ProviderError("unsupported", "Rules editing supports humanization and bounded variation of complete source clips.")
        if editing in {"humanize", "variation"} and not source:
            raise ProviderError("incomplete_source", "That transformation needs a source clip.")
        if source:
            notes = parse_notes(source["notes"], length)
            if editing == "variation":
                kind = brief.get("variation_kind")
                if kind:
                    if role == "drums" and kind in {"chromatic", "diatonic", "register", "ornament", "cadence"}:
                        raise ProviderError("unsupported", "Pitch-changing motif transformations require a pitched source.")
                    notes = transform(notes, kind, project, length, brief.get("variation_amount"))
                else:
                    notes = vary(notes, length=length, bar=bar, seed=seed, percussion=role == "drums")
        elif role == "drums":
            notes = _drums(instrument, length, bar, brief["density"], seed)
        else:
            spans = (brief.get("musical_context") or {}).get("harmony_spans")
            if editing in {"harmonize", "reharmonize"}:
                timeline = harmonize_motif(brief, alternate=editing == "reharmonize")
                if not timeline:
                    raise ProviderError("unsupported", "Harmonization needs an overlapping pitched motif and a chord or pad target.")
                findings.append(Finding(code="motif_harmonization", severity="info", confidence="heuristic",
                                        message=f"Generated harmony for {len(timeline)} bars with observed melody onsets. Unmeasured bars are left silent."))
            elif spans:
                timeline = [(span["start_beat"], span["end_beat"], span["chord"]) for span in spans]
            else:
                timeline = harmony_spans(brief.get("harmony") or default_harmony(project), length)
            notes = _pitched(brief, timeline, instrument, role, seed)
        if editing != "variation" and (brief.get("performance") or editing == "humanize"):
            notes = humanize(notes, length=length, beat_seconds=60 / project["tempo_bpm"], bar_beats=bar, seed=seed,
                             controls=brief.get("performance") or {"humanize": .3, "velocity_curve": "accent_downbeats"}, percussion=role == "drums")
        return Candidate(candidate_id=stable_id(brief["brief_id"], f"rules:{seed}"), provider="rules", provider_revision="2",
                         seed=seed, project_revision=brief["project_digest"], context_ref=brief["brief_id"],
                         tracks=[MidiTrack(track_id=source["clip_id"] if source else f"generated:{role}", role=role,
                                           instrument_id=instrument_id, percussion=role == "drums", length_beats=length,
                                           project_start_beat=target["start_beat"], section=(brief.get("section") or {}).get("name"), notes=notes)],
                         tempo_events=[(0, project["tempo_bpm"])], meter_events=[(0, project["meter"]["numerator"], project["meter"]["denominator"])],
                         findings=findings, generation_seconds=time.monotonic() - started)


def _drums(instrument: dict[str, Any], length: float, bar: float, density: str, seed: int) -> list[MidiNote]:
    kit = drum_lane_pitches(instrument, fallback=True)
    hits = [("kick", 0., .89), ("snare", .25, .76), ("kick", .5, .86), ("snare", .75, .82)]
    if density != "low":
        hits += [("hat_closed", offset / 8, .56 if offset % 2 else .68) for offset in range(8)]
    notes = []
    for index in range(int(length / bar + .999)):
        pattern = hits.copy()
        if (index + 1) % 4 == 0 and density != "low":
            pattern.extend([("snare", .875, .43), ("snare", .9375, .62 if seed % 2 else .56)])
        for lane, offset, velocity in pattern:
            start = (index + offset) * bar
            duration = min(.16, length - start)
            if lane in kit and duration > 0:
                notes.append(MidiNote(pitch=kit[lane], start_beat=start, length_beats=duration, velocity=velocity))
    return notes


def _pitch(pc: int, octave: int, instrument: dict[str, Any]) -> int:
    center = midi_pitch(pc, octave)
    ranges = [((item["low"], item["high"]) if isinstance(item, dict) else item)
              for item in instrument.get("playable_pitch_ranges") or [(0, 127)]]
    pitches = [p for p in range(pc, 128, 12) if any(low <= p <= high for low, high in ranges)]
    if not pitches:
        raise ProviderError("instrument_range", f"The instrument cannot play pitch class {pc}.")
    return min(pitches, key=lambda p: (abs(center - p), p))


def _pitched(brief: dict[str, Any], timeline: list[tuple[float, float, str]], instrument: dict[str, Any],
             role: str, seed: int) -> list[MidiNote]:
    project = brief["project"]
    notes = []
    for index, (start, end, symbol) in enumerate(timeline):
        classes = chord_classes(symbol, project["key"], project["scale"])
        span = end - start
        if role in {"chords", "pad"}:
            hits = [(pc, start, span * .91, .66 if role == "pad" else .77) for pc in classes]
        elif role == "bass":
            hits = [(classes[0], start, span * .65, .85)]
            if brief["density"] != "low" and span >= 2:
                hits.append((classes[-1], start + span * .75, span * .17, .67))
        else:
            tones = (classes[0], classes[(seed + index) % len(classes)], classes[-1])
            offsets = (0., .5, .75) if brief["density"] != "low" else (0., .67)
            hits = [(tones[i], start + span * offset, span * (.16 if i else .4), .78 - i * .07)
                    for i, offset in enumerate(offsets)]
        for pc, onset, duration, velocity in hits:
            pitch = _pitch(pc, 2 if role == "bass" else 4 if role in {"pad", "chords"} else 5, instrument)
            notes.append(MidiNote(pitch=pitch, start_beat=onset, length_beats=duration, velocity=velocity))
    return notes


def vary(notes: list[MidiNote], *, length: float, bar: float, seed: int, percussion: bool = False) -> list[MidiNote]:
    """Keep the motif and local pitches. Vary the last bar's rhythm and articulation."""
    direction = 1 if seed % 2 else -1
    return [note.model_copy(update={
        "length_beats": min(length - note.start_beat, note.length_beats * (.85 if direction > 0 else 1.08)),
        "velocity": min(1., max(.01, note.velocity + direction * (.05 if percussion else .09))),
    }) if note.start_beat >= max(0., length - bar) and index % 2 == 0 else note
        for index, note in enumerate(notes)]
