"""Command handlers for the fake client: one function per catalog command.

Each handler receives the project and validated args and returns a receipt
body: {"outputs": {...}, "readback": {...}}. It raises CommandError with a
frame error code when preparation or application fails. The executor
(engine.py) wraps a batch in a transaction, so handlers mutate freely.

Semantics follow the V3 Flutter handlers where they exist; staged jobs
(export, stems, audio->MIDI) are simulated synchronously here.
"""
from __future__ import annotations

import random
from collections.abc import Callable
from typing import Any

from . import catalog
from .model import Clip, EffectInstance, Group, MidiNote, Project, Row


class CommandError(Exception):
    def __init__(self, code: str, message: str, **details: Any):
        super().__init__(message)
        self.code = code
        self.message = message
        self.details = details


Handler = Callable[[Project, dict[str, Any], dict[str, Any]], dict[str, Any]]
HANDLERS: dict[str, Handler] = {}


def handler(name: str):
    def deco(fn: Handler) -> Handler:
        HANDLERS[name] = fn
        return fn
    return deco


# ---- resolution helpers ----------------------------------------------------

def _row(p: Project, row_id: int) -> Row:
    row = p.rows.get(row_id)
    if row is None:
        raise CommandError("prepare_failed", f"row {row_id} does not exist", row_id=row_id)
    return row


def _clip(p: Project, clip_id: str) -> Clip:
    clip = p.clips.get(clip_id)
    if clip is None:
        raise CommandError("prepare_failed", f"clip {clip_id} does not exist", clip_id=clip_id)
    return clip


def _midi_clip(p: Project, clip_id: str) -> Clip:
    clip = _clip(p, clip_id)
    if clip.kind != "midi":
        raise CommandError("prepare_failed", f"clip {clip_id} is not a MIDI clip")
    return clip


def _audio_clip(p: Project, clip_id: str) -> Clip:
    clip = _clip(p, clip_id)
    if clip.kind != "audio":
        raise CommandError("prepare_failed", f"clip {clip_id} is not an audio clip")
    return clip


def _resolve_row_target(p: Project, args: dict, outputs: dict) -> Row:
    """Accept row_id or row_ref {command_id, output} (resource-ref surface)."""
    if "row_id" in args:
        return _row(p, args["row_id"])
    ref = args.get("row_ref")
    if ref:
        produced = outputs.get(ref["command_id"], {})
        row_id = produced.get(ref["output"]) or produced.get("row")
        if row_id is None:
            raise CommandError("prepare_failed", f"row_ref to {ref['command_id']} has no row output")
        return _row(p, row_id)
    raise CommandError("invalid_args", "row target missing")


def _resolve_destination(p: Project, dest: dict, kind: str, default_instrument: str | None = None) -> Row:
    if "row_id" in dest:
        row = _row(p, dest["row_id"])
        if row.kind != kind:
            raise CommandError("prepare_failed", f"row {row.row_id} is a {row.kind} row, need {kind}")
        return row
    new_row = dest["new_row"]
    instrument_id = new_row.get("instrument_id", default_instrument)
    if kind == "midi":
        if not instrument_id or catalog.instrument(instrument_id) is None:
            raise CommandError("prepare_failed", f"unknown instrument {instrument_id}")
    return _create_row(p, new_row["name"], kind, instrument_id if kind == "midi" else None)


def _create_row(p: Project, name: str, kind: str, instrument_id: str | None, position: dict | None = None) -> Row:
    row = Row(row_id=p.new_row_id(), name=name, kind=kind, instrument_id=instrument_id)  # type: ignore[arg-type]
    p.rows[row.row_id] = row
    if position and position.get("kind") in ("before", "after"):
        anchor = position["row_id"]
        if anchor not in p.row_order:
            raise CommandError("prepare_failed", f"anchor row {anchor} does not exist")
        idx = p.row_order.index(anchor) + (1 if position["kind"] == "after" else 0)
        p.row_order.insert(idx, row.row_id)
    else:
        p.row_order.append(row.row_id)
    return row


