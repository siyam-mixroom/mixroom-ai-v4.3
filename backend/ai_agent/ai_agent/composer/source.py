"""Read complete clip-local notes before a whole-clip operation."""
from __future__ import annotations

from collections.abc import Awaitable, Callable
from typing import Any

from pydantic import ValidationError

from .models import MidiNote

NoteReader = Callable[[str], Awaitable[Any]]


class IncompleteSource(ValueError):
    pass


def note_limit(manifest: dict[str, Any]) -> int:
    limit = (manifest.get("limits") or {}).get("max_notes_per_command")
    return min(256, limit) if type(limit) is int and limit > 0 else 256


def parse_notes(notes: list[Any], length_beats: float) -> list[MidiNote]:
    rows = []
    for note in notes:
        if isinstance(note, (list, tuple)) and len(note) == 4:
            note = dict(zip(("pitch", "start_beat", "length_beats", "velocity"), note, strict=True))
        try:
            parsed = MidiNote.model_validate(note)
        except ValidationError as exc:
            raise IncompleteSource("a source note has an invalid or missing field") from exc
        if parsed.end_beat > length_beats + 1e-6:
            raise IncompleteSource("a source note extends beyond the clip")
        rows.append(parsed)
    return rows


async def source_notes(clip: dict[str, Any], read_notes: NoteReader | None) -> list[MidiNote]:
    notes = clip.get("midi_notes")
    count = clip.get("note_count")
    length = clip.get("length_beats")
    if not isinstance(length, (int, float)) or isinstance(length, bool) or not 0 < length < float("inf"):
        raise IncompleteSource("the original clip length is unavailable")
    if isinstance(notes, list) and type(count) is int and len(notes) == count and not clip.get("truncated"):
        return parse_notes(notes, length)
    if read_notes is None:
        raise IncompleteSource("the connected editor did not provide all MIDI notes")
    try:
        result = await read_notes(clip["clip_id"])
    except Exception as exc:
        raise IncompleteSource("the connected editor could not read all MIDI notes") from exc
    if not isinstance(result, dict) or result.get("clip_id") != clip["clip_id"] or result.get("truncated"):
        raise IncompleteSource("the MIDI query did not return the complete requested clip")
    notes = result.get("notes")
    query_length = result.get("length_beats")
    if not isinstance(notes, list) or not isinstance(query_length, (int, float)) or isinstance(query_length, bool) or not abs(length - query_length) <= 1e-6:
        raise IncompleteSource("the MIDI query did not agree with the clip snapshot")
    counts = (count, result.get("note_count"), result.get("total_notes"))
    if any(type(expected) is int and expected != len(notes) for expected in counts):
        raise IncompleteSource("the MIDI note count changed during the read")
    return parse_notes(notes, length)
