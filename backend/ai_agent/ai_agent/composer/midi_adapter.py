"""Parse Standard MIDI Files while retaining track, channel and program identity."""
from __future__ import annotations

import io
from collections import defaultdict, deque
from typing import Any

import mido

from .models import Candidate, Finding, MidiNote, MidiTrack

MAX_MIDI_BYTES = 1024 * 1024
_METADATA = {"track_name", "end_of_track", "instrument_name", "text", "copyright", "key_signature", "marker"}


def parse_midi(data: bytes, *, candidate_id: str, provider: str, project_revision: str, context_ref: str,
               provider_revision: str | None = None, seed: int | None = None,
               inventory: dict[str, Any] | None = None) -> Candidate:
    if not 0 < len(data) <= MAX_MIDI_BYTES:
        raise ValueError("MIDI output is empty or exceeds the artifact limit")
    try:
        score = mido.MidiFile(file=io.BytesIO(data))
    except (EOFError, OSError, ValueError) as exc:
        raise ValueError("malformed Standard MIDI File") from exc
    if score.type not in (0, 1) or not 0 < score.ticks_per_beat or not 0 < len(score.tracks) <= 64:
        raise ValueError("MIDI output requires type 0 or 1 with pulses per quarter note and at most 64 tracks")
    if inventory is not None:
        raw_tracks = []
        for index, track in enumerate(score.tracks):
            current: dict[int, int] = {}
            attacks: dict[tuple[int, int | None], int] = defaultdict(int)
            for msg in track:
                if msg.type == "program_change":
                    current[msg.channel] = msg.program
                elif msg.type == "note_on" and msg.velocity:
                    attacks[msg.channel, current.get(msg.channel)] += 1
            raw_tracks.extend({"track_id": f"{index}:{channel}:{program}", "program": program,
                               "channel": channel, "percussion": channel == 9, "note_count": count}
                              for (channel, program), count in attacks.items())
        inventory["raw_tracks"] = raw_tracks[:64]
        inventory["raw_note_count"] = sum(track["note_count"] for track in raw_tracks)
        inventory["raw_track_inventory_truncated"] = len(raw_tracks) > 64
    tracks: list[MidiTrack] = []
    tempo_events: set[tuple[float, float]] = set()
    meter_events: set[tuple[float, int, int]] = set()
    program_events = []
    unsupported: set[str] = set()
    for index, track in enumerate(score.tracks):
        tick = 0
        programs: dict[int, int] = {}
        active: dict[tuple[int, int], deque[tuple[int, int, int | None]]] = defaultdict(deque)
        notes: dict[tuple[int, int | None], list[MidiNote]] = defaultdict(list)
        for msg in track:
            tick += msg.time
            beat = tick / score.ticks_per_beat
            if msg.type == "set_tempo":
                if not msg.tempo:
                    raise ValueError("MIDI tempo must be positive")
                tempo_events.add((beat, mido.tempo2bpm(msg.tempo)))
            elif msg.type == "time_signature":
                meter_events.add((beat, msg.numerator, msg.denominator))
            elif msg.type == "program_change":
                programs[msg.channel] = msg.program
                program_events.append((beat, index, msg.channel, msg.program))
            elif msg.type == "note_on" and msg.velocity:
                active[msg.channel, msg.note].append((tick, msg.velocity, programs.get(msg.channel)))
            elif msg.type in {"note_on", "note_off"}:
                stack = active[msg.channel, msg.note]
                if not stack:
                    raise ValueError("MIDI note-off has no matching note-on")
                onset, velocity, program = stack.popleft()
                if tick <= onset:
                    raise ValueError("MIDI note has no duration")
                target = notes[msg.channel, program]
                if len(target) == 2048:
                    raise ValueError("MIDI track exceeds the candidate note limit")
                target.append(MidiNote(pitch=msg.note, start_beat=onset / score.ticks_per_beat,
                                       length_beats=(tick - onset) / score.ticks_per_beat, velocity=velocity / 127))
            elif msg.type not in _METADATA:
                unsupported.add(msg.type)
        if any(active.values()):
            raise ValueError("MIDI output ends with unterminated notes")
        for (channel, program), selected in notes.items():
            tracks.append(MidiTrack(track_id=f"{index}:{channel}:{program}", name=track.name or None,
                                    midi_track=index, channel=channel, program=program, percussion=channel == 9,
                                    length_beats=max(note.end_beat for note in selected),
                                    notes=sorted(selected, key=lambda note: (note.start_beat, note.pitch))))
    if not tracks:
        raise ValueError("MIDI output contains no playable notes")
    findings = [Finding(code="unsupported_midi_event", severity="info", message=f"MIDI event {event} was not converted to notes.")
                for event in sorted(unsupported)]
    velocities = {note.velocity for track in tracks for note in track.notes}
    if len(velocities) == 1:
        findings.append(Finding(code="fixed_velocity", severity="info", message="All source notes carry the same velocity."))
    return Candidate(candidate_id=candidate_id, provider=provider, provider_revision=provider_revision, seed=seed,
                     project_revision=project_revision, context_ref=context_ref, tracks=tracks, findings=findings,
                     tempo_events=sorted(tempo_events), meter_events=sorted(meter_events), program_events=sorted(program_events),
                     provenance={"midi_type": str(score.type), "ticks_per_quarter": str(score.ticks_per_beat)})


