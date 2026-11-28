"""Tool results the model reads: always valid JSON, shortened by dropping list items, never by cutting text.

A shortened result says so with `truncated: true`, so the model knows it hasn't seen everything.
"""
from __future__ import annotations

import json
from typing import Any

NOTE_FIELDS = ("pitch", "start_beat", "length_beats", "velocity")
MAX_NOTE_ROWS = 512


def dumps(payload: Any) -> str:
    return json.dumps(payload, ensure_ascii=False, separators=(",", ":"), default=str)


def fit_json(payload: Any, limit: int) -> str:
    """Serialize payload within limit characters by halving its longest lists."""
    text = dumps(payload)
    if len(text) <= limit:
        return text
    shrunk = json.loads(text)
    for _ in range(40):
        path = _longest_list(shrunk)
        if path is None:
            break
        holder, key = path
        items = holder[key]
        holder[key] = items[: max(0, len(items) // 2)]
        if isinstance(shrunk, dict):
            shrunk["truncated"] = True
        text = dumps(shrunk)
        if len(text) <= limit:
            return text
    return dumps({"truncated": True, "error": "result_too_large", "message": f"The result was larger than {limit} characters."})


def encode_query_result(target: str | None, raw: str, limit: int) -> str:
    """Re-encode one query result for the model. clip.notes becomes compact note rows."""
    try:
        payload = json.loads(raw)
    except (TypeError, ValueError):
        return dumps({"truncated": True, "text": str(raw)[: max(0, limit - 40)]})
    if target == "clip.notes" and isinstance(payload, dict) and isinstance(payload.get("notes"), list):
        payload = compact_notes(payload)
        text = dumps(payload)
        while len(text) > limit and payload["notes"]:
            payload["notes"] = payload["notes"][: len(payload["notes"]) // 2]
            payload["truncated"] = True
            payload["shown"] = len(payload["notes"])
            text = dumps(payload)
        return text
    if target in {"analysis.master", "analysis.clip", "analysis.rows"} and isinstance(payload, dict):
        from ..composer.audio_evidence import audio_findings

        findings = audio_findings(target, payload)
        if findings:
            payload["technical_findings"] = findings
    return fit_json(payload, limit)


def compact_notes(payload: dict[str, Any]) -> dict[str, Any]:
    notes = [note for note in payload.get("notes") or [] if isinstance(note, (dict, list))]
    rows = [_note_row(note) for note in notes]
    rows = [row for row in rows if row is not None]
    rows.sort(key=lambda row: (row[1], row[0]))
    out = {key: value for key, value in payload.items() if key != "notes"}
    out["format"] = "[pitch, start_beat, length_beats, velocity]"
    out["note_count"] = len(rows)
    out["notes"] = rows[:MAX_NOTE_ROWS]
    out["truncated"] = len(rows) > MAX_NOTE_ROWS or bool(payload.get("truncated"))
    if out["truncated"]:
        out["shown"] = len(out["notes"])
    return out


def is_truncated(content: Any) -> bool:
    try:
        payload = json.loads(content) if isinstance(content, str) else content
    except (TypeError, ValueError):
        return True
    return isinstance(payload, dict) and bool(payload.get("truncated"))


def _note_row(note: Any) -> list[Any] | None:
    if isinstance(note, list):
        return note[:4] if len(note) >= 3 else None
    if not isinstance(note.get("pitch"), int):
        return None
    velocity = note.get("velocity")
    return [
        note["pitch"],
        round(float(note.get("start_beat") or 0), 4),
        round(float(note.get("length_beats") or 0), 4),
        round(float(velocity), 3) if isinstance(velocity, (int, float)) else 0.8,
    ]


def _longest_list(node: Any) -> tuple[Any, Any] | None:
    best: tuple[int, Any, Any] | None = None

    def walk(holder: Any) -> None:
        nonlocal best
        entries = holder.items() if isinstance(holder, dict) else enumerate(holder) if isinstance(holder, list) else ()
        for key, value in entries:
            if isinstance(value, list) and value:
                size = len(dumps(value))
                if best is None or size > best[0]:
                    best = (size, holder, key)
            if isinstance(value, (dict, list)):
                walk(value)

    walk(node)
    return None if best is None else (best[1], best[2])
