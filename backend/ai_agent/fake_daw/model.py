"""In-memory project model mirroring the Flutter shapes.

Hierarchy (lib/models/models.dart): project -> rows (TimelineRow, int rowId) ->
clips (AudioTrack, string clipId) -> MidiNote (beats relative to clip, velocity 0..1).
"""
from __future__ import annotations

import copy
import hashlib
import json
import time
from dataclasses import asdict, dataclass, field
from typing import Any, Literal

RowKind = Literal["audio", "midi"]
ClipKind = Literal["audio", "midi"]


@dataclass
class MidiNote:
    pitch: int
    start_beat: float
    length_beats: float
    velocity: float = 0.8

    def to_json(self) -> dict[str, Any]:
        return asdict(self)


@dataclass
class EffectInstance:
    effect_instance_id: str
    effect_id: str
    parameters: dict[str, float] = field(default_factory=dict)
    bypassed: bool = False
    hosted: bool = False


@dataclass
class Clip:
    clip_id: str
    row_id: int
    kind: ClipKind
    start_beat: float
    length_beats: float
    name: str = ""
    asset_id: str | None = None          # audio clips placed from the library
    instrument_id: str | None = None      # midi clips
    notes: list[MidiNote] = field(default_factory=list)
    gain_db: float = 0.0
    pitch_semitones: float = 0.0
    source_tempo_bpm: float | None = None
    tempo_follow_mode: str = "off"
    muted: bool = False

    def to_json(self, include_notes: bool) -> dict[str, Any]:
        out = {
            "clip_id": self.clip_id, "row_id": self.row_id, "kind": self.kind,
            "start_beat": self.start_beat, "length_beats": self.length_beats, "name": self.name,
            "gain_db": self.gain_db, "pitch_semitones": self.pitch_semitones, "muted": self.muted,
        }
        if self.kind == "audio":
            out.update({"asset_id": self.asset_id, "source_tempo_bpm": self.source_tempo_bpm, "tempo_follow_mode": self.tempo_follow_mode})
        else:
            out.update({"instrument_id": self.instrument_id, "note_count": len(self.notes)})
            if include_notes:
                out["midi_notes"] = [n.to_json() for n in self.notes]
        return out


@dataclass
class Row:
    row_id: int
    name: str
    kind: RowKind
    instrument_id: str | None = None
    gain_db: float = 0.0
    pan: float = 0.0
    muted: bool = False
    soloed: bool = False
    color: str = "none"
    role_override: str | None = None
    group_id: str | None = None
    effects: list[EffectInstance] = field(default_factory=list)
    automation: dict[str, list[dict[str, float]]] = field(default_factory=dict)

    def to_json(self) -> dict[str, Any]:
        return {
            "row_id": self.row_id, "name": self.name, "kind": self.kind, "instrument_id": self.instrument_id,
            "gain_db": self.gain_db, "pan": self.pan, "muted": self.muted, "soloed": self.soloed,
            "color": self.color, "role_override": self.role_override, "group_id": self.group_id,
            "effects": [
                {"effect_instance_id": e.effect_instance_id, "effect_id": e.effect_id, "parameters": e.parameters, "bypassed": e.bypassed}
                for e in self.effects
            ],
            "automation_targets": sorted(self.automation.keys()),
        }


@dataclass
class Group:
    group_id: str
    name: str
    row_ids: list[int] = field(default_factory=list)
    collapsed: bool = False


@dataclass
class Master:
    gain_db: float = 0.0
    pan: float = 0.0
    muted: bool = False
    effects: list[EffectInstance] = field(default_factory=list)


@dataclass
class Transport:
    playing: bool = False
    playhead_beat: float = 0.0
    loop_enabled: bool = False
    metronome_enabled: bool = False


