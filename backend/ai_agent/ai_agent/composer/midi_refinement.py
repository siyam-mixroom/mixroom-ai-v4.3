"""Compare a bounded phrase ending in offline audio before authorizing an edit."""
from __future__ import annotations

from math import isfinite
from typing import Any

from ..bridge.daw_bridge import DawBridge
from .audio_evidence import MIDI_TRIAL_QUERY
from .models import MidiNote
from .refine import vary_repeated_ending
from .source import IncompleteSource, note_limit, parse_notes, source_notes
from .theory import beats_per_bar
from .voice_leading import pitch_ranges

MAX_TRIAL_NOTES = 128


async def choose_phrase_ending(bridge: DawBridge, manifest: dict[str, Any], clip_id: str,
                               seen_steering: list[str]) -> dict[str, Any]:
    snapshot = await bridge.snapshot("essential")
    revision = snapshot.get("state_digest")
    project = snapshot.get("project") or {}
    tempo, meter = project.get("tempo_bpm"), project.get("meter")
    clip = next((item for item in snapshot.get("clips") or [] if item.get("clip_id") == clip_id), {})
    row = next((item for item in snapshot.get("rows") or [] if item.get("row_id") == clip.get("row_id")), {})
    length, count = clip.get("length_beats"), clip.get("note_count")
    if (not revision or clip.get("kind") != "midi" or clip.get("start_beat") != 0 or clip.get("muted")
            or not row or row.get("muted") or type(count) is not int or not 6 <= count <= min(MAX_TRIAL_NOTES, note_limit(manifest))
            or not isinstance(tempo, (float, int)) or not 20 <= tempo <= 400
            or not isinstance(length, (float, int)) or not 0 < length * 60 / tempo <= 30
            or not isinstance(meter, dict)):
        return {"ok": False, "error": "unsupported_clip_or_window"}
    instrument = next((item for item in manifest.get("instruments") or []
                       if item["instrument_id"] == (clip.get("instrument_id") or row.get("instrument_id"))), None)
    role = row.get("musical_role") or row.get("role")
    if (instrument is None or instrument.get("kind") not in {"builtin", "sfz"}
            or "drum" in instrument["instrument_id"].lower()
            or role in {"drums", "kick", "snare", "hat", "hats", "percussion"}):
        return {"ok": False, "error": "unsupported_instrument"}

    async def read_notes(target: str) -> Any:
        return await bridge.query("clip.notes", {"clip_id": target})

    try:
        original = await source_notes(clip, read_notes)
    except IncompleteSource:
        return {"ok": False, "error": "incomplete_midi"}
    proposed = vary_repeated_ending(original, beats_per_bar(meter), length)
    if proposed is None:
        return {"ok": True, "applied": False, "decision": "no_supported_repetition_improvement"}
    notes, evidence = proposed
    ranges = pitch_ranges(instrument)
    if any(note.length_beats < .0625 or (ranges and not any(lo <= note.pitch <= hi for lo, hi in ranges)) for note in notes):
        return {"ok": False, "error": "candidate_outside_editor_limits"}
    if await bridge.steering(seen_steering) or (await bridge.snapshot("essential")).get("state_digest") != revision:
        return {"ok": False, "error": "project_or_request_changed"}

    baseline = await render_midi_trial(bridge, clip_id, revision, length)
    if not baseline.get("sha256"):
        return {"ok": False, "error": "missing_baseline_render"}
    if await bridge.steering(seen_steering):
        return {"ok": False, "error": "steered"}
    trial = await render_midi_trial(bridge, clip_id, revision, length, notes, source=baseline.get("source_fingerprint"))
    reason = compare_midi_audio(baseline, trial)
    findings = {"musical_evidence": evidence, "baseline": render_evidence(baseline), "candidate": render_evidence(trial)}
    if reason:
        return {"ok": bool(trial.get("sha256")), "applied": False, "decision": reason, **findings}
    if await bridge.steering(seen_steering) or (await bridge.snapshot("essential")).get("state_digest") != revision:
        return {"ok": False, "error": "project_or_request_changed"}
    checked = await bridge.query(MIDI_TRIAL_QUERY, {
        "clip_id": clip_id, "expected_state_digest": revision, "end_beat": length,
        "operation": "check", "source_fingerprint": baseline["source_fingerprint"],
        "notes": [note.model_dump() for note in notes],
    }, timeout_s=15.)
    if (not isinstance(checked, dict) or checked.get("source_fingerprint") != baseline["source_fingerprint"]
            or checked.get("render_fingerprint") != trial["render_fingerprint"]):
        return {"ok": False, "error": "stale"}
    return {"ok": True, **findings, "proposal": {"clip_id": clip_id, "notes": [note.model_dump() for note in notes]},
            "revision_before": revision, "length_beats": length}