def _check_pitches(instrument_id: str | None, notes: list[dict]) -> None:
    inst = catalog.instrument(instrument_id) if instrument_id else None
    ranges = inst.get("playable_pitch_ranges") if inst else None
    if not ranges:
        return
    for n in notes:
        if not any(lo <= n["pitch"] <= hi for lo, hi in ranges):
            raise CommandError("prepare_failed", f"pitch {n['pitch']} outside playable range of {instrument_id}", pitch=n["pitch"])


def _notes_from(args_notes: list[dict], clip_len: float) -> list[MidiNote]:
    out = []
    for n in args_notes:
        if n["start_beat"] + n["length_beats"] > clip_len + 1e-6:
            raise CommandError("prepare_failed", "note ends beyond clip length")
        out.append(MidiNote(n["pitch"], float(n["start_beat"]), float(n["length_beats"]), float(n.get("velocity", 0.8))))
    return out


def _readback_row(row: Row) -> dict:
    return row.to_json()


def _readback_clip(clip: Clip) -> dict:
    return clip.to_json(include_notes=False)


# ---- project / transport ----------------------------------------------------

@handler("project.set_tempo")
def _(p, a, o):
    before = p.tempo_bpm
    p.tempo_bpm = float(a["bpm"])
    return {"readback": {"tempo_bpm": p.tempo_bpm}, "before": {"tempo_bpm": before}}


@handler("project.set_tempo_from_clip")
def _(p, a, o):
    clip = _audio_clip(p, a["clip_id"])
    if not clip.source_tempo_bpm:
        raise CommandError("prepare_failed", "clip has no detected source tempo")
    p.tempo_bpm = clip.source_tempo_bpm
    clip.tempo_follow_mode = a["mode"]
    return {"readback": {"tempo_bpm": p.tempo_bpm, "clip": _readback_clip(clip)}}


@handler("project.set_key")
def _(p, a, o):
    before = p.key_label
    p.key_tonic, p.key_mode = a["tonic"], a["mode"]
    return {"readback": {"key": p.key_label}, "before": {"key": before}}


@handler("project.set_time_signature")
def _(p, a, o):
    p.meter_numerator, p.meter_denominator = a["numerator"], a["denominator"]
    return {"readback": {"meter": [p.meter_numerator, p.meter_denominator]}}


@handler("project.duplicate")
def _(p, a, o):
    """The batch snapshot is the original. The live project is the copy."""
    p.ab_label = str(a["label"])[:80]
    if not str(p.project_id).endswith("_b"):
        p.project_id = f"{p.project_id}_b"
    return {"readback": {"project_id": p.project_id, "label": p.ab_label}}


@handler("project.export")
def _(p, a, o):
    if not p.clips:
        raise CommandError("prepare_failed", "nothing to export")
    rng = a.get("range")
    start = rng["start_beat"] if rng else 0.0
    end = rng["end_beat"] if rng else p.length_beats()
    path = f"/fake/exports/{p.project_id}_{a['purpose']}.{a['format']}"
    seconds = (end - start) * 60.0 / p.tempo_bpm
    return {"outputs": {"file": path}, "readback": {"path": path, "seconds": round(seconds, 2), "format": a["format"], "sample_rate": a["sample_rate"]}, "job": True}


@handler("transport.set_playing")
def _(p, a, o):
    p.transport.playing = a["playing"]
    return {"readback": {"playing": p.transport.playing}}


@handler("transport.restart")
def _(p, a, o):
    p.transport.playhead_beat = 0.0
    return {"readback": {"playhead_beat": 0.0}}


@handler("transport.set_loop_enabled")
def _(p, a, o):
    p.transport.loop_enabled = a["enabled"]
    return {"readback": {"loop_enabled": a["enabled"]}}


@handler("transport.set_metronome_enabled")
def _(p, a, o):
    p.transport.metronome_enabled = a["enabled"]
    return {"readback": {"metronome_enabled": a["enabled"]}}


# ---- rows ------------------------------------------------------------------

@handler("row.create")
def _(p, a, o):
    lane = a["lane"]
    kind = lane["kind"]
    instrument_id = lane.get("instrument_id") if kind == "midi" else None
    if kind == "midi" and catalog.instrument(instrument_id or "") is None:
        raise CommandError("prepare_failed", f"unknown instrument {instrument_id}")
    row = _create_row(p, a["name"], kind, instrument_id, a.get("position"))
    return {"outputs": {"row": row.row_id, "midi_row" if kind == "midi" else "row": row.row_id}, "readback": _readback_row(row)}


