"""Song plan checks and the commands the Goal phases send.

The model proposes a new song. An improve or mix request becomes a diff plan
from the current project. These helpers decide whether this device can build
it, which project changes setup should make, which parts the composer writes,
and which sections are copies of an earlier part.
"""
from __future__ import annotations

import json
import math
import re
from typing import Any, TypedDict

from ...composer.brief import choose_instrument
from ...composer.context import default_harmony, harmony_problem
from ...composer.theory import SCALES, TONICS, beats_per_bar, project_key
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
_APPROVE = frozenset({"approve", "yes", "apply", "ok", "y"})
_REJECT = frozenset({"reject", "no", "cancel", "n"})
_GENRE_TEMPO = {row["genre"]: (int(row["tempo_min"]) + int(row["tempo_max"])) / 2 for row in GENRES}
_GENRE_MIX = {row["genre"]: (row.get("mix_targets") or {}).get("mix_profile") or "mixroom_producer" for row in GENRES}
_KNOWN = frozenset(_GENRE_TEMPO)
_SCOPES = frozenset({"whole_song", "restyle"})
_SPELLINGS = {"hiphop": "hip_hop", "r&b": "rnb", "r_and_b": "rnb", "randb": "rnb", "lo_fi": "lofi"}
MAX_COMPOSE = 16
MAX_REWRITES = 8


def normalize_genre(value: Any) -> str:
    """The style the caller named, as a genre id when it is one of ours. Free styles pass through."""
    text = str(value or "").strip().lower()[:40]
    flat = re.sub(r"[\s\-]+", "_", text)
    flat = _SPELLINGS.get(flat, flat)
    return flat if flat in _KNOWN else text


def known_genre(genre: str) -> bool:
    return genre in _KNOWN


def normalize_scope(value: Any) -> str:
    return value if value in _SCOPES else "whole_song"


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
                if part.get("reuse_variation") == "phrase":
                    kept["reuse_variation"] = "phrase"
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
            **({"harmony": section["harmony"]} if section.get("harmony") is not None else {}),
            "parts": parts,
        })
    if not sections:
        return None, ["the plan needs at least one section with a drum, bass, chord, pad, melody, lead, or arp part"]
    if not any(not part.get("reuse_from_section") for section in sections for part in section["parts"]):
        return None, ["the plan only copies earlier parts and never writes a new one"]
    share_rows(sections)
    supplied_project = raw.get("project")
    project_in = supplied_project if isinstance(supplied_project, dict) else {}
    project, key_notes = _project(project_in, snapshot, genre, sections)
    for section in sections:
        if "harmony" in section and (problem := harmony_problem(section["harmony"], project)):
            return None, [f"{section['name']} harmony: {problem}"]
    warnings.extend(key_notes)
    if length_seconds:
        bar_seconds = beats_per_bar(project["meter"]) * 60.0 / project["tempo_bpm"]
        sections = fit_length(sections, round(float(length_seconds) / bar_seconds))
        project["length_bars"] = min(512, _end_bar(sections))
    rows = _rows(raw.get("rows"), sections)
    style = [str(tag)[:40] for tag in (raw.get("style_tags") or [genre]) if str(tag).strip()][:8]
    if genre and genre not in style:
        style = [genre, *style][:8]
    supplied_mix = raw.get("mix")
    mix_in = supplied_mix if isinstance(supplied_mix, dict) else {}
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
    *,
    genre: str,
    scope: str,
    snapshot: dict[str, Any],
    key_tempo: dict[str, Any],
    roles: dict[str, Any],
    manifest: dict[str, Any],
    run_id: str,
) -> dict[str, Any]:
    """The plan used when no improve planner answers: mix and master what's there.

    A restyle also moves the tempo into the genre's range and works on a copy so
    the user can compare.
    """
    known = known_genre(genre)
    wide = scope == "restyle"
    tempo = _restyle_tempo(snapshot, genre) if wide and known else None
    project = _snapshot_project(snapshot, tempo=tempo)
    detected = _detected(key_tempo, roles)
    label = genre.replace("_", " ") if known else ""
    changes = []
    if tempo is not None:
        changes.append({
            "change_id": stable_id(run_id, "diff:tempo"),
            "kind": "tempo",
            "description": f"Move the tempo to {tempo:g} BPM, inside the {label} range.",
        })
    changes.append({
        "change_id": stable_id(run_id, "diff:mix"),
        "kind": "mix",
        "description": f"Mix toward the {label} targets." if known else "Balance what's already here.",
    })
    changes.append({
        "change_id": stable_id(run_id, "diff:master"),
        "kind": "master",
        "description": "Check loudness and true peak on a short preview.",
    })
    can_copy = "project.duplicate" in set(manifest.get("commands") or [])
    copy = wide and can_copy
    where = "a copy" if copy else "the original"
    if tempo is not None:
        summary = f"On {where}, I'll move the tempo to {tempo:g} BPM and mix toward {label}, then check the loudness. The parts keep their notes."
    elif wide:
        summary = f"On {where}, I'll mix what's already here and check the loudness. The parts keep their notes and tempo."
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
        "title": (f"{label} mix" if known else "Mix")[:80],
        "analysis_summary": detected[:800],
        "changes": changes,
        "project": project,
        "style_tags": [genre] if genre else [],
        "sections": [],
        "rows": [],
        "rewrites": [],
        "mix": {"profile": profile_for(genre), "targets": targets_for(genre)},
        "summary": summary,
        "feasibility": {"ok": True, "notes": notes},
        "work_on_copy": copy,
    }


