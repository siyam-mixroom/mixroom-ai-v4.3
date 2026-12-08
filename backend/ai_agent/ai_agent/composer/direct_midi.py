"""Structured MIDI event generation through the configured Composer model."""
from __future__ import annotations

import json
import time
from math import isclose
from typing import Any

from langchain_core.messages import HumanMessage, SystemMessage
from pydantic import BaseModel, ConfigDict, Field, ValidationError

from ..graphs.common import stable_id
from ..llm.registry import get_registry
from ..llm.usage import UsageCallback, UsageLimit
from .context import brief_length, harmony_spans
from .models import Candidate, MidiNote, MidiTrack
from .providers import ProviderError
from .render import drum_lane_pitches
from .source import note_limit
from .theory import chord_classes
from .validate import validate_notes


class DirectMidiDraft(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)

    instrument_id: str
    length_beats: float = Field(gt=0)
    musical_plan: str = Field(description="A short musical plan describing the phrasing, voicing or groove.", max_length=240)
    notes: list[MidiNote] = Field(min_length=1, max_length=512)


_SYSTEM = """Compose one playable MIDI part for Mixroom. Return the actual note events in the structured response.
First decide how the part will develop and state your short musical plan. Then write every note, including
any repetitions you intend. Decide exact pitches, rhythm, lengths, articulation and dynamics yourself.
Think about phrase contour, accents, breathing room, and how the requested role fits the other parts.
Use musical repetition and variation when the style calls for them. Let the request guide the density and feel.
Use project tempo and meter; times are quarter-note beats measured from this clip's start. MIDI 60 is middle C.
Use the exact target length. All notes must end within it. Velocity is a number from 0 to 1.
Use the given instrument and pitch ranges. For drums, use the kit's mapped pitches when supplied.
For a rewrite, work from the original notes and preserve what the request asks to keep. For a new part,
references stay where they are. Their notes are clip-local and their offsets are in project beats.
Follow explicitly requested constraints and harmony. Use known key and observed harmony as musical context.
Return events only through the schema. No code, files, pattern notation, or implied notes."""


async def generate_direct_midi(
    brief: dict[str, Any], manifest: dict[str, Any], user_request: str, *,
    usage: UsageCallback | None, attempts: list[str], limit: int,
) -> Candidate:
    constraints = brief["constraints"]
    wanted = constraints.get("instrument_id")
    catalog = [instrument for instrument in manifest.get("instruments") or [] if isinstance(instrument, dict)
               and isinstance(instrument.get("instrument_id"), str)]
    instruments = {instrument["instrument_id"]: instrument for instrument in catalog
                   if not wanted or instrument["instrument_id"] == wanted}
    if not instruments or (brief["target"]["destination"].get("row_id") is not None and not wanted):
        raise ProviderError("instrument_unavailable", "The target instrument is unavailable for direct MIDI.")
    length = brief_length(brief)
    max_notes = min(constraints["max_notes"], note_limit(manifest)) if brief["target"]["destination"].get("clip_id") else constraints["max_notes"]
    context = brief["musical_context"]
    musical_context = {**context, "parts": [{key: value for key, value in part.items() if key != "occupancy"}
                                             for part in context["parts"]]}
    keys = ("project", "target", "role", "style_tags", "mood_tags", "energy", "density", "harmony", "source",
            "groove", "constraints", "section", "song_direction", "performance", "seed")
    request = {key: brief[key] for key in keys if key in brief}
    request.update(
        user_request=user_request[:4000], part_brief=brief["user_text"], length_beats=length,
        duration_seconds=round(length * 60 / brief["project"]["tempo_bpm"], 6),
        musical_context=musical_context, max_notes=max_notes, notes_per_command=note_limit(manifest),
        instruments=[{"instrument_id": item["instrument_id"], "name": item.get("name"),
                      "playable_pitch_ranges": item.get("playable_pitch_ranges") or [],
                      "drum_pitches": drum_lane_pitches(item) if brief["role"] == "drums" else {}}
                     for item in instruments.values()],
    )

    started = time.monotonic()
    error = "The model did not return playable MIDI notes."
    for attempt in range(limit):
        if usage is not None and usage.over_budget():
            raise ProviderError("model_budget", "The run reached its model usage limit.")
        attempts.append("direct_midi")
        try:
            draft, model, tokens = await _write(request, error if attempt else "", usage)
            instrument = instruments.get(draft.instrument_id)
            if instrument is None:
                raise ProviderError("instrument_unavailable", "Use an available instrument from the brief.")
            if not isclose(draft.length_beats, length, rel_tol=0, abs_tol=1e-6):
                raise ProviderError("candidate_rejected", f"The phrase must have a length of {length:g} beats.")
            if not any(note.velocity > 0 for note in draft.notes):
                raise ProviderError("candidate_rejected", "The phrase must have at least one sounding note.")
            result = validate_notes([note.model_dump() for note in draft.notes], brief, manifest, instrument,
                                    pitched=brief["role"] != "drums", enforce_style_heuristics=False)
            if not result.ok:
                raise ProviderError("candidate_rejected", ". ".join(result.errors[:3]))
            if constraints.get("preserve_pitch_sequence"):
                original = sorted(brief["source"]["notes"], key=lambda note: (note[1], note[0]))
                generated = sorted(draft.notes, key=lambda note: (note.start_beat, note.pitch))
                if [note[0] for note in original] != [note.pitch for note in generated]:
                    raise ProviderError("candidate_rejected", "Keep the original pitches and note count in chronological order.")
            if constraints.get("exact_harmony"):
                _check_exact_harmony(draft.notes, brief, length)
        except UsageLimit as exc:
            raise ProviderError("model_budget", str(exc)) from exc
        except ProviderError as exc:
            error = str(exc)
            continue

        role, project = brief["role"], brief["project"]
        return Candidate(
            candidate_id=stable_id(brief["brief_id"], f"direct_midi:{brief['seed']}"),
            provider="direct_midi", provider_revision=model, seed=brief["seed"],
            project_revision=brief["project_digest"], context_ref=brief["brief_id"],
            tracks=[MidiTrack(track_id=f"generated:{role}", role=role, instrument_id=draft.instrument_id,
                              percussion=role == "drums", length_beats=length,
                              project_start_beat=brief["target"]["start_beat"], section=(brief.get("section") or {}).get("name"),
                              notes=draft.notes)],
            tempo_events=[(0, project["tempo_bpm"])],
            meter_events=[(0, project["meter"]["numerator"], project["meter"]["denominator"])],
            generation_seconds=time.monotonic() - started, model_usage=tokens,
            provenance={"writer": "structured_midi", "musical_plan": draft.musical_plan},
        )
    raise ProviderError("direct_midi_failed", f"Direct MIDI could not write a valid part. {error}")