async def render_midi_trial(bridge: DawBridge, clip_id: str, revision: str, length: float,
                           notes: list[MidiNote] | None = None, *, source: str | None = None) -> dict[str, Any]:
    response = await bridge.query(MIDI_TRIAL_QUERY, {"clip_id": clip_id, "expected_state_digest": revision, "end_beat": length,
                                  "notes": None if notes is None else [note.model_dump() for note in notes],
                                  **({"source_fingerprint": source} if source else {})}, timeout_s=35.)
    analysis = response.get("analysis") if isinstance(response, dict) else None
    waveform = analysis.get("waveform") if isinstance(analysis, dict) else None
    return waveform if isinstance(waveform, dict) else {}


def render_evidence(report: dict[str, Any]) -> dict[str, Any]:
    return {key: report[key] for key in (
        "sha256", "pcm_sha256", "pcm_layout", "loudness", "range_beats", "project_revision", "query_id",
        "sample_rate", "channels", "frames", "render_config", "source_fingerprint", "render_fingerprint",
    ) if key in report}


async def verify_phrase_ending(bridge: DawBridge, chosen: dict[str, Any], revision: str) -> dict[str, Any]:
    current = await bridge.snapshot("essential")
    if current.get("state_digest") != revision:
        return {"status": "applied_verification_mismatch", "reason": "revision_changed"}
    if not revision or revision == chosen["revision_before"]:
        return {"status": "applied_verification_mismatch", "reason": "no_new_revision"}
    clip_id = chosen["proposal"]["clip_id"]
    clip = next((item for item in current.get("clips") or [] if item.get("clip_id") == clip_id), {})
    length = chosen["length_beats"]
    if clip.get("length_beats") != length or clip.get("start_beat") != chosen.get("clip_start_beat", 0):
        return {"status": "applied_verification_mismatch", "reason": "clip_geometry_changed"}

    async def read_notes(target: str) -> Any:
        return await bridge.query("clip.notes", {"clip_id": target})

    try:
        actual = await source_notes(clip, read_notes)
        wanted = parse_notes(chosen["proposal"]["notes"], length)
    except IncompleteSource:
        return {"status": "applied_verification_unavailable", "reason": "notes_unavailable"}

    def identity(note: MidiNote) -> tuple[float, int, float, float]:
        # These are the canonical precisions of the Flutter action executor.
        return round(note.start_beat, 5), note.pitch, round(note.length_beats, 5), round(note.velocity, 5)

    if sorted(map(identity, actual)) != sorted(map(identity, wanted)):
        return {"status": "applied_verification_mismatch", "reason": "note_diff"}
    waveform = await render_midi_trial(bridge, clip_id, revision, length)
    return {**verify_pcm_match(chosen["candidate"], waveform), "midi_note_count": len(actual)}


def verify_pcm_match(candidate: dict[str, Any], observed: dict[str, Any]) -> dict[str, Any]:
    keys = ("range_beats", "sample_rate", "channels", "frames", "render_config",
            "pcm_layout", "render_fingerprint", "pcm_sha256")
    if not observed.get("sha256") or any(not observed.get(key) or not candidate.get(key) for key in keys):
        return {"status": "applied_verification_unavailable", "reason": "render_evidence_unavailable"}
    evidence = render_evidence(observed)
    differing = [key for key in keys if candidate[key] != observed[key]]
    if differing:
        return {**evidence, "status": "applied_verification_mismatch", "differing_fields": differing}
    return {**evidence, "status": "verified_applied"}


def compare_midi_audio(baseline: dict[str, Any], trial: dict[str, Any]) -> str | None:
    if not all(baseline.get(key) and baseline[key] == trial.get(key) for key in (
        "scope", "project_revision", "trial_clip_id", "range_beats", "sample_rate", "channels", "frames", "render_config",
        "source_fingerprint", "pcm_layout",
    )) or any(not report.get(key) for report in (baseline, trial) for key in ("sha256", "pcm_sha256", "render_fingerprint")):
        return "unverified_matching_renders"
    if baseline["pcm_sha256"] == trial["pcm_sha256"]:
        return "candidate_did_not_change_audio"
    before, after = baseline.get("loudness") or {}, trial.get("loudness") or {}
    levels = [report.get(field) for report in (before, after) for field in ("integrated_lufs", "true_peak_dbtp")]
    if any(not isinstance(level, (int, float)) or not isfinite(level) for level in levels):
        return "unmeasured_or_silent"
    if abs(after["integrated_lufs"] - before["integrated_lufs"]) > 1.0:
        return "loudness_changed_more_than_one_lu"
    if after["true_peak_dbtp"] > max(-1.0, before["true_peak_dbtp"]):
        return "candidate_exceeds_true_peak_ceiling"
    return None
