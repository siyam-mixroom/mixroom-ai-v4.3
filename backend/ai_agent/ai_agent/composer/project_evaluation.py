"""Read a bounded, revision-consistent group of existing MIDI clips."""
from __future__ import annotations

import math
from typing import Any

from ..bridge.daw_bridge import DawBridge
from .brief import project_key
from .context import build_context
from .evaluate import arrangement_evidence, evaluate
from .models import Candidate, MidiTrack
from .source import IncompleteSource, source_notes

_MAX_CLIPS = 8


async def evaluate_project_midi(bridge: DawBridge, args: dict[str, Any], selection: Any) -> dict[str, Any]:
    snapshot = await bridge.snapshot("essential")
    revision = snapshot.get("state_digest")
    if not revision:
        return {"ok": False, "error": "missing_revision"}
    scope = args.get("scope")
    clips = [clip for clip in snapshot.get("clips") or [] if clip.get("kind") == "midi"]
    window = None
    if scope == "selected":
        actual = selection if isinstance(selection, dict) else snapshot.get("selection") or {}
        clip_ids = actual.get("clip_ids") or []
        row_ids = actual.get("row_ids") or []
        clips = [clip for clip in clips if clip["clip_id"] in clip_ids or (not clip_ids and clip["row_id"] in row_ids)]
    elif scope == "clip":
        clips = [clip for clip in clips if clip["clip_id"] == args.get("clip_id")]
    elif scope == "track":
        clips = [clip for clip in clips if clip["row_id"] == args.get("row_id")]
    elif scope == "section":
        start, end = args.get("start_beat"), args.get("end_beat")
        if (not isinstance(start, (int, float)) or not isinstance(end, (int, float)) or isinstance(start, bool)
                or isinstance(end, bool) or not math.isfinite(start) or not math.isfinite(end) or not 0 <= start < end):
            return {"ok": False, "error": "invalid_window", "message": "Supply an increasing start and end beat."}
        window = (start, end)
        clips = [clip for clip in clips if clip["start_beat"] < end and clip["start_beat"] + clip["length_beats"] > start]
    elif scope != "arrangement":
        return {"ok": False, "error": "unknown_scope"}
    if not clips:
        return {"ok": False, "error": "no_midi_in_scope"}
    clips.sort(key=lambda clip: (clip["start_beat"], clip["row_id"], clip["clip_id"]))
    project = snapshot.get("project") or {}
    key, scale, known = project_key(project)
    meter = project.get("meter")
    if not isinstance(meter, dict) or not all(isinstance(meter.get(field), int) and meter[field] > 0 for field in ("numerator", "denominator")):
        return {"ok": False, "error": "meter_unavailable"}
    rows = {row["row_id"]: row for row in snapshot.get("rows") or []}
    parts = []
    observed = []
    unavailable = []

    async def read_notes(clip_id: str) -> Any:
        return await bridge.query("clip.notes", {"clip_id": clip_id})

    for clip in clips[:_MAX_CLIPS]:
        try:
            notes = await source_notes(clip, read_notes)
        except IncompleteSource:
            unavailable.append(clip["clip_id"])
            continue
        if window:
            origin = clip["start_beat"]
            left = max(0., window[0] - origin)
            right = min(clip["length_beats"], window[1] - origin)
            notes = [note.model_copy(update={"start_beat": max(left, note.start_beat) - left,
                                            "length_beats": min(right, note.end_beat) - max(left, note.start_beat)})
                     for note in notes if note.end_beat > left and note.start_beat < right]
            clip = {**clip, "start_beat": origin + left, "length_beats": right - left}
        observed.append((clip, notes))
    if (await bridge.snapshot("essential")).get("state_digest") != revision:
        return {"ok": False, "error": "stale_state", "message": "The project changed while reading MIDI."}
    context_clips = [{**other, "midi_notes": [note.model_dump() for note in events], "note_count": len(events), "truncated": False}
                     for other, events in observed]
    for clip, notes in observed:
        row = rows.get(clip["row_id"], {})
        instrument = clip.get("instrument_id") or row.get("instrument_id")
        role = row.get("musical_role") or row.get("role")
        if "drum_kit" in str(instrument) or role in {"kick", "snare", "hat", "hats", "percussion"}:
            role = "drums"
        length = clip["length_beats"]
        track = MidiTrack(track_id=clip["clip_id"], role=role, instrument_id=instrument, percussion=role == "drums",
                          project_start_beat=clip["start_beat"], length_beats=length, notes=notes)
        candidate = Candidate(candidate_id=track.track_id, provider="project_snapshot", project_revision=revision,
                              context_ref=revision, tracks=[track])
        brief = {"project": {"key": key, "scale": scale, "key_known": known, "meter": meter},
                 "target": {"start_beat": track.project_start_beat}, "source": {"clip_id": track.track_id, "length_beats": length}}
        # Measure neighboring material already read for this request. Never make further note queries.
        context = await build_context(brief, {**snapshot, "clips": context_clips}, None)
        del brief["source"]
        report = evaluate(candidate, {**brief, "musical_context": context})
        parts.append({"section": scope, "clip_id": track.track_id, "row_id": clip["row_id"], "role": role,
                      "start_beat": track.project_start_beat, "length_beats": track.length_beats,
                      "metrics": report["metrics"], "findings": report["findings"][:4]})
    return {"ok": bool(parts), "scope": scope, "project_revision": revision, "window_quarter_beats": window,
            "unavailable_clips": unavailable, "clip_limit": _MAX_CLIPS,
            **arrangement_evidence(parts, expected=len(clips))}
