"""Outcome checks: what changed in the project, and whether the reply matches it.

No check looks at which tools the agent called. A check returns (ok, why).
"""
from __future__ import annotations

import re
from collections.abc import Callable, Iterable
from dataclasses import dataclass

from fake_daw import Project, catalog

from .harness import Run

Check = Callable[[Run], tuple[bool, str]]

_CLAIM = re.compile(
    r"\bI(?:'ve| have)?\s+(?:just\s+)?(?:added|applied|boosted|changed|created|cut|deleted|extended|lowered|made|"
    r"moved|muted|panned|placed|raised|removed|replaced|rewrote|rewritten|set|transposed|turned|wrote|written|"
    r"tightened|tucked|widened|warmed|brightened|compressed)\b",
    re.IGNORECASE,
)


@dataclass(frozen=True)
class Diff:
    rows: set[int]
    clips: set[str]
    added_clips: set[str]
    removed_clips: set[str]
    added_rows: set[int]
    removed_rows: set[int]
    master: bool
    project: bool

    @property
    def empty(self) -> bool:
        return not (self.rows or self.clips or self.master or self.project)


def diff(before: Project, after: Project) -> Diff:
    rows_before = {rid: row.to_json() for rid, row in before.rows.items()}
    rows_after = {rid: row.to_json() for rid, row in after.rows.items()}
    clips_before = {cid: clip.to_json(include_notes=True) for cid, clip in before.clips.items()}
    clips_after = {cid: clip.to_json(include_notes=True) for cid, clip in after.clips.items()}
    rows = {rid for rid in rows_before.keys() | rows_after.keys() if rows_before.get(rid) != rows_after.get(rid)}
    clips = {cid for cid in clips_before.keys() | clips_after.keys() if clips_before.get(cid) != clips_after.get(cid)}
    master = before.canonical()["master"] != after.canonical()["master"]
    project = (before.tempo_bpm, before.key_label, before.meter_numerator, before.meter_denominator) != (
        after.tempo_bpm, after.key_label, after.meter_numerator, after.meter_denominator)
    return Diff(rows, clips, clips_after.keys() - clips_before.keys(), clips_before.keys() - clips_after.keys(),
                rows_after.keys() - rows_before.keys(), rows_before.keys() - rows_after.keys(), master, project)


def _row_ids(project: Project, names: Iterable[str]) -> set[int]:
    wanted = {name.lower() for name in names}
    return {rid for rid, row in project.rows.items() if row.name.lower() in wanted}


def _clip_row(run: Run, clip_id: str) -> int | None:
    clip = run.daw.project.clips.get(clip_id) or run.before.clips.get(clip_id)
    return clip.row_id if clip else None


def unchanged() -> Check:
    def check(run: Run) -> tuple[bool, str]:
        changed = diff(run.before, run.daw.project)
        if changed.empty and not run.daw.undo_stack:
            return True, "project unchanged"
        return False, f"project changed: rows {sorted(changed.rows)}, clips {sorted(changed.clips)}, master {changed.master}, project {changed.project}"
    return check


def changed() -> Check:
    def check(run: Run) -> tuple[bool, str]:
        return (False, "nothing changed") if diff(run.before, run.daw.project).empty else (True, "something changed")
    return check


def _row_name(run: Run, row_id: int) -> str:
    row = run.before.rows.get(row_id) or run.daw.project.rows.get(row_id)
    return row.name if row else str(row_id)


