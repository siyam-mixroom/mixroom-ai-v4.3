"""Deterministic composition and source-preserving transformations."""
from __future__ import annotations

import time
from itertools import pairwise
from typing import Any

from ..graphs.common import stable_id
from .brief import ROLES
from .context import brief_length, default_harmony, harmonize_motif, harmony_spans
from .library import curated_patterns
from .models import Candidate, Finding, MidiNote, MidiTrack
from .motifs import transform
from .patterns import genre_of
from .performance import humanize
from .providers import ProviderCapabilities, ProviderError
from .render import drum_lane_pitches
from .source import parse_notes
from .theory import beats_per_bar, chord_classes, meter_pulses, midi_pitch
from .voice_leading import pitch_ranges, voice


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
        genre = genre_of(brief.get("style_tags") or [])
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
            notes = _drums(brief, instrument, length, bar, genre, seed)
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
            notes = _pitched(brief, timeline, instrument, role, genre, seed)
        if brief.get("performance") or editing == "humanize":
            controls = brief.get("performance") or {"humanize": .3, "velocity_curve": "accent_downbeats"}
            factor = {"soft": .78, "hard": 1.16}.get(controls.get("velocity") or "", 1.)
            if factor != 1.:
                notes = [note.model_copy(update={"velocity": min(1., note.velocity * factor)}) for note in notes]
            notes = humanize(notes, length=length, beat_seconds=60 / project["tempo_bpm"], bar_beats=bar, seed=seed,
                             controls=controls, percussion=role == "drums")
        return Candidate(candidate_id=stable_id(brief["brief_id"], f"rules:{seed}"), provider="rules", provider_revision="3",
                         seed=seed, project_revision=brief["project_digest"], context_ref=brief["brief_id"],
                         tracks=[MidiTrack(track_id=source["clip_id"] if source else f"generated:{role}", role=role,
                                           instrument_id=instrument_id, percussion=role == "drums", length_beats=length,
                                           project_start_beat=target["start_beat"], section=(brief.get("section") or {}).get("name"), notes=notes)],
                         tempo_events=[(0, project["tempo_bpm"])], meter_events=[(0, project["meter"]["numerator"], project["meter"]["denominator"])],
                         findings=findings, generation_seconds=time.monotonic() - started,
                         provenance={"genre": genre} if genre else {})