@handler("row.delete")
def _(p, a, o):
    row = _row(p, a["row_id"])
    if len(p.rows) <= 1:
        raise CommandError("prepare_failed", "at least one row must remain")
    for cid in [c.clip_id for c in p.clips_on_row(row.row_id)]:
        del p.clips[cid]
    for g in p.groups.values():
        if row.row_id in g.row_ids:
            g.row_ids.remove(row.row_id)
    p.row_order.remove(row.row_id)
    del p.rows[row.row_id]
    return {"readback": {"row_id": row.row_id, "exists": False}, "before": _readback_row(row)}


def _simple_row_setter(name: str, field: str, arg: str, clamp: tuple[float, float] | None = None, relative: bool = False):
    @handler(name)
    def _(p, a, o):
        row = _row(p, a["row_id"])
        before = getattr(row, field)
        value = before + a[arg] if relative else a[arg]
        if clamp and isinstance(value, (int, float)):
            value = max(clamp[0], min(clamp[1], value))
        setattr(row, field, value)
        return {"readback": {field: getattr(row, field)}, "before": {field: before}}


_simple_row_setter("row.set_gain_db", "gain_db", "gain_db", (-60, 12))


@handler("project.set_master_gain_db")
def _(p, a, o):
    raise CommandError("unsupported", "Verified whole-song gain requires a native audition.")

_simple_row_setter("row.adjust_gain_db", "gain_db", "delta_db", (-60, 12), relative=True)
_simple_row_setter("row.set_pan", "pan", "pan_signed", (-1, 1))
_simple_row_setter("row.adjust_pan", "pan", "delta_signed", (-1, 1), relative=True)
_simple_row_setter("row.set_muted", "muted", "muted")
_simple_row_setter("row.set_soloed", "soloed", "soloed")
_simple_row_setter("row.rename", "name", "new_name")
_simple_row_setter("row.set_color", "color", "color")
_simple_row_setter("row.set_role_override", "role_override", "role")


@handler("row.select")
def _(p, a, o):
    _row(p, a["row_id"])
    p.selection = {"row_ids": [a["row_id"]], "clip_ids": []}
    return {"readback": {"selection": p.selection}}


@handler("row.set_instrument")
def _(p, a, o):
    row = _row(p, a["row_id"])
    if row.kind != "midi":
        raise CommandError("prepare_failed", "instrument can only be set on a MIDI row")
    if catalog.instrument(a["instrument_id"]) is None:
        raise CommandError("prepare_failed", f"unknown instrument {a['instrument_id']}")
    row.instrument_id = a["instrument_id"]
    for c in p.clips_on_row(row.row_id):
        c.instrument_id = a["instrument_id"]
    return {"readback": {"instrument_id": row.instrument_id}}


@handler("row.apply_phone_mic_cleanup")
def _(p, a, o):
    row = _row(p, a["row_id"])
    if row.kind != "audio":
        raise CommandError("prepare_failed", "phone mic cleanup needs an audio row")
    inst = EffectInstance(p.new_id("fx"), "mixroom.phone_cleanup", {"amount": 0.7})
    row.effects.append(inst)
    return {"outputs": {"effect_instance": inst.effect_instance_id}, "readback": _readback_row(row)}


# ---- groups ----------------------------------------------------------------

@handler("group.create")
def _(p, a, o):
    for rid in a["row_ids"]:
        _row(p, rid)
    g = Group(p.new_id("grp"), a.get("name") or "Group", list(a["row_ids"]))
    p.groups[g.group_id] = g
    for rid in a["row_ids"]:
        p.rows[rid].group_id = g.group_id
    return {"outputs": {"group": g.group_id}, "readback": {"group_id": g.group_id, "row_ids": g.row_ids}}


@handler("group.remove_row")
def _(p, a, o):
    g = p.groups.get(a["group_id"])
    if g is None or a["row_id"] not in g.row_ids:
        raise CommandError("prepare_failed", "row not in group")
    g.row_ids.remove(a["row_id"])
    p.rows[a["row_id"]].group_id = None
    return {"readback": {"group_id": g.group_id, "row_ids": g.row_ids}}