def normalize_improve(raw: Any, *, base: dict[str, Any], snapshot: dict[str, Any], manifest: dict[str, Any],
                      run_id: str) -> tuple[dict[str, Any] | None, list[str]]:
    """Check the improve planner's change list against the project and layer it on the base plan.

    Mix and master always run after the changes, so the base keeps those steps.
    Errors name what to fix, so the planner can repair the plan once.
    """
    if not isinstance(raw, dict):
        return None, ["plan must be an object"]
    allowed = set(manifest.get("commands") or [])
    clips = {str(clip["clip_id"]): clip for clip in snapshot.get("clips") or [] if isinstance(clip, dict) and clip.get("clip_id")}
    rows = {row.get("row_id"): row for row in snapshot.get("rows") or [] if isinstance(row, dict)}
    errors: list[str] = []
    notes = list((base.get("feasibility") or {}).get("notes") or [])
    project = dict(base["project"])
    current = float((snapshot.get("project") or {}).get("tempo_bpm") or project["tempo_bpm"])
    project["tempo_bpm"] = current
    changes: list[dict[str, Any]] = []
    rewrites: list[dict[str, Any]] = []
    described: dict[str, str | None] = {"mix": None, "master": None}
    tempo = raw.get("tempo_bpm")
    if tempo is not None:
        try:
            bpm = round(float(tempo), 2)
        except (TypeError, ValueError):
            bpm = None
        if bpm is None or not 40 <= bpm <= 240:
            errors.append("tempo_bpm must be a number from 40 to 240, or null to keep the tempo")
        elif abs(bpm - current) > 0.05:
            if "project.set_tempo" in allowed:
                project["tempo_bpm"] = bpm
                changes.append({"change_id": stable_id(run_id, "diff:tempo"), "kind": "tempo", "description": f"Move the tempo from {current:g} to {bpm:g} BPM."})
            else:
                notes.append("This device cannot change the tempo, so it stays where it is.")
    for change in raw.get("changes") or []:
        if not isinstance(change, dict):
            continue
        kind = str(change.get("kind") or "")
        description = str(change.get("description") or "").strip()[:300]
        if kind in described:
            described[kind] = described[kind] or description or None
            continue
        if kind != "replace_part":
            errors.append(f"{kind or 'a change'} is not a change this plan can make; use replace_part, mix or master, and tempo_bpm")
            continue
        targets = [target for target in change.get("targets") or [] if isinstance(target, dict)]
        clip_id = str(next((target.get("clip_id") for target in targets if target.get("clip_id")), change.get("clip_id") or ""))
        clip = clips.get(clip_id)
        if clip is None:
            errors.append(f"clip {clip_id or '(none)'} is not in the project; replace_part needs a clip_id from the clips list")
            continue
        if clip.get("kind") not in (None, "midi"):
            errors.append(f"clip {clip_id} is audio; replace_part rewrites MIDI clips only")
            continue
        role = _ALIAS.get(str(change.get("role") or "").strip().lower(), str(change.get("role") or "").strip().lower())
        if role not in _COMPOSABLE:
            errors.append(f"replace_part on clip {clip_id} needs a role: one of {', '.join(COMPOSABLE)}")
            continue
        brief = str(change.get("brief") or description).strip()[:600]
        if not brief:
            errors.append(f"replace_part on clip {clip_id} needs a brief that says what the new version should do")
            continue
        if any(item["clip_id"] == clip_id for item in rewrites):
            continue
        row = rows.get(clip.get("row_id")) or {}
        rewrites.append({
            "clip_id": clip_id,
            "role": role,
            "brief": brief,
            "label": str(clip.get("name") or row.get("name") or clip_id)[:60],
            "row_name": str(row.get("name") or _title(role))[:80],
            "start_beat": float(clip.get("start_beat") or 0),
        })
        changes.append({
            "change_id": stable_id(run_id, f"diff:part:{clip_id}"),
            "kind": "replace_part",
            "description": (description or brief)[:300],
            "targets": [{"clip_id": clip_id}],
        })
    if len(rewrites) > MAX_REWRITES:
        errors.append(f"rewrite at most {MAX_REWRITES} clips in one plan")
    if rewrites and "midi.replace_notes" not in allowed:
        notes.append("This device cannot rewrite notes, so the parts keep theirs.")
        changes = [change for change in changes if change["kind"] != "replace_part"]
        rewrites = []
    if errors:
        return None, errors
    for change in base["changes"]:
        if change["kind"] in described:
            changes.append({**change, "description": described[change["kind"]] or change["description"]})
    summary = str(raw.get("summary") or "").strip()[:600] or base["summary"]
    style = [str(tag)[:40] for tag in raw.get("style_tags") or [] if str(tag).strip()][:8] or list(base.get("style_tags") or [])
    return {
        **base,
        "title": str(raw.get("title") or base["title"])[:80],
        "analysis_summary": str(raw.get("analysis_summary") or base["analysis_summary"])[:800],
        "changes": changes,
        "project": project,
        "style_tags": style,
        "rewrites": rewrites,
        "summary": summary,
        "feasibility": {"ok": True, "notes": list(dict.fromkeys(notes))},
    }, []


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
        have_key, have_scale, known = project_key(project)
        have = (have_key, have_scale) if known else None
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
    """One compose job per new part, drums before bass before chords, capped at 16.

    An improve plan rewrites existing clips from their own notes instead.
    """
    if plan.get("kind") == "diff":
        return _rewrite_jobs(plan, snapshot)
    bar = beats_per_bar(plan["project"]["meter"])
    names = _names(snapshot)
    jobs = []
    for section_index, section in enumerate(plan["sections"]):
        start = (int(section["start_bar"]) - 1) * bar
        harmony = section.get("harmony") or default_harmony(plan["project"])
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
                    "mood_tags": list(plan.get("mood_tags") or [])[:8],
                    "density": part.get("density") or section.get("density") or "med",
                    "start_beat": start,
                    "energy": section.get("energy", 0.5),
                    "section": {"name": section["name"], "index": section_index, "function": section["function"]},
                    "harmony": harmony,
                    "destination": destination,
                },
                "user_text": " ".join(bit for bit in (plan.get("summary"), section["name"], note, follow) if bit),
            })
    jobs.sort(key=lambda job: (COMPOSABLE.index(job["role"]), job["start_beat"], job["section"]))
    return jobs[:MAX_COMPOSE]