def map_track(candidate: Candidate, brief: dict[str, Any], mappings: dict[str, str], manifest: dict[str, Any]) -> MidiTrack:
    """Select a role-compatible track with an explicitly configured, available instrument."""
    role = brief["role"]
    available = {item["instrument_id"] for item in manifest.get("instruments") or [] if isinstance(item, dict) and item.get("instrument_id")}
    forced = (brief.get("constraints") or {}).get("instrument_id")
    options = []
    for track in candidate.tracks:
        if not _matches_role(track, role):
            continue
        instrument = mappings.get("drums" if track.percussion else str(track.program))
        if instrument and instrument in available and (not forced or instrument == forced):
            options.append(track.model_copy(update={"role": role, "instrument_id": instrument}))
    if not options:
        raise ValueError(f"no generated {role} track maps to the requested device instrument")
    return max(options, key=lambda track: len(track.notes))


def fit_instrument(track: MidiTrack, instrument: dict[str, Any]) -> tuple[MidiTrack, list[str]]:
    """Keep intervals, timing and velocity. Remap only a named kick or a whole pitched phrase."""
    ranges = [(item["low"], item["high"]) if isinstance(item, dict) else item
              for item in instrument.get("playable_pitch_ranges") or [(0, 127)]]

    def playable(pitch: int) -> bool:
        return 0 <= pitch <= 127 and any(low <= pitch <= high for low, high in ranges)

    if all(playable(note.pitch) for note in track.notes):
        return track, []
    if track.percussion:
        names = instrument.get("note_names") or {}
        lane = str(names.get("36", names.get(36, ""))).lower().replace("_", " ")
        if lane not in {"kick", "bass drum", "bass drum 1"} or not playable(36):
            return track, []
        starts35 = [note for note in track.notes if note.pitch == 35]
        replaced = [note.model_copy(update={"pitch": 36}) if note.pitch == 35 and not playable(35) else note
                    for note in track.notes]
        # Preserve distinguishable simultaneous hits if a generated file uses both kicks.
        kicks = sorted((note for note in replaced if note.pitch == 36), key=lambda note: note.start_beat)
        if starts35 and not playable(35) and all(left.end_beat <= right.start_beat + 1e-6 for left, right in zip(kicks[:-1], kicks[1:], strict=True)):
            return track.model_copy(update={"notes": replaced}), ["mapped_acoustic_kick_35_to_named_kick_36"]
        return track, []
    for shift in (-12, 12, -24, 24):
        if all(playable(note.pitch + shift) for note in track.notes):
            notes = [note.model_copy(update={"pitch": note.pitch + shift}) for note in track.notes]
            return track.model_copy(update={"notes": notes}), [f"shifted_whole_track_{shift:+d}_semitones"]
    return track, []


def _matches_role(track: MidiTrack, role: str) -> bool:
    if track.percussion or role == "drums":
        return track.percussion and role == "drums"
    program = track.program
    if program is None:
        return False
    if role == "bass":
        return 32 <= program <= 39
    if role == "pad":
        return 88 <= program <= 95
    if role == "lead":
        return 80 <= program <= 87
    if role == "chords":
        return 0 <= program <= 31 and len({note.start_beat for note in track.notes}) < len(track.notes)
    return role == "melody" and (0 <= program <= 31 or 64 <= program <= 87)