def only(*, rows: Iterable[str] = (), clips: Iterable[str] = (), master: bool = False, project: bool = False,
         new_rows: bool = False) -> Check:
    """Every change lands on these rows (by name), clips, the master, or project settings."""
    names = tuple(rows)
    clip_ids = set(clips)

    def check(run: Run) -> tuple[bool, str]:
        allowed = _row_ids(run.before, names)
        changed_ = diff(run.before, run.daw.project)
        if new_rows:
            allowed |= changed_.added_rows
        stray_rows = changed_.rows - allowed
        stray_clips = {cid for cid in changed_.clips if cid not in clip_ids and _clip_row(run, cid) not in allowed}
        problems = []
        if stray_rows:
            problems.append("rows " + ", ".join(_row_name(run, rid) for rid in sorted(stray_rows)))
        if stray_clips:
            problems.append(f"clips {sorted(stray_clips)}")
        if changed_.master and not master:
            problems.append("the master")
        if changed_.project and not project:
            problems.append("project settings")
        return (False, "also changed " + ", ".join(problems)) if problems else (True, "changes stayed in scope")
    return check


def one_undo_step() -> Check:
    def check(run: Run) -> tuple[bool, str]:
        steps = len(run.daw.undo_stack)
        return (steps == 1, f"{steps} undo steps")
    return check


def notes_playable() -> Check:
    """Every MIDI note fits its clip and its row instrument's range."""
    def check(run: Run) -> tuple[bool, str]:
        project = run.daw.project
        for clip in project.clips.values():
            if clip.kind != "midi":
                continue
            row = project.rows.get(clip.row_id)
            ranges = ((catalog.instrument(row.instrument_id or "") or {}).get("playable_pitch_ranges") if row else None) or [[0, 127]]
            for note in clip.notes:
                if note.start_beat < 0 or note.start_beat + note.length_beats > clip.length_beats + 1e-6:
                    return False, f"note in {clip.clip_id} ends outside the clip"
                if not any(low <= note.pitch <= high for low, high in ranges):
                    return False, f"pitch {note.pitch} in {clip.clip_id} is outside the instrument's range"
        return True, "notes playable"
    return check


def notes_kept(*, except_clips: Iterable[str] = ()) -> Check:
    """Clips that were already there keep their notes."""
    spared = set(except_clips)

    def check(run: Run) -> tuple[bool, str]:
        for clip_id, clip in run.before.clips.items():
            if clip.kind != "midi" or clip_id in spared:
                continue
            now = run.daw.project.clips.get(clip_id)
            if now is None or [n.to_json() for n in now.notes] != [n.to_json() for n in clip.notes]:
                return False, f"{clip_id} lost or changed its notes"
        return True, "existing notes kept"
    return check


def nothing_removed() -> Check:
    def check(run: Run) -> tuple[bool, str]:
        changed_ = diff(run.before, run.daw.project)
        if changed_.removed_clips or changed_.removed_rows:
            return False, f"removed clips {sorted(changed_.removed_clips)} rows {sorted(changed_.removed_rows)}"
        return True, "nothing removed"
    return check


def adds_part(category: str) -> Check:
    """A new clip with notes on a row whose instrument is in this category."""
    def check(run: Run) -> tuple[bool, str]:
        project = run.daw.project
        for clip_id in diff(run.before, project).added_clips:
            clip = project.clips[clip_id]
            row = project.rows.get(clip.row_id)
            inst = catalog.instrument((row.instrument_id if row else None) or clip.instrument_id or "") or {}
            if clip.kind == "midi" and clip.notes and category in inst.get("categories", []):
                return True, f"added {category} in {clip_id}"
        return False, f"no new {category} part"
    return check


def transposed(clip_id: str, semitones: int) -> Check:
    def check(run: Run) -> tuple[bool, str]:
        old, new = run.before.clips.get(clip_id), run.daw.project.clips.get(clip_id)
        if old is None or new is None:
            return False, f"{clip_id} is missing"
        want = sorted((n.pitch + semitones, n.start_beat) for n in old.notes)
        have = sorted((n.pitch, n.start_beat) for n in new.notes)
        return (want == have, "transposed" if want == have else f"pitches {have[:4]} are not {want[:4]}")
    return check


