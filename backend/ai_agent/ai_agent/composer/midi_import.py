"""Turn a small MIDI file into the compact notation the renderer already accepts.

The curated library is notation, not MIDI. This parser is the ingest path for a
tags CSV that points at MIDI files Mixroom owns, licensed, or released as public
domain. It does not fetch or transcribe recordings.
"""
from __future__ import annotations

import csv
from pathlib import Path
from typing import Any

from .library import LICENSES, Pattern, pattern_id

_NAMES = ("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B")
_DRUMS = {
    35: "kick", 36: "kick", 37: "rim", 38: "snare", 39: "clap", 40: "snare",
    42: "hat_closed", 44: "hat_closed", 45: "tom_lo", 46: "hat_open", 47: "tom_mid",
    49: "crash", 50: "tom_hi", 51: "ride", 54: "perc1", 56: "perc2",
}
_LINE_ROLES = frozenset({"bass", "melody", "lead"})


class MidiError(ValueError):
    pass


def parse_notes(data: bytes) -> list[dict[str, float | int]]:
    """Note events as beats from the start. A quarter note is one beat."""
    if len(data) < 14 or data[:4] != b"MThd":
        raise MidiError("not a standard MIDI file")
    header_len = int.from_bytes(data[4:8], "big")
    body = data[8:8 + header_len]
    if len(body) < 6:
        raise MidiError("MIDI header is truncated")
    track_count = int.from_bytes(body[2:4], "big")
    division = int.from_bytes(body[4:6], "big")
    if division & 0x8000:
        raise MidiError("SMPTE division is not supported")
    if division <= 0:
        raise MidiError("MIDI division is missing")
    cursor = 8 + header_len
    notes: list[dict[str, float | int]] = []
    for _ in range(track_count):
        if cursor + 8 > len(data) or data[cursor:cursor + 4] != b"MTrk":
            raise MidiError("MIDI track is missing")
        length = int.from_bytes(data[cursor + 4:cursor + 8], "big")
        start = cursor + 8
        end = start + length
        if end > len(data):
            raise MidiError("MIDI track is truncated")
        notes.extend(_track(data[start:end], division))
        cursor = end
    notes.sort(key=lambda note: (float(note["start_beat"]), int(note["pitch"])))
    return notes


def notation_from_notes(
    notes: list[dict[str, float | int]],
    *,
    role: str,
    numerator: int = 4,
    denominator: int = 4,
    scale: str = "minor",
) -> dict[str, Any]:
    if role not in {"drums", *_LINE_ROLES}:
        raise MidiError(f"{role} MIDI is not converted; write compact notation for that role")
    if not notes:
        raise MidiError("MIDI file has no notes")
    beats = numerator * 4 / denominator
    if role == "drums":
        return _drums(notes, beats)
    return _line(notes, beats, scale)


def load_midi_csv(path: Path) -> tuple[list[Pattern], list[str]]:
    """Read tags plus MIDI paths. Problems are returned; valid rows are patterns."""
    if not path.is_file():
        return [], [f"{path} does not exist"]
    rows: list[Pattern] = []
    problems: list[str] = []
    with path.open(newline="", encoding="utf-8") as handle:
        reader = csv.DictReader(handle)
        missing = [name for name in ("slug", "role", "genres", "tempo_min", "tempo_max", "energy", "license", "description", "midi") if name not in (reader.fieldnames or [])]
        if missing:
            return [], [f"{path.name} is missing columns: {', '.join(missing)}"]
        for index, record in enumerate(reader, start=2):
            label = (record.get("slug") or f"row {index}").strip()
            try:
                rows.append(_row(path.parent, record))
            except (MidiError, OSError, ValueError) as exc:
                problems.append(f"{label}: {exc}")
    return rows, problems


def _row(folder: Path, record: dict[str, str]) -> Pattern:
    slug = record["slug"].strip()
    if not slug:
        raise MidiError("slug is empty")
    role = record["role"].strip()
    genres = tuple(part.strip() for part in record["genres"].replace(";", "|").split("|") if part.strip())
    tempo_min = float(record["tempo_min"])
    tempo_max = float(record["tempo_max"])
    numerator = int(record.get("numerator") or 4)
    denominator = int(record.get("denominator") or 4)
    energy = float(record["energy"])
    license_name = record["license"].strip()
    if license_name not in LICENSES:
        raise MidiError(f"license {license_name!r} is not allowed")
    description = record["description"].strip()
    if not description:
        raise MidiError("description is empty")
    midi_path = folder / record["midi"].strip()
    scale = (record.get("scale") or "minor").strip() or "minor"
    notation = notation_from_notes(
        parse_notes(midi_path.read_bytes()),
        role=role,
        numerator=numerator,
        denominator=denominator,
        scale=scale,
    )
    return Pattern(
        pattern_id=pattern_id(slug),
        slug=slug,
        role=role,
        genres=genres,
        tempo_min=tempo_min,
        tempo_max=tempo_max,
        meter_numerator=numerator,
        meter_denominator=denominator,
        energy=energy,
        notation=notation,
        description=description,
        license=license_name,
        source="midi",
    )


