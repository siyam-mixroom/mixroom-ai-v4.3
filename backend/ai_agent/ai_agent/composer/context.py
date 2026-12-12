"""Bounded project facts and shared beat-based musical context."""
from __future__ import annotations

import math
import time
from collections import Counter
from itertools import pairwise
from typing import Any

from .models import MidiNote, contract_problems
from .source import IncompleteSource, NoteReader, reference_window, source_notes
from .theory import beats_per_bar, chord_classes, degree_class

MAX_CONTEXT_CLIPS = 3
SONG_CONTEXT_EVENTS = 2048
SONG_PART_EVENTS = 512
_NAMES = ("C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B")
_TRIADS = {"": (0, 4, 7), "m": (0, 3, 7), "dim": (0, 3, 6), "aug": (0, 4, 8)}
_VOICINGS = {
    **_TRIADS, "7": (0, 4, 7, 10), "maj7": (0, 4, 7, 11),
    "m7": (0, 3, 7, 10), "m7b5": (0, 3, 6, 10), "dim7": (0, 3, 6, 9),
}


def brief_length(brief: dict[str, Any]) -> float:
    return (brief.get("source") or {}).get("length_beats") or brief["target"]["length_bars"] * beats_per_bar(brief["project"]["meter"])


def default_harmony(project: dict[str, Any]) -> dict[str, Any]:
    mode = project["scale"]
    degrees = (1, 6, 3, 7) if "minor" in mode else (1, 6, 4, 5)
    pcs = [degree_class(degree, "", project["key"], mode) for degree in range(1, 8)]
    steps = [_NAMES[pcs[degree - 1]] + _triad_suffix(pcs, degree) for degree in degrees]
    return {"harmonic_rhythm_beats": beats_per_bar(project["meter"]), "progression": [{"chord": chord} for chord in steps]}


def _triad_suffix(pcs: list[int], degree: int) -> str:
    root, third, fifth = [pcs[(degree - 1 + offset) % 7] for offset in (0, 2, 4)]
    shape = (0, (third - root) % 12, (fifth - root) % 12)
    return next((suffix for suffix, intervals in _TRIADS.items() if intervals == shape), "m" if shape[1] == 3 else "")


def harmonize_motif(brief: dict[str, Any], *, alternate: bool) -> list[tuple[float, float, str]]:
    project = brief["project"]
    bar = beats_per_bar(project["meter"])
    length = brief_length(brief)
    context = brief.get("musical_context") or {}
    motif = [note for part in context.get("parts") or [] if part.get("role") not in {"bass", "drums", "chords", "pad"}
             for note in part.get("motif") or []]
    root, scale = project["key"], project["scale"]
    pcs = [degree_class(degree, "", root, scale) for degree in range(1, 8)]
    chords = [_NAMES[pcs[degree - 1]] + _triad_suffix(pcs, degree) for degree in (1, 4, 5, 6, 2, 3, 7)]
    classes = {symbol: set(chord_classes(symbol, root, scale)) for symbol in chords}
    spans = []
    for index in range(brief["target"]["length_bars"]):
        start = index * bar
        end = min(length, start + bar)
        points = [(pitch % 12, 2 if abs(onset - start) < .1 else 1) for pitch, onset, _ in motif if start <= onset < end]
        if not points:
            continue
        existing = next((span["chord"] for span in context.get("harmony_spans") or []
                         if span["start_beat"] <= start < span["end_beat"]), None)
        existing_classes = set(chord_classes(existing, root, scale)) if existing else set()
        ranked = sorted(chords, key=lambda chord: (
            -sum(weight for pc, weight in points if pc in classes[chord]),
            alternate and classes[chord] == existing_classes,
            chords.index(chord),
        ))
        if any(pc in classes[ranked[0]] for pc, _ in points):
            spans.append((start, end, ranked[0]))
    return spans


def harmony_problem(harmony: dict[str, Any], project: dict[str, Any]) -> str | None:
    problems = contract_problems("Harmony", harmony)
    if problems:
        return problems[0]
    try:
        default = harmony["harmonic_rhythm_beats"]
        for duration in [default, *(item.get("duration_beats", default) for item in harmony["progression"])]:
            if not math.isfinite(duration) or not 1 / 16 <= duration <= 256:
                return "Chord durations must be between 1/16 and 256 quarter-note beats."
        for item in harmony["progression"]:
            chord_classes(item["chord"], project["key"], project["scale"])
    except ValueError as exc:
        return str(exc)
    return None