@dataclass
class Project:
    project_id: str = "proj_fake"
    tempo_bpm: float = 120.0
    key_tonic: str = "C"
    key_mode: str = "major"
    meter_numerator: int = 4
    meter_denominator: int = 4
    rows: dict[int, Row] = field(default_factory=dict)
    row_order: list[int] = field(default_factory=list)
    clips: dict[str, Clip] = field(default_factory=dict)
    groups: dict[str, Group] = field(default_factory=dict)
    master: Master = field(default_factory=Master)
    transport: Transport = field(default_factory=Transport)
    selection: dict[str, Any] = field(default_factory=lambda: {"row_ids": [], "clip_ids": []})
    ab_label: str = ""
    _next_row_id: int = 0
    _next_counter: int = 0

    # ---- ids -------------------------------------------------------------
    def new_row_id(self) -> int:
        rid = self._next_row_id
        self._next_row_id += 1
        return rid

    def new_id(self, prefix: str) -> str:
        self._next_counter += 1
        return f"{prefix}_{int(time.time() * 1e6) % 10_000_000}_{self._next_counter}"

    # ---- helpers -----------------------------------------------------------
    @property
    def key_label(self) -> str:
        return f"{self.key_tonic} {self.key_mode}"

    @property
    def beats_per_bar(self) -> float:
        return self.meter_numerator * (4.0 / self.meter_denominator)

    def length_beats(self) -> float:
        return max((c.start_beat + c.length_beats for c in self.clips.values()), default=0.0)

    def clips_on_row(self, row_id: int) -> list[Clip]:
        return sorted((c for c in self.clips.values() if c.row_id == row_id), key=lambda c: c.start_beat)

    def find_effect(self, effect_instance_id: str) -> tuple[EffectInstance, list[EffectInstance]] | None:
        for row in self.rows.values():
            for e in row.effects:
                if e.effect_instance_id == effect_instance_id:
                    return e, row.effects
        for e in self.master.effects:
            if e.effect_instance_id == effect_instance_id:
                return e, self.master.effects
        return None

    # ---- digest / snapshot -------------------------------------------------
    def canonical(self) -> dict[str, Any]:
        return {
            "tempo_bpm": self.tempo_bpm, "key": self.key_label,
            "meter": [self.meter_numerator, self.meter_denominator],
            "rows": [self.rows[r].to_json() for r in self.row_order],
            "clips": [self.clips[c].to_json(include_notes=True) for c in sorted(self.clips)],
            "groups": [asdict(g) for g in self.groups.values()],
            "master": {"gain_db": self.master.gain_db, "pan": self.master.pan, "muted": self.master.muted,
                        "effects": [asdict(e) for e in self.master.effects]},
        }

    def state_digest(self) -> str:
        raw = json.dumps(self.canonical(), sort_keys=True, separators=(",", ":")).encode()
        return "sha256:" + hashlib.sha256(raw).hexdigest()[:32]

    def snapshot(self, profile: str, instrument_catalog: list[dict], effect_catalog: list[dict], library_count: int) -> dict[str, Any]:
        # The app sends every MIDI clip's notes, effects and automation targets at every profile.
        rows = [self.rows[r].to_json() for r in self.row_order]
        clips = [self.clips[c].to_json(include_notes=True) for c in sorted(self.clips)]
        out = {
            "schema_version": "core_context_v4_fake_1",
            "state_digest": self.state_digest(),
            "project": {
                "project_id": self.project_id, "tempo_bpm": self.tempo_bpm,
                "key": self.key_label if self.key_tonic and self.key_mode else None,
                "key_source": "project" if self.key_tonic and self.key_mode else "unset",
                "meter": {"numerator": self.meter_numerator, "denominator": self.meter_denominator},
                "length_beats": self.length_beats(), "playhead_beat": self.transport.playhead_beat,
                "row_count": len(self.rows),
            },
            "transport": asdict(self.transport),
            "selection": self.selection,
            "rows": rows,
            "clips": clips,
            "groups": [asdict(g) for g in self.groups.values()],
            "master": {"gain_db": self.master.gain_db, "pan": self.master.pan, "muted": self.master.muted,
                        "effects": [{"effect_instance_id": e.effect_instance_id, "effect_id": e.effect_id, "bypassed": e.bypassed} for e in self.master.effects]},
            "library_assets": {"count": library_count, "has_more": library_count > 0},
        }
        if profile in ("enriched", "rich"):
            out["instrument_catalog"] = instrument_catalog
            out["effects"] = effect_catalog
        return out

    def clone(self) -> Project:
        return copy.deepcopy(self)