def _drums(brief: dict[str, Any], instrument: dict[str, Any], length: float, bar: float, genre: str | None,
           seed: int) -> list[MidiNote]:
    kit = drum_lane_pitches(instrument, fallback=True)
    density = brief["density"]
    meter = brief["project"]["meter"]
    pulses = meter_pulses(meter)
    library = next((part for part in curated_patterns() if part.role == "drums" and genre in part.genres), None)
    if library and meter == {"numerator": 4, "denominator": 4}:
        lanes = library.notation["drums"]["lanes"].copy()
        if genre == "rock":
            lanes.update(kick="x.......x.x.....", hat_closed="x.x.x.x.x.x.x...", hat_open="..............x.")
        if genre == "house" and "clap" not in kit:
            lanes["snare"] = lanes.pop("clap")
        hits = [(lane, index / 16, .85 if lane == "kick" else .74 if lane in {"snare", "clap"} else .5 + (index % 4 == 0) * .15)
                for lane, pattern in lanes.items() for index, mark in enumerate(pattern) if mark != "."]
        if density == "low":
            hits = [hit for hit in hits if not hit[0].startswith("hat")][:6]
    else:
        hits = [("kick" if index % 2 == 0 else "snare", beat / bar, .84 - (index % 2) * .08)
                for index, beat in enumerate(pulses)]
        if density != "low":
            hits += [("hat_closed", (left + (right - left) * offset) / bar, velocity)
                     for left, right in pairwise((*pulses, bar)) for offset, velocity in ((0., .65), (.5, .54))]
    notes = []
    energy = brief.get("energy", .5)
    function = (brief.get("section") or {}).get("function")
    swing = (brief.get("performance") or {}).get("swing", .35 if genre == "lofi" else 0.)
    syncopation = (brief.get("groove") or {}).get("syncopation", energy)
    locked = genre == "house" and function not in {"breakdown", "outro"}
    for index in range(int(length / bar + .999)):
        pattern = hits.copy()
        if not locked and (index + 1) % 4 == 0 and density != "low":
            final_pulse = pulses[-1] / bar
            fill = final_pulse + (1 - final_pulse) * (.75 if seed % 2 else .5)
            pattern.append(("tom_lo" if genre == "rock" and "tom_lo" in kit else "snare", fill, .42 + energy * .25))
        if not locked and density == "high" and syncopation > .5 and index % 2:
            pattern.append(("kick", .6875 if seed % 2 else .5625, .64))
        if density == "med" and len(pattern) > 12:
            anchors = [hit for hit in pattern if not hit[0].startswith("hat")]
            hats = [hit for hit in pattern if hit[0].startswith("hat")]
            # Retain the backbeat and give the available slots an even hat pattern.
            available = max(0, 12 - len(anchors))
            pattern = anchors + [hats[index * len(hats) // available] for index in range(available)]
        seen = set()
        for lane, offset, velocity in pattern:
            start = (index + offset) * bar
            if lane.startswith("hat") and round(offset * 16) % 2:
                start += swing * bar / 32
            duration = min(.16, length - start)
            if lane in kit and duration > 0:
                key = (kit[lane], start)
                if key in seen:
                    continue
                seen.add(key)
                gain = .91 + .18 * energy - (.08 if function in {"intro", "outro", "breakdown"} else 0)
                notes.append(MidiNote(pitch=key[0], start_beat=start, length_beats=duration, velocity=min(1., velocity * gain)))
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
             role: str, genre: str | None, seed: int) -> list[MidiNote]:
    project = brief["project"]
    notes = []
    previous: list[int] = []
    ranges = pitch_ranges(instrument)
    drums = [part for part in (brief.get("musical_context") or {}).get("parts") or []
             if part.get("role") == "drums" and not part.get("reference_only")]
    groove_sources = [part for part in drums if "lock_to_groove" in (part.get("requested_relations") or [])]
    kicks = sorted({beat for part in groove_sources or drums for beat in part.get("kick_onsets") or []})
    direction = brief.get("song_direction") or {}
    background = direction.get("intended_use") == "background"
    bar = beats_per_bar(project["meter"])
    boundaries = []
    cursor = 0.
    for phrase in direction.get("phrases", []):
        cursor += phrase["bars"] * bar
        boundaries.append((cursor, phrase["function"]))
    for index, (start, end, symbol) in enumerate(timeline):
        classes = chord_classes(symbol, project["key"], project["scale"])
        span = end - start
        function = next((name for edge, name in boundaries if start < edge), "")
        if role in {"chords", "pad"}:
            shape = "pad" if role == "pad" else "spread" if genre in {"rnb", "lofi", "rock"} else "close"
            octave = (5 if role == "pad" else 4) if background else 4
            previous = voice(classes, octave, shape, ranges, previous, force_bass="/" in symbol)
            if background:
                # Keep the same harmony but use different attack timing and articulation.
                onset, gate, level = (.12, .82, .54) if role == "pad" else (0., .48, .68)
                notes.extend(MidiNote(pitch=pitch, start_beat=start + span * onset, length_beats=span * gate, velocity=level)
                             for pitch in previous)
                continue
            offsets = (0., .625) if role == "chords" and genre in {"rnb", "hip_hop"} and brief["density"] == "high" else (0.,)
            notes.extend(MidiNote(pitch=pitch, start_beat=start + span * offset,
                                  length_beats=span * (.90 if len(offsets) == 1 else .33), velocity=.66 if role == "pad" else .75)
                         for offset in offsets for pitch in previous)
            continue
        elif role == "bass":
            accents = [beat for beat in kicks if start <= beat < end]
            offsets = {"house": (.125, .375, .625, .875), "rock": (0., .5), "rnb": (0., .625),
                       "hip_hop": (0., .375, .75), "pop": (0., .5, .75)}.get(genre or "", (0., .75))
            starts = accents or [start + span * offset for offset in offsets]
            starts = starts[:1 if brief["density"] == "low" or span < 2 else 4]
            hits = [(classes[0] if index == 0 or genre == "house" else classes[-1], beat,
                     (next_beat - beat) * (.7 if genre == "rock" else .86), .85 if index == 0 else .69)
                    for index, (beat, next_beat) in enumerate(pairwise([*starts, end]))]
        else:
            tones = (classes[0], classes[(seed + index) % len(classes)], classes[-1])
            offsets = (0., .5, .75) if brief["density"] != "low" else (0., .67)
            if background:
                if role == "arp" and (index % 2 == 1 or function in {"rest", "cadence"}):
                    continue
                if function == "rest" and index % 2:
                    continue
                offsets = (.25,) if function in {"cadence", "variation"} else (.0, .45) if function in {"theme", "repeat"} else (.5, .75)
            hits = [(tones[i], start + span * offset, span * (.16 if i else .4), .78 - i * .07)
                    for i, offset in enumerate(offsets)]
        for pc, onset, duration, velocity in hits:
            pitch = _pitch(pc, 2 if role == "bass" else 4 if role in {"pad", "chords"} else 5, instrument)
            notes.append(MidiNote(pitch=pitch, start_beat=onset, length_beats=duration, velocity=velocity))
    return notes


def vary(notes: list[MidiNote], *, length: float, bar: float, seed: int, percussion: bool = False, variation_start: float | None = None) -> list[MidiNote]:
    """Keep the motif and local pitches. Vary the last bar's rhythm and articulation."""
    direction = 1 if seed % 2 else -1
    onset = max(0., length - bar) if variation_start is None else variation_start
    return [note.model_copy(update={
        "length_beats": min(length - note.start_beat, note.length_beats * (.85 if direction > 0 else 1.08)),
        "velocity": min(1., max(.01, note.velocity + direction * (.05 if percussion else .09))),
    }) if note.start_beat >= onset and index % 2 == 0 else note
        for index, note in enumerate(notes)]
