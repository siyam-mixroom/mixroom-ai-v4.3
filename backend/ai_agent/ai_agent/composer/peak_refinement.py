"""A narrowly scoped row trim chosen through isolated master renders."""
from __future__ import annotations

import math
from time import monotonic
from typing import Any

from ..bridge.daw_bridge import DawBridge
from ..config import get_settings
from .audio_evidence import MASTER_GAIN_COMMAND, PEAK_TRIAL_QUERY, WHOLE_SONG_PEAK_QUERY
from .technical_audio import compare_peak_safety


async def render_trial(bridge: DawBridge, args: dict[str, Any], revision: str, gain_db: float) -> dict[str, Any]:
    result = await bridge.query(PEAK_TRIAL_QUERY, {**args, "expected_state_digest": revision, "gain_db": gain_db}, timeout_s=40.)
    return (result.get("analysis") or {}).get("waveform") or {} if isinstance(result, dict) else {}


async def choose_peak_trim(bridge: DawBridge, args: dict[str, Any], seen_steering: list[str]) -> dict[str, Any]:
    if set(args) != {"row_id", "start_beat", "end_beat"}:
        return {"ok": False, "error": "invalid_args"}
    row_id, start, end = args["row_id"], args["start_beat"], args["end_beat"]
    if (type(row_id) is not int or row_id < 0 or type(start) not in (float, int) or type(end) not in (float, int)
            or not math.isfinite(end) or start != 0 or end <= 0):
        return {"ok": False, "error": "invalid_window_or_row"}
    snapshot = await bridge.snapshot("essential")
    revision = snapshot.get("state_digest")
    tempo = (snapshot.get("project") or {}).get("tempo_bpm")
    row = next((row for row in snapshot.get("rows") or [] if row.get("row_id") == row_id), {})
    gain = row.get("gain_db")
    if (not isinstance(revision, str) or not revision or not isinstance(tempo, (int, float)) or not 20 <= tempo <= 400
            or (end - start) * 60 / tempo > 30 or not isinstance(gain, (float, int)) or not -60 <= gain <= 6
            or row.get("muted") or not any(clip.get("row_id") == row_id for clip in snapshot.get("clips") or [])):
        return {"ok": False, "error": "unsupported_project_or_window"}
    baseline = await render_trial(bridge, args, revision, gain)
    levels = baseline.get("loudness") or {}
    peak, loudness = levels.get("true_peak_dbtp"), levels.get("integrated_lufs")
    if not isinstance(peak, (float, int)) or not isinstance(loudness, (float, int)):
        return {"ok": False, "error": "baseline_unmeasured"}
    if peak <= -1.:
        return {"ok": True, "applied": False, "decision": "already_meets_ceiling", "baseline": levels}
    trim = round(max(.25, peak + 1.1), 2)
    if trim > .9 or gain - trim < -60:
        return {"ok": True, "applied": False, "decision": "excess_exceeds_small_trim_budget", "baseline": levels}
    if await bridge.steering(seen_steering):
        return {"ok": False, "error": "steered"}
    chosen = round(gain - trim, 3)
    trial = await render_trial(bridge, args, revision, chosen)
    decision = compare_peak_safety(baseline, trial, expected_revisions=(revision, revision))
    same_audio = trial.get("sha256") == baseline.get("sha256")
    if same_audio or decision["choose"] != "trial":
        reason = "no_observed_audio_change" if same_audio else decision["reason"]
        return {"ok": True, "applied": False, "decision": reason, "baseline": levels, "trial": trial.get("loudness")}
    if (await bridge.snapshot("essential")).get("state_digest") != revision:
        return {"ok": False, "error": "stale_state"}
    return {"ok": True, "proposal": {"row_id": row_id, "gain_db": chosen}, "baseline": baseline,
            "trial": trial, "revision_before": revision, "snapshot": snapshot}


def supports_whole_song_peak(manifest: dict[str, Any]) -> bool:
    settings = get_settings()
    return (settings.composer_whole_song_peak_enabled and bool((manifest.get("access") or {}).get("can_mutate"))
            and MASTER_GAIN_COMMAND in manifest.get("commands", [])
            and {WHOLE_SONG_PEAK_QUERY, "project.snapshot"} <= set(manifest.get("queries") or []))


