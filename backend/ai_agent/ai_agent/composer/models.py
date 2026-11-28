"""Internal MIDI candidates shared by renderers, providers and evaluators."""
from __future__ import annotations

import json
from functools import lru_cache
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field

from ..contracts import get_contracts, readable_error


class MidiNote(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)

    pitch: int = Field(ge=0, le=127)
    start_beat: float = Field(ge=0)
    length_beats: float = Field(gt=0)
    velocity: float = Field(ge=0, le=1)

    @property
    def end_beat(self) -> float:
        return self.start_beat + self.length_beats


class MidiTrack(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)

    track_id: str
    name: str | None = None
    role: str | None = None
    instrument_id: str | None = None
    midi_track: int | None = Field(default=None, ge=0)
    channel: int | None = Field(default=None, ge=0, le=15)
    program: int | None = Field(default=None, ge=0, le=127)
    percussion: bool = False
    project_start_beat: float = Field(default=0, ge=0)
    length_beats: float = Field(gt=0)
    section: str | None = None
    notes: list[MidiNote] = Field(max_length=2048)


class Finding(BaseModel):
    code: str
    message: str
    severity: Literal["error", "preference", "info"]
    track_id: str | None = None
    beats: list[float] = Field(default_factory=list, max_length=12)
    confidence: Literal["verified", "heuristic", "unavailable"] = "verified"
    correction: str | None = None


class Candidate(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)

    candidate_id: str
    provider: str
    provider_revision: str | None = None
    seed: int | None = Field(default=None, ge=0)
    project_revision: str
    context_ref: str
    tempo_events: list[tuple[float, float]] = Field(default_factory=list)
    meter_events: list[tuple[float, int, int]] = Field(default_factory=list)
    program_events: list[tuple[float, int, int, int]] = Field(default_factory=list)
    tracks: list[MidiTrack] = Field(min_length=1, max_length=64)
    findings: list[Finding] = Field(default_factory=list)
    generation_seconds: float = Field(default=0, ge=0)
    model_usage: dict[str, int | float] = Field(default_factory=dict)
    provenance: dict[str, str] = Field(default_factory=dict)


@lru_cache
def _validator(name: str):
    return get_contracts().definition_validator("composition.schema.json", name)


def contract_problems(name: str, payload: dict[str, Any]) -> list[str]:
    try:
        json.dumps(payload, allow_nan=False)
    except (TypeError, ValueError):
        return [f"{name} contains a nonfinite or non-JSON value"]
    return [readable_error(error) for error in _validator(name).iter_errors(payload)]
