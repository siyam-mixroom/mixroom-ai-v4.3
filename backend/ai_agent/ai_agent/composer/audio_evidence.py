"""Technical findings derived from the existing verified native render results."""
from __future__ import annotations

import math
import re
from itertools import combinations
from typing import Any

_BANDS = ("low", "lowmid", "mid", "high")
PEAK_TRIAL_QUERY = "analysis.peak_trial"
WHOLE_SONG_PEAK_QUERY = "analysis.whole_song_peak"
MASTER_GAIN_COMMAND = "project.set_master_gain_db"
MIDI_TRIAL_QUERY = "analysis.midi_trial"
ANALYSIS_QUERIES = frozenset({"analysis.clip", "analysis.rows", "analysis.master", PEAK_TRIAL_QUERY, MIDI_TRIAL_QUERY, WHOLE_SONG_PEAK_QUERY})


def scope_waveforms(target: str, payload: Any, *, revision: str | None, scope: str | None,
                    run_id: str, query_id: str, args: dict[str, Any] | None = None) -> Any:
    """Attach authenticated operation scope to renderer claims or drop an invalid claim."""
    if not isinstance(payload, dict):
        return payload
    payload.pop("preview_path", None)
    rows = payload.get("rows") if target == "analysis.rows" else [payload]
    if not isinstance(rows, list):
        return payload
    config = "juce_master_pcm16_v1" if target == "analysis.master" else "juce_solo_pre_master_pcm16_v1"
    if target == PEAK_TRIAL_QUERY:
        config = "juce_isolated_row_trim_pcm16_v1"
    elif target == MIDI_TRIAL_QUERY:
        config = "juce_isolated_midi_pcm16_v2"
    elif target == WHOLE_SONG_PEAK_QUERY:
        config = "juce_whole_song_master_pcm16_v1"
    max_seconds = 140.01 if target == WHOLE_SONG_PEAK_QUERY else 30.01
    for row in rows:
        if not isinstance(row, dict):
            continue
        data = row.get("analysis", row)
        if not isinstance(data, dict):
            continue
        report = data.pop("waveform", None)
        if not scope or not revision or not _rendered(data) or not isinstance(report, dict):
            continue
        rate, channels, frames = (report.get(name) for name in ("sample_rate", "channels", "frames"))
        range_beats = _window(data)
        digest, loudness = report.get("sha256"), report.get("loudness")
        duration = _finite(data.get("pcm_duration_seconds"))
        if (report.get("version") != "native-wave-audio-1" or report.get("render_config") != config
                or report.get("project_revision") != revision or range_beats is None
                or report.get("range_beats") != list(range_beats) or not isinstance(digest, str)
                or re.fullmatch(r"[0-9a-f]{64}", digest) is None
                or not isinstance(rate, int) or not 8000 <= rate <= 192000 or rate != data.get("pcm_sample_rate")
                or channels not in (1, 2) or channels != data.get("pcm_channels")
                or not isinstance(frames, int) or not 0 < frames <= max_seconds * rate or duration is None
                or abs(frames / rate - duration) > .004
                or not isinstance(loudness, dict) or not isinstance(loudness.get("evaluator"), str)
                or not loudness["evaluator"].startswith("ffmpeg version ")
                or any(loudness.get(key) is not None and _finite(loudness[key]) is None
                       for key in ("integrated_lufs", "true_peak_dbtp", "sample_peak_dbfs"))):
            continue
        if target == PEAK_TRIAL_QUERY and (
            not args or args.get("expected_state_digest") != revision or args.get("row_id") != report.get("trial_row_id")
            or args.get("gain_db") != report.get("trial_gain_db")
            or any(abs(wanted - measured) > 1e-6 for wanted, measured in zip(
                (args["start_beat"], args["end_beat"]), range_beats, strict=True))
        ):
            continue
        if target == "analysis.rows" and args:
            if "row_ids" in args and row.get("row_id") not in args["row_ids"]:
                continue
            if window := args.get("range"):
                if abs(window["start_beat"] - range_beats[0]) > 1e-6 or abs(window["end_beat"] - range_beats[1]) > 1e-6:
                    continue
        if target == WHOLE_SONG_PEAK_QUERY and (
            not args or args.get("expected_state_digest") != revision or rate != 48000 or channels != 2
            or range_beats[0] != 0 or report.get("pcm_layout") != "stereo_lr"
            or args.get("gain_db") != report.get("trial_gain_db")
            or not all(_hash(report.get(key)) for key in ("protected_fingerprint", "render_fingerprint", "pcm_sha256"))
            or _finite(report.get("observed_gain_db")) is None
        ):
            continue
        if target == MIDI_TRIAL_QUERY and (
            not args or args.get("expected_state_digest") != revision or args.get("clip_id") != report.get("trial_clip_id")
            or report.get("trial_candidate") is not (args.get("notes") is not None)
            or abs(args.get("start_beat", 0) - range_beats[0]) > 1e-6 or abs(args["end_beat"] - range_beats[1]) > 1e-6
            or any(not _hash(report.get(key)) for key in ("source_fingerprint", "render_fingerprint", "pcm_sha256"))
            or report.get("pcm_layout") != ("mono" if channels == 1 else "stereo_lr")
            or (args.get("source_fingerprint") and args["source_fingerprint"] != report["source_fingerprint"])
            or (args.get("retain_preview") is True and (
                not isinstance(report.get("preview_ref"), str) or not 1 <= len(report["preview_ref"]) <= 128
                or type(report.get("preview_expires_at_ms")) is not int
            ))
        ):
            continue
        data["waveform"] = {**report, "scope": scope, "run_id": run_id, "query_id": query_id}
    return payload


