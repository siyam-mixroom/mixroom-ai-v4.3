"""Clip-local hat phrasing. Only the enumerated pitches may change."""
from __future__ import annotations

import re
from typing import Any

from .render import drum_lane_pitches
from .theory import beats_per_bar

_INTERVALS = {name: i for i, name in enumerate(
    ("zero", "one", "two", "three", "four", "five", "six", "seven", "eight"))}
_INTERVALS.update(sixteen=16, **{"thirty-two": 32})


def hat_interval(request: str) -> int | None:
    text = request.lower()
    kick_snare = r"(?:kicks?\s+(?:and|&)\s+(?:the\s+)?snares?|snares?\s+(?:and|&)\s+(?:the\s+)?kicks?)"
    preserved = re.search(r"\b(?:keep|preserve|retain)\s+(?:the\s+)?" + kick_snare + r"\b", text)
    varied = re.search(r"\b(?:vary|change|alternate)\s+(?:the\s+)?(?:hi[- ]?)?hats?\b", text)
    if not preserved or not varied:
        return None
    match = re.match(r"\s+every\s+(\d+|[a-z-]+)\s*(?:-| )?bars?\b", text[varied.end():])
    if not match:
        return None
    value = match[1]
    return int(value) if value.isdigit() and len(value) < 4 else _INTERVALS.get(value)


def requested_ending_fill(request: str, suggested: bool) -> bool:
    text = request.casefold()
    if re.search(r"\b(?:without|no|skip|omit|don't|do not|avoid)\b[^.!?;]{0,36}\bfills?\b", text):
        return False
    return suggested or bool(re.search(
        r"\b(?:add|play|insert|include)\b[^.!?;]{0,35}\bfill\b[^.!?;]{0,35}\b(?:end|ending|last bar|final bar)\b", text))


def phrase_hats(brief: dict[str, Any], instrument: dict[str, Any] | None, notes: list[dict[str, Any]],
                interval: int, ending_fill: bool) -> tuple[list[dict[str, Any]], dict[str, int]]:
    if not 1 <= interval <= 32:
        raise ValueError("The hat phrase interval must be between one and 32 bars.")
    lanes = drum_lane_pitches(instrument)
    hats = {v for k, v in lanes.items() if k.startswith("hat_") or "hi_hat" in k or "hihat" in k}
    protected = {v for k, v in lanes.items() if "kick" in k or "snare" in k}
    hats -= protected
    bar = beats_per_bar(brief["project"]["meter"])
    length = brief["source"]["length_beats"]
    output = [dict(n) for n in notes]
    by_phrase = {}
    for n in output:
        if n["pitch"] in hats:
            by_phrase.setdefault(int(n["start_beat"] // (bar * interval)), []).append(n)
    if not by_phrase:
        raise ValueError("The selected kit and clip have no mapped hi-hat hits.")
    changed = 0
    for phrase, hits in sorted(by_phrase.items()):
        hits.sort(key=lambda hit: hit["start_beat"])
        # Accentuate alternating subdivisions in the last occupied bar of each phrase.
        last_bar = int(hits[-1]["start_beat"] // bar)
        for i, hit in enumerate(h for h in hits if int(h["start_beat"] // bar) == last_bar):
            old = hit["velocity"]
            accent = (i + phrase) % 3 == 0
            new = min(1., old + .10) if accent and old < .97 else max(.02, old * (.72 + .04 * (phrase % 3)))
            hit["velocity"] = round(new, 5)
            changed += hit["velocity"] != old
    added = 0
    if ending_fill:
        toms = [lanes[k] for k in ("tom_hi", "tom_mid", "tom_lo", "tom") if k in lanes and lanes[k] not in protected | hats]
        if not toms:
            raise ValueError("The selected kit has no mapped tom for a fill that preserves kick and snare.")
        step = min(1., bar, length) / 4
        for i in range(3):
            beat = length - (3 - i) * step
            pitch = toms[min(i, len(toms) - 1)]
            if any(n["pitch"] == pitch and n["start_beat"] < beat + step / 2 and
                   n["start_beat"] + n["length_beats"] > beat for n in output):
                continue
            output.append(dict(pitch=pitch, start_beat=beat, length_beats=step / 2, velocity=.52 + .10 * i))
            added += 1
        if not added:
            raise ValueError("There is no free final-beat tom attack for the requested fill.")
    if not changed:
        raise ValueError("No hi-hat variation could be made on the selected notes.")
    return output, {"hat_hits_changed": changed, "phrase_interval_bars": interval,
                    "phrases_edited": len(by_phrase), "ending_fill_attacks_added": added,
                    "unchanged_kick_and_snare_hits": sum(n["pitch"] in protected for n in notes)}
