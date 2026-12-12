"""Measured mix and master passes for a Goal run.

The model does not set faders. These helpers turn a genre profile and the
client's analysis into one mix.apply_goal, then say how close the preview is.
The numbers are estimates. They are not a broadcast meter.
"""
from __future__ import annotations

import math
from typing import Any

from ...composer.theory import beats_per_bar
from ...knowledge.genres import GENRES

MAX_MIX_PASSES = 3
MAX_MASTER_PASSES = 2
MEASURE_BARS = 16
_LOUD_GAP_DB = 1.0
_HOT_ROW_DB = 6.0
_PROFILE = {
    "warm_spacious": ("eq", "up", "warmth_boost"),
    "punchy_energetic": ("compressor", "up", None),
    "mixroom_producer": ("eq", "down", "mud_cut"),
}
_LOW = {"soft": "lean", "controlled": "lean", "tight": "balanced", "warm": "balanced", "punchy": "heavy", "heavy": "heavy"}
_WIDTH = {"narrow": "narrow", "medium": "balanced", "wide": "wide"}
NEUTRAL_TARGETS = {"integrated_lufs": -14.0, "true_peak_dbtp": -1.0, "low_end_balance": "balanced", "stereo_width": "balanced"}


def targets_for(genre: str) -> dict[str, Any]:
    """Genre targets, or streaming-safe neutral ones for a style we have no profile for."""
    row = next((item for item in GENRES if item["genre"] == genre), None)
    if row is None:
        return dict(NEUTRAL_TARGETS)
    raw = row["mix_targets"]
    return {
        "integrated_lufs": float(raw["integrated_lufs"]),
        "true_peak_dbtp": float(raw["true_peak_db"]),
        "low_end_balance": _LOW.get(str(raw.get("low_end")), "balanced"),
        "stereo_width": _WIDTH.get(str(raw.get("width")), "balanced"),
    }


def profile_for(genre: str) -> str:
    row = next((item for item in GENRES if item["genre"] == genre), None)
    return str((row or {}).get("mix_targets", {}).get("mix_profile") or "mixroom_producer")


def mix_commands(analysis: dict[str, Any], plan: dict[str, Any], pass_index: int) -> list[dict[str, Any]]:
    """One goal for the taste profile, then a balance pass if one row is far hotter."""
    mix = plan.get("mix") or {}
    profile = mix.get("profile")
    if not isinstance(profile, str) or profile not in _PROFILE:
        profile = "mixroom_producer"
    tags = [str(tag) for tag in (plan.get("style_tags") or []) if str(tag).strip()][:8]
    if pass_index == 0:
        kind, direction, descriptor = _PROFILE[profile]
        return [_goal({"scope": "all_rows"}, [(kind, direction, descriptor)], tags)]
    hot = _hot_row(analysis)
    if hot is None:
        return []
    return [_goal({"scope": "row", "row_id": hot}, [("balance", "down", None)], tags, intensity=0.3)]


def measured_role_balance(analysis: dict[str, Any], plan: dict[str, Any], revision: str, *,
                          direct_song: bool = False) -> list[dict[str, Any]]:
    """Attenuate only independently measured background roles that compete with the harmonic bed."""
    if analysis.get("state_digest") != revision:
        return []
    role_by_name = {row["row_name"].casefold(): row["role"] for row in plan["rows"]}
    measurements = []
    for row in analysis.get("rows", []):
        if row.get("muted") is True or not isinstance(row.get("row_id"), int):
            continue
        role = role_by_name.get(str(row.get("name") or "").casefold())
        audio = row.get("analysis") or {}
        if (audio.get("waveform") or {}).get("project_revision") != revision:
            continue
        level = _measured(audio, "integrated_lufs")
        if role is not None and level is not None:
            measurements.append((role, level, row["row_id"]))
    anchors = [loudness for role, loudness, _ in measurements if role == "chords"]
    if not anchors:
        return []
    bed = max(anchors)
    allowances = {"pad": -2., "arp": -3., "melody": 0., "lead": 0., "bass": 0., "drums": 1.}
    trim_limit = 3.
    if direct_song:
        allowances.update(melody=-2., lead=-2., bass=-1.)
        trim_limit = 6.
    commands = []
    for role, level, row_id in measurements:
        if role in allowances and (excess := level - bed - allowances[role]) >= 1.:
            commands.append({"name": "row.adjust_gain_db", "args": {"row_id": row_id, "delta_db": -round(min(trim_limit, excess), 1)}})
    return commands