# Reserve time for the fenced edit and its durable receipt separately from rendering.
WHOLE_SONG_COMMIT_SECONDS = 8.
_MIN_RENDER_SECONDS = 3.


def whole_song_phase_deadline(turn_deadline: float) -> float:
    return min(turn_deadline, monotonic() + get_settings().composer_whole_song_refinement_seconds)


def _render_slot(*elapsed_ms: float) -> float:
    """Estimate a render slot from this project's actual round trips, with headroom."""
    return min(get_settings().composer_whole_song_render_seconds + 1.,
               max(_MIN_RENDER_SECONDS, max(elapsed_ms, default=0.) * .0015 + 2.))


def whole_song_commit_window(trial: dict[str, Any]) -> float:
    # Previously checkpointed approvals lack timing. Keep their conservative cap.
    return WHOLE_SONG_COMMIT_SECONDS + float(trial.get(
        "verification_seconds", get_settings().composer_whole_song_render_seconds + 1.))


async def render_whole_song_peak(bridge: DawBridge, revision: str, gain: float | None, *, deadline: float, production: bool = False) -> dict[str, Any]:
    remaining = min(get_settings().composer_whole_song_render_seconds, deadline - monotonic() - 1.)
    if remaining < .1:
        raise TimeoutError
    started = monotonic()
    response = await bridge.query(WHOLE_SONG_PEAK_QUERY, {
        "expected_state_digest": revision, "gain_db": gain, "budget_ms": int(remaining * 1000),
        **({"purpose": "production_loudness"} if production else {}),
    }, timeout_s=remaining + 1.)
    waveform = (response.get("analysis") or {}).get("waveform") if isinstance(response, dict) else None
    if not isinstance(waveform, dict) or not waveform.get("scope") or waveform.get("project_revision") != revision:
        return {}
    evidence = {key: waveform[key] for key in (
        "version", "project_revision", "range_beats", "sample_rate", "frames", "channels", "scope", "query_id", "run_id",
        "render_config", "sha256", "pcm_sha256", "protected_fingerprint", "render_fingerprint", "observed_gain_db", "trial_gain_db", "loudness",
    ) if key in waveform}
    timings = (response.get("analysis") or {}).get("timings_ms")
    if isinstance(timings, dict):
        evidence["timings_ms"] = {field: value for field in ("native_export", "meter", "input_capture")
                                  if type(value := timings.get(field)) is int and 0 <= value <= 90000}
    evidence["round_trip_ms"] = round((monotonic() - started) * 1000)
    return evidence


