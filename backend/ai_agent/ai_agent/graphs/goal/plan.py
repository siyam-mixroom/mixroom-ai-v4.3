"""Song plan checks and the commands the Goal phases send.

The model proposes a new song. An improve or mix request becomes a diff plan
from the current project. These helpers decide whether this device can build
it, which project changes setup should make, which parts the composer writes,
and which sections are copies of an earlier part.
"""
from __future__ import annotations

import json
import re
from typing import Any

from ...composer.brief import choose_instrument
from ...composer.theory import SCALES, TONICS, beats_per_bar, parse_key
from ...knowledge.genres import GENRES
from ..common import stable_id
from .mix import profile_for, targets_for

COMPOSABLE = ("drums", "bass", "chords", "pad", "melody", "lead", "arp")
_COMPOSABLE = frozenset(COMPOSABLE)
_UNAVAILABLE = frozenset({"samples", "fx"})
_FUNCTIONS = frozenset({"intro", "verse", "pre_chorus", "chorus", "bridge", "drop", "breakdown", "outro", "loop", "other"})
_DENSITY = frozenset({"low", "med", "high"})
_MIX = frozenset({"mixroom_producer", "warm_spacious", "punchy_energetic"})
_ALIAS = {"keys": "chords", "piano": "chords", "texture": "pad", "guitar": "chords", "hook": "melody", "vocal": "melody", "vocals": "melody"}
_PHRASES = (
    ("hip hop", "hip_hop"), ("hip-hop", "hip_hop"), ("r and b", "rnb"), ("lo-fi", "lofi"), ("lo fi", "lofi"),
    ("house", "house"), ("lofi", "lofi"), ("rock", "rock"), ("rnb", "rnb"), ("pop", "pop"),
)
_APPROVE = frozenset({"approve", "yes", "apply", "ok", "y"})
_REJECT = frozenset({"reject", "no", "cancel", "n"})
_GENRE_TEMPO = {row["genre"]: (int(row["tempo_min"]) + int(row["tempo_max"])) / 2 for row in GENRES}
_GENRE_MIX = {row["genre"]: (row.get("mix_targets") or {}).get("mix_profile") or "mixroom_producer" for row in GENRES}
_IMPROVE = (
    "improve",
    "mix this",
    "mix the",
    "overall mix",
    "balance the",
    "rebalance",
    "master this",
    "master the",
    "warmer",
    "punchier",
    "cleaner",
    "restyle",
    "convert this",
    "convert it",
    "make it sound",
    "make it better",
    "make this better",
)
_WIDE = ("convert", "restyle", "rewrite", "start over")
MAX_COMPOSE = 16


def improve_request(text: str) -> bool:
    """A request to change the project that is already open."""
    lowered = text.lower()
    return any(phrase in lowered for phrase in _IMPROVE)


def wide_rewrite(text: str) -> bool:
    lowered = text.lower()
    return any(phrase in lowered for phrase in _WIDE)


def infer_genre(text: str, preferences: dict[str, Any] | None = None) -> str | None:
    """Genre from the request, then saved taste."""
    found = _find_genre(text)
    if found:
        return found
    for genre in (preferences or {}).get("genres") or []:
        found = _find_genre(str(genre))
        if found:
            return found
    return None


def plan_decision(answer: Any) -> tuple[str, str]:
    """Return approved, rejected, or edited, plus any revision note."""
    if isinstance(answer, str):
        return ("approved", "") if answer.strip().lower() in _APPROVE else ("rejected", "")
    if not isinstance(answer, dict):
        return "rejected", ""
    kind = answer.get("kind")
    if kind == "cancel":
        return "rejected", ""
    if kind == "approval":
        return ("approved", "") if answer.get("approved") else ("edited", str(answer.get("edits") or ""))
    if kind == "text":
        return "edited", str(answer.get("text") or "")
    if kind == "option":
        option = str(answer.get("option_id") or "").strip().lower()
        if option in _APPROVE:
            return "approved", ""
        if option in _REJECT:
            return "rejected", ""
        return "edited", option
    return "rejected", ""