def _check_exact_harmony(notes: list[MidiNote], brief: dict[str, Any], length: float) -> None:
    project = brief["project"]
    for start, end, chord in harmony_spans(brief["harmony"], length):
        tones = set(chord_classes(chord, project["key"], project["scale"]))
        sounded = {note.pitch % 12 for note in notes
                   if note.velocity > 0 and min(note.end_beat, end) - max(note.start_beat, start) > 1e-6}
        if sounded - tones:
            raise ProviderError("candidate_rejected", f"Use only {chord} chord tones from beat {start:g} to {end:g}.")
        if brief["role"] in {"chords", "pad"} and tones - sounded:
            raise ProviderError("candidate_rejected", f"Voice all tones of {chord} from beat {start:g} to {end:g}.")


async def _write(request: dict[str, Any], feedback: str, usage: UsageCallback | None) -> tuple[DirectMidiDraft, str, dict[str, int | float]]:
    registry = get_registry()
    prompt = "Musical request and project data:\n" + json.dumps(request, ensure_ascii=False, allow_nan=False)
    if feedback:
        prompt += f"\nThe previous draft was rejected. Correct this issue: {feedback}"
    messages = [SystemMessage(content=_SYSTEM), HumanMessage(content=prompt)]
    try:
        resolved = registry.model("composer")
        chain = resolved.runnable(structured_output=DirectMidiDraft, include_raw=True,
                                  callbacks=[usage] if usage is not None else None,
                                  attempt="repair_invalid_midi" if feedback else "direct_midi")
        response = await chain.ainvoke(registry.prepare_messages(resolved.provider, messages))
    except (UsageLimit, TimeoutError):
        raise
    except Exception as exc:
        raise ProviderError("model_failed", f"The direct MIDI model request failed ({type(exc).__name__}).") from exc
    draft = response["parsed"]
    if not isinstance(draft, DirectMidiDraft):
        parse_error = response["parsing_error"]
        if isinstance(parse_error, ValidationError):
            issue = parse_error.errors(include_input=False, include_url=False)[0]
            location = ".".join(map(str, issue["loc"]))
            raise ProviderError("invalid_midi_response", f"Invalid structured MIDI field {location}: {issue['msg']}.")
        raise ProviderError("invalid_midi_response", "Return a complete structured note array with all four fields per note.")
    raw = response["raw"]
    metadata = raw.response_metadata
    model_name = metadata.get("model_name") or metadata.get("model")
    model_ref = resolved.primary
    if isinstance(model_name, str):
        for ref in [resolved.primary, *resolved.fallbacks]:
            provider, _, configured = ref.partition(":")
            if model_name == configured or model_name.startswith(configured + "-"):
                model_ref = f"{provider}:{model_name}"
                break
    tokens = raw.usage_metadata or {}
    usage_tokens: dict[str, int | float] = {
        key: tokens[key] for key in ("input_tokens", "output_tokens", "total_tokens") if key in tokens
    }
    return draft, model_ref, usage_tokens