async def choose_whole_song_peak(bridge: DawBridge, revision: str, seen_steering: list[str], *, deadline: float,
                                 target_lufs: float | None = None) -> dict[str, Any]:
    if deadline - monotonic() < _MIN_RENDER_SECONDS:
        return {"decision": "budget_exhausted", "reason": "baseline_budget"}
    original = await render_whole_song_peak(bridge, revision, None, deadline=deadline)
    levels = original.get("loudness") or {}
    peak, loudness, gain = levels.get("true_peak_dbtp"), levels.get("integrated_lufs"), original.get("observed_gain_db")
    if not isinstance(peak, (int, float)) or not isinstance(loudness, (int, float)) or not isinstance(gain, (int, float)):
        return {"decision": "render_unavailable"}
    if peak <= -1. and target_lufs is not None and abs(target_lufs - loudness) > 1:
        delta = max(-6., min(6., target_lufs - loudness, -1.35 - peak))
        chosen = round(max(-60., min(6., gain + delta)), 3)
        if abs(chosen - gain) >= .5 and not await bridge.steering(seen_steering):
            slot = _render_slot(original["round_trip_ms"])
            candidate_deadline = deadline - WHOLE_SONG_COMMIT_SECONDS - slot
            if candidate_deadline - monotonic() < slot:
                return {"decision": "budget_exhausted", "reason": "verification_reserve", "baseline": original}
            trial = await render_whole_song_peak(bridge, revision, chosen,
                                                deadline=min(candidate_deadline, monotonic() + slot), production=True)
            if not trial or trial.get("protected_fingerprint") != original.get("protected_fingerprint"):
                return {"decision": "render_unavailable", "baseline": original}
            verdict = compare_peak_safety(original, trial, expected_revisions=(revision, revision), target_lufs=target_lufs)
            if verdict["choose"] == "trial" and trial["pcm_sha256"] != original["pcm_sha256"]:
                verification = _render_slot(original["round_trip_ms"], trial["round_trip_ms"])
                if deadline - monotonic() < WHOLE_SONG_COMMIT_SECONDS + verification:
                    return {"decision": "budget_exhausted", "reason": "verification_reserve", "baseline": original}
                return {"decision": "approval_required", "baseline": original, "candidate": trial,
                        "target_lufs": target_lufs, "revision_before": revision,
                        "verification_seconds": verification,
                        "proposal": {"gain_db": chosen, "candidate_fingerprint": trial["render_fingerprint"]}}
        return {"decision": "loudness_target_unmet", "baseline": original}
    if peak <= -1.:
        return {"decision": "already_meets_ceiling", "baseline": original}
    minimum = round(max(.25, peak + 1.1), 2)
    trims = tuple(dict.fromkeys((minimum, .9))) if minimum <= .9 else ()
    for trim in trims[:get_settings().composer_whole_song_peak_candidates]:
        if gain - trim < -60:
            break
        if await bridge.steering(seen_steering):
            return {"decision": "steered"}
        slot = _render_slot(original["round_trip_ms"])
        candidate_deadline = deadline - WHOLE_SONG_COMMIT_SECONDS - slot
        if candidate_deadline - monotonic() < slot:
            return {"decision": "budget_exhausted", "reason": "verification_reserve", "baseline": original}
        chosen = round(gain - trim, 4)
        trial = await render_whole_song_peak(bridge, revision, chosen,
                                            deadline=min(candidate_deadline, monotonic() + slot))
        if not trial or trial.get("protected_fingerprint") != original.get("protected_fingerprint"):
            return {"decision": "render_unavailable", "baseline": original}
        verdict = compare_peak_safety(original, trial, expected_revisions=(revision, revision))
        if verdict["choose"] == "trial" and trial["pcm_sha256"] != original["pcm_sha256"]:
            verification = _render_slot(original["round_trip_ms"], trial["round_trip_ms"])
            if deadline - monotonic() < WHOLE_SONG_COMMIT_SECONDS + verification:
                return {"decision": "budget_exhausted", "reason": "verification_reserve", "baseline": original}
            return {"decision": "approval_required", "baseline": original, "candidate": trial,
                    **({"target_lufs": target_lufs} if target_lufs is not None else {}),
                    "verification_seconds": verification,
                    "proposal": {"gain_db": chosen, "candidate_fingerprint": trial["render_fingerprint"]},
                    "revision_before": revision}
    return {"decision": "no_verified_improvement", "baseline": original}


async def verify_whole_song_peak(bridge: DawBridge, trial: dict[str, Any], revision: str, *, deadline: float) -> dict[str, Any]:
    final = await render_whole_song_peak(bridge, revision, None, deadline=deadline)
    candidate = trial["candidate"]
    gain = final.get("observed_gain_db")
    if not final:
        return {"decision": "applied_verification_unavailable"}
    # Same protected MIDI and routing, exact fader, same render configuration,
    # and identical PCM with the candidate frozen before approval.
    matched = (isinstance(gain, (int, float)) and abs(gain - trial["proposal"]["gain_db"]) <= .001
               and all(final.get(key) == candidate.get(key) for key in (
                   "protected_fingerprint", "render_fingerprint", "pcm_sha256", "range_beats", "sample_rate", "frames", "channels", "render_config")))
    valid = compare_peak_safety(trial["baseline"], final, expected_revisions=(trial["revision_before"], revision),
                                target_lufs=trial.get("target_lufs"))
    return {"decision": "verified_applied" if matched and valid["choose"] == "trial" else "applied_verification_mismatch",
            "final": final}