def normalize_plan(raw: dict[str, Any], *, snapshot: dict[str, Any], genre: str, run_id: str,
                   length_seconds: float | None = None) -> tuple[dict[str, Any] | None, list[str]]:
    """Return a clean song plan, or errors the planner can repair."""
    if not isinstance(raw, dict):
        return None, ["plan must be an object"]
    warnings: list[str] = []
    sections = []
    for index, section in enumerate(raw.get("sections") or []):
        if not isinstance(section, dict):
            continue
        parts = []
        for part in section.get("parts") or []:
            if not isinstance(part, dict):
                continue
            role = _ALIAS.get(str(part.get("role") or "").strip().lower(), str(part.get("role") or "").strip().lower())
            if role in _UNAVAILABLE:
                warnings.append(f"{role} parts are not available yet")
                continue
            if role not in _COMPOSABLE:
                warnings.append(f"dropped unknown role {part.get('role')!r}")
                continue
            row_name = str(part.get("row_name") or _title(role))[:80]
            kept: dict[str, Any] = {"role": role, "row_name": row_name}
            hint = part.get("instrument_hint")
            if isinstance(hint, str) and hint.strip():
                kept["instrument_hint"] = hint.strip()[:80]
            density = part.get("density") or section.get("density")
            if density in _DENSITY:
                kept["density"] = density
            note = part.get("notes_for_composer")
            if isinstance(note, str) and note.strip():
                kept["notes_for_composer"] = note.strip()[:300]
            reuse = part.get("reuse_from_section")
            if isinstance(reuse, str) and reuse.strip():
                kept["reuse_from_section"] = reuse.strip()[:40]
            parts.append(kept)
        if not parts:
            continue
        try:
            start = int(section.get("start_bar") or index + 1)
            length = int(section.get("length_bars") or 4)
        except (TypeError, ValueError):
            warnings.append(f"section {index + 1} has no bar length")
            continue
        if start < 1:
            start = 1
        if length > 16:
            warnings.append("sections are capped at 16 bars")
            length = 16
        if length < 1:
            continue
        function = str(section.get("function") or "other")
        sections.append({
            "name": str(section.get("name") or f"Section {index + 1}")[:40],
            "function": function if function in _FUNCTIONS else "other",
            "start_bar": start,
            "length_bars": length,
            "energy": _energy(section.get("energy")),
            "density": section.get("density") if section.get("density") in _DENSITY else "med",
            "parts": parts,
        })
    if not sections:
        return None, ["the plan needs at least one section with a drum, bass, chord, pad, melody, lead, or arp part"]
    if not any(not part.get("reuse_from_section") for section in sections for part in section["parts"]):
        return None, ["the plan only copies earlier parts and never writes a new one"]
    share_rows(sections)
    project_in = raw.get("project") if isinstance(raw.get("project"), dict) else {}
    project, key_notes = _project(project_in, snapshot, genre, sections)
    warnings.extend(key_notes)
    if length_seconds:
        bar_seconds = beats_per_bar(project["meter"]) * 60.0 / project["tempo_bpm"]
        sections = fit_length(sections, round(float(length_seconds) / bar_seconds))
        project["length_bars"] = min(512, _end_bar(sections))
    rows = _rows(raw.get("rows"), sections)
    style = [str(tag)[:40] for tag in (raw.get("style_tags") or [genre]) if str(tag).strip()][:8]
    if genre not in style:
        style = [genre, *style][:8]
    mix_in = raw.get("mix") if isinstance(raw.get("mix"), dict) else {}
    profile = mix_in.get("profile")
    summary = song_summary(project, sections, genre)
    plan = {
        "plan_id": stable_id(run_id, f"plan:{genre}"),
        "kind": "song",
        "title": str(raw.get("title") or summary)[:80] or "New song",
        "project": project,
        "style_tags": style,
        "mood_tags": [str(tag)[:40] for tag in (raw.get("mood_tags") or [])][:8],
        "sections": sections,
        "rows": rows,
        "mix": {"profile": profile if profile in _MIX else _GENRE_MIX.get(genre, "mixroom_producer"), "targets": targets_for(genre)},
        "summary": summary,
        "feasibility": {"ok": True, "notes": list(dict.fromkeys(warnings))},
    }
    return plan, []