def audio_findings(target: str, payload: dict[str, Any]) -> list[dict[str, Any]]:
    if target != "analysis.rows":
        return _signals(payload.get("analysis", payload))
    rows = [row for row in payload.get("rows") or [] if isinstance(row, dict) and row.get("row_id") is not None]
    measured = [(row["row_id"], row.get("analysis") or {}) for row in rows]
    measured = [(row_id, analysis) for row_id, analysis in measured if _rendered(analysis)][:8]
    findings = [dict(finding, row_id=row_id) for row_id, analysis in measured for finding in _signals(analysis)]
    for (left_id, left), (right_id, right) in combinations(measured, 2):
        left_window, right_window = _window(left), _window(right)
        if left_window is None or right_window is None or max(left_window[0], right_window[0]) >= min(left_window[1], right_window[1]):
            continue
        shared = [key for key in _BANDS if (_finite(left.get(key)) or 0) >= .4 and (_finite(right.get(key)) or 0) >= .4]
        if shared:
            findings.append({"code": "possible_band_competition", "rows": [left_id, right_id],
                             "bands": shared, "confidence": "heuristic", "source": "overlapping_row_renders"})
    return findings[:12]


def _signals(data: Any) -> list[dict[str, Any]]:
    if not _rendered(data):
        return []
    findings = []
    for field, limit, code in (
        ("full_scale_sample_ratio", 0., "full_scale_samples"),
        ("internal_silence_seconds", .15, "internal_silence"),
    ):
        value = _finite(data.get(field))
        if value is not None and value > limit:
            findings.append({"code": code, "field": field, "value": value, "source": "rendered_pcm", "confidence": "measured"})
    waveform = data.get("waveform")
    if isinstance(waveform, dict) and waveform.get("scope"):
        peak = _finite((waveform.get("loudness") or {}).get("true_peak_dbtp"))
        if peak is not None and peak > -1.:
            findings.append({"code": "insufficient_true_peak_headroom", "field": "true_peak_dbtp", "value": peak,
                             "target_dbtp": -1., "artifact_sha256": waveform["sha256"],
                             "source": "verified_waveform_meter", "confidence": "measured"})
    return findings


def _rendered(data: Any) -> bool:
    return isinstance(data, dict) and data.get("source") in {"render", "export"}


def _window(data: dict[str, Any]) -> tuple[float, float] | None:
    value = data.get("window_beats")
    if isinstance(value, list) and len(value) == 2:
        start, end = _finite(value[0]), _finite(value[1])
        if start is not None and end is not None and start < end:
            return start, end
    return None


def _finite(value: Any) -> float | None:
    return float(value) if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) else None


def _hash(value: Any) -> bool:
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value) is not None
