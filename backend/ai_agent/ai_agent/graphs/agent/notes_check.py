"""Checks on notes the agent writes itself, before the batch reaches the device.

Errors block the batch and say how to fix the call. Warnings ride along with a
successful result so the model can mention or fix them on its next turn; a
chromatic line or flat velocities can be deliberate.
"""
from __future__ import annotations

from typing import Any

from ...composer.source import replacement_limit
from ...composer.theory import project_key, scale_classes
from ...tools.specs import tool_name_for

NOTE_COMMANDS = frozenset({"midi.create_clip", "midi.replace_notes", "midi.append_notes", "midi.transpose", "midi.chop_notes"})
_EPS = 1e-6
_KEY_WARN_BELOW = 0.75
_MAX_REPORTED = 4


def note_problems(commands: list[dict[str, Any]], snapshot: dict[str, Any], manifest: dict[str, Any]) -> tuple[list[str], list[str]]:
    rows = {r["row_id"]: r for r in snapshot.get("rows") or [] if isinstance(r, dict) and isinstance(r.get("row_id"), int)}
    clips = {c["clip_id"]: c for c in snapshot.get("clips") or [] if isinstance(c, dict) and c.get("clip_id")}
    instruments = {i["instrument_id"]: i for i in manifest.get("instruments") or [] if isinstance(i, dict) and i.get("instrument_id")}
    limit = int((manifest.get("limits") or {}).get("max_notes_per_command") or 256)
    key = _key(snapshot)
    errors: list[str] = []
    warnings: list[str] = []
    for command in commands:
        name = command.get("name")
        args = command.get("args") or {}
        tool = tool_name_for(str(name), "command")
        if name == "row.set_instrument":
            warnings.extend(_instrument_change(args, rows, clips, instruments))
            continue
        if name not in NOTE_COMMANDS:
            continue
        if name == "midi.create_clip":
            instrument, problem = _destination_instrument(args.get("destination") or {}, rows, instruments)
            length = args.get("length_beats")
            if problem:
                errors.append(f"{tool}: {problem}")
                continue
        else:
            clip = clips.get(args.get("clip_id"))
            if clip is None:
                continue
            if clip.get("kind") != "midi":
                errors.append(f"{tool}: clip {clip.get('clip_id')!r} is an audio clip; note tools only work on MIDI clips")
                continue
            row = rows.get(clip.get("row_id")) or {}
            instrument = instruments.get(clip.get("instrument_id") or row.get("instrument_id"))
            length = clip.get("length_beats")
        if name == "midi.transpose":
            errors.extend(_transpose(tool, args, clips.get(args.get("clip_id")) or {}, instrument))
            continue
        if name == "midi.chop_notes":
            continue
        notes = [n for n in args.get("notes") or [] if isinstance(n, dict)]
        command_limit = replacement_limit(manifest) if name == "midi.replace_notes" else limit
        if len(notes) > command_limit:
            errors.append(f"{tool}: {len(notes)} notes; this device takes at most {command_limit} per call.")
        errors.extend(_range(tool, notes, instrument))
        if name in ("midi.create_clip", "midi.replace_notes") and isinstance(length, (int, float)):
            errors.extend(_bounds(tool, notes, float(length)))
        warnings.extend(_style(tool, notes, key, instrument))
    return list(dict.fromkeys(errors)), list(dict.fromkeys(warnings))


def _destination_instrument(destination: dict[str, Any], rows: dict[int, dict[str, Any]], instruments: dict[str, dict[str, Any]]) -> tuple[dict[str, Any] | None, str | None]:
    if isinstance(destination.get("new_row"), dict):
        return instruments.get(destination["new_row"].get("instrument_id")), None
    row_id = destination.get("row_id")
    row = rows.get(row_id) if isinstance(row_id, int) else None
    if row is None:
        return None, None
    if row.get("kind") not in (None, "midi"):
        return None, f"row {row.get('row_id')} ({row.get('name')}) is an audio row; put MIDI on a MIDI row or use new_row"
    instrument_id = row.get("instrument_id")
    return (instruments.get(instrument_id) if isinstance(instrument_id, str) else None), None


def _ranges(instrument: dict[str, Any] | None) -> list[tuple[int, int]]:
    out = []
    for pair in (instrument or {}).get("playable_pitch_ranges") or []:
        if isinstance(pair, (list, tuple)) and len(pair) == 2 and all(isinstance(v, int) for v in pair):
            out.append((int(pair[0]), int(pair[1])))
    return out