def diff_plan(
    text: str,
    *,
    genre: str,
    snapshot: dict[str, Any],
    key_tempo: dict[str, Any],
    roles: dict[str, Any],
    manifest: dict[str, Any],
    run_id: str,
) -> dict[str, Any]:
    """A change list for the open project, with an A/B copy when the rewrite is wide."""
    wide = wide_rewrite(text)
    tempo = _GENRE_TEMPO.get(genre) if wide else None
    project = _snapshot_project(snapshot, tempo=tempo)
    detected = _detected(key_tempo, roles)
    known = any(row["genre"] == genre for row in GENRES)
    label = genre.replace("_", "-") if known else "current"
    changes = []
    if wide:
        changes.append({
            "change_id": stable_id(run_id, "diff:tempo"),
            "kind": "tempo",
            "description": f"Move the tempo toward {label.replace('-', ' ')}.",
        })
    changes.append({
        "change_id": stable_id(run_id, "diff:mix"),
        "kind": "mix",
        "description": f"Mix toward the {label.replace('-', ' ')} targets." if known else "Balance what's already here.",
    })
    changes.append({
        "change_id": stable_id(run_id, "diff:master"),
        "kind": "master",
        "description": "Check loudness and true peak on a short preview.",
    })
    can_copy = "project.duplicate" in set(manifest.get("commands") or [])
    if wide and can_copy:
        summary = f"I'll work on a copy and move this toward {label}, then mix and master it."
    elif wide:
        summary = f"I'll move this toward {label} on the original, then mix and master it."
    elif known:
        summary = f"I'll mix what's already here toward a {label} balance and check the loudness."
    else:
        summary = "I'll mix what's already here and check the loudness."
    notes = []
    if wide and not can_copy:
        notes.append("This device cannot duplicate the project, so the changes land on the original.")
    return {
        "plan_id": stable_id(run_id, f"diff:{genre}"),
        "kind": "diff",
        "title": f"{label} mix"[:80],
        "analysis_summary": detected[:800],
        "changes": changes,
        "project": project,
        "style_tags": [genre] if known else [],
        "sections": [],
        "rows": [],
        "mix": {
            "profile": profile_for(genre) if known else "mixroom_producer",
            "targets": targets_for(genre) if known else {"integrated_lufs": -14.0, "true_peak_dbtp": -1.0, "low_end_balance": "balanced", "stereo_width": "balanced"},
        },
        "summary": summary,
        "feasibility": {"ok": True, "notes": notes},
        "work_on_copy": bool(wide and can_copy),
    }


def assess(plan: dict[str, Any], manifest: dict[str, Any]) -> dict[str, Any]:
    """Refuse a plan this device cannot insert. Sample and fx parts are already gone."""
    notes = list((plan.get("feasibility") or {}).get("notes") or [])
    if plan.get("kind") == "diff":
        if "mix.apply_goal" not in set(manifest.get("commands") or []):
            return {"ok": False, "notes": ["This device cannot apply a mix goal, so I didn't change the project."] + notes}
        return {"ok": True, "notes": notes}
    if "midi.create_clip" not in set(manifest.get("commands") or []):
        return {"ok": False, "notes": ["This device cannot insert MIDI, so I didn't build the song."] + notes}
    composable = [(section, part) for section in plan["sections"] for part in section["parts"] if not part.get("reuse_from_section")]
    if len(composable) > MAX_COMPOSE:
        # Same order as composition_jobs, so these are the parts it drops.
        composable.sort(key=lambda item: (COMPOSABLE.index(item[1]["role"]), int(item[0]["start_bar"])))
        dropped = [f"the {part['role']} in {section['name']}" for section, part in composable[MAX_COMPOSE:]]
        listed = ", ".join(dropped[:4]) + (f", and {len(dropped) - 4} more" if len(dropped) > 4 else "")
        notes.append(f"A song can have {MAX_COMPOSE} new parts, so I left out {listed}.")
    return {"ok": True, "notes": notes}


def share_rows(sections: list[dict[str, Any]]) -> None:
    """One row per role for the whole song. A second part of one role in a section gets the role's second row."""
    by_role: dict[str, list[str]] = {}
    for section in sections:
        count: dict[str, int] = {}
        for part in section["parts"]:
            role = part["role"]
            index = count.get(role, 0)
            count[role] = index + 1
            names = by_role.setdefault(role, [])
            if index < len(names):
                part["row_name"] = names[index]
            else:
                names.append(part["row_name"])


