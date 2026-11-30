"""Composer provider boundaries and loopback-only specialized inference."""
from __future__ import annotations

import asyncio
import time
from dataclasses import dataclass
from typing import Any, Protocol
from urllib.parse import urlsplit

import httpx

from ..config import Settings
from ..graphs.common import stable_id
from .context import brief_length
from .density import adapt_density
from .midi_adapter import MAX_MIDI_BYTES, fit_instrument, map_track, parse_midi
from .models import Candidate, Finding, MidiTrack


class ProviderError(ValueError):
    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code


@dataclass(frozen=True)
class ProviderCapabilities:
    roles: frozenset[str]
    exact_harmony: bool = False
    source_editing: bool = False
    max_bars: int = 8


class CompositionProvider(Protocol):
    def capabilities(self) -> ProviderCapabilities: ...

    async def health(self) -> dict[str, Any]: ...

    async def generate(self, brief: dict[str, Any], manifest: dict[str, Any], *, time_budget: float) -> Candidate: ...


class MidiLlmProvider:
    def __init__(self, settings: Settings):
        self.settings = settings
        try:
            address = urlsplit(settings.composer_midi_llm_endpoint)
            port = address.port
        except ValueError as exc:
            raise ProviderError("configuration", "MIDI-LLM needs a valid loopback endpoint.") from exc
        if (address.scheme != "http" or address.hostname not in {"127.0.0.1", "::1"} or not port
                or address.path not in {"", "/"} or address.username or address.password or address.query or address.fragment):
            raise ProviderError("configuration", "MIDI-LLM requires a literal loopback URL with an explicit port.")
        if not settings.is_local or not settings.composer_midi_llm_enabled:
            raise ProviderError("disabled", "MIDI-LLM is disabled for this backend.")
        token = settings.composer_midi_llm_token.get_secret_value()
        if len(token) < 32:
            raise ProviderError("configuration", "MIDI-LLM requires a local inference token.")
        self.url = settings.composer_midi_llm_endpoint.rstrip("/")
        self.headers = {"Authorization": f"Bearer {token}"}

    def capabilities(self) -> ProviderCapabilities:
        return ProviderCapabilities(roles=frozenset({"bass", "chords", "drums", "lead", "melody", "pad"}))

    async def health(self) -> dict[str, Any]:
        try:
            async with httpx.AsyncClient(timeout=2, trust_env=False) as client:
                result = await client.get(self.url + "/healthz", headers=self.headers)
                result.raise_for_status()
                data = result.json()
        except (httpx.HTTPError, ValueError):
            return {"status": "unavailable"}
        return data if isinstance(data, dict) else {"status": "unavailable"}

    def require_supported(self, brief: dict[str, Any]) -> None:
        caps = self.capabilities()
        if (brief.get("source") or brief.get("harmony") or brief.get("relationships") or brief.get("groove")
            or brief.get("performance") or brief["role"] not in caps.roles
                or brief["target"]["length_bars"] > caps.max_bars):
            raise ProviderError("unsupported", "MIDI-LLM supports short new parts without required harmony, references or performance controls.")
        if not self.settings.composer_midi_llm_programs:
            raise ProviderError("configuration", "MIDI-LLM needs explicit device instrument mappings.")

    async def generate(self, brief: dict[str, Any], manifest: dict[str, Any], *, time_budget: float,
                       diagnostic: dict[str, Any] | None = None) -> Candidate:
        self.require_supported(brief)
        project = brief["project"]
        meter = project["meter"]
        key = f" in {project['key']} {project['scale']}" if project.get("key_known", True) else ""
        bars = brief["target"]["length_bars"]
        styles = ", ".join([*brief.get("style_tags", []), *brief.get("mood_tags", [])])
        prompt = (f"Original {bars}-bar {brief['role']} part{key}, {project['tempo_bpm']:g} BPM, "
                  f"{meter['numerator']}/{meter['denominator']} time, {brief['density']} density. {styles}. {brief['user_text']}")[:1400]
        seed = int(brief.get("seed") or 0) % (2**32)
        timeout = min(time_budget, self.settings.composer_midi_llm_timeout)
        started = time.monotonic()
        if diagnostic is None:
            diagnostic = {}
        diagnostic.update(seed=seed, role=brief["role"], brief_id=brief["brief_id"], adaptation=[], stage="inference")
        try:
            async with asyncio.timeout(timeout), httpx.AsyncClient(timeout=timeout, trust_env=False) as client:
                async with client.stream("POST", self.url + "/generate", headers=self.headers,
                                         json={"prompt": prompt, "seed": seed, "max_tokens": min(768, max(123, bars * 96))}) as response:
                    if response.status_code == 409:
                        raise ProviderError("busy", "The local MIDI-LLM inference slot is busy.")
                    response.raise_for_status()
                    if response.headers.get("content-type", "").split(";")[0] != "audio/midi":
                        raise ProviderError("malformed_output", "The local runtime did not return a MIDI file.")
                    midi = bytearray()
                    async for chunk in response.aiter_bytes():
                        if len(midi) + len(chunk) > MAX_MIDI_BYTES:
                            raise ProviderError("malformed_output", "The generated MIDI exceeded the artifact limit.")
                        midi.extend(chunk)
                    revision = response.headers.get("x-model-revision")
                    device = response.headers.get("x-model-device")
                    diagnostic.update(model_revision=revision, device=device)
        except (TimeoutError, httpx.TimeoutException) as exc:
            raise ProviderError("timeout", "The local MIDI-LLM request took too long.") from exc
        except httpx.HTTPError as exc:
            raise ProviderError("unavailable", "The local MIDI-LLM request failed.") from exc
        finally:
            diagnostic["inference_seconds"] = round(time.monotonic() - started, 3)
        adaptation_started = time.monotonic()
        try:
            diagnostic["stage"] = "midi_decode"
            candidate = parse_midi(bytes(midi), candidate_id=stable_id(brief["brief_id"], f"midi_llm:{seed}"), provider="midi_llm",
                                   provider_revision=revision, seed=seed, project_revision=brief["project_digest"],
                                   context_ref=brief["brief_id"], inventory=diagnostic)
            diagnostic["stage"] = "event_compatibility"
            if len(candidate.tempo_events) > 1 or len(candidate.meter_events) > 1:
                raise ValueError("Changing tempo or meter in a generated file cannot be applied to a single Mixroom part.")
            if candidate.meter_events and candidate.meter_events[0][1:] != (meter["numerator"], meter["denominator"]):
                raise ValueError("The MIDI file's explicit meter differs from the project.")
            if any(item.code == "unsupported_midi_event" for item in candidate.findings):
                raise ValueError("The MIDI file contains performance events that the current DAW part contract cannot preserve.")
            diagnostic["stage"] = "instrument_mapping"
            track = map_track(candidate, brief, self.settings.composer_midi_llm_programs, manifest)
            diagnostic["selected_track_id"] = track.track_id
            diagnostic["stage"] = "phrase_and_instrument_fit"
            if track.length_beats > brief_length(brief) + 1e-6:
                before = len(track.notes)
                track = _fit_phrase(track, brief_length(brief))
                diagnostic["adaptation"].append(f"phrase_boundary_fit_{before}_to_{len(track.notes)}")
                candidate.findings.append(Finding(code="complete_phrase_fit", severity="info", track_id=track.track_id,
                                                  message=f"Retained {len(track.notes)} of {before} generated notes before a phrase boundary."))
            instrument = next(item for item in manifest["instruments"] if item["instrument_id"] == track.instrument_id)
            track, decisions = fit_instrument(track, instrument)
            diagnostic["adaptation"].extend(decisions)
            track, density = adapt_density(track, brief, instrument)
            diagnostic["density_adaptation"] = density
            if density.get("strategy"):
                diagnostic["adaptation"].append(density["strategy"])
                candidate.findings.append(Finding(code="conservative_density_fit", severity="info", track_id=track.track_id,
                                                  message=f"Reduced redundant attacks from {density['before']} to {density['after']} notes."))
            diagnostic["adapted_note_count"] = len(track.notes)
            track = track.model_copy(update={"project_start_beat": brief["target"]["start_beat"],
                                             "length_beats": brief_length(brief), "section": (brief.get("section") or {}).get("name")})
            candidate.findings.append(Finding(code="selected_track", severity="info", track_id=track.track_id,
                                              message=f"Selected one {brief['role']} track from {len(candidate.tracks)} generated tracks."))
            if candidate.tempo_events:
                candidate.findings.append(Finding(code="project_tempo", severity="info", message="Inserted notes follow the current project tempo."))
            candidate.tracks = [track]
            candidate.generation_seconds = time.monotonic() - started
            if device:
                candidate.provenance["device"] = device
            return candidate
        except ValueError as exc:
            raise ProviderError("candidate_rejected", str(exc)) from exc
        finally:
            diagnostic["adaptation_seconds"] = round(time.monotonic() - adaptation_started, 6)


def _fit_phrase(track: MidiTrack, length: float) -> MidiTrack:
    """Take a complete prefix with held notes intact. Source-edit requests never use this."""
    boundaries = {length, *(note.start_beat for note in track.notes if 0 < note.start_beat < length)}
    for boundary in sorted(boundaries, reverse=True):
        if any(note.start_beat < boundary < note.end_beat - 1e-6 for note in track.notes):
            continue
        notes = [note for note in track.notes if note.start_beat < boundary]
        if len(notes) >= 2:
            return track.model_copy(update={"notes": notes})
    raise ValueError("The generated track cannot fit at a phrase boundary without cutting held notes.")