def _range(tool: str, notes: list[dict[str, Any]], instrument: dict[str, Any] | None) -> list[str]:
    ranges = _ranges(instrument)
    if not ranges:
        return []
    low, high = min(lo for lo, _ in ranges), max(hi for _, hi in ranges)
    name = (instrument or {}).get("name") or (instrument or {}).get("instrument_id")
    span = ", ".join(f"{lo}-{hi}" for lo, hi in ranges)
    errors = []
    for index, note in enumerate(notes):
        pitch = note.get("pitch")
        if isinstance(pitch, int) and not any(lo <= pitch <= hi for lo, hi in ranges):
            where = "below" if pitch < low else "above" if pitch > high else "outside"
            errors.append(f"{tool} notes[{index}]: pitch {pitch} is {where} {name} range {span}")
            if len(errors) >= _MAX_REPORTED:
                errors.append(f"{tool}: more notes are out of range; move the part by octaves or pick another instrument")
                break
    return errors


def _bounds(tool: str, notes: list[dict[str, Any]], length: float) -> list[str]:
    errors = []
    for index, note in enumerate(notes):
        start, dur = note.get("start_beat"), note.get("length_beats")
        if isinstance(start, (int, float)) and isinstance(dur, (int, float)) and start + dur > length + _EPS:
            errors.append(f"{tool} notes[{index}]: ends at beat {start + dur:g} but the clip is {length:g} beats; shorten it or start earlier")
            if len(errors) >= _MAX_REPORTED:
                break
    return errors


def _transpose(tool: str, args: dict[str, Any], clip: dict[str, Any], instrument: dict[str, Any] | None) -> list[str]:
    ranges = _ranges(instrument)
    semitones = args.get("semitones")
    notes = [n for n in clip.get("midi_notes") or [] if isinstance(n, dict) and isinstance(n.get("pitch"), int)]
    if not ranges or not notes or not isinstance(semitones, int):
        return []
    moved = [n["pitch"] + semitones for n in notes]
    out = [p for p in moved if not any(lo <= p <= hi for lo, hi in ranges)]
    if not out:
        return []
    span = ", ".join(f"{lo}-{hi}" for lo, hi in ranges)
    name = (instrument or {}).get("name") or (instrument or {}).get("instrument_id")
    return [f"{tool}: {len(out)} of {len(moved)} notes would land outside {name} range {span} (lowest {min(moved)}, highest {max(moved)}); use a smaller shift"]


def _style(tool: str, notes: list[dict[str, Any]], key: tuple[str, set[int]] | None, instrument: dict[str, Any] | None) -> list[str]:
    warnings = []
    pitched = not _is_kit(instrument)
    if key and pitched and len(notes) >= 4:
        label, classes = key
        inside = sum(1 for n in notes if isinstance(n.get("pitch"), int) and n["pitch"] % 12 in classes)
        ratio = inside / len(notes)
        if ratio < _KEY_WARN_BELOW:
            warnings.append(f"{tool}: {1 - ratio:.0%} of the notes are outside {label}. Fine if that is deliberate; otherwise fix them.")
    velocities = {round(float(n["velocity"]), 3) for n in notes if isinstance(n.get("velocity"), (int, float))}
    if len(notes) >= 8 and len(velocities) == 1:
        warnings.append(f"{tool}: every note has the same velocity, which can sound mechanical.")
    return warnings


def _instrument_change(args: dict[str, Any], rows: dict[int, dict[str, Any]], clips: dict[str, dict[str, Any]], instruments: dict[str, dict[str, Any]]) -> list[str]:
    instrument_id = args.get("instrument_id")
    instrument = instruments.get(instrument_id) if isinstance(instrument_id, str) else None
    ranges = _ranges(instrument)
    if not ranges:
        return []
    count = 0
    for clip in clips.values():
        if clip.get("row_id") != args.get("row_id"):
            continue
        for note in clip.get("midi_notes") or []:
            pitch = note.get("pitch") if isinstance(note, dict) else None
            if isinstance(pitch, int) and not any(lo <= pitch <= hi for lo, hi in ranges):
                count += 1
    if not count:
        return []
    name = (instrument or {}).get("name") or args.get("instrument_id")
    return [f"row_set_instrument: {count} existing notes on row {args.get('row_id')} are outside {name}'s range and won't sound"]


def _key(snapshot: dict[str, Any]) -> tuple[str, set[int]] | None:
    project = snapshot.get("project") or {}
    if project.get("key_source") == "unset":
        return None
    label = str(project.get("key") or "").strip()
    if not label or label.lower() in ("null", "none", "not_reported"):
        return None
    tonic, scale, known = project_key(project)
    if not known:
        return None
    return f"{tonic} {scale}", scale_classes(tonic, scale)


def _is_kit(instrument: dict[str, Any] | None) -> bool:
    if not instrument:
        return False
    if instrument.get("note_names"):
        return True
    blob = " ".join([str(instrument.get("instrument_id") or ""), str(instrument.get("name") or ""), *map(str, instrument.get("categories") or [])]).lower()
    return any(word in blob for word in ("drum", "kit", "percussion"))