def fit_length(sections: list[dict[str, Any]], target_bars: int) -> list[dict[str, Any]]:
    """Repeat the written sections until the song is as close as it gets to target_bars.

    Repeats copy the earlier clips, so they add no new notes. A trailing outro stays last.
    """
    target = min(512, max(1, int(target_bars)))
    tail_start = len(sections)
    while tail_start > 1 and sections[tail_start - 1]["function"] == "outro":
        tail_start -= 1
    body, tail = list(sections[:tail_start]), sections[tail_start:]
    tail_bars = sum(int(section["length_bars"]) for section in tail)
    loop = [section for section in body if section["function"] not in {"intro", "outro"}] or body
    taken = {section["name"] for section in sections}
    end = _end_bar(body)
    index = 0
    while end + tail_bars < target and len(body) + len(tail) < 24:
        source = loop[index % len(loop)]
        index += 1
        length = int(source["length_bars"])
        if end + length + tail_bars - target > target - end - tail_bars:
            break
        copy = 2
        while f"{source['name']} {copy}"[:40] in taken:
            copy += 1
        name = f"{source['name']} {copy}"[:40]
        taken.add(name)
        body.append({
            **{key: value for key, value in source.items() if key != "parts"},
            "name": name,
            "start_bar": end + 1,
            "parts": [
                {"role": part["role"], "row_name": part["row_name"], "reuse_from_section": part.get("reuse_from_section") or source["name"]}
                for part in source["parts"]
            ],
        })
        end += length
    if len(body) == tail_start:
        return sections
    for section in tail:
        body.append({**section, "start_bar": end + 1})
        end += int(section["length_bars"])
    return body


def song_summary(project: dict[str, Any], sections: list[dict[str, Any]], genre: str) -> str:
    """What the plan really builds, so the card matches the sections."""
    bars = _end_bar(sections)
    seconds = round(bars * beats_per_bar(project["meter"]) * 60.0 / project["tempo_bpm"])
    style = {"rnb": "R&B", "hip_hop": "hip-hop", "lofi": "lo-fi"}.get(genre, genre or "new")
    names = ", ".join(section["name"] for section in sections)
    text = (
        f"A {bars}-bar {style} song in {project['key']} {project['scale']} at {project['tempo_bpm']:g} BPM, "
        f"about {seconds // 60}:{seconds % 60:02d} long: {names}."
    )
    return text[:600]


def batch_byte_limit(manifest: dict[str, Any]) -> int:
    """The editor measures each batch as JSON. Apps that don't say refuse more than 64,000 bytes."""
    declared = int((manifest.get("limits") or {}).get("max_batch_bytes") or 64000)
    return int(declared * 0.9)


def wire_bytes(command: dict[str, Any]) -> int:
    """Size of one command the way the editor serializes it, with a velocity on every note."""
    args = dict(command.get("args") or {})
    notes = args.get("notes")
    if isinstance(notes, list):
        args["notes"] = [{"velocity": 0.8, **note} for note in notes if isinstance(note, dict)]
    body = {"command_id": "0" * 36, "type": command.get("name"), "arguments": args}
    return len(json.dumps(body, separators=(",", ":")).encode())


def split_batches(commands: list[dict[str, Any]], *, max_commands: int, max_bytes: int) -> list[list[dict[str, Any]]]:
    """Consecutive chunks that stay inside the editor's command and byte limits."""
    chunks: list[list[dict[str, Any]]] = []
    current: list[dict[str, Any]] = []
    size = 0
    for command in commands:
        cost = wire_bytes(command)
        if current and (len(current) >= max_commands or size + cost > max_bytes):
            chunks.append(current)
            current, size = [], 0
        current.append(command)
        size += cost
    if current:
        chunks.append(current)
    return chunks