def _rewrite_jobs(plan: dict[str, Any], snapshot: dict[str, Any]) -> list[dict[str, Any]]:
    """Find each planned clip again; a project copy may have given it a new id."""
    clips = [clip for clip in snapshot.get("clips") or [] if isinstance(clip, dict) and clip.get("clip_id")]
    names = _names(snapshot)
    jobs = []
    for rewrite in plan.get("rewrites") or []:
        clip = next((clip for clip in clips if str(clip["clip_id"]) == rewrite["clip_id"]), None)
        if clip is None:
            row_id = names.get(rewrite["row_name"].lower())
            clip = next((clip for clip in clips if clip.get("row_id") == row_id and abs(float(clip.get("start_beat") or 0) - rewrite["start_beat"]) < 0.01), None)
        if clip is None:
            continue
        jobs.append({
            "section": rewrite["label"],
            "role": rewrite["role"],
            "row_name": rewrite["row_name"],
            "start_beat": rewrite["start_beat"],
            "args": {"role": rewrite["role"], "clip_id": str(clip["clip_id"]), "brief": rewrite["brief"], "style_tags": list(plan.get("style_tags") or [])[:8]},
            "user_text": rewrite["brief"],
        })
    jobs.sort(key=lambda job: (COMPOSABLE.index(job["role"]), job["start_beat"], job["section"]))
    return jobs[:MAX_REWRITES]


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
    """Bind a phrase only to a unique row with its exact name and instrument."""
    bound = []
    for command in commands:
        dest = (command.get("args") or {}).get("destination") or {}
        request = dest.get("new_row") if embedded_row_key(command) else None
        rows = [row["row_id"] for row in snapshot.get("rows") or [] if request and _matches_embedded_row(row, request)]
        if len(rows) != 1:
            bound.append(command)
            continue
        bound.append({**command, "args": {**command["args"], "destination": {"row_id": rows[0]}}})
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


