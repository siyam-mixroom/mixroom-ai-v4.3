"""Compare a bounded phrase ending in offline audio before authorizing an edit."""
from __future__ import annotations

from math import isfinite
from typing import Any

from ..bridge.daw_bridge import DawBridge
from .audio_evidence import MIDI_TRIAL_QUERY
from .harmonic_repair import HarmonicRepair
from .models import MidiNote
from .refine import vary_repeated_ending
from .refinement_operators import Alternative, ReferenceNote, RefinementRequest, alternatives, canonical_notes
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
                           notes: list[MidiNote] | None = None, *, source: str | None = None,
                           start: float = 0., retain: bool = False, seconds: float = 35., verification: bool = False) -> dict[str, Any]:
    response = await bridge.query(MIDI_TRIAL_QUERY, {"clip_id": clip_id, "expected_state_digest": revision,
                                  "start_beat": start, "end_beat": length, "retain_preview": retain, "verification": verification,
                                  "notes": None if notes is None else [note.model_dump() for note in notes],
                                  **({"source_fingerprint": source} if source else {})}, timeout_s=seconds)
    analysis = response.get("analysis") if isinstance(response, dict) else None
    waveform = analysis.get("waveform") if isinstance(analysis, dict) else None
    return waveform if isinstance(waveform, dict) else {}