def _drums(notes: list[dict[str, float | int]], beats: float) -> dict[str, Any]:
    step = beats / 16
    max_start = max(float(note["start_beat"]) for note in notes)
    bars = min(8, max(1, int(max_start / beats) + 1))
    lanes: dict[str, list[str]] = {}
    for note in notes:
        name = _DRUMS.get(int(note["pitch"]))
        if name is None:
            continue
        index = int(round(float(note["start_beat"]) / step))
        if index < 0 or index >= 16 * bars:
            continue
        lanes.setdefault(name, ["."] * (16 * bars))[index] = "x"
    if not lanes:
        raise MidiError("no drum pitches matched the kit")
    return {"kind": "drums", "scale": "minor", "drums": {"steps_per_bar": 16, "lanes": {name: "".join(marks) for name, marks in lanes.items()}}}


def _line(notes: list[dict[str, float | int]], beats: float, scale: str) -> dict[str, Any]:
    sixteenth = beats / 16
    events = []
    for note in notes:
        start = int(round(float(note["start_beat"]) / sixteenth))
        duration = max(1, int(round(float(note["length_beats"]) / sixteenth)))
        if start >= 8 * 16:
            raise MidiError("MIDI pattern is longer than 8 bars")
        events.append((start, duration, int(note["pitch"])))
    pieces: list[str] = []
    cursor = 0
    bar_at = 0
    for start, duration, pitch in events:
        if start + duration > 8 * 16:
            raise MidiError("MIDI pattern is longer than 8 bars")
        while start >= (bar_at + 1) * 16:
            end = (bar_at + 1) * 16
            if cursor < end:
                pieces.append(f"r/{end - cursor}")
                cursor = end
            pieces.append("|")
            bar_at += 1
        if start > cursor:
            pieces.append(f"r/{start - cursor}")
        pieces.append(_pitch_token(pitch, duration))
        cursor = max(cursor, start + duration)
    tokens = " ".join(pieces).strip(" |")
    if not tokens:
        raise MidiError("MIDI file produced no pitched notes")
    return {"kind": "line", "scale": scale, "line": {"tokens": tokens, "octave_center": 3}}


def _pitch_token(pitch: int, sixteenths: int) -> str:
    octave = pitch // 12 - 1
    if octave < 0 or octave > 9:
        raise MidiError(f"pitch {pitch} is outside the notation octave range")
    return f"{_NAMES[pitch % 12]}{octave}/{sixteenths}"


def _track(data: bytes, division: int) -> list[dict[str, float | int]]:
    index = 0
    status = 0
    tick = 0
    open_notes: dict[tuple[int, int], int] = {}
    notes: list[dict[str, float | int]] = []
    while index < len(data):
        delta, index = _varlen(data, index)
        tick += delta
        if index >= len(data):
            break
        byte = data[index]
        if byte >= 0x80:
            status = byte
            index += 1
        if status == 0xFF:
            if index >= len(data):
                break
            index += 1
            length, index = _varlen(data, index)
            index += length
            continue
        if status in {0xF0, 0xF7}:
            length, index = _varlen(data, index)
            index += length
            continue
        if status < 0x80:
            raise MidiError("MIDI event is missing a status byte")
        needed = 1 if status & 0xF0 in {0xC0, 0xD0} else 2
        if index + needed > len(data):
            raise MidiError("MIDI event is truncated")
        payload = data[index:index + needed]
        index += needed
        kind = status & 0xF0
        channel = status & 0x0F
        if kind == 0x90 and payload[1] > 0:
            key = (channel, payload[0])
            if key in open_notes:
                _close(notes, key, open_notes.pop(key), tick, division)
            open_notes[key] = tick
        elif kind in {0x80, 0x90}:
            key = (channel, payload[0])
            if key in open_notes:
                _close(notes, key, open_notes.pop(key), tick, division)
    for key, start in open_notes.items():
        _close(notes, key, start, start + division, division)
    return notes


def _close(notes: list[dict[str, float | int]], key: tuple[int, int], start: int, end: int, division: int) -> None:
    if end <= start:
        end = start + 1
    notes.append({
        "pitch": key[1],
        "start_beat": round(start / division, 4),
        "length_beats": round((end - start) / division, 4),
    })


def _varlen(data: bytes, index: int) -> tuple[int, int]:
    value = 0
    for _ in range(4):
        if index >= len(data):
            raise MidiError("truncated variable-length quantity")
        byte = data[index]
        index += 1
        value = (value << 7) | (byte & 0x7F)
        if not byte & 0x80:
            return value, index
    raise MidiError("variable-length quantity is too long")