def song_faders(snapshot: dict[str, Any], verification: dict[str, Any], created: set[int]) -> dict[int, float]:
    """A common trim is safe only when every sounding clip belongs to this arrangement."""
    ids = {cid for part in verification.get("parts", []) for cid in part["clip_ids"]}
    clips = snapshot.get("clips") or []
    if not verification.get("complete") or not ids or {clip["clip_id"] for clip in clips} != ids:
        return {}
    sounding = {clip["row_id"] for clip in clips}
    if not sounding.issubset(created):
        return {}
    faders = {}
    for row in snapshot.get("rows", []):
        if row["row_id"] not in sounding:
            continue
        gain = _number(row.get("gain_db"))
        # Older clients list available automation controls without reporting which are used.
        automated = row.get("has_user_automation", bool(row.get("automation_targets")))
        if gain is None or not -60 <= gain <= 6 or row.get("muted") or row.get("soloed") or automated:
            return {}
        faders[row["row_id"]] = gain
    return faders if sounding == faders.keys() else {}


def background_gain_stage(wave: dict[str, Any], faders: dict[int, float], *, revision: str,
                          end: float, targets: dict[str, Any]) -> list[dict[str, Any]]:
    """Leave 6 dB of mastering room and keep the existing relative row balance."""
    if (not faders or wave.get("project_revision") != revision or not wave.get("scope")
            or wave.get("render_config") != "juce_whole_song_master_pcm16_v1" or not wave.get("pcm_sha256")
            or wave.get("trial_gain_db") is not None or wave.get("range_beats") != [0, end]):
        return []
    loudness = wave.get("loudness") or {}
    level, peak = _number(loudness.get("integrated_lufs")), _number(loudness.get("true_peak_dbtp"))
    target, ceiling = _number(targets.get("integrated_lufs")), _number(targets.get("true_peak_dbtp"))
    if level is None or peak is None or target is None or ceiling is None:
        return []
    delta = min(6., 6. - max(faders.values()), target - 6. - level, ceiling - 6. - peak)
    if delta < 1.:
        return []
    return [{"name": "row.adjust_gain_db", "args": {"row_id": row_id, "delta_db": math.floor(delta * 10) / 10}}
            for row_id in sorted(faders)]


def background_limiter_stage(wave: dict[str, Any], faders: dict[int, float], *, revision: str, end: float,
                             targets: dict[str, Any], manifest: dict[str, Any]) -> list[dict[str, Any]]:
    """For a quiet new arrangement, supply common make-up gain ahead of its row faders."""
    if (not faders or not wave.get("scope") or not wave.get("pcm_sha256")
            or wave.get("project_revision") != revision or wave.get("range_beats") != [0, end]
            or wave.get("render_config") != "juce_whole_song_master_pcm16_v1"
            or wave.get("trial_gain_db") is not None or "effect.ensure_configured" not in manifest.get("commands", [])):
        return []
    limiter = next((fx for fx in manifest.get("effects", []) if fx.get("effect_id") == "Limiter"), {})
    params = {p["parameter_id"].lower(): p["parameter_id"] for p in limiter.get("parameters", [])}
    if not {"threshold", "ceiling"} <= params.keys():
        return []
    levels = wave.get("loudness") or {}
    loudness, peak = _number(levels.get("integrated_lufs")), _number(levels.get("true_peak_dbtp"))
    master = _number(wave.get("observed_gain_db"))
    target, ceiling = _number(targets.get("integrated_lufs")), _number(targets.get("true_peak_dbtp"))
    if loudness is None or peak is None or master is None or target is None or ceiling is None:
        return []
    boost = target - loudness
    if boost < 6. or (boost <= 6. - max(faders.values()) and peak + boost < ceiling):
        return []
    commands = []
    for row, gain in sorted(faders.items()):
        # Leave intersample headroom even if every generated stem peaks together.
        cap = min(0., ceiling - 1. - 20 * math.log10(len(faders)) - gain - master)
        threshold = cap - boost
        if threshold < -40. or cap < -40.:
            return []
        controls = [(params["threshold"], threshold), (params["ceiling"], cap)]
        commands.append({"name": "effect.ensure_configured", "args": {"row_id": row, "effect_id": "Limiter",
                         "parameters": [{"parameter_id": name, "value": round((40. + db) / 40., 5)} for name, db in controls]}})
    return commands