def setup_commands(plan: dict[str, Any], snapshot: dict[str, Any], manifest: dict[str, Any]) -> list[dict[str, Any]]:
    """Tempo, key, meter, and any missing rows. Existing rows are reused."""
    allowed = set(manifest.get("commands") or [])
    project = snapshot.get("project") or {}
    target = plan["project"]
    commands: list[dict[str, Any]] = []
    if plan.get("work_on_copy") and "project.duplicate" in allowed:
        commands.append({"name": "project.duplicate", "args": {"label": "Original"}})
    if "project.set_tempo" in allowed and abs(float(project.get("tempo_bpm") or 0) - float(target["tempo_bpm"])) > 0.05:
        commands.append({"name": "project.set_tempo", "args": {"bpm": float(target["tempo_bpm"]), "time_stretch_audio": False, "preserve_pitch": True}})
    if "project.set_key" in allowed:
        have = parse_key(str(project.get("key") or "C major"))
        mode = "major" if target["scale"] == "major" else "minor"
        if have != (target["key"], mode):
            commands.append({"name": "project.set_key", "args": {"tonic": target["key"], "mode": mode}})
    meter = project.get("meter") or {}
    want = target["meter"]
    if "project.set_time_signature" in allowed and (int(meter.get("numerator") or 4) != want["numerator"] or int(meter.get("denominator") or 4) != want["denominator"]):
        commands.append({"name": "project.set_time_signature", "args": {"numerator": want["numerator"], "denominator": want["denominator"]}})
    names = _names(snapshot)
    if "row.create" in allowed:
        for row in plan.get("rows") or []:
            if row["row_name"].lower() in names or row["role"] not in _COMPOSABLE:
                continue
            hint = " ".join(bit for bit in (row.get("instrument_hint") or "", row["row_name"]) if bit)
            instrument = choose_instrument(manifest, row["role"], plan.get("style_tags") or [], hint)
            if not instrument:
                continue
            commands.append({
                "name": "row.create",
                "args": {"name": row["row_name"], "lane": {"kind": "midi", "instrument_id": instrument}, "position": {"kind": "end"}},
            })
    return commands


def composition_jobs(plan: dict[str, Any], snapshot: dict[str, Any]) -> list[dict[str, Any]]:
    """One compose job per new part, drums before bass before chords, capped at 16."""
    bar = beats_per_bar(plan["project"]["meter"])
    names = _names(snapshot)
    jobs = []
    for section in plan["sections"]:
        start = (int(section["start_bar"]) - 1) * bar
        for part in section["parts"]:
            if part.get("reuse_from_section") or part["role"] not in _COMPOSABLE:
                continue
            row_id = names.get(part["row_name"].lower())
            destination = {"row_id": row_id} if row_id is not None else {"new_row": {"name": part["row_name"], "instrument_hint": part.get("instrument_hint") or part["role"]}}
            note = part.get("notes_for_composer") or ""
            follow = "" if part["role"] == "drums" else "Drums for this section are part of the same plan."
            jobs.append({
                "section": section["name"],
                "role": part["role"],
                "row_name": part["row_name"],
                "start_beat": start,
                "args": {
                    "role": part["role"],
                    "length_bars": int(section["length_bars"]),
                    "style_tags": list(plan.get("style_tags") or [])[:8],
                    "density": part.get("density") or section.get("density") or "med",
                    "start_beat": start,
                    "energy": section.get("energy", 0.5),
                    "destination": destination,
                },
                "user_text": " ".join(bit for bit in (plan.get("summary"), section["name"], note, follow) if bit),
            })
    jobs.sort(key=lambda job: (COMPOSABLE.index(job["role"]), job["start_beat"], job["section"]))
    return jobs[:MAX_COMPOSE]


def embedded_row_key(command: dict[str, Any]) -> tuple[str, str] | None:
    """Identity the editor uses to reject two clips that create the same row."""
    if command.get("name") != "midi.create_clip":
        return None
    destination = (command.get("args") or {}).get("destination")
    if not isinstance(destination, dict):
        return None
    new_row = destination.get("new_row")
    if not isinstance(new_row, dict):
        return None
    name = str(new_row.get("name") or "").strip()
    instrument = str(new_row.get("instrument_id") or "").strip()
    if not name or not instrument:
        return None
    return name, instrument


def bind_embedded_rows(commands: list[dict[str, Any]], snapshot: dict[str, Any]) -> list[dict[str, Any]]:
    """Point a new_row clip at the row when that name already exists."""
    names = _names(snapshot)
    bound: list[dict[str, Any]] = []
    for command in commands:
        key = embedded_row_key(command)
        row_id = names.get(key[0].lower()) if key else None
        if row_id is None:
            bound.append(command)
            continue
        args = dict(command.get("args") or {})
        args["destination"] = {"row_id": row_id}
        bound.append({**command, "args": args})
    return bound


