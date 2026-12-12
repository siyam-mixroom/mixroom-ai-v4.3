"""Structured MIDI event generation through the configured Composer model."""
from __future__ import annotations

import json
import time
from collections import Counter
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
from .source import MAX_REPLACEMENT_NOTES, note_limit, parse_notes, replacement_limit
from .theory import chord_classes
from .validate import validate_notes


class DirectMidiDraft(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)

    instrument_id: str
    length_beats: float = Field(gt=0)
    musical_plan: str = Field(description="A short musical plan describing the phrasing, voicing or groove.", max_length=240)
    notes: list[MidiNote] = Field(min_length=1, max_length=MAX_REPLACEMENT_NOTES)


class DenseMidiEdits(BaseModel):
    """Edit indices refer to the complete ordered source supplied in the request."""
    model_config = ConfigDict(extra="forbid", strict=True)
    musical_plan: str = Field(max_length=240)
    remove_indices: list[int] = Field(max_length=MAX_REPLACEMENT_NOTES)
    add_notes: list[MidiNote] = Field(max_length=MAX_REPLACEMENT_NOTES)


class EnsemblePart(DirectMidiDraft):
    row_name: str
    notes: list[MidiNote] = Field(min_length=1, max_length=512)


class EnsembleDraft(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    parts: list[EnsemblePart] = Field(min_length=2, max_length=4)


DraftResult = tuple[DirectMidiDraft, str, dict[str, int | float]]


_SYSTEM = """Compose one playable MIDI part for Mixroom. Return the actual note events in the structured response.
First decide how the part will develop and state your short musical plan. Then write every note, including
any repetitions you intend. Decide exact pitches, rhythm, lengths, articulation and dynamics yourself.
Think about phrase contour, accents, breathing room, and how the requested role fits the other parts.
For an answer phrase, identify the opening idea, its response and the final cadence in musical_plan.
Write a related response with breathing space and an audible landing when requested.
Use musical repetition and variation when the style calls for them. Let the request guide the density and feel.
Use project tempo and meter; times are quarter-note beats measured from this clip's start. MIDI 60 is middle C.
Use the exact target length. All notes must end within it. Velocity is a number from 0 to 1.
Use the given instrument and pitch ranges. For drums, use the kit's mapped pitches when supplied.
For a rewrite, work from the original notes and preserve what the request asks to keep. For a new part,
references stay where they are. Their notes are clip-local and their offsets are in project beats.
Follow explicitly requested constraints and harmony. Use known key and observed harmony as musical context.
Return events only through the schema. No code, files, pattern notation, or implied notes."""


_GM_TOUCH = ("Section energy describes the arrangement. Choose MIDI velocity for touch and timbre. "
             "For warm piano and soft bass under speech, start from a moderate touch "
             "(roughly 0.45–0.65 for the main pulse), with lighter answers and releases. "
             "Honor any requested dynamics or exact velocities. The mixer sets playback level.")


async def generate_direct_midi(
    brief: dict[str, Any], manifest: dict[str, Any], user_request: str, *,
    usage: UsageCallback | None, attempts: list[str], limit: int, initial: DraftResult | None = None,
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
    command_limit = replacement_limit(manifest) if brief.get("source") else note_limit(manifest)
    max_notes = min(constraints["max_notes"], command_limit if brief.get("source") else 512)
    context = brief["musical_context"]
    musical_context = {**context, "parts": [{key: value for key, value in part.items() if key != "occupancy"}
                                             for part in context["parts"]]}
    keys = ("project", "target", "role", "style_tags", "mood_tags", "energy", "density", "harmony", "source",
            "groove", "constraints", "section", "song_direction", "performance", "seed")
    request = {key: brief[key] for key in keys if key in brief}
    request.update(
        user_request=user_request[:4000], part_brief=brief["user_text"], length_beats=length,
        duration_seconds=round(length * 60 / brief["project"]["tempo_bpm"], 6),
        musical_context=musical_context, max_notes=max_notes, notes_per_command=command_limit,
        instruments=[{"instrument_id": item["instrument_id"], "name": item.get("name"),
                      "playable_pitch_ranges": item.get("playable_pitch_ranges") or [],
                      "drum_pitches": drum_lane_pitches(item) if brief["role"] == "drums" else {}}
                     for item in instruments.values()],
    )

    if ((brief.get("song_direction") or {}).get("intended_use") == "background" and brief["role"] in {"chords", "bass"}
            and isinstance(wanted, str) and wanted.startswith("mixroom.gm.")):
        request["performance_guidance"] = _GM_TOUCH
    if dimension := brief.get("variation_dimension"):
        request["variation_dimension"] = dimension
    started = time.monotonic()
    error = "The model did not return playable MIDI notes."
    for attempt in range(limit):
        if usage is not None and usage.over_budget():
            raise ProviderError("model_budget", "The run reached its model usage limit.")
        attempts.append("direct_midi")
        try:
            draft, model, tokens = initial if initial is not None and attempt == 0 else await _write(request, error if attempt else "", usage)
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
            dimension = brief.get("variation_dimension")
            if dimension:
                source = next((part for part in context["parts"] if part.get("relationship") == "develop_source_phrase"), None)
                if not source or not phrase_changed(source["note_events"], draft.notes, dimension):
                    raise ProviderError("candidate_rejected", f"Develop the source phrase with an audible {dimension} change.")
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
            provenance={"writer": "joint_score" if initial is not None and attempt == 0 else "structured_midi",
                        "musical_plan": draft.musical_plan},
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


def phrase_changed(source: list[dict[str, Any]], notes: list[MidiNote], dimension: str) -> bool:
    """Compare phrase structure, ignoring velocity and tiny performance offsets."""
    def signature(events: list[MidiNote]) -> tuple:
        ordered = sorted(events, key=lambda n: (n.start_beat, n.pitch))
        pitches = tuple(n.pitch for n in ordered)
        attacks = tuple(round(n.start_beat * 8) for n in ordered)
        if dimension == "pitch":
            return pitches
        if dimension == "rhythm":
            return attacks
        if dimension == "cadence":
            return tuple(zip(attacks, pitches, strict=True))[-3:]
        if dimension == "texture":
            return tuple(sorted(Counter(attacks).items()))
        return attacks, pitches
    return signature([MidiNote.model_validate(n) for n in source]) != signature(notes)


async def write_ensemble(request: dict[str, Any], usage: UsageCallback | None) -> dict[str, DraftResult]:
    if (request.get("direction") or {}).get("intended_use") == "background" and any(
            p.get("role") in {"chords", "bass"} and str(p.get("instrument_id") or "").startswith("mixroom.gm.")
            for p in request["parts"]):
        request = {**request, "performance_guidance": _GM_TOUCH}
    draft, model, tokens = await _structured(request, "", usage, EnsembleDraft,
        "Compose the requested parts together as a single editable MIDI score. Write one part for each exact row_name. "
        "Hear the lead against the bass and harmony. Use contrary motion, rests and different registers where appropriate. "
        "Fit the supplied groove and chord timeline. All starts are clip-local quarter-note beats. "
        "In a drumless duo let the piano and bass establish a shared pulse with complementary attacks and an answer phrase. "
        "For soft playing, shape accents and releases across the phrase. Leave mix level to the faders. "
        "Use normalized velocities and only the assigned instruments and playable pitches.")
    rows = {part.row_name: part for part in draft.parts}
    if len(rows) != len(draft.parts) or rows.keys() != {part["row_name"] for part in request["parts"]}:
        raise ProviderError("invalid_joint_score", "The score did not return exactly the approved parts.")
    return {name: (part, model, tokens if i == 0 else {}) for i, (name, part) in enumerate(rows.items())}


async def _write(request: dict[str, Any], feedback: str, usage: UsageCallback | None) -> DraftResult:
    source = (request.get("source") or {}).get("notes") or []
    if len(source) <= 256:
        return await _structured(request, feedback, usage, DirectMidiDraft, _SYSTEM)
    indexed = {**request, "source": {**request["source"], "notes": [[i, *row] for i, row in enumerate(source)]}}
    edits, model, tokens = await _structured(indexed, feedback, usage, DenseMidiEdits,
        "Revise the complete source MIDI according to the user's request. Keep the source groove where appropriate. "
        "The source.notes array contains [index, pitch, start_beat, length_beats, velocity] in clip-local beats. "
        "Return only the zero-based source indices to remove and the new note events to add. "
        "To change one event remove its index and add its replacement. Every unmentioned note is retained exactly. "
        "Use the supplied instrument range and drum mapping. Place variations, accents and fills intentionally across "
        "the requested span. Preserve fields or pitches the user asks to retain. Do not re-emit unchanged notes.")
    indices = set(edits.remove_indices)
    if len(indices) != len(edits.remove_indices) or any(i < 0 or i >= len(source) for i in indices):
        raise ProviderError("candidate_rejected", "Use unique, in-range source note indices.")
    count = len(source) - len(indices) + len(edits.add_notes)
    if not 1 <= count <= request["max_notes"]:
        raise ProviderError("candidate_rejected", "The edited note count is outside the allowed range.")
    original = parse_notes(source, request["length_beats"])
    notes = [note for i, note in enumerate(original) if i not in indices] + edits.add_notes

    def signature(events: list[MidiNote]) -> list[tuple[float, int, float, float]]:
        return sorted((n.start_beat, n.pitch, n.length_beats, n.velocity) for n in events)

    if signature(original) == signature(notes):
        raise ProviderError("candidate_rejected", "The edits made no change to this clip.")
    return DirectMidiDraft(instrument_id=request["constraints"]["instrument_id"], length_beats=request["length_beats"],
                           musical_plan=edits.musical_plan, notes=notes), model, tokens


async def _structured[DraftT: (DirectMidiDraft, EnsembleDraft, DenseMidiEdits)](request: dict[str, Any], feedback: str, usage: UsageCallback | None,
                      schema: type[DraftT], instructions: str) -> tuple[DraftT, str, dict[str, int | float]]:
    registry = get_registry()
    prompt = "Musical request and project data:\n" + json.dumps(request, ensure_ascii=False, allow_nan=False)
    if feedback:
        prompt += f"\nThe previous draft was rejected. Correct this issue: {feedback}"
    messages = [SystemMessage(content=instructions), HumanMessage(content=prompt)]
    try:
        resolved = registry.model("composer")
        chain = resolved.runnable(structured_output=schema, include_raw=True,
                                  callbacks=[usage] if usage is not None else None,
                                  attempt="repair_invalid_midi" if feedback else "direct_midi_joint" if schema is EnsembleDraft else "direct_midi")
        response = await chain.ainvoke(registry.prepare_messages(resolved.provider, messages))
    except (UsageLimit, TimeoutError):
        raise
    except Exception as exc:
        raise ProviderError("model_failed", f"The direct MIDI model request failed ({type(exc).__name__}).") from exc
    draft = response["parsed"]
    if not isinstance(draft, schema):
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