@handler("group.set_collapsed")
def _(p, a, o):
    g = p.groups.get(a["group_id"])
    if g is None:
        raise CommandError("prepare_failed", "group does not exist")
    g.collapsed = a["collapsed"]
    return {"readback": {"collapsed": g.collapsed}}


# ---- clips -----------------------------------------------------------------

@handler("clip.delete")
def _(p, a, o):
    clip = _clip(p, a["clip_id"])
    del p.clips[clip.clip_id]
    return {"readback": {"clip_id": clip.clip_id, "exists": False}, "before": _readback_clip(clip)}


@handler("clip.move_by_beats")
def _(p, a, o):
    clip = _clip(p, a["clip_id"])
    if clip.start_beat + a["delta_beats"] < 0:
        raise CommandError("prepare_failed", "clip would start before beat 0")
    clip.start_beat += a["delta_beats"]
    return {"readback": _readback_clip(clip)}


@handler("clip.move_to_row")
def _(p, a, o):
    clip = _clip(p, a["clip_id"])
    if "destination_row_id" in a:
        target = _row(p, a["destination_row_id"])
    else:
        idx = p.row_order.index(clip.row_id) + a["delta_rows"]
        if not 0 <= idx < len(p.row_order):
            raise CommandError("prepare_failed", "no row at that offset")
        target = p.rows[p.row_order[idx]]
    if target.kind != clip.kind:
        raise CommandError("prepare_failed", f"cannot move a {clip.kind} clip to a {target.kind} row")
    clip.row_id = target.row_id
    if clip.kind == "midi":
        clip.instrument_id = target.instrument_id
    return {"readback": _readback_clip(clip)}


@handler("clip.trim_to_range")
def _(p, a, o):
    clip = _clip(p, a["clip_id"])
    s, e = a["start_beat"], a["end_beat"]
    if not (clip.start_beat <= s < e <= clip.start_beat + clip.length_beats + 1e-9):
        raise CommandError("prepare_failed", "range outside clip")
    offset = s - clip.start_beat
    if clip.kind == "midi":
        clip.notes = [MidiNote(n.pitch, n.start_beat - offset, n.length_beats, n.velocity) for n in clip.notes if s - clip.start_beat <= n.start_beat < e - clip.start_beat]
    clip.start_beat, clip.length_beats = s, e - s
    return {"readback": _readback_clip(clip)}


@handler("clip.split_at")
def _(p, a, o):
    clip = _clip(p, a["clip_id"])
    at = a["at_beat"]
    if not (clip.start_beat < at < clip.start_beat + clip.length_beats):
        raise CommandError("prepare_failed", "split point outside clip")
    local = at - clip.start_beat
    right = Clip(p.new_id("clip"), clip.row_id, clip.kind, at, clip.length_beats - local, clip.name + " (2)",
                 asset_id=clip.asset_id, instrument_id=clip.instrument_id, gain_db=clip.gain_db)
    if clip.kind == "midi":
        right.notes = [MidiNote(n.pitch, n.start_beat - local, n.length_beats, n.velocity) for n in clip.notes if n.start_beat >= local]
        clip.notes = [n for n in clip.notes if n.start_beat < local]
    clip.length_beats = local
    p.clips[right.clip_id] = right
    return {"outputs": {"clips": [clip.clip_id, right.clip_id]}, "readback": {"left": _readback_clip(clip), "right": _readback_clip(right)}}


@handler("clip.duplicate_to")
def _(p, a, o):
    clip = _clip(p, a["clip_id"])
    row = _row(p, a["destination_row_id"])
    if row.kind != clip.kind:
        raise CommandError("prepare_failed", "row kind mismatch")
    dup = Clip(p.new_id("clip"), row.row_id, clip.kind, a["start_beat"], clip.length_beats, clip.name + " copy",
               asset_id=clip.asset_id, instrument_id=row.instrument_id if clip.kind == "midi" else None,
               notes=[MidiNote(n.pitch, n.start_beat, n.length_beats, n.velocity) for n in clip.notes], gain_db=clip.gain_db)
    p.clips[dup.clip_id] = dup
    return {"outputs": {"clip": dup.clip_id}, "readback": _readback_clip(dup)}


