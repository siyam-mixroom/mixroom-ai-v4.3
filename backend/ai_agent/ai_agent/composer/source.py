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


# Matches the maximum playable note count of a Composer MidiTrack.
MAX_REPLACEMENT_NOTES = 2048


def replacement_limit(manifest: dict[str, Any]) -> int:
    limit = (manifest.get("limits") or {}).get("max_notes_per_replacement")
    return min(MAX_REPLACEMENT_NOTES, limit) if type(limit) is int and limit > 0 else note_limit(manifest)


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


async def reference_window(clip: dict[str, Any], left: float, right: float,
                           read_window: Callable[[dict[str, Any]], Awaitable[Any]] | None,
                           read_notes: NoteReader | None, revision: str | None) -> list[MidiNote]:
    if read_window is None:
        return [n for n in await source_notes(clip, read_notes) if n.end_beat > left and n.start_beat < right]
    args = {"clip_id": clip["clip_id"], "start_beat": left, "end_beat": right, "revision": revision}
    try:
        result = await read_window(args)
    except Exception as exc:
        raise IncompleteSource("the editor could not supply a revision-bound reference window") from exc
    if (not isinstance(result, dict) or result.get("revision") != revision or result.get("clip_id") != clip["clip_id"]
            or result.get("window") != [left, right] or result.get("truncated") is not False
            or not isinstance(result.get("notes"), list) or result.get("note_count") != len(result["notes"])
            or len(result["notes"]) > 512 or type(result.get("length_beats")) not in (int, float)
            or not abs(result["length_beats"] - clip["length_beats"]) <= .01):
        raise IncompleteSource("the requested reference window was incomplete or changed")
    notes = parse_notes(result["notes"], result["length_beats"])
    if any(n.end_beat <= left or n.start_beat >= right for n in notes):
        raise IncompleteSource("the editor returned notes outside the requested reference window")
    return notes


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