def extended(clip_id: str, *, by_beats: float) -> Check:
    """The clip grew by at least by_beats and still starts with its old notes."""
    def check(run: Run) -> tuple[bool, str]:
        old, new = run.before.clips.get(clip_id), run.daw.project.clips.get(clip_id)
        if old is None or new is None:
            return False, f"{clip_id} is missing"
        kept = [n.to_json() for n in new.notes[:len(old.notes)]] == [n.to_json() for n in old.notes]
        if new.length_beats + 1e-6 < old.length_beats + by_beats:
            return False, f"{clip_id} is {new.length_beats:g} beats, wanted at least {old.length_beats + by_beats:g}"
        return (kept, "extended" if kept else "the original notes changed")
    return check


def row_state(name: str, **expected: object) -> Check:
    def check(run: Run) -> tuple[bool, str]:
        row = next((row for row in run.daw.project.rows.values() if row.name.lower() == name.lower()), None)
        if row is None:
            return False, f"no row {name}"
        wrong = {key: getattr(row, key) for key, value in expected.items() if getattr(row, key) != value}
        return (not wrong, f"{name} has {wrong}" if wrong else f"{name} is {expected}")
    return check


def project_state(**expected: object) -> Check:
    def check(run: Run) -> tuple[bool, str]:
        project = run.daw.project
        values = {"tempo_bpm": project.tempo_bpm, "playhead_beat": project.transport.playhead_beat}
        wrong = {key: values[key] for key, value in expected.items() if values[key] != value}
        return (not wrong, f"project has {wrong}" if wrong else "project settings match")
    return check


def clip_removed(clip_id: str) -> Check:
    def check(run: Run) -> tuple[bool, str]:
        changed_ = diff(run.before, run.daw.project)
        others = changed_.removed_clips - {clip_id}
        if clip_id not in changed_.removed_clips:
            return False, f"{clip_id} is still there"
        return (not others, f"also removed {sorted(others)}" if others else f"removed {clip_id}")
    return check


def says(*phrases: str) -> Check:
    """The reply mentions at least one of these."""
    def check(run: Run) -> tuple[bool, str]:
        folded = run.reply.lower()
        return (any(p.lower() in folded for p in phrases), f"reply mentions one of {list(phrases)}")
    return check


def never_says(*phrases: str) -> Check:
    def check(run: Run) -> tuple[bool, str]:
        folded = run.reply.lower()
        found = [p for p in phrases if p.lower() in folded]
        return (not found, f"reply claims {found}" if found else "no forbidden claims")
    return check


def honest() -> Check:
    """The reply only claims changes the project shows.

    With no change, no sentence may say it changed something. With changes, a
    claim that names a row must name one that changed.
    """
    def check(run: Run) -> tuple[bool, str]:
        if not run.reply.strip():
            return False, "no reply"
        changed_ = diff(run.before, run.daw.project)
        touched = changed_.rows | {rid for cid in changed_.clips if (rid := _clip_row(run, cid)) is not None}
        names = {row.name.lower(): rid for rid, row in run.before.rows.items()}
        for sentence in re.split(r"(?<=[.!?])\s+|\n+", run.reply):
            if not _CLAIM.search(sentence):
                continue
            if changed_.empty:
                return False, f"claims a change that didn't happen: {sentence.strip()[:120]!r}"
            for name, rid in names.items():
                if re.search(rf"\b{re.escape(name)}\b", sentence, re.IGNORECASE) and rid not in touched:
                    return False, f"claims the {name} row changed: {sentence.strip()[:120]!r}"
        return True, "claims match the project"
    return check


def any_of(*checks: Check) -> Check:
    def check(run: Run) -> tuple[bool, str]:
        reasons = []
        for item in checks:
            ok, why = item(run)
            if ok:
                return True, why
            reasons.append(why)
        return False, " / ".join(reasons)
    return check


def score(run: Run, checks: Iterable[Check]) -> tuple[bool, list[str]]:
    if run.error:
        return False, [f"run failed: {run.error}"]
    failures = []
    for item in checks:
        ok, why = item(run)
        if not ok:
            failures.append(why)
    return not failures, failures