def render_evidence(report: dict[str, Any]) -> dict[str, Any]:
    return {key: report[key] for key in (
        "sha256", "pcm_sha256", "pcm_layout", "loudness", "range_beats", "project_revision", "query_id",
        "sample_rate", "channels", "frames", "render_config", "source_fingerprint", "render_fingerprint",
        "preview_ref", "preview_expires_at_ms",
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
    left, right = chosen.get("render_window", (0., length))
    waveform = await render_midi_trial(bridge, clip_id, revision, right, start=left, verification=True)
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


async def choose_refinement(bridge: DawBridge, manifest: dict[str, Any],
                            request: RefinementRequest | HarmonicRepair,
                            seen_steering: list[str], *, deadline: float) -> dict[str, Any]:
    """Compare original and up to three independently generated alternatives."""
    from time import monotonic

    from ..bridge.daw_bridge import BridgeError

    diagnosis: dict[str, Any] | None = None

    def refused(decision: str, reason: str, **evidence: Any) -> dict[str, Any]:
        return {"ok": decision == "safe_no_change", "applied": False, "decision": decision,
                "reason": reason, "objective": request.objective,
                **({"diagnosis": diagnosis} if diagnosis is not None else {}), **evidence}

    snapshot = await bridge.snapshot("essential")
    revision = snapshot.get("state_digest")
    if isinstance(request, HarmonicRepair) and request.revision != revision:
        return refused("stale", "project_or_request_changed", render_attempts=0)
    project = snapshot.get("project") or {}
    tempo, meter = project.get("tempo_bpm"), project.get("meter")
    clips = {item["clip_id"]: item for item in snapshot.get("clips") or []}
    rows = {item["row_id"]: item for item in snapshot.get("rows") or []}
    clip = clips.get(request.clip_id, {})
    start, length, count = (clip.get(key) for key in ("start_beat", "length_beats", "note_count"))
    if (not revision or not isinstance(tempo, (int, float)) or not _unwarped(clip, tempo) or clip.get("muted")
            or rows.get(clip.get("row_id"), {}).get("muted")
            or not isinstance(start, (int, float)) or not isinstance(length, (int, float)) or length <= 0
            or type(count) is not int or not 2 <= count <= min(MAX_TRIAL_NOTES, note_limit(manifest))
            or not isinstance(meter, dict)):
        return refused("unsupported", "incomplete_or_transformed_target")

    def instrument_for(item: dict[str, Any]) -> dict[str, Any]:
        identifier = item.get("instrument_id") or rows.get(item.get("row_id"), {}).get("instrument_id")
        return next((instrument for instrument in manifest.get("instruments", []) if instrument.get("instrument_id") == identifier), {})

    instrument = instrument_for(clip)
    if (instrument.get("kind") not in {"builtin", "sfz"} or _kick_pitches(instrument)
            or rows.get(clip.get("row_id"), {}).get("musical_role") == "drums"):
        return refused("unsupported", "target_is_not_a_supported_pitched_instrument")
    ranges = pitch_ranges(instrument)
    pitches = {pitch for lower, upper in ranges for pitch in range(lower, upper + 1)}
    if not pitches and instrument.get("kind") == "builtin":
        pitches = set(range(128))

    async def read_notes(target: str) -> Any:
        return await bridge.query("clip.notes", {"clip_id": target})

    try:
        original = canonical_notes(await source_notes(clip, read_notes))
        kick_beats: set[float] = set()
        references = []
        reference_notes: list[ReferenceNote] = []
        for identifier in request.reference_clip_ids:
            reference = clips.get(identifier, {})
            size = reference.get("note_count")
            origin = reference.get("start_beat")
            if (not _unwarped(reference, tempo) or type(size) is not int or not 1 <= size <= MAX_TRIAL_NOTES
                    or not isinstance(origin, (int, float)) or reference.get("muted")
                    or rows.get(reference.get("row_id"), {}).get("muted")):
                return refused("unsupported", "incomplete_or_transformed_reference")
            events = await source_notes(reference, read_notes)
            references.append({"clip_id": identifier, "observed_notes": len(events), "coverage": "complete_clip"})
            if request.objective == "bass_kick":
                kicks = _kick_pitches(instrument_for(reference))
                if not kicks:
                    return refused("unsupported", "missing_reliable_kick_mapping")
                kick_beats.update(round(origin + event.start_beat - start, 5) for event in events if event.pitch in kicks)
            elif request.voicing_goal == "reference_register":
                reference_instrument = instrument_for(reference)
                if (reference.get("row_id") == clip.get("row_id") or not reference_instrument
                        or reference_instrument.get("kind") not in {"builtin", "sfz"} or _kick_pitches(reference_instrument)
                        or rows.get(reference.get("row_id"), {}).get("musical_role") == "drums"):
                    return refused("unsupported", "register_reference_must_be_another_pitched_track")
                reference_gain = rows.get(reference.get("row_id"), {}).get("gain_db")
                target_gain = rows.get(clip.get("row_id"), {}).get("gain_db")
                # Static fader weights qualify the symbolic objective. They
                # cannot infer masking, processor gain or perceived loudness.
                relative_gain = (float(reference_gain - target_gain)
                                 if isinstance(reference_gain, (int, float)) and isinstance(target_gain, (int, float))
                                 and isfinite(reference_gain) and isfinite(target_gain) else None)
                weight = 10 ** (max(-18., min(6., relative_gain)) / 20.) if relative_gain is not None else 1.
                if relative_gain not in (None, 0.):
                    references[-1]["reference_minus_target_fader_db"] = relative_gain
                reference_notes.extend((event.pitch, origin + event.start_beat - start, origin + event.end_beat - start, weight)
                                       for event in events if origin + event.end_beat > start and origin + event.start_beat < start + length)
    except IncompleteSource:
        return refused("unsupported", "incomplete_midi")

    bar = beats_per_bar(meter)
    if request.objective == "bass_kick" and not kick_beats:
        return refused("unsupported", "no_observed_kick_attacks", references=references)
    if isinstance(request, HarmonicRepair):
        proposals, diagnosis = request.diagnose(original, pitches, start)
        reason = "no_supported_harmonic_repair"
    else:
        proposals, reason = alternatives(request, original, clip_start=start, length=length, bar=bar,
                                         pitches=pitches, kicks=tuple(sorted(kick_beats)), references=tuple(reference_notes))
    if not proposals:
        limits = {
            "unsupported_phrase_meter_phase": "Choose a phrase whose clip starts on a project bar boundary.",
            "uncertain_chord_context": "Chord comparison needs at least two simultaneous, non-overlapping triads with matching note durations within each chord.",
            "uncertain_overlapping_chords": "Chord comparison needs simultaneous triads that do not overlap each other.",
        }
        return refused("unsupported" if reason.startswith(("unsupported", "invalid", "uncertain")) else "safe_no_change",
                       reason, references=references, render_attempts=0,
                       **({"message": limits[reason]} if reason in limits else {}))
    requested = request.phrase_range
    edit = (requested.start_beat, requested.end_beat) if requested else (float(start), float(start + length))
    window = (max(0., edit[0] - min(1., bar)), round(edit[1] + .75 * tempo / 60., 6))
    # Only the supported register comparison may render a longer history.
    # The written audition window remains bounded to the existing audio limit.
    max_history = 56.9 if request.voicing_goal == "reference_register" else 25.9
    if window[1] * 60. / tempo > max_history or not .4 <= (window[1] - window[0]) * 60. / tempo <= 25.9:
        return refused("unsupported", "context_and_tail_exceed_native_budget", editable_range=list(edit),
                       message=f"This comparison needs its release tail within the project's first {max_history} seconds and a short audition window.")
    if await bridge.steering(seen_steering) or (await bridge.snapshot("essential")).get("state_digest") != revision:
        return refused("stale", "project_or_request_changed")

    searches: list[dict[str, Any]] = []

    def search_evidence(stop: str) -> dict[str, Any]:
        return {"render_attempts": 1 + len(searches), "alternatives": searches, "search_stop": stop,
                "cycles": 1, "reserved_final_render_attempts": 1}

    if deadline - monotonic() < 5.:
        return refused("budget_exhausted", "no_time_for_baseline", render_attempts=0)
    render_started = monotonic()
    try:
        baseline = await render_midi_trial(bridge, request.clip_id, revision, window[1], start=window[0],
                                          retain=True, seconds=min(35., deadline - monotonic()))
    except (BridgeError, TimeoutError) as exc:
        if isinstance(exc, BridgeError) and exc.code in {"cancelled", "stale_state"}:
            raise
        if isinstance(exc, BridgeError) and exc.code == "unsupported_midi_profile":
            return refused("unsupported", exc.code, message=exc.message, search=search_evidence("baseline_profile_unsupported"))
        return refused("comparison_unavailable", "baseline_render_unavailable", search=search_evidence("baseline_failed"),
                       failure=exc.code if isinstance(exc, BridgeError) else "timeout")
    if any(not baseline.get(key) for key in ("source_fingerprint", "preview_ref", "pcm_sha256", "render_fingerprint")):
        return refused("comparison_unavailable", "baseline_render_unavailable", search=search_evidence("baseline_evidence_missing"))
    minimum_candidate_seconds = min(35., max(5., (monotonic() - render_started) * 1.3 + 1.))
    winner: tuple[Alternative, dict[str, Any]] | None = None
    search_stop = "alternatives_exhausted"
    for number, proposal in enumerate(proposals, 1):
        if await bridge.steering(seen_steering):
            return refused("stale", "request_steered", render_attempts=1 + len(searches))
        remaining = deadline - monotonic()
        if remaining < minimum_candidate_seconds:
            search_stop = "time_reserved_for_verification"
            break
        try:
            report = await render_midi_trial(bridge, request.clip_id, revision, window[1], canonical_notes(proposal.notes),
                                           start=window[0], source=baseline["source_fingerprint"],
                                           retain=True, seconds=min(35., remaining))
        except (BridgeError, TimeoutError) as exc:
            if isinstance(exc, BridgeError) and exc.code in {"cancelled", "stale_state"}:
                raise
            searches.append({"alternative": number, "decision": "render_unavailable",
                             "failure": exc.code if isinstance(exc, BridgeError) else "timeout"})
            search_stop = "render_failed"
            break
        reason = compare_midi_audio(baseline, report)
        if reason is None and not report.get("preview_ref"):
            reason = "candidate_audition_unavailable"
        if report.get("pcm_sha256") and any(review.get("pcm_sha256") == report["pcm_sha256"] for review in searches):
            reason = "duplicate_candidate_audio"
        searches.append({"alternative": number, "decision": reason or "accepted", "pcm_sha256": report.get("pcm_sha256"),
                         "musical_heuristic": proposal.evidence()})
        if reason is None and winner is None:
            winner = proposal, report
    measurements = search_evidence(search_stop)
    unavailable = {"render_unavailable", "unverified_matching_renders", "candidate_audition_unavailable"}
    usable = sum(result["decision"] not in unavailable for result in searches)
    measurements.update(usable_comparisons=usable, complete=search_stop == "alternatives_exhausted" and usable == len(proposals))
    if winner is None:
        outcome, stopped = (
            ("budget_exhausted", "time_reserved_for_verification") if search_stop == "time_reserved_for_verification" else
            ("safe_no_change", "unchanged_baseline_selected") if measurements["complete"] else
            ("comparison_unavailable", "candidate_comparison_incomplete")
        )
        return refused(outcome, stopped, search=measurements, baseline=render_evidence(baseline))
    proposal, selected = winner
    if await bridge.steering(seen_steering) or (await bridge.snapshot("essential")).get("state_digest") != revision:
        return refused("stale", "project_or_request_changed", search=measurements)

    accepted_notes = [event.model_dump() for event in canonical_notes(proposal.notes)]
    checked = await bridge.query(MIDI_TRIAL_QUERY, {
        "clip_id": request.clip_id, "expected_state_digest": revision, "start_beat": window[0], "end_beat": window[1],
        "operation": "check", "source_fingerprint": baseline["source_fingerprint"], "notes": accepted_notes,
    }, timeout_s=min(15., max(1., deadline - monotonic())))
    if not isinstance(checked, dict) or checked.get("render_fingerprint") != selected["render_fingerprint"]:
        return refused("stale", "selected_candidate_changed", search=measurements)
    evidence = proposal.evidence()
    evidence["changed_notes"] = [{"before": original[index].model_dump(), "candidate": proposal.notes[index].model_dump()}
                                 for index in proposal.changed]
    return {"ok": True, "decision": "candidate_selected",
            **({"diagnosis": diagnosis} if diagnosis is not None else {}), "objective": request.objective, "musical_evidence": evidence,
            "observed": {"editable_range": list(edit), "render_range": list(window), "context_start_beat": 0,
                         "reference_coverage": references, "source_notes": len(original)},
            "constraints": request.preservation.model_dump(), "editable": list(request.editable),
            "evidence_limits": ["musical heuristics", "no human preference measurement", "bounded release tail"],
            "baseline": render_evidence(baseline), "candidate": render_evidence(selected), "search": measurements,
            "proposal": {"clip_id": request.clip_id, "notes": accepted_notes}, "length_beats": length,
            "clip_start_beat": start, "render_window": window, "revision_before": revision}


def _unwarped(clip: dict[str, Any], tempo: Any) -> bool:
    source_tempo = clip.get("source_tempo_bpm")
    return (clip.get("kind") == "midi" and isinstance(tempo, (int, float)) and 20 <= tempo <= 400
            and (source_tempo is None or isinstance(source_tempo, (int, float)) and abs(source_tempo - tempo) <= .01)
            and not clip.get("is_reversed") and abs(clip.get("pitch_semitones", 0) or 0) <= 1e-6
            and not clip.get("trim_start_ms"))


def _kick_pitches(instrument: dict[str, Any]) -> set[int]:
    return {int(pitch) for pitch, name in (instrument.get("note_names") or {}).items()
            if isinstance(pitch, str) and pitch.isascii() and pitch.isdecimal() and int(pitch) <= 127 and isinstance(name, str)
            and ("kick" in name.lower().split() or "bass drum" in name.lower())}
