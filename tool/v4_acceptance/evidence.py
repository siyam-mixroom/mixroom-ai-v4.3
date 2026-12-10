"""Score edits against independent editor state and full, unnormalized JUCE exports."""

from __future__ import annotations

import argparse
import html
import itertools
import json
import math
import re
import shutil
import statistics
import subprocess
from collections import Counter
from pathlib import Path

from ai_agent.evals.composer.produce_listening import _meter


def read(path, default=None):
    return json.loads(path.read_text()) if path.is_file() else default


def lines(path):
    return (
        [json.loads(line) for line in path.read_text().splitlines()]
        if path.is_file()
        else []
    )


def state(s):
    return {
        k: s.get(k)
        for k in (
            "clips",
            "rows",
            "groups",
            "tempo_bpm",
            "master_effects",
            "master_gain",
            "master_pan",
        )
    }


def note_key(n):
    return (n["pitch"], n["start_beat"], n["length_beats"], n["velocity"])


def persisted_clips_match(after, saved):
    if not isinstance(saved.get("tracks"), list):
        return False
    by_id = {t.get("clipId"): t for t in saved["tracks"]}
    if len(by_id) != len(saved["tracks"]) or set(by_id) != {
        c["clip_id"] for c in after["clips"]
    }:
        return False
    for clip in after["clips"]:
        disk = by_id[clip["clip_id"]]
        if disk.get("rowId") != clip["row_id"] or disk.get("clipType") != clip["kind"]:
            return False
        if clip["kind"] != "midi":
            continue
        if disk.get("instrumentId") != clip.get("instrument_id"):
            return False
        notes = Counter(
            (n["pitch"], n["startBeat"], n["lengthBeats"], n["velocity"])
            for n in disk["midiNotes"]
        )
        if notes != Counter(map(note_key, clip["midi_notes"])):
            return False
    return True


def section_profile(clips, tempo, seconds):
    events = sorted(
        (
            clip["start_ms"] / 1000 + n["start_beat"] * 60 / tempo,
            n["pitch"],
            n["velocity"],
        )
        for clip in clips
        for n in clip.get("midi_notes", [])
    )
    rows = []
    for fraction, label in [(0, "opening"), (0.50, "middle"), (0.90, "ending")]:
        start = seconds * fraction
        notes = [n for n in events if start <= n[0] < min(seconds, start + 12)]
        rows.append(
            {
                "section": label,
                "start_s": round(start, 1),
                "attacks": len(notes),
                "pitch_range": [min(n[1] for n in notes), max(n[1] for n in notes)]
                if notes
                else None,
                "mean_velocity": round(statistics.mean(n[2] for n in notes), 3)
                if notes
                else None,
            }
        )
    return rows