def bound_midi_references(selection: dict[str, Any], project_id: str,
                         snapshot: dict[str, Any]) -> list[dict[str, Any]]:
    """Validate the submitted reference scope against the exact DAW revision."""
    expiry = selection.get("reference_expires_at_ms")
    now = int(time.time() * 1000)
    if type(expiry) is not int or not now < expiry <= now + 16 * 60_000:
        raise ValueError("The attached MIDI references expired.")
    if not snapshot.get("state_digest") or snapshot["state_digest"] != selection.get("reference_revision"):
        raise ValueError("The project changed after attaching MIDI references.")
    clips = {clip["clip_id"]: clip for clip in snapshot.get("clips") or []}
    references = selection["references"]
    if len({reference["clip_id"] for reference in references}) != len(references):
        raise ValueError("Attach distinct MIDI clips.")
    for reference in references:
        clip = clips.get(reference["clip_id"], {})
        start, length = clip.get("start_beat"), clip.get("length_beats")
        left, right = (reference["range"][field] for field in ("start_beat", "end_beat"))
        if (reference["project_id"] != project_id or reference.get("read_only") is not True
                or clip.get("kind") != "midi" or not clip.get("note_count")
                or not isinstance(start, (int, float)) or not isinstance(length, (int, float))
                or not start - .008 <= left < right <= start + length + .008):
            raise ValueError("An attached MIDI reference is no longer available in this project.")
    return references


def resolve_references(brief: dict[str, Any], args: dict[str, Any], snapshot: dict[str, Any]) -> list[dict[str, Any]]:
    rows = {row["row_id"]: row for row in snapshot.get("rows") or [] if row.get("row_id") is not None}
    clips = {clip["clip_id"]: clip for clip in snapshot.get("clips") or [] if clip.get("clip_id")}
    relationships = [{"target": item["target"], "relation": item["relation"]} for item in brief.get("relationships") or []]
    relationships.extend({"target": {"clip_id": ref}, "relation": "complement"} for ref in args.get("reference_clip_ids") or [])
    selected = args.get("selected_reference")
    if selected is not None:
        selection = snapshot.get("selection") or {}
        clip_ids, row_ids = selection.get("clip_ids") or [], selection.get("row_ids") or []
        target = {"clip_id": clip_ids[0]} if clip_ids else {"row_id": row_ids[0]} if row_ids else {}
        if not target:
            raise ValueError("Select a MIDI clip or row first.")
        item = {"target": target, "relation": selected}
        if problems := contract_problems("Relationship", item):
            raise ValueError(problems[0])
        relationships.append(item)
    unique = []
    for item in relationships:
        target = item["target"]
        clip_id = target.get("clip_id")
        if clip_id is not None:
            if clips.get(clip_id, {}).get("kind") != "midi":
                raise ValueError(f"Clip {clip_id} is unavailable as a MIDI reference.")
        elif rows.get(target["row_id"], {}).get("kind") != "midi":
            raise ValueError(f"Row {target['row_id']} is unavailable as a MIDI reference.")
        if item not in unique:
            unique.append(item)
    if len(unique) > 8:
        raise ValueError("Use at most eight musical relationships.")
    return unique


def harmony_spans(harmony: dict[str, Any], length: float, *, repeat: bool = True) -> list[tuple[float, float, str]]:
    """Spans are clip-local quarter-note beats. Repeating plans cycle at the last end."""
    spans = []
    at = 0.0
    progression = harmony["progression"]
    # Bound both the search and plan size even for tiny adversarial durations.
    while at < length - 1e-6 and len(spans) < 256:
        for item in progression:
            end = min(length, at + item.get("duration_beats", harmony["harmonic_rhythm_beats"]))
            if end <= at:
                raise ValueError("the harmony contains an invalid duration")
            spans.append((at, end, item["chord"]))
            at = end
            if at >= length - 1e-6 or len(spans) == 256:
                break
        if not repeat:
            break
    return spans


