"""A narrowly scoped row trim chosen through isolated master renders."""
from __future__ import annotations

import math
from typing import Any

from ..bridge.daw_bridge import DawBridge
from .audio_evidence import PEAK_TRIAL_QUERY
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