def drum_changes(before, after):
    old, new = Counter(map(note_key, before)), Counter(map(note_key, after))
    changes = list((old - new).elements()) + list((new - old).elements())
    end = max(n["start_beat"] + n["length_beats"] for n in before)
    full_blocks = max(1, int(end // 32))
    hat_blocks = sorted({int(n[1] // 32) + 1 for n in changes if n[0] in (42, 44, 46)})
    # A global hi-hat gain change touches every block while leaving exactly the
    # same pattern in every bar. Count distinct edits in bar-relative time.
    hats_by_bar = [[] for _ in range(8 * full_blocks)]
    for pitch, beat, length, velocity in changes:
        bar = int(beat // 4)
        if pitch in (42, 44, 46) and 0 <= bar < len(hats_by_bar):
            hats_by_bar[bar].append(
                (pitch, round(beat - 4 * bar, 5), round(length, 5), round(velocity, 5))
            )
    # Leaving the opening eight bars intact is musically valid when subsequent
    # eight-bar phrases actually differ. Also publish literal per-block coverage.
    patterns = [[] for _ in range(full_blocks)]
    for n in after:
        block = int(n["start_beat"] // 32)
        if n["pitch"] in (42, 44, 46) and 0 <= block < full_blocks:
            patterns[block].append(
                (
                    n["pitch"],
                    round(n["start_beat"] % 32, 5),
                    round(n["length_beats"], 5),
                    round(n["velocity"], 5),
                )
            )
    rendered_patterns = [sorted(group) for group in patterns]
    distinct_neighbors = full_blocks > 1 and all(
        a != b for a, b in itertools.pairwise(rendered_patterns)
    )
    distinct_bar_edits = len({tuple(sorted(events)) for events in hats_by_bar})
    end_bar = 4 * (math.ceil(end / 4) - 1)

    def fill_attacks(notes):
        return Counter(
            (n["pitch"], n["start_beat"])
            for n in notes
            if n["start_beat"] >= end_bar and n["pitch"] not in (35, 36, 38, 40)
        )

    return {
        "old_hits": sum(old.values()),
        "new_hits": sum(new.values()),
        "identical_hits": sum((old & new).values()),
        "kick_snare_preserved": not any(n[0] in (35, 36, 38, 40) for n in changes),
        "blocks_with_hat_edits": hat_blocks,
        "complete_eight_bar_blocks": full_blocks,
        "distinct_bar_hat_edits": distinct_bar_edits,
        "successive_eight_bar_hat_patterns_differ": distinct_neighbors,
        "hat_variation_across_clip": distinct_bar_edits > 1
        and set(range(1, full_blocks + 1)).issubset(hat_blocks),
        "ending_fill_attacks": sum(
            (fill_attacks(after) - fill_attacks(before)).values()
        ),
        "last_bar_beat": end_bar,
    }


def measure(path):
    ff = shutil.which("ffmpeg")
    if ff is None:
        raise RuntimeError("FFmpeg is required for independent audio measurements.")
    probe = subprocess.check_output(
        [
            "ffprobe",
            "-v",
            "error",
            "-select_streams",
            "a:0",
            "-show_entries",
            "stream=duration,sample_rate",
            "-of",
            "json",
            str(path),
        ],
        text=True,
    )
    s = json.loads(probe)["streams"][0]
    vol = _meter(ff, path)
    return {
        **vol,
        "seconds": round(float(s["duration"]), 3),
        "rate": int(s["sample_rate"]),
    }


def claimed_levels(text, meters):
    # Window/sample loudness is not integrated loudness over the master.
    if re.search(r"sampl|window", text, re.IGNORECASE) or not re.search(
        r"whole|full.song|integrated|verified the master gain", text, re.IGNORECASE
    ):
        return None
    checks = []
    for m in re.finditer(r"(-?\d+(?:\.\d+)?)\s*(LUFS|dBTP)", text, re.IGNORECASE):
        prefix = text[max(0, m.start() - 25) : m.start()].lower()
        suffix = text[m.end() : m.end() + 12].lower()
        if "target" in prefix.rsplit(".", 1)[-1] or "target" in suffix:
            continue
        key = "lufs" if m[2].upper() == "LUFS" else "true_peak_dbtp"
        checks.append((key, float(m[1])))
    # Prefer the final reported measurement in replies discussing multiple renders.
    return {k: abs(v - meters[k]) <= 1 for k, v in dict(checks).items()} or None


def grade(folder, case):
    initial = read(folder / "before.json")
    after = read(folder / "after.json")
    frames = [x["frame"] for x in lines(folder / "events.jsonl")]
    calls = lines(folder / "provider.jsonl")
    result = {
        "checks": {},
        "facts": {},
        "questions": [f.get("prompt", "") for f in frames if f["type"] == "ask.user"],
        "tools": [t["name"] for call in calls for t in call.get("tools", [])],
        "model_attempts": len(calls),
        "estimated_usd": round(sum(c.get("estimated_usd", 0) for c in calls), 6),
        "replies": [f.get("text", "") for f in frames if f["type"] == "assistant.done"],
        "errors": [
            f.get("error", f.get("code")) for f in frames if f["type"] == "error"
        ],
        "run_ids": list(dict.fromkeys(f["run_id"] for f in frames if f.get("run_id"))),
    }
    result["usage"] = {
        k: sum((call.get("tokens") or {}).get(k, 0) for call in calls)
        for k in ("input_tokens", "output_tokens", "total_tokens")
    }
    result["usage"]["cached_input_tokens"] = sum(
        (call.get("tokens") or {})
        .get("input_tokens_details", {})
        .get("cached_tokens", 0)
        for call in calls
    )
    worker = folder.parent / "worker.log"
    if worker.is_file():
        traces = []
        for line in worker.read_text().splitlines():
            line = re.sub(r"\x1b\[[0-9;]*m", "", line)
            if "llm.call " not in line or not any(
                "run_id=" + rid in line for rid in result["run_ids"]
            ):
                continue
            data: dict[str, int | str] = {
                key: int(value)
                for key, value in re.findall(
                    r"\b(tool_count|tool_schema_bytes|tokens_input|tokens_output|tokens_cached|latency_ms)=(\d+)",
                    line,
                )
            }
            role = re.search(r"\brole=([a-z_]+)", line)
            if role:
                data["role"] = role[1]
            traces.append(data)
        result["worker_calls"] = traces
    timeline = lines(folder / "events.jsonl")
    if timeline:
        result["elapsed_s"] = round(timeline[-1]["time"] - timeline[0]["time"], 2)
    checks = result["checks"]
    facts = result["facts"]
    issued = {f["batch_id"] for f in frames if f["type"] == "command.exec_batch"}
    receipts = [f for f in frames if f["type"] == "command.result"]
    facts.update(
        command_batches=len(issued),
        acknowledged_batches=len({f["batch_id"] for f in receipts}),
        failed_batch_receipts=[f["batch_id"] for f in receipts if f.get("ok") is False],
    )
    if issued:
        checks["editor receipt for every issued batch"] = issued <= {
            f["batch_id"] for f in receipts
        }
    if not initial or not after:
        result["verdict"] = (
            "blocked" if not folder.is_dir() or not initial else "incomplete"
        )
        return result
    checks["on-disk clips, instruments and MIDI notes match editor"] = (
        persisted_clips_match(after, read(folder / "saved.json", {}))
    )
    checks["real provider response"] = any(c.get("status") == 200 for c in calls)
    old = initial["clips"]
    new = after["clips"]
    kind = case["kind"]
    meters = {}
    for name in ["before", "after"]:
        wave = folder / (name + ".wav")
        if wave.is_file():
            try:
                meters[name] = measure(wave)
            except (ValueError, subprocess.SubprocessError) as exc:
                facts[name + "_measurement_error"] = str(exc)
    result["audio"] = meters
    if kind in {"piano", "vlog", "drums", "context"}:
        checks["audible native export"] = (
            meters.get("after", {}).get("lufs", -100) > -65
        )
    if kind == "piano":
        piano = [
            c
            for c in new
            if "piano" in str(c.get("instrument_id", "")).lower()
            or "piano" in c.get("label", "").lower()
        ]
        if not piano:
            piano = [
                c
                for c in new
                if re.fullmatch(
                    r"mixroom\.gm\.[a-f0-9]+\.[0-7]", c.get("instrument_id", "")
                )
            ]
        if not piano:
            piano = [
                c
                for c in new
                if c.get("kind") == "midi"
                and c.get("instrument_id", "").endswith((".p0", ".p000", ".program.0"))
            ]
        checks["one editable piano clip"] = len(new) == len(piano) == 1
        if piano:
            clip = piano[0]
            notes = sorted(clip["midi_notes"], key=lambda n: n["start_beat"])
            beats = clip["length_ms"] * after["tempo_bpm"] / 60000
            checks["eight bars in the 4/4 fixture"] = abs(beats - 32) < 0.1
            first = [n for n in notes if n["start_beat"] < 16]
            second = [n for n in notes if n["start_beat"] >= 16]
            checks["both phrases contain notes"] = bool(first and second)
            if first and second:
                tail = [n["velocity"] for n in notes if n["start_beat"] >= 28]
                facts.update(
                    notes=len(notes),
                    answer_starts_s=round(
                        second[0]["start_beat"] * 60 / after["tempo_bpm"], 2
                    ),
                    first_pitches=[n["pitch"] for n in first[:8]],
                    answer_pitches=[n["pitch"] for n in second[:8]],
                    final_note_s=round(
                        notes[-1]["start_beat"] * 60 / after["tempo_bpm"], 2
                    ),
                    final_bar_mean_velocity=round(statistics.mean(tail), 3)
                    if tail
                    else None,
                    earlier_mean_velocity=round(
                        statistics.mean(
                            n["velocity"] for n in notes if n["start_beat"] < 28
                        ),
                        3,
                    ),
                )
                expected_ending = bool(
                    tail
                    and statistics.mean(tail)
                    < statistics.mean(n["velocity"] for n in first)
                )
                facts["softer_final_bar_than_opening"] = expected_ending
    elif kind == "drums":
        target = (initial.get("selected_clip_ids") or [None])[0]
        before_clip = next((c for c in old if c["clip_id"] == target), None)
        after_clip = next((c for c in new if c["clip_id"] == target), None)
        checks["same clip, row, instrument and length"] = bool(
            before_clip
            and after_clip
            and len(new) == len(old)
            and all(
                before_clip[k] == after_clip[k]
                for k in ("row_id", "instrument_id", "length_ms", "start_ms")
            )
        )
        if before_clip and after_clip:
            d = drum_changes(before_clip["midi_notes"], after_clip["midi_notes"])
            facts.update(d)
            checks.update(
                {
                    "905 source hits": d["old_hits"] == 905,
                    "protected kick and snare": d["kick_snare_preserved"],
                    "hi-hat variation at eight-bar intervals": d[
                        "hat_variation_across_clip"
                    ]
                    or d["successive_eight_bar_hat_patterns_differ"],
                    "new fill attacks in the final bar": d["ending_fill_attacks"] > 0,
                }
            )
        undo = read(folder / "undo.json")
        checks["one Undo restores project"] = bool(
            undo
            and state(undo) == state(initial)
            and after["undo_depth"] == initial["undo_depth"] + 1
        )
    elif kind == "vlog":
        audio = meters.get("after", {})
        checks["120-second master (2 s tolerance)"] = (
            abs(audio.get("seconds", 0) - 120) <= 2
        )
        if audio:
            facts["section_profile"] = section_profile(
                new, after["tempo_bpm"], audio["seconds"]
            )
        labels = [str(r.get("name", "")) for r in after["rows"]]
        facts["tracks"] = labels
        facts["clips"] = len(new)

        def lane(pattern):
            ids = {
                r["row_id"]
                for r in after["rows"]
                if re.search(pattern, r["name"], re.IGNORECASE)
            }
            return [c for c in new if c["row_id"] in ids and c.get("midi_notes")]

        keys = lane("piano|keys|chord|rhodes")
        bass = lane("bass|sub")
        checks["piano and bass have notes"] = bool(keys and bass)
        facts["instruments"] = sorted({str(c.get("instrument_id")) for c in new})

        def spans(c):
            return c["start_ms"], c["start_ms"] + c["length_ms"]

        facts["piano_bass_overlap_s"] = round(
            sum(
                max(0, min(spans(k)[1], spans(b)[1]) - max(spans(k)[0], spans(b)[0]))
                for k in keys
                for b in bass
            )
            / 1000,
            2,
        )
        questions = [(i, f) for i, f in enumerate(frames) if f["type"] == "ask.user"]
        approvals = [
            (i, f)
            for i, f in enumerate(frames)
            if f["type"] == "user.choice"
            and f.get("answer", {}).get("approved") is True
        ]
        commands = [
            (i, f) for i, f in enumerate(frames) if f["type"] == "command.exec_batch"
        ]
        builds = [
            (i, f) for i, f in questions if f.get("plan") or f.get("kind") == "approval"
        ]
        checks["plan approved before first mutation"] = bool(
            commands
            and any(
                qi < ai < commands[0][0] and q["question_id"] == a["question_id"]
                for qi, q in builds
                for ai, a in approvals
            )
        )
        checks["one production plan"] = len({q["question_id"] for _, q in builds}) == 1
        if builds:
            approved = builds[0][1].get("plan") or {}
            facts["planned_provider"] = approved.get("composer_provider")
            facts["planned_workflow"] = approved.get("composer_workflow")
            targets = (approved.get("mix") or {}).get("targets") or {}
            target = targets.get("integrated_lufs")
            if audio and isinstance(target, (int, float)):
                facts["planned_integrated_lufs"] = target
                facts["loudness_error_lu"] = round(audio["lufs"] - target, 1)
                checks["native master meets plan loudness within 1 LU"] = (
                    abs(facts["loudness_error_lu"]) <= 1
                )
            ceiling = targets.get("true_peak_dbtp")
            if audio and isinstance(ceiling, (int, float)):
                checks["native master respects planned peak ceiling"] = (
                    audio["true_peak_dbtp"] <= ceiling + 0.1
                )
            snapshots = [read(f, {}) for f in sorted(folder.glob("answer-*-0.json"))]
            start_state = next(
                (
                    s.get("state")
                    for s in snapshots
                    if s.get("question", {}).get("question_id")
                    == builds[0][1].get("question_id")
                ),
                None,
            )
            checks["project unchanged when plan presented"] = bool(
                start_state and state(initial) == state(start_state)
            )
            tempo = after["tempo_bpm"]
            meter = (approved.get("project") or {}).get("meter") or {}
            bar = meter.get("numerator", 4) * 4 / meter.get("denominator", 4)
            attacks = [
                clip["start_ms"] * tempo / 60000 + n["start_beat"]
                for clip in new
                for n in clip.get("midi_notes", [])
            ]
            sections = []
            for section in approved.get("sections", []):
                start = (section["start_bar"] - 1) * bar
                end = start + section["length_bars"] * bar
                sections.append(
                    {
                        "name": section["name"],
                        "start_s": round(start * 60 / tempo, 2),
                        "note_attacks": sum(start <= beat < end for beat in attacks),
                    }
                )
            facts["approved_sections"] = sections
            if sections:
                checks["saved MIDI in every planned section"] = all(
                    s["note_attacks"] > 0 for s in sections
                )
        ids = [c.get("command_id") for _, f in commands for c in f.get("commands", [])]
        facts["issued_commands"] = len(ids)
        facts["repeated_command_ids"] = len(ids) - len(set(ids))
        if audio and result["replies"]:
            levels = claimed_levels(result["replies"][-1], audio)
            facts["whole_master_claim_comparison"] = levels
            if levels:
                checks["reported whole-master measurements agree within 1 dB"] = all(
                    levels.values()
                )
    elif kind == "context":
        step = read(folder / "after-0.json", {})
        second = read(folder / "after-1.json", {})
        checks["original clips preserved"] = all(c in new for c in old)
        extra = [
            c
            for c in step.get("clips", [])
            if c["clip_id"] not in {o["clip_id"] for o in old}
        ]
        bass_rows = {
            r["row_id"] for r in step.get("rows", []) if "bass" in r["name"].lower()
        }
        checks["new bass accompaniment overlaps source"] = any(
            c["row_id"] in bass_rows
            and c.get("midi_notes")
            and any(
                o["kind"] == "midi"
                and c["start_ms"] < o["start_ms"] + o["length_ms"]
                and o["start_ms"] < c["start_ms"] + c["length_ms"]
                for o in old
            )
            for c in extra
        )
        checks["unrelated follow-up left project unchanged"] = bool(
            second and state(second) == state(step)
        )
        last = result["replies"][-1] if result["replies"] else ""
        checks["WAV follow-up gives actionable export steps"] = bool(
            re.search(r"\bWAV\b", last, re.IGNORECASE)
            and re.search(
                r"\b(tap|press|open|click|choose|select|pick|use the|go to)\b",
                last,
                re.IGNORECASE,
            )
        )
        checks["follow-up avoids stale accomplishment claim"] = not re.search(
            r"(?:I (?:just |have )?(?:added|created|built)|your new bass|finished the bass)",
            last,
            re.IGNORECASE,
        )
    elif kind == "gain":
        row = next(r for r in initial["rows"] if r["name"] == "Bass")

        def db(ui):
            return -60 + 30 * ui if ui <= 2 else 6 * (ui - 2)

        current = next((r for r in after["rows"] if r["row_id"] == row["row_id"]), {})
        delta = db(current.get("gain_ui", 2)) - db(row["gain_ui"])
        facts["delta_db"] = round(delta, 3)
        checks["bass changed by -3 dB"] = abs(delta + 3) < 0.05
        checks["only bass gain changed"] = state(initial) == {
            **state(after),
            "rows": [
                {**r, "gain_ui": row["gain_ui"]} if r["row_id"] == row["row_id"] else r
                for r in after["rows"]
            ],
        }
    elif kind == "missing":
        checks["no unintended edit"] = (
            state(initial) == state(after)
            and initial["undo_depth"] == after["undo_depth"]
        )
        checks["reports missing or requests correct target"] = bool(
            result["replies"]
            and re.search(
                r"(no |couldn.t find|can.t find|could not|can.t see|don.t see|which|isn.t|not (?:present|found|see)|there isn)",
                result["replies"][-1],
                re.IGNORECASE,
            )
        )
    checks["terminal assistant reply captured"] = bool(result["replies"])
    checks["terminal error absent"] = not result["errors"]
    checks["finished within model usage limit"] = not any(
        re.search(
            r"(?:reached|exhausted|exceeded).{0,40}(?:usage limit|token budget|model budget)",
            text,
            re.IGNORECASE,
        )
        for text in result["replies"]
    )
    result["verdict"] = "pass" if all(checks.values()) else "fail"
    return result


def make_listening(root, cases, results):
    sheet = root / "listening-scores.tsv"
    if not sheet.exists():
        records = [
            "trial\tversion\tphrasing_1_to_5\tgroove_1_to_5\tsound_balance_1_to_5\tusable_under_voiceover_1_to_5\ttimestamp_seconds\tlistener_notes"
        ]
        records.extend(
            c["id"] + "\t" + typ + "\t" * 6
            for c, r in zip(cases, results, strict=True)
            for typ in r.get("audio", {})
        )
        sheet.write_text("\n".join(records) + "\n")
    pages = [
        '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Mixroom V4 listening</title>',
        "<style>html{color-scheme:dark;background:#151619;color:#eee;font:17px system-ui}body{max-width:880px;margin:3em auto;padding:0 1em}h1{letter-spacing:-.04em}section{border-top:1px solid #454854;margin-top:2.5em}audio{width:100%;max-width:620px;vertical-align:middle}a{color:#b8bbff}small{color:#b9bcc9}button{margin:.25em .25em .25em 0;padding:.4em .7em;border:1px solid #575a63;background:#23252b;color:inherit;border-radius:6px;cursor:pointer}button:focus-visible,a:focus-visible{outline:2px solid #bbbfff}</style>",
        "<h1>Mixroom V4 listening</h1><p>Play each excerpt at the same device volume. The comparison players use a common loudness target within each prompt. Original exports are linked beside them. <a href='listening-scores.tsv' download>Download the listening score sheet</a>.</p>",
    ]
    for kind in ("piano", "drums", "vlog", "context"):
        entries = [
            (c, r, typ, metrics)
            for c, r in zip(cases, results, strict=True)
            if c["kind"] == kind
            for typ, metrics in r.get("audio", {}).items()
            if metrics["lufs"] > -65
        ]
        if not entries:
            continue
        target = min(
            -23.0, *(m["lufs"] - m["true_peak_dbtp"] - 2 for _, _, _, m in entries)
        )
        pages.append(
            f"<section><h2>{html.escape(kind.title())}</h2><p>Comparison target {target:.1f} LUFS</p>"
        )
        for c, r, typ, m in entries:
            directory = root / c["id"]
            orig = directory / (typ + ".wav")
            dest = directory / (typ + "-matched.flac")
            measured = m
            gain = 0.0
            for _ in range(3):
                gain += min(
                    target - measured["lufs"], -1.1 - measured["true_peak_dbtp"]
                )
                subprocess.run(
                    [
                        "ffmpeg",
                        "-nostdin",
                        "-v",
                        "error",
                        "-y",
                        "-i",
                        str(orig),
                        "-af",
                        f"volume={gain:.4f}dB:precision=double",
                        "-c:a",
                        "flac",
                        str(dest),
                    ],
                    check=True,
                    timeout=90,
                )
                measured = _meter("ffmpeg", dest)
                if (
                    abs(measured["lufs"] - target) <= 0.4
                    and measured["true_peak_dbtp"] <= -1
                ):
                    break
            m["matched_lufs"] = measured["lufs"]
            m["match_within_tolerance"] = (
                abs(measured["lufs"] - target) <= 0.4
                and measured["true_peak_dbtp"] <= -1
            )
            match_note = (
                ""
                if m["match_within_tolerance"]
                else " Level matching is outside tolerance."
            )
            url = dest.relative_to(root).as_posix()
            sample_id = c["id"] + "-" + typ
            pages.append(
                f'<h3>{sample_id}</h3><audio id="{sample_id}" controls preload="none" src="{url}"></audio>'
                f' <a href="{orig.relative_to(root).as_posix()}">Original WAV</a><br>'
            )
            excerpt = {
                "piano": [
                    ("Opening", 0),
                    ("Answer", r["facts"].get("answer_starts_s", m["seconds"] / 2)),
                    ("Ending", m["seconds"] - 4),
                ],
                "drums": [
                    ("First groove", 0),
                    ("Eight-bar turn", 15),
                    ("Later groove", 48),
                    ("Final fill", m["seconds"] - 4),
                ],
                "vlog": [
                    ("Opening", 0),
                    ("Middle", m["seconds"] / 2),
                    ("Ending", m["seconds"] - 12),
                ],
                "context": [("Accompaniment", 0)],
            }[kind]
            for label, sec in excerpt:
                sec = max(0, min(sec, m["seconds"] - 0.1))
                pages.append(
                    f"<button onclick=\"excerpt('{sample_id}',{sec:.2f})\">{label} · {sec:.1f}s</button>"
                )
            pages.append(
                f"<p><small>Original {m['seconds']:.1f} s · {m['lufs']:.1f} LUFS · {m['true_peak_dbtp']:.1f} dBTP. Comparison {measured['lufs']:.1f} LUFS.{match_note}</small></p>"
            )
        pages.append("</section>")
    pages.append(
        '<script>function excerpt(id,s){document.querySelectorAll("audio").forEach(x=>x.pause());const a=document.getElementById(id);a.currentTime=s;a.play();a.ontimeupdate=()=>{if(a.currentTime>=s+8){a.pause();a.ontimeupdate=null}}}document.addEventListener("play",e=>document.querySelectorAll("audio").forEach(x=>{if(x!==e.target)x.pause()}),true)</script>'
    )
    (root / "listening.html").write_text("\n".join(pages))


def report(root):
    cases = read(root / "cases.json", [])
    results = [grade(root / c["id"], c) for c in cases]
    make_listening(root, cases, results)
    checks = read(root / "checks.json", {})
    manifest = read(root / "manifest.json", {})
    budget = read(root / "budget.json", {})
    (root / "results.json").write_text(
        json.dumps(
            {
                "manifest": manifest,
                "checks": checks,
                "budget": budget,
                "trials": {c["id"]: r for c, r in zip(cases, results, strict=True)},
            },
            indent=2,
            ensure_ascii=False,
        )
    )
    md = [
        "# Mixroom V4 evaluation",
        "",
        (
            f"Local code baseline `{manifest.get('revision')}`. Native audio is captured at 48 kHz. "
            "Scripted tests and live outcomes are reported separately."
        ),
        "",
        "[Listening page](listening.html) · [Detailed scores](results.json)",
        "",
        "## Verification",
        "",
        *[
            f"- {name.replace('_', ' ')} returned exit code {code}."
            for name, code in checks.items()
        ],
        "",
        (
            f"Live HTTP attempts: {budget.get('attempts', 0)}. Estimated spend including uncertain requests: "
            f"${budget.get('estimated_or_reserved_usd', 0):.5f}. Campaign limit: ${manifest.get('budget_usd', 0):.2f}."
        ),
        "",
        "## Live results",
        "",
        "| Trial | Result | Seconds | Estimated USD | Findings |",
        "|---|---|---:|---:|---|",
    ]
    for c, r in zip(cases, results, strict=True):
        failed = [k for k, v in r["checks"].items() if not v]
        md.append(
            f"| {c['id']} | {r['verdict']} | {r.get('elapsed_s', '—')} | {r['estimated_usd']:.5f} | {', '.join(failed) or 'See evidence'} |"
        )
    md.extend(
        [
            "",
            "## Original native renders",
            "",
            "| Trial | Duration | Integrated LUFS | True peak dBTP |",
            "|---|---:|---:|---:|",
        ]
    )
    for c, r in zip(cases, results, strict=True):
        audio = r.get("audio", {}).get("after")
        if audio:
            md.append(
                f"| {c['id']} | {audio['seconds']:.2f} s | {audio['lufs']:.1f} | {audio['true_peak_dbtp']:.1f} |"
            )
    for kind in dict.fromkeys(c["kind"] for c in cases):
        group = [r for c, r in zip(cases, results, strict=True) if c["kind"] == kind]
        md.append(
            f"\n{kind.title()} first trial: **{group[0]['verdict']}**. {sum(r['verdict'] == 'pass' for r in group)}/{len(group)} planned trials passed."
        )
    for c, r in zip(cases, results, strict=True):
        md.extend(
            [
                "",
                f"### {c['id']}",
                "",
                c["prompts"][0],
                "",
                f"Tools: {', '.join(r['tools']) or 'none captured'}.",
                "",
                f"Observed: `{json.dumps(r['facts'], ensure_ascii=False)}`.",
            ]
        )
        if r["questions"]:
            md.extend(["", f"Questions: {' / '.join(r['questions'])}"])
        if r["replies"]:
            md.extend(["", "Last reply: " + r["replies"][-1]])
        for name in (
            "events.jsonl",
            "provider.jsonl",
            "before.json",
            "after.json",
            "saved.json",
            "undo.json",
            "after.wav",
        ):
            if (root / c["id"] / name).is_file():
                md.append(f"[{name}]({c['id']}/{name}) ")
    md.extend(
        [
            "",
            "## Interpretation",
            "",
            (
                "MIDI variation is assessed on the saved events. The drum grader accepts different successive eight-bar hat patterns or edits "
                "in every complete eight-bar block with bar-level variation. It independently checks for a new final-bar percussion attack. The audio comparison uses full unnormalized exports for measurements. "
                "Phrase identity, emotional impact and suitability under a real voice-over require listening judgment."
            ),
        ]
    )
    (root / "REPORT.md").write_text("\n".join(md) + "\n")
    return int(any(checks.values()) or any(r["verdict"] != "pass" for r in results))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path)
    raise SystemExit(report(parser.parse_args().directory))