def describe_part(notes: list[MidiNote], *, role: str | None, start_beat: float, length_beats: float,
                  project_window: tuple[float, float], clip_id: str | None = None,
                  kick_pitches: frozenset[int] = frozenset({35, 36}), detailed: bool = False,
                  exact_events: bool = False, instrument_id: str | None = None) -> dict[str, Any]:
    left, right = project_window
    overlapping = sorted((note for note in notes if start_beat + note.end_beat > left
                          and start_beat + note.start_beat < right), key=lambda note: (note.start_beat, note.pitch))
    pitch_counts = Counter(note.pitch % 12 for note in overlapping)
    detail = {}
    if detailed:
        from .section_evaluation import occupancy

        grid = occupancy(overlapping, start_beat, project_window)
        cells = grid["pitches"]
        width = max(1, math.ceil(len(cells) / 8))
        windows = []
        for index in range(0, len(cells), width):
            bucket = cells[index:index + width]
            pitches = [pitch for cell in bucket for pitch in cell]
            windows.append({"from_beat": round(index * grid["step"], 2),
                            "activity": round(sum(bool(cell) for cell in bucket) / len(bucket), 2),
                            "attacks": sum(index <= cell < index + width for cell in grid["attacks"]),
                            "register": [min(pitches), max(pitches)] if pitches else []})
        detail = {"activity_windows": windows, "occupancy": grid}
    if exact_events:
        detail.update(instrument_id=instrument_id, note_events=[note.model_dump() for note in overlapping[:SONG_PART_EVENTS]],
                      note_events_truncated=len(overlapping) > SONG_PART_EVENTS,
                      event_window_beats=[left, right])
    return {
        **detail,
        "clip_id": clip_id, "role": role, "start_beat": start_beat, "length_beats": length_beats,
        "note_count": len(overlapping), "register": [min(note.pitch for note in overlapping), max(note.pitch for note in overlapping)] if overlapping else [],
        "pitch_classes": sorted(pitch_counts, key=lambda pitch: (-pitch_counts[pitch], pitch))[:8],
        "onsets": sorted({round(start_beat + note.start_beat - left, 4) for note in overlapping if start_beat + note.start_beat >= left})[:16],
        "kick_onsets": sorted({round(start_beat + note.start_beat - left, 4) for note in overlapping
                               if role == "drums" and note.pitch in kick_pitches and start_beat + note.start_beat >= left})[:32],
        "motif": [[note.pitch, round(start_beat + note.start_beat - left, 4), note.length_beats] for note in overlapping[:8]],
    }


def _existing_harmony(notes: list[MidiNote], offset: float, length: float) -> list[tuple[float, float, str]]:
    notes = [note for note in notes if note.end_beat + offset > 0 and note.start_beat + offset < length]
    edges = sorted({0., length, *(max(0., note.start_beat + offset) for note in notes),
                    *(min(length, note.end_beat + offset) for note in notes)})
    spans = []
    for at, end in pairwise(edges):
        if end - at < .12:
            continue
        mid = (at + end) / 2 - offset
        held = [note.pitch for note in notes if note.start_beat <= mid < note.end_beat]
        pcs = {pitch % 12 for pitch in held}
        if len(pcs) not in (3, 4):
            continue
        matches = [(root, suffix) for root in sorted(pcs) for suffix, intervals in _VOICINGS.items()
                   if {(root + step) % 12 for step in intervals} == pcs]
        if len(matches) != 1:
            continue
        root, suffix = matches[0]
        bass = min(held) % 12
        inversion = f"/{_NAMES[bass]}" if bass != root else ""
        symbol = f"{_NAMES[root]}{suffix}{inversion}"
        if spans and spans[-1][1] == at and spans[-1][2] == symbol:
            spans[-1] = (spans[-1][0], end, symbol)
        else:
            spans.append((at, end, symbol))
        if len(spans) >= 32:
            break
    return spans