class PhysicalClip(TypedDict):
    clip_id: str
    row_id: int
    offset_beats: float
    length_beats: float


class LogicalPart(TypedDict):
    clips: list[PhysicalClip]
    length_beats: float
    expected_clips: int


def part_key(section: str, role: str, row_name: str | None = None) -> str:
    return f"{section}\n{role}" + (f"\n{row_name.casefold()}" if row_name else "")


def find_reuse_source(plan: dict[str, Any], made: dict[str, Any], part: dict[str, Any]) -> dict[str, Any]:
    section, role = part["reuse_from_section"], part["role"]
    origin = made.get(part_key(section, role, part.get("row_name")))
    if origin is not None:
        return origin
    legacy = made.get(part_key(section, role))
    if not legacy:
        return {}
    source = next((item for item in plan.get("sections") or [] if item["name"] == section), {})
    # Older checkpoints stored one clip per role. Layered roles in those checkpoints are ambiguous.
    if sum(item["role"] == role for item in source.get("parts") or []) > 1:
        return {}
    return legacy


def record_part_clips(
    planned: list[tuple[dict[str, Any], dict[str, Any]]],
    placed: list[tuple[dict[str, Any], dict[str, Any], dict[str, Any]]],
    snapshot: dict[str, Any] | None,
    *, previous: set[str],
) -> dict[str, LogicalPart]:
    """Associate verified commands with every physical clip in a logical part."""
    parts: dict[str, LogicalPart] = {}
    for job, command in planned:
        if command["name"] != "midi.create_clip":
            continue
        args = command["args"]
        record = parts.setdefault(part_key(job["section"], job["role"], job.get("row_name")),
                                  {"clips": [], "length_beats": 0., "expected_clips": 0})
        record["length_beats"] = max(record["length_beats"], args["start_beat"] - job["start_beat"] + args["length_beats"])
        record["expected_clips"] += 1
    for job, command, receipt in placed:
        if command["name"] != "midi.create_clip" or not receipt.get("ok"):
            continue
        args = command["args"]
        outputs = receipt.get("outputs") or {}
        readback = receipt.get("readback") or {}
        destination = args["destination"]
        clip_id = outputs.get("midi_clip") or readback.get("clip_id")
        row_id = next((row for row in (outputs.get("midi_row"), outputs.get("row"), readback.get("row_id"), destination.get("row_id"))
                       if type(row) is int), None)
        if snapshot is not None and (not isinstance(clip_id, str) or row_id is None):
            row_ids = {row_id} if row_id is not None else {
                row["row_id"] for row in snapshot.get("rows") or [] if _matches_embedded_row(row, destination.get("new_row") or {})
            }
            found = [clip for clip in snapshot.get("clips") or [] if isinstance(clip, dict) and clip.get("kind") == "midi"
                     and isinstance(clip.get("clip_id"), str) and clip["clip_id"] not in previous and clip.get("row_id") in row_ids
                     and (not clip_id or clip["clip_id"] == clip_id)
                     and _same_beat(clip.get("start_beat"), args["start_beat"])
                     and _same_beat(clip.get("length_beats"), args["length_beats"])
                     and clip.get("note_count") == len(args["notes"])]
            if len(found) == 1:
                clip_id, row_id = found[0]["clip_id"], found[0]["row_id"]
        if isinstance(clip_id, str) and clip_id and type(row_id) is int and clip_id not in previous:
            record = parts[part_key(job["section"], job["role"], job.get("row_name"))]
            if not any(clip["clip_id"] == clip_id for clip in record["clips"]):
                record["clips"].append({"clip_id": clip_id, "row_id": row_id,
                                        "offset_beats": args["start_beat"] - job["start_beat"], "length_beats": args["length_beats"]})
    for record in parts.values():
        record["clips"].sort(key=lambda clip: (clip["offset_beats"], clip["row_id"], clip["clip_id"]))
    return parts