@handler("clip.glue")
def _(p, a, o):
    clips = [_clip(p, cid) for cid in a["clip_ids"]]
    if len({c.row_id for c in clips}) != 1 or len({c.kind for c in clips}) != 1:
        raise CommandError("prepare_failed", "glue needs clips of one kind on one row")
    clips.sort(key=lambda c: c.start_beat)
    first = clips[0]
    end = max(c.start_beat + c.length_beats for c in clips)
    if first.kind == "midi":
        merged = []
        for c in clips:
            merged += [MidiNote(n.pitch, n.start_beat + (c.start_beat - first.start_beat), n.length_beats, n.velocity) for n in c.notes]
        first.notes = sorted(merged, key=lambda n: n.start_beat)
    first.length_beats = end - first.start_beat
    if a.get("label"):
        first.name = a["label"]
    for c in clips[1:]:
        del p.clips[c.clip_id]
    return {"outputs": {"clip": first.clip_id}, "readback": _readback_clip(first)}


def _audio_setter(name: str, field: str, arg: str, relative: bool = False):
    @handler(name)
    def _(p, a, o):
        clip = _audio_clip(p, a["clip_id"])
        before = getattr(clip, field)
        setattr(clip, field, before + a[arg] if relative else a[arg])
        return {"readback": _readback_clip(clip), "before": {field: before}}


_audio_setter("clip.set_pitch_semitones", "pitch_semitones", "pitch_semitones")
_audio_setter("clip.adjust_pitch_semitones", "pitch_semitones", "delta_semitones", relative=True)
_audio_setter("clip.set_source_tempo_bpm", "source_tempo_bpm", "source_tempo_bpm")
_audio_setter("clip.set_tempo_follow_mode", "tempo_follow_mode", "mode")


@handler("clip.set_timeline_length_beats")
def _(p, a, o):
    clip = _clip(p, a["clip_id"])
    clip.length_beats = a["length_beats"]
    return {"readback": _readback_clip(clip)}


@handler("clip.scale_timeline_length")
def _(p, a, o):
    clip = _clip(p, a["clip_id"])
    clip.length_beats *= a["factor"]
    return {"readback": _readback_clip(clip)}


@handler("clip.align_tempo_to_project")
def _(p, a, o):
    clip = _audio_clip(p, a["clip_id"])
    if not clip.source_tempo_bpm:
        raise CommandError("prepare_failed", "clip has no detected source tempo")
    clip.length_beats = clip.length_beats * (p.tempo_bpm / clip.source_tempo_bpm)
    clip.tempo_follow_mode = a["mode"]
    return {"readback": _readback_clip(clip)}


@handler("clip.trim_silence")
def _(p, a, o):
    clip = _audio_clip(p, a["clip_id"])
    trim = 0.25
    if a["edges"] in ("start", "both"):
        clip.start_beat += trim
        clip.length_beats -= trim
    if a["edges"] in ("end", "both"):
        clip.length_beats -= trim
    clip.length_beats = max(0.25, clip.length_beats)
    return {"readback": _readback_clip(clip)}


@handler("clip.align_first_sound")
def _(p, a, o):
    clip = _audio_clip(p, a["clip_id"])
    dest = a["destination"]
    beat = dest.get("beat", 0.0) if dest.get("kind") == "beat" else (p.transport.playhead_beat if dest.get("kind") == "playhead" else 0.0)
    clip.start_beat = max(0.0, beat)
    return {"readback": _readback_clip(clip)}


@handler("clip.separate_stems")
def _(p, a, o):
    clip = _audio_clip(p, a["clip_id"])
    src_row = p.rows[clip.row_id]
    created = []
    for stem in ("vocals", "instrumental"):
        row = _create_row(p, f"{src_row.name} {stem}", "audio", None, {"kind": "after", "row_id": src_row.row_id})
        c = Clip(p.new_id("clip"), row.row_id, "audio", clip.start_beat, clip.length_beats, f"{clip.name} {stem}", asset_id=f"{clip.asset_id}:{stem}")
        p.clips[c.clip_id] = c
        created.append((row, c))
    return {"outputs": {"clips": [c.clip_id for _, c in created], "vocals_row": created[0][0].row_id, "instrumental_row": created[1][0].row_id},
            "readback": {"clips": [_readback_clip(c) for _, c in created]}, "job": True}