def partition_embedded_rows(pairs: list[tuple[dict[str, Any], dict[str, Any]]]) -> tuple[list[tuple[dict[str, Any], dict[str, Any]]], list[tuple[dict[str, Any], dict[str, Any]]]]:
    """Keep one creator for each new row in this batch. Later clips wait."""
    seen: set[tuple[str, str]] = set()
    now: list[tuple[dict[str, Any], dict[str, Any]]] = []
    later: list[tuple[dict[str, Any], dict[str, Any]]] = []
    for pair in pairs:
        key = embedded_row_key(pair[1])
        if key is not None and key in seen:
            later.append(pair)
            continue
        if key is not None:
            seen.add(key)
        now.append(pair)
    return now, later


def remember_parts(made: dict[str, dict[str, Any]], jobs: list[dict[str, Any]], snapshot: dict[str, Any], *, ignore: set[str] | None = None) -> None:
    """Fill clip ids from the project when the editor receipt omitted them."""
    names = _names(snapshot)
    previous = ignore or set()
    clips = [clip for clip in snapshot.get("clips") or [] if isinstance(clip, dict)]
    for job in jobs:
        key = f"{job['section']}\n{job['role']}"
        if made.get(key, {}).get("clip_id"):
            continue
        destination = (job.get("args") or {}).get("destination") or {}
        row_id = destination.get("row_id") if isinstance(destination, dict) else None
        if not isinstance(row_id, int):
            row_id = names.get(str(job.get("row_name") or "").strip().lower())
        if not isinstance(row_id, int):
            continue
        try:
            start = float(job["start_beat"])
        except (TypeError, ValueError, KeyError):
            continue
        for clip in clips:
            clip_id = str(clip.get("clip_id") or "")
            if not clip_id or clip_id in previous:
                continue
            if clip.get("row_id") != row_id or clip.get("kind") not in {None, "midi"}:
                continue
            try:
                clip_start = float(clip.get("start_beat"))
            except (TypeError, ValueError):
                continue
            if abs(clip_start - start) > 0.01:
                continue
            made[key] = {"clip_id": clip_id, "row_id": row_id}
            break


def arrangement_commands(plan: dict[str, Any], made: dict[str, dict[str, Any]], manifest: dict[str, Any]) -> list[dict[str, Any]]:
    """Copy a part into a later section when the plan says to reuse it."""
    if "clip.duplicate_to" not in set(manifest.get("commands") or []):
        return []
    bar = beats_per_bar(plan["project"]["meter"])
    commands = []
    for section in plan["sections"]:
        start = (int(section["start_bar"]) - 1) * bar
        for part in section["parts"]:
            source = part.get("reuse_from_section")
            if not source:
                continue
            origin = made.get(f"{source}\n{part['role']}")
            if not origin or not origin.get("clip_id") or origin.get("row_id") is None:
                continue
            commands.append({
                "name": "clip.duplicate_to",
                "args": {"clip_id": origin["clip_id"], "destination_row_id": int(origin["row_id"]), "start_beat": start},
            })
    return commands


def _snapshot_project(snapshot: dict[str, Any], *, tempo: float | None) -> dict[str, Any]:
    project = snapshot.get("project") or {}
    key, scale = parse_key(str(project.get("key") or "C major"))
    if scale not in {"major", "minor"}:
        scale = "minor"
    meter = project.get("meter") or {}
    denominator = int(meter.get("denominator") or 4)
    if denominator not in {1, 2, 4, 8, 16}:
        denominator = 4
    return {
        "key": key if key in TONICS else "C",
        "scale": scale,
        "meter": {"numerator": min(32, max(1, int(meter.get("numerator") or 4))), "denominator": denominator},
        "tempo_bpm": float(tempo if tempo is not None else project.get("tempo_bpm") or 90),
        "length_bars": 8,
    }