async def build_context(brief: dict[str, Any], snapshot: dict[str, Any], read_notes: NoteReader | None,
                        staged: list[dict[str, Any]] | None = None, *, include_note_events: bool = False,
                        production_context: bool = False, read_window=None) -> dict[str, Any]:
    left = brief["target"]["start_beat"]
    length = brief_length(brief)
    right = left + length
    source_id = (brief.get("source") or {}).get("clip_id")
    rows = {row.get("row_id"): row for row in snapshot.get("rows") or [] if isinstance(row, dict)}
    relationships = list(brief.get("relationships") or [])
    clips = [clip for clip in snapshot.get("clips") or [] if isinstance(clip, dict) and clip.get("kind") == "midi"
             and clip.get("clip_id") and clip["clip_id"] != source_id and isinstance(clip.get("start_beat"), (int, float))
             and isinstance(clip.get("length_beats"), (int, float)) and clip["length_beats"] > 0]

    def overlaps(clip: dict[str, Any]) -> bool:
        return clip["start_beat"] < right and clip["start_beat"] + clip["length_beats"] > left

    def related(clip: dict[str, Any], item: dict[str, Any]) -> bool:
        target = item["target"]
        return (target.get("clip_id") == clip["clip_id"] or
                ("row_id" in target and target["row_id"] == clip.get("row_id")))

    selection = snapshot.get("selection") or {}
    bindings = {reference["clip_id"]: reference for reference in selection.get("references") or []}

    def clip_role(clip: dict[str, Any]) -> str | None:
        row = rows.get(clip.get("row_id"), {})
        binding_role = bindings.get(clip["clip_id"], {}).get("role")
        role = str(binding_role if binding_role not in (None, "unspecified") else
                   row.get("musical_role") or row.get("role") or "").lower()
        if role in {"kick", "snare", "hat", "hats", "percussion"} or "drum_kit" in str(row.get("instrument_id")):
            return "drums"
        return role or None

    selected_ids = selection.get("clip_ids") or []
    target_row = (brief["target"].get("destination") or {}).get("row_id")

    def precedes_on_target(clip: dict[str, Any]) -> bool:
        return (include_note_events and target_row is not None and clip.get("row_id") == target_row
                and 0 <= left - (clip["start_beat"] + clip["length_beats"]) <= length)

    candidates = [clip for clip in clips if overlaps(clip) or clip["clip_id"] in selected_ids
                  or any(related(clip, item) for item in relationships) or precedes_on_target(clip)]
    candidates.sort(key=lambda clip: (
        not any(related(clip, item) for item in relationships), clip["clip_id"] not in selected_ids,
        not overlaps(clip), clip_role(clip) not in {"chords", "pad", "drums", "bass"},
        abs(clip["start_beat"] - left), str(clip["clip_id"])))
    parts = list(staged or []) if production_context else list(staged or [])[:8]
    unavailable = 0
    observed = []
    observed_confidence = 0
    measured: list[dict[str, Any]] = []
    explicit_harmony_ref = any(item["relation"] == "follow_harmony" for item in relationships)
    requested = list(relationships)
    required = {clip["clip_id"] for clip in candidates for item in requested if related(clip, item)
                and ("clip_id" in item["target"] or overlaps(clip))}
    requested_count = max(len(required), len(requested)) if include_note_events else len(requested)
    read_limit = max(MAX_CONTEXT_CLIPS, min(8, requested_count))
    for clip in candidates[:read_limit]:
        try:
            explicit = any(related(clip, item) for item in requested)
            if explicit and include_note_events:
                origin = clip["start_beat"]
                first, last = (max(0., left - origin), min(clip["length_beats"], right - origin)) if overlaps(clip) else (0., min(clip["length_beats"], length))
                notes = await reference_window(clip, first, last, read_window, read_notes, snapshot.get("state_digest"))
            else:
                notes = await source_notes(clip, read_notes)
        except IncompleteSource:
            unavailable += 1
            continue
        role = clip_role(clip)
        reference_only = not overlaps(clip)
        origin = clip["start_beat"]
        relations = [item["relation"] for item in requested if related(clip, item)]
        reference_end = origin + (clip["length_beats"] if production_context and relations else min(length, clip["length_beats"]))
        window = (origin, reference_end) if reference_only else (left, right)
        if binding := bindings.get(clip["clip_id"]):
            span = binding["range"]
            window = (span["start_beat"], span["end_beat"])
            notes = [note.model_copy(update={"start_beat": max(note.start_beat, window[0] - origin),
                                            "length_beats": min(note.end_beat, window[1] - origin)
                                            - max(note.start_beat, window[0] - origin)})
                     for note in notes if note.start_beat + origin < window[1] and note.end_beat + origin > window[0]]
            if not notes:
                unavailable += 1
                continue
        part = describe_part(notes, role=role, start_beat=origin, length_beats=clip["length_beats"],
                             project_window=window, clip_id=clip["clip_id"], detailed=bool(brief.get("song_direction")),
                             exact_events=production_context, instrument_id=rows.get(clip.get("row_id"), {}).get("instrument_id"))
        part["reference_only"] = reference_only
        part["requested_relations"] = relations
        if production_context and relations:
            part["required_reference"] = f"clip {clip['clip_id']}"
        if include_note_events and not production_context:
            # Keep the original clip-relative timing, including held notes. For an
            # extension, the most recent notes are the relevant end of the phrase.
            ordered = sorted(notes, key=lambda note: (note.start_beat, note.pitch))
            if not reference_only:
                ordered = [note for note in ordered if note.end_beat + origin > left and note.start_beat + origin < right]
            limit = 256
            part["note_events"] = [note.model_dump() for note in
                                   (ordered[-limit:] if precedes_on_target(clip) else ordered[:limit])]
            part["note_events_truncated"] = len(ordered) > limit
        measured.append(clip)
        if production_context or len(parts) < 8:
            parts.append(part)
        harmonic_reference = any(item["relation"] == "follow_harmony" and related(clip, item) for item in requested)
        confidence = 3 if harmonic_reference else 2 if role in {"chords", "pad"} else 1
        if (not reference_only and role not in {"drums", "bass"} and (harmonic_reference or not explicit_harmony_ref)
                and confidence > observed_confidence):
            detected = _existing_harmony(notes, origin - left, length)
            if detected:
                observed, observed_confidence = detected, confidence
        if len(relationships) < 8:
            relationships.append({"target": {"clip_id": clip["clip_id"]}, "relation": "lock_to_groove" if role == "drums" else "complement"})
    harmony = brief.get("harmony")
    spans = harmony_spans(harmony, length) if harmony else observed
    omitted = 0
    incomplete_required: list[str] = []
    if production_context:
        parts, omitted, incomplete_required = _bound_song_parts(parts)
    if include_note_events:
        included = {part.get("clip_id") for part in parts}
        incomplete_required.extend(f"clip {clip_id}" for clip_id in sorted(required - included))
    bounded = unavailable or len(candidates) > read_limit or any(part.get("note_events_truncated") for part in parts)
    return {
        "coverage": "bounded" if bounded or omitted or incomplete_required else "complete",
        "overlapping_clips": sum(overlaps(clip) for clip in clips), "unavailable_clips": unavailable,
        "measured_clips": len(measured),
        "missing_references": [str(next(iter(item["target"].values()))) for item in requested
                               if not any(related(clip, item) for clip in measured)],
        "harmony_source": brief.get("harmony_origin", "plan") if harmony else
        "observed_voicings" if any("7" in symbol for _, _, symbol in spans) else "observed_triads" if spans else "unavailable",
        "harmony_coverage": round(sum(end - start for start, end, _ in spans) / length, 4),
        "harmony_spans": [{"start_beat": start, "end_beat": end, "chord": chord} for start, end, chord in spans],
        "parts": parts, "relationships": relationships,
        **({"omitted_note_events": omitted, "incomplete_required_context": incomplete_required,
            "note_event_limit": SONG_CONTEXT_EVENTS} if production_context else {}),
    }


def _bound_song_parts(parts: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], int, list[str]]:
    result = []
    incomplete = []
    remaining = SONG_CONTEXT_EVENTS
    omitted = 0
    for part in sorted(parts, key=lambda item: not item.get("required_reference")):
        events = part["note_events"]
        keep = min(remaining, len(events)) if len(result) < 16 else 0
        lost = part["note_count"] - keep
        remaining -= keep
        omitted += lost
        if lost and part.get("required_reference"):
            incomplete.append(part["required_reference"])
        if keep or (not lost and len(result) < 16):
            result.append({**part, "note_events": events[:keep], "note_events_truncated": bool(lost)})
    return result, omitted, incomplete