def _same_beat(value: Any, expected: float) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isclose(value, expected, rel_tol=0., abs_tol=.002)


def _matches_embedded_row(row: Any, requested: dict[str, Any]) -> bool:
    return (isinstance(row, dict) and type(row.get("row_id")) is int and row.get("kind") == "midi"
            and isinstance(requested.get("name"), str)
            and str(row.get("name") or "").strip().casefold() == requested["name"].strip().casefold()
            and row.get("instrument_id") == requested.get("instrument_id"))


def reusable_clips(origin: dict[str, Any], *, target_length: float,
                   snapshot: dict[str, Any] | None = None, source_start: float | None = None) -> list[PhysicalClip]:
    """Verify that every physical clip still occupies the recorded part window."""
    clips: list[PhysicalClip]
    if "clips" in origin:
        clips = origin["clips"]
        if not clips or len(clips) != origin.get("expected_clips") or origin["length_beats"] > target_length + .002:
            return []
    elif isinstance(origin.get("clip_id"), str) and type(origin.get("row_id")) is int:
        # Old checkpoints only recorded one clip.
        clips = [{"clip_id": origin["clip_id"], "row_id": origin["row_id"], "offset_beats": 0., "length_beats": 0.}]
    else:
        return []
    if snapshot is None:
        return clips
    by_id = {clip.get("clip_id"): clip for clip in snapshot.get("clips") or [] if isinstance(clip, dict)}
    verified: list[PhysicalClip] = []
    for clip in clips:
        current = by_id.get(clip["clip_id"]) or {}
        offset, length = clip["offset_beats"], current.get("length_beats")
        if (current.get("kind") != "midi" or current.get("row_id") != clip["row_id"] or not isinstance(length, (int, float))
                or isinstance(length, bool) or not 0. < length <= target_length - offset + .002 or offset < -.002
                or (clip["length_beats"] and not _same_beat(length, clip["length_beats"]))
                or (source_start is not None and not _same_beat(current.get("start_beat"), source_start + offset))):
            return []
        verified.append({**clip, "length_beats": length})
    return verified


