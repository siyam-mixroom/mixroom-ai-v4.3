"""Pattern library: owned grooves, search, MIDI ingest, and the listening rubric."""
from __future__ import annotations

import tempfile
import unittest
from dataclasses import replace
from pathlib import Path

from ai_agent.composer.graph import realize_commands
from ai_agent.composer.library import curated_patterns
from ai_agent.composer.midi_import import load_midi_csv, notation_from_notes, parse_notes
from ai_agent.composer.patterns import MemoryPatternStore, PostgresPatternStore, check_patterns
from ai_agent.composer.prompt import human_prompt
from ai_agent.evals.composer.listening import blank_sheet
from fake_daw import FakeDaw
from fake_daw.catalog import EFFECTS, INSTRUMENTS


def _brief(role: str, tags: list[str], tempo: float, energy: float) -> dict:
    return {
        "role": role,
        "style_tags": tags,
        "energy": energy,
        "user_text": f"{tags[0]} {role}",
        "project": {"tempo_bpm": tempo, "meter": {"numerator": 4, "denominator": 4}, "key": "A", "scale": "minor"},
        "density": "med",
    }


def _vlq(value: int) -> bytes:
    parts = [value & 0x7F]
    value >>= 7
    while value:
        parts.append((value & 0x7F) | 0x80)
        value >>= 7
    return bytes(reversed(parts))


def _midi(events: list[tuple[int, bytes]]) -> bytes:
    track = b"".join(_vlq(delta) + body for delta, body in events) + _vlq(0) + bytes((0xFF, 0x2F, 0x00))
    header = b"MThd" + (6).to_bytes(4, "big") + (0).to_bytes(2, "big") + (1).to_bytes(2, "big") + (480).to_bytes(2, "big")
    return header + b"MTrk" + len(track).to_bytes(4, "big") + track


class LibraryTests(unittest.IsolatedAsyncioTestCase):
    def test_curated_patterns_pass_the_license_and_render_check(self):
        self.assertEqual(check_patterns(), [])

    def test_an_unknown_license_fails_the_check(self):
        bad = replace(curated_patterns()[0], license="transcribed-recording")
        problems = check_patterns([bad])
        self.assertTrue(any("license" in problem for problem in problems), problems)

    async def test_lofi_drums_at_80_come_back_first(self):
        hits = await MemoryPatternStore().search(_brief("drums", ["lofi"], 80, 0.3), limit=5)
        self.assertEqual(hits[0].role, "drums")
        self.assertIn("lofi", hits[0].genres)
        self.assertNotIn("house", hits[0].genres)

    async def test_house_bass_does_not_come_back_as_a_lofi_kit(self):
        hits = await MemoryPatternStore().search(_brief("bass", ["house"], 124, 0.75), limit=5)
        self.assertEqual(hits[0].role, "bass")
        self.assertIn("house", hits[0].genres)
        self.assertTrue(all(hit.role != "drums" for hit in hits))

    def test_the_prompt_tells_the_model_to_adapt(self):
        pattern = next(row for row in curated_patterns() if row.slug == "lofi-drums")
        text = human_prompt({**_brief("drums", ["lofi"], 80, 0.3), "patterns": [pattern.to_prompt()]}, [])
        self.assertIn("Do not copy a pattern unchanged", text)
        self.assertIn(pattern.description, text)

    async def test_a_scripted_part_still_inserts_when_patterns_are_attached(self):
        daw = FakeDaw.demo_project()
        snap = daw.project.snapshot("essential", INSTRUMENTS, EFFECTS, 0)
        seen: dict = {}

        def writer(brief, _errors):
            seen["patterns"] = brief.get("patterns")
            return {
                "role": "bass",
                "instrument": {"instrument_id": "mixroom.sub_bass", "reason": "bass"},
                "notation": {"kind": "line", "line": {"tokens": "1/4 5/4 1/4 5/4 | 1/8 5/8", "octave_center": 2}},
                "performance": {"swing": 0, "velocity": "med", "humanize": 0},
            }

        commands, error = await realize_commands(
            [{"name": "compose", "args": {"role": "bass", "length_bars": 2, "style_tags": ["lofi"]}}],
            snapshot=snap, manifest=daw.manifest(), user_text="write a bassline", digest=snap["state_digest"],
            run_id="run-patterns", writer=writer, pattern_store=MemoryPatternStore(),
        )
        self.assertIsNone(error)
        self.assertEqual(commands[0]["name"], "midi.create_clip")
        self.assertTrue(any(item["role"] == "bass" for item in seen["patterns"]))
        self.assertIn("Do not copy a pattern unchanged", human_prompt({"patterns": seen["patterns"], "role": "bass"}, []))

    async def test_postgres_search_fail_closes(self):
        store = PostgresPatternStore()

        async def down(_brief, *, limit=5):
            raise RuntimeError("database down")

        store._search = down  # type: ignore[method-assign]
        self.assertEqual(await store.search(_brief("drums", ["lofi"], 80, 0.3)), [])

    def test_midi_becomes_a_drum_grid_and_a_bass_token(self):
        drums = parse_notes(_midi([
            (0, bytes((0x90, 36, 100))),
            (120, bytes((0x80, 36, 0))),
            (840, bytes((0x90, 36, 100))),
            (120, bytes((0x80, 36, 0))),
        ]))
        grid = notation_from_notes(drums, role="drums")
        kick = grid["drums"]["lanes"]["kick"]
        self.assertEqual(kick[0], "x")
        self.assertEqual(kick[8], "x")
        bass = parse_notes(_midi([
            (0, bytes((0x90, 48, 100))),
            (480, bytes((0x80, 48, 0))),
        ]))
        self.assertIn("C3/4", notation_from_notes(bass, role="bass")["line"]["tokens"])

    def test_a_midi_csv_round_trips_and_a_bad_license_is_reported(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "kick.mid").write_bytes(_midi([
                (0, bytes((0x90, 36, 100))),
                (120, bytes((0x80, 36, 0))),
            ]))
            header = "slug,role,genres,tempo_min,tempo_max,numerator,denominator,energy,license,description,midi,scale\n"
            good = "room-kick,drums,lofi,70,95,4,4,0.3,mixroom-original,Original Mixroom MIDI kick,kick.mid,minor\n"
            (root / "tags.csv").write_text(header + good, encoding="utf-8")
            rows, problems = load_midi_csv(root / "tags.csv")
            self.assertEqual(problems, [])
            self.assertEqual(check_patterns(rows), [])
            self.assertEqual(rows[0].notation["drums"]["lanes"]["kick"][0], "x")
            bad = "room-copy,drums,lofi,70,95,4,4,0.3,transcribed-recording,Copied kick,kick.mid,minor\n"
            (root / "tags.csv").write_text(header + bad, encoding="utf-8")
            _rows, problems = load_midi_csv(root / "tags.csv")
            self.assertTrue(any("license" in problem for problem in problems), problems)

    def test_the_listening_sheet_starts_unscored(self):
        ids = [pattern.pattern_id for pattern in curated_patterns()]
        sheet = blank_sheet(ids)
        self.assertEqual(sheet["status"], "unscored")
        self.assertEqual([item["id"] for item in sheet["criteria"]], ["in_key", "groove", "range", "density", "original"])
        self.assertEqual(len(sheet["items"]), len(ids))
        self.assertTrue(all(score is None for item in sheet["items"] for score in item["scores"].values()))