@handler("clip.convert_to_midi")
def _(p, a, o):
    clip = _audio_clip(p, a["clip_id"])
    if catalog.instrument(a["instrument_id"]) is None:
        raise CommandError("prepare_failed", f"unknown instrument {a['instrument_id']}")
    row = _create_row(p, f"{p.rows[clip.row_id].name} MIDI", "midi", a["instrument_id"], {"kind": "after", "row_id": clip.row_id})
    rng = random.Random(hash(clip.clip_id) & 0xFFFF)
    notes = [MidiNote(60 + rng.choice([0, 2, 4, 5, 7, 9, 11]), b, 1.0, 0.8) for b in range(int(clip.length_beats))]
    c = Clip(p.new_id("clip"), row.row_id, "midi", clip.start_beat, clip.length_beats, clip.name + " (MIDI)", instrument_id=a["instrument_id"], notes=notes)
    p.clips[c.clip_id] = c
    return {"outputs": {"midi_clip": c.clip_id, "midi_row": row.row_id}, "readback": _readback_clip(c), "job": True}


# ---- MIDI ------------------------------------------------------------------

@handler("midi.create_clip")
def _(p, a, o):
    destination = a["destination"]
    if "row_ref" in destination:
        destination = {"row_id": _resolve_row_target(p, destination, o).row_id}
    row = _resolve_destination(p, destination, "midi")
    _check_pitches(row.instrument_id, a["notes"])
    clip = Clip(p.new_id("clip"), row.row_id, "midi", a["start_beat"], a["length_beats"], f"{row.name} clip", instrument_id=row.instrument_id)
    clip.notes = _notes_from(a["notes"], clip.length_beats)
    p.clips[clip.clip_id] = clip
    return {"outputs": {"midi_clip": clip.clip_id, "row": row.row_id, "midi_row": row.row_id}, "readback": _readback_clip(clip)}


@handler("midi.append_notes")
def _(p, a, o):
    # Like the editor's preparer: starts count from the later of the clip end and
    # its last note end, and the clip grows to hold the new notes.
    clip = _midi_clip(p, a["clip_id"])
    _check_pitches(clip.instrument_id, a["notes"])
    anchor = max([clip.length_beats, *(n.start_beat + n.length_beats for n in clip.notes)])
    span = max(float(n["start_beat"]) + float(n["length_beats"]) for n in a["notes"])
    added = _notes_from(a["notes"], span)
    for note in added:
        note.start_beat += anchor
    clip.notes = sorted(clip.notes + added, key=lambda n: (n.start_beat, n.pitch))
    clip.length_beats = anchor + span
    return {"readback": _readback_clip(clip)}


@handler("midi.replace_notes")
def _(p, a, o):
    clip = _midi_clip(p, a["clip_id"])
    _check_pitches(clip.instrument_id, a["notes"])
    before = len(clip.notes)
    clip.notes = _notes_from(a["notes"], clip.length_beats)
    return {"readback": _readback_clip(clip), "before": {"note_count": before}}


@handler("midi.transpose")
def _(p, a, o):
    clip = _midi_clip(p, a["clip_id"])
    moved = [{"pitch": n.pitch + a["semitones"]} for n in clip.notes]
    if any(not 0 <= m["pitch"] <= 127 for m in moved):
        raise CommandError("prepare_failed", "transpose would leave MIDI range")
    _check_pitches(clip.instrument_id, moved)
    for n in clip.notes:
        n.pitch += a["semitones"]
    return {"readback": _readback_clip(clip)}


@handler("midi.chop_notes")
def _(p, a, o):
    clip = _midi_clip(p, a["clip_id"])
    sub = a["subdivision"]
    rng = a.get("range")
    lo = rng["start_beat"] - clip.start_beat if rng else 0.0
    hi = rng["end_beat"] - clip.start_beat if rng else clip.length_beats
    out = []
    for n in clip.notes:
        if lo <= n.start_beat < hi:
            step = n.length_beats / sub
            for i in range(sub):
                out.append(MidiNote(n.pitch, n.start_beat + i * step, step * 0.9, max(0.05, n.velocity * (1 - a["velocity_decay_per_slice"]) ** i)))
        else:
            out.append(n)
    clip.notes = sorted(out, key=lambda n: (n.start_beat, n.pitch))
    return {"readback": _readback_clip(clip)}