def _detected(key_tempo: dict[str, Any], roles: dict[str, Any]) -> str:
    key = key_tempo.get("key") if isinstance(key_tempo.get("key"), dict) else {}
    tempo = key_tempo.get("tempo") if isinstance(key_tempo.get("tempo"), dict) else {}
    names = [str(row.get("role")) for row in (roles.get("rows") or []) if isinstance(row, dict) and row.get("role")]
    tonic = key.get("tonic") or "the current"
    mode = key.get("mode") or "key"
    bpm = tempo.get("bpm")
    tempo_text = f" at {float(bpm):.0f} bpm" if isinstance(bpm, (int, float)) else ""
    role_text = f" Roles: {', '.join(names)}." if names else ""
    return f"Detected {tonic} {mode}{tempo_text}.{role_text}"


def _project(raw: dict[str, Any], snapshot: dict[str, Any], genre: str, sections: list[dict[str, Any]]) -> tuple[dict[str, Any], list[str]]:
    notes: list[str] = []
    current_key, current_scale = parse_key(str((snapshot.get("project") or {}).get("key") or "C major"))
    key = str(raw.get("key") or current_key)
    if key not in TONICS:
        key = current_key
    scale = str(raw.get("scale") or current_scale)
    if scale not in SCALES:
        scale = "minor" if "min" in scale else "major"
    if scale not in {"major", "minor"}:
        notes.append(f"The project stores major or minor, so the parts are written in {key} {'major' if scale == 'major' else 'minor'}.")
    meter_in = raw.get("meter") if isinstance(raw.get("meter"), dict) else {}
    numerator = int(meter_in.get("numerator") or (snapshot.get("project") or {}).get("meter", {}).get("numerator") or 4)
    denominator = int(meter_in.get("denominator") or (snapshot.get("project") or {}).get("meter", {}).get("denominator") or 4)
    if denominator not in {1, 2, 4, 8, 16}:
        denominator = 4
    numerator = min(32, max(1, numerator))
    try:
        tempo = float(raw.get("tempo_bpm") or _GENRE_TEMPO.get(genre) or (snapshot.get("project") or {}).get("tempo_bpm") or 120)
    except (TypeError, ValueError):
        tempo = float(_GENRE_TEMPO.get(genre) or 120)
    tempo = min(400.0, max(20.0, tempo))
    end = _end_bar(sections)
    return {"key": key, "scale": scale, "meter": {"numerator": numerator, "denominator": denominator}, "tempo_bpm": tempo, "length_bars": min(512, end)}, notes


def _end_bar(sections: list[dict[str, Any]]) -> int:
    return max((int(section["start_bar"]) + int(section["length_bars"]) - 1 for section in sections), default=0)


def _rows(raw: Any, sections: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The rows the parts write to. A planner row list only adds instrument hints."""
    hints: dict[str, str] = {}
    for row in raw if isinstance(raw, list) else []:
        if isinstance(row, dict) and isinstance(row.get("instrument_hint"), str) and row["instrument_hint"].strip():
            hints.setdefault(str(row.get("row_name") or "").lower(), row["instrument_hint"].strip()[:80])
    rows: list[dict[str, Any]] = []
    seen: set[str] = set()
    for section in sections:
        for part in section["parts"]:
            name = part["row_name"]
            if name.lower() in seen:
                continue
            seen.add(name.lower())
            item: dict[str, Any] = {"row_name": name, "role": part["role"], "kind": "midi"}
            hint = part.get("instrument_hint") or hints.get(name.lower())
            if hint:
                item["instrument_hint"] = hint
            rows.append(item)
    return rows


def _names(snapshot: dict[str, Any]) -> dict[str, int]:
    names = {}
    for row in snapshot.get("rows") or []:
        if isinstance(row, dict) and isinstance(row.get("row_id"), int) and row.get("name") and row.get("kind") in {None, "midi"}:
            names.setdefault(str(row["name"]).lower(), int(row["row_id"]))
    return names


def _title(role: str) -> str:
    return {"drums": "Drums", "bass": "Bass", "chords": "Chords", "pad": "Pad", "melody": "Melody", "lead": "Lead", "arp": "Arp"}.get(role, "Part")


def _energy(value: Any) -> float:
    try:
        energy = float(value)
    except (TypeError, ValueError):
        return 0.5
    return min(1.0, max(0.0, energy))


def _find_genre(text: str) -> str | None:
    lowered = text.lower().replace("_", " ")
    if "r&b" in lowered:
        return "rnb"
    for phrase, genre in _PHRASES:
        if re.search(rf"(?<![a-z]){re.escape(phrase)}(?![a-z])", lowered):
            return genre
    return None
