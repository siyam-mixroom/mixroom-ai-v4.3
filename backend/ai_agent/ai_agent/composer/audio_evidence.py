"""Technical findings derived from the existing verified native render results."""
from __future__ import annotations

import math
from itertools import combinations
from typing import Any

_BANDS = ("low", "lowmid", "mid", "high")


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