def arrangement_commands(plan: dict[str, Any], made: dict[str, dict[str, Any]], manifest: dict[str, Any],
                         *, snapshot: dict[str, Any] | None = None, skipped: list[str] | None = None,
                         reuse_evidence: list[dict[str, Any]] | None = None) -> list[dict[str, Any]]:
    """Copy complete parts, retaining each clip's section-relative offset."""
    bar = beats_per_bar(plan["project"]["meter"])
    commands = []
    sections = plan.get("sections") or []
    sources = {section["name"]: (section["start_bar"] - 1) * bar for section in sections}
    for section in sections:
        start = (section["start_bar"] - 1) * bar
        for part in section["parts"]:
            source = part.get("reuse_from_section")
            if not source or part.get("reuse_variation") == "phrase":
                continue
            origin = find_reuse_source(plan, made, part)
            clips = reusable_clips(origin, target_length=section["length_bars"] * bar, snapshot=snapshot, source_start=sources.get(source))
            if not clips or "clip.duplicate_to" not in (manifest.get("commands") or []):
                if skipped is not None:
                    skipped.append(f"the {part['role']} reuse in {section['name']}")
                continue
            commands.extend({"name": "clip.duplicate_to", "args": {
                "clip_id": clip["clip_id"], "destination_row_id": clip["row_id"], "start_beat": start + clip["offset_beats"],
            }} for clip in clips)
            if reuse_evidence is not None:
                reuse_evidence.append({"section": section["name"], "source_section": source, "role": part["role"],
                                       "row_name": part["row_name"], "mode": "repeat", "verified_segments": len(clips)})
    return commands


def _snapshot_project(snapshot: dict[str, Any], *, tempo: float | None) -> dict[str, Any]:
    project = snapshot.get("project") or {}
    key, scale, _known = project_key(project)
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


def _restyle_tempo(snapshot: dict[str, Any], genre: str) -> float | None:
    """The genre's middle tempo, unless the song already sits inside the genre's range."""
    row = next((item for item in GENRES if item["genre"] == genre), None)
    if row is None:
        return None
    current = (snapshot.get("project") or {}).get("tempo_bpm")
    if isinstance(current, (int, float)) and int(row["tempo_min"]) <= float(current) <= int(row["tempo_max"]):
        return None
    return _GENRE_TEMPO[genre]


def _detected(key_tempo: dict[str, Any], roles: dict[str, Any]) -> str:
    """What the analysis found, saying when a value is an estimate or missing."""
    raw_key, raw_tempo = key_tempo.get("key"), key_tempo.get("tempo")
    key = raw_key if isinstance(raw_key, dict) else {}
    tempo = raw_tempo if isinstance(raw_tempo, dict) else {}
    if key.get("tonic") and key.get("mode"):
        named = f"{key['tonic']} {key['mode']}"
        key_text = f"The key looks like {named} (estimate)." if key.get("source") == "estimate" else f"The project is in {named}."
    else:
        key_text = "No key is set."
    bpm = tempo.get("bpm")
    tempo_text = f" Tempo is {float(bpm):g} BPM." if isinstance(bpm, (int, float)) and not isinstance(bpm, bool) else ""
    names = [str(row.get("role")) for row in (roles.get("rows") or []) if isinstance(row, dict) and row.get("role")]
    role_text = f" Roles: {', '.join(names)}." if names else ""
    return f"{key_text}{tempo_text}{role_text}"


def _project(raw: dict[str, Any], snapshot: dict[str, Any], genre: str, sections: list[dict[str, Any]]) -> tuple[dict[str, Any], list[str]]:
    notes: list[str] = []
    current_key, current_scale, _known = project_key(snapshot.get("project") or {})
    key = str(raw.get("key") or current_key)
    if key not in TONICS:
        key = current_key
    scale = str(raw.get("scale") or current_scale)
    if scale not in SCALES:
        scale = "minor" if "min" in scale else "major"
    if scale not in {"major", "minor"}:
        notes.append(f"The project stores major or minor, so the parts are written in {key} {'major' if scale == 'major' else 'minor'}.")
    raw_meter = raw.get("meter")
    meter_in = raw_meter if isinstance(raw_meter, dict) else {}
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