@handler("midi.import_file")
def _(p, a, o):
    row = _resolve_destination(p, a["destination"], "midi", default_instrument="mixroom.ep_keys")
    clip = Clip(p.new_id("clip"), row.row_id, "midi", a["start_beat"], 8.0, "Imported MIDI", instrument_id=row.instrument_id,
                notes=[MidiNote(60 + i % 12, i * 0.5, 0.5, 0.8) for i in range(16)])
    p.clips[clip.clip_id] = clip
    return {"outputs": {"midi_clips": [clip.clip_id], "midi_clip": clip.clip_id, "row": row.row_id}, "readback": _readback_clip(clip)}


# ---- effects / mix ---------------------------------------------------------

@handler("effect.ensure_configured")
def _(p, a, o):
    row = _resolve_row_target(p, a, o)
    spec = catalog.effect(a["effect_id"])
    if spec is None:
        raise CommandError("prepare_failed", f"unknown effect {a['effect_id']}")
    valid = {prm["parameter_id"] for prm in spec["parameters"]}
    inst = next((e for e in row.effects if e.effect_id == a["effect_id"]), None)
    created = inst is None
    if created:
        inst = EffectInstance(p.new_id("fx"), a["effect_id"])
        row.effects.append(inst)
    for prm in a["parameters"]:
        if prm["parameter_id"] not in valid:
            raise CommandError("prepare_failed", f"unknown parameter {prm['parameter_id']} for {a['effect_id']}")
        inst.parameters[prm["parameter_id"]] = max(0.0, min(1.0, float(prm["value"])))
    return {"outputs": {"effect_instance": inst.effect_instance_id}, "readback": {"created": created, "effect_instance_id": inst.effect_instance_id, "parameters": inst.parameters}}


@handler("effect.ensure_hosted_plugin")
def _(p, a, o):
    raise CommandError("unknown_command", "this device hosts no third-party plugins")


@handler("effect.remove")
def _(p, a, o):
    found = p.find_effect(a["effect_instance_id"])
    if not found:
        raise CommandError("prepare_failed", "effect instance does not exist")
    inst, lst = found
    lst.remove(inst)
    return {"readback": {"effect_instance_id": inst.effect_instance_id, "exists": False}}


@handler("effect.set_bypassed")
def _(p, a, o):
    found = p.find_effect(a["effect_instance_id"])
    if not found:
        raise CommandError("prepare_failed", "effect instance does not exist")
    found[0].bypassed = a["bypassed"]
    return {"readback": {"bypassed": a["bypassed"]}}