def master_commands(analysis: dict[str, Any], targets: dict[str, Any]) -> list[dict[str, Any]]:
    """A limiter when the peak is hot, and a level move when loudness is far off."""
    if not analysis or not targets:
        return []
    commands: list[dict[str, Any]] = []
    peak = _measured(analysis, "true_peak_dbtp")
    target_peak = _number(targets.get("true_peak_dbtp"))
    if peak is not None and target_peak is not None and peak > target_peak + 0.2:
        commands.append(_goal({"scope": "master"}, [("limiter", "up", None)], []))
    return commands


def measure_window(plan: dict[str, Any], snapshot: dict[str, Any]) -> dict[str, float] | None:
    """The stretch the loudness check renders: the most energetic section of a new
    song, or the busiest bars of an open project. The loudest part sets the level,
    and rendering a window instead of the whole song keeps each check short."""
    bar = beats_per_bar((plan.get("project") or {}).get("meter") or {})
    width = MEASURE_BARS * bar
    sections = [section for section in plan.get("sections") or [] if section.get("length_bars")]
    if sections:
        loudest = max(sections, key=lambda section: (float(section.get("energy") or 0), int(section["length_bars"])))
        start = (int(loudest.get("start_bar") or 1) - 1) * bar
        return {"start_beat": float(start), "end_beat": float(start + min(int(loudest["length_bars"]), MEASURE_BARS) * bar)}
    spans = [
        (float(clip["start_beat"]), float(clip["start_beat"]) + float(clip["length_beats"]))
        for clip in snapshot.get("clips") or []
        if isinstance(clip, dict) and not clip.get("muted") and clip.get("start_beat") is not None and clip.get("length_beats")
    ]
    if not spans:
        return None
    best, cover_best = 0.0, -1.0
    for start in sorted({bar * int(begin // bar) for begin, _end in spans}):
        cover = sum(max(0.0, min(end, start + width) - max(begin, start)) for begin, end in spans)
        if cover > cover_best:
            best, cover_best = start, cover
    return {"start_beat": float(best), "end_beat": float(best + width)}


def loudness_delta_db(analysis: dict[str, Any], targets: dict[str, Any]) -> float | None:
    """How many dB the faders must move to reach the loudness target. None when the reading is already close."""
    lufs = _measured(analysis, "integrated_lufs")
    if lufs is None:
        lufs = _number(analysis.get("integrated_lufs_est"))
    target_lufs = _number(targets.get("integrated_lufs"))
    if lufs is None or target_lufs is None:
        return None
    delta = target_lufs - lufs
    if abs(delta) <= _LOUD_GAP_DB:
        return None
    return max(-6.0, min(6.0, round(delta, 1)))


def level_commands(rows: dict[str, Any], delta_db: float) -> list[dict[str, Any]]:
    """Move every row fader by the measured loudness gap."""
    commands: list[dict[str, Any]] = []
    for row in rows.get("rows") or []:
        if not isinstance(row, dict) or row.get("row_id") is None or row.get("muted") is True:
            continue
        commands.append({"name": "row.adjust_gain_db", "args": {"row_id": int(row["row_id"]), "delta_db": delta_db}})
    return commands


def judge(master: dict[str, Any], targets: dict[str, Any], *, can_mix: bool, lead: str = "I mixed what's already here.") -> str:
    """Compare the preview with the genre targets. This does not listen to audio."""
    supplied = master.get("analysis")
    analysis = supplied if isinstance(supplied, dict) else master
    measured_lufs = _measured(analysis, "integrated_lufs")
    lufs = measured_lufs if measured_lufs is not None else _number(analysis.get("integrated_lufs_est"))
    true_peak = _measured(analysis, "true_peak_dbtp")
    peak = true_peak if true_peak is not None else _peak(analysis)
    target_lufs = _number(targets.get("integrated_lufs"))
    target_peak = _number(targets.get("true_peak_dbtp"))
    if lufs is None or peak is None or target_lufs is None or target_peak is None:
        return "I didn't get a master preview to review."
    loudness_ok = abs(lufs - target_lufs) <= _LOUD_GAP_DB
    peak_ok = true_peak is not None and true_peak <= target_peak + 0.2
    verdict = "The measured window is close to the target." if loudness_ok and peak_ok else "The measured window is still off the target."
    peak_name = "Sample peak" if "sample_peak_dbfs" in analysis else "Peak estimate"
    peak_line = f"True peak is {true_peak:.1f} dBTP against the {target_peak:.1f} dBTP target." if true_peak is not None else (
        f"{peak_name} is {peak:.1f} dBFS. True peak was unavailable for this window."
    )
    limit = "" if can_mix else "This device cannot apply a mix goal, so I left the mix as it was. "
    preview = master.get("preview_upload_id")
    uploaded = f" Preview {preview}." if preview else ""
    return (
        f"Finished. {lead} {limit}"
        f"{'Measured loudness' if measured_lufs is not None else 'Estimated loudness'} is {lufs:.1f} LUFS in the preview, target {target_lufs:.0f}. "
        f"{peak_line}{' ' + verdict if true_peak is not None else ''}{uploaded}"
    )


def _peak(analysis: dict[str, Any]) -> float | None:
    # Older clients used true_peak_dbfs for a sampled or estimated peak.
    return _number(analysis.get("sample_peak_dbfs", analysis.get("peak_dbfs_est", analysis.get("true_peak_dbfs"))))


def _measured(analysis: dict[str, Any], metric: str) -> float | None:
    waveform = analysis.get("waveform")
    if not isinstance(waveform, dict) or not waveform.get("scope") or not waveform.get("project_revision"):
        return None
    return _number((waveform.get("loudness") or {}).get(metric))


def _goal(target: dict[str, Any], intents: list[tuple[str, str, str | None]], tags: list[str], *, intensity: float = 0.4) -> dict[str, Any]:
    return {
        "name": "mix.apply_goal",
        "args": {
            "target": target,
            "intents": [{"kind": kind, "direction": direction, "descriptor": descriptor} for kind, direction, descriptor in intents],
            "intensity": intensity,
            "execution_profile": "producer_safe",
            "audibility": "subtle",
            "style_tags": tags,
            "reset_fx": False,
            "reference": None,
        },
    }


def _hot_row(analysis: dict[str, Any]) -> int | None:
    levels: list[tuple[float, int]] = []
    for row in analysis.get("rows") or []:
        if not isinstance(row, dict) or row.get("muted") is True:
            continue
        clip = row.get("analysis") or {}
        if not isinstance(clip, dict):
            continue
        level = _measured(clip, "integrated_lufs")
        if level is None:
            level = _number(clip.get("integrated_lufs_est"))
        if level is None or row.get("row_id") is None:
            continue
        levels.append((level, int(row["row_id"])))
    if len(levels) < 2:
        return None
    ordered = sorted(level for level, _row in levels)
    median = ordered[len(ordered) // 2]
    level, row_id = max(levels)
    if level - median > _HOT_ROW_DB:
        return row_id
    return None


def _number(value: Any) -> float | None:
    try:
        number = float(value)
        return number if math.isfinite(number) else None
    except (TypeError, ValueError):
        return None