@handler("mix.apply_goal")
def _(p, a, o):
    """Simulates LocalMixingModel + ONNX refinement with a tiny rule set so the
    agent loop sees plausible, measurable changes."""
    tgt = a["target"]
    rows: list[Row]
    if tgt["scope"] == "row":
        rows = [_row(p, tgt["row_id"])]
    elif tgt["scope"] == "group":
        g = p.groups.get(tgt["group_id"])
        if g is None:
            raise CommandError("prepare_failed", "group does not exist")
        rows = [p.rows[r] for r in g.row_ids]
    elif tgt["scope"] == "all_rows":
        rows = [p.rows[r] for r in p.row_order]
    else:
        rows = []
    strength = 0.5 + a["intensity"] * {"subtle": 0.5, "noticeable": 1.0, "obvious": 1.5, "extreme": 2.0}[a["audibility"]]
    actions = []
    for intent in a["intents"]:
        kind, direction, desc = intent["kind"], intent.get("direction"), intent.get("descriptor")
        for row in rows or [None]:
            effects = row.effects if row else p.master.effects
            label = f"row {row.row_id}" if row else "master"
            if kind == "gain" and row:
                delta = (1.5 if direction == "up" else -1.5) * strength
                row.gain_db += delta
                actions.append({"action": "set_row_gain", "target": label, "delta_db": delta})
            elif kind == "pan" and row:
                row.pan = {"left": -0.4, "right": 0.4, "center": 0.0}.get(direction or "center", 0.0)
                actions.append({"action": "set_row_pan", "target": label, "pan": row.pan})
            elif kind in ("eq", "compressor", "reverb", "delay", "limiter", "clipper", "deesser", "distortion"):
                eid = f"mixroom.{kind}"
                inst = next((e for e in effects if e.effect_id == eid), None)
                if inst is None:
                    inst = EffectInstance(p.new_id("fx"), eid)
                    effects.append(inst)
                param = {"eq": {"mud_cut": "low_mid_gain", "air_boost": "high_gain", "boom_cut": "low_gain", "harsh_cut": "high_mid_gain", "presence_boost": "high_mid_gain", "warmth_boost": "low_mid_gain", "low_cut": "low_cut", "high_cut": "high_cut"}.get(desc or "", "low_mid_gain"),
                         "compressor": "threshold", "reverb": "mix", "delay": "mix", "limiter": "ceiling", "clipper": "drive", "deesser": "threshold", "distortion": "drive"}[kind]
                cur = inst.parameters.get(param, 0.5)
                cut = desc and desc.endswith("_cut")
                val = cur + (-0.15 if cut or direction in ("down", "remove") else 0.15) * strength
                inst.parameters[param] = round(max(0.0, min(1.0, val)), 3)
                actions.append({"action": "adjust_effect_param_by_name", "target": label, "effect_id": eid, "parameter_id": param, "value": inst.parameters[param]})
            elif kind == "balance" and row:
                row.gain_db += (-1.0 if direction == "down" else 0.5) * strength
                actions.append({"action": "set_row_gain", "target": label, "delta_db": row.gain_db})
    return {"readback": {"applied_actions": actions, "refined_by": "fake_rules_v1", "dropped": 0}}


# ---- automation ------------------------------------------------------------

@handler("automation.set_points")
def _(p, a, o):
    row = _resolve_row_target(p, a, o)
    row.automation[a["automation_target_id"]] = [{"beat": pt["beat"], "value": pt["value_normalized"]} for pt in a["points"]]
    return {"readback": {"target": a["automation_target_id"], "point_count": len(a["points"])}}


@handler("automation.gain_fade")
def _(p, a, o):
    row = _resolve_row_target(p, a, o)
    to_level = a["to_level"]
    to_db = row.gain_db if to_level == "current" else float(to_level)
    def norm(db: float) -> float:
        return max(0.0, min(1.0, (db + 60.0) / 72.0))
    row.automation["volume"] = [{"beat": a["start_beat"], "value": norm(a["from_gain_db"])}, {"beat": a["end_beat"], "value": norm(to_db)}]
    return {"readback": {"target": "volume", "points": row.automation["volume"]}}


@handler("automation.clear")
def _(p, a, o):
    row = _resolve_row_target(p, a, o)
    existed = a["automation_target_id"] in row.automation
    row.automation.pop(a["automation_target_id"], None)
    return {"readback": {"target": a["automation_target_id"], "cleared": existed}}


# ---- samples ---------------------------------------------------------------

@handler("sample.place")
def _(p, a, o):
    row = _resolve_destination(p, a["destination"], "audio")
    created = []
    for pl in a["placements"]:
        asset = catalog.asset(pl["asset_id"])
        if asset is None:
            raise CommandError("prepare_failed", f"unknown asset {pl['asset_id']}")
        c = Clip(p.new_id("clip"), row.row_id, "audio", pl["start_beat"], asset["length_beats"], asset["name"], asset_id=asset["asset_id"], source_tempo_bpm=asset.get("bpm"))
        p.clips[c.clip_id] = c
        created.append(c)
    return {"outputs": {"clip": created[0].clip_id, "clips": [c.clip_id for c in created], "row": row.row_id}, "readback": {"clips": [_readback_clip(c) for c in created]}}


@handler("sample.replace")
def _(p, a, o):
    clip = _audio_clip(p, a["clip_id"])
    asset = catalog.asset(a["asset_id"])
    if asset is None:
        raise CommandError("prepare_failed", f"unknown asset {a['asset_id']}")
    before = clip.asset_id
    clip.asset_id, clip.name = asset["asset_id"], asset["name"]
    return {"readback": _readback_clip(clip), "before": {"asset_id": before}}


def missing_handlers(catalog_names: list[str]) -> list[str]:
    return sorted(set(catalog_names) - set(HANDLERS))
