"""Composer theory, renderer, and validator. No model calls."""
from __future__ import annotations

import unittest

from ai_agent.composer.graph import realize_commands
from ai_agent.composer.prompt import system_prompt
from ai_agent.composer.theory import chord_classes, degree_class, midi_pitch, parse_key
from ai_agent.composer.validate import validate
from fake_daw import FakeDaw
from fake_daw.catalog import EFFECTS, INSTRUMENTS


def _world():
    daw = FakeDaw.demo_project()
    snap = daw.project.snapshot("essential", INSTRUMENTS, EFFECTS, 0)
    return daw, snap, daw.manifest()


def _line(tokens: str, octave: int, instrument: str = "mixroom.sub_bass") -> dict:
    return {
        "role": "bass",
        "instrument": {"instrument_id": instrument, "reason": "bass"},
        "notation": {"kind": "line", "line": {"tokens": tokens, "octave_center": octave}},
        "performance": {"swing": 0, "velocity": "med", "humanize": 0},
        "summary": "Bass.",
        "seed": 1,
    }


class TheoryTests(unittest.TestCase):
    def test_a_minor_degrees_land_on_the_scale(self):
        self.assertEqual(parse_key("A minor"), ("A", "minor"))
        self.assertEqual(midi_pitch(degree_class(1, "", "A", "minor"), 2), 45)
        self.assertEqual(midi_pitch(degree_class(5, "", "A", "minor"), 2), 40)
        self.assertEqual(chord_classes("i", "A", "minor"), [9, 0, 4])
        self.assertEqual(chord_classes("vi", "C", "major"), [9, 0, 4])


class RenderTests(unittest.IsolatedAsyncioTestCase):
    async def test_bass_line_inserts_in_range_notes(self):
        _, snap, manifest = _world()
        commands, error = await realize_commands(
            [{"name": "compose", "args": {"role": "bass", "length_bars": 2, "style_tags": ["lofi"]}}],
            snapshot=snap, manifest=manifest, user_text="write a bassline", digest=snap["state_digest"], run_id="run-1",
            writer=lambda brief, errors: _line("1/4 5/4 1/4 5/4 | 1/8 5/8", 2),
        )
        self.assertIsNone(error)
        self.assertEqual(commands[0]["name"], "midi.create_clip")
        notes = commands[0]["args"]["notes"]
        self.assertIn(45, {note["pitch"] for note in notes})
        self.assertTrue(all(24 <= note["pitch"] <= 60 for note in notes))
        self.assertEqual(set(notes[0]), {"pitch", "start_beat", "length_beats", "velocity"})
        self.assertEqual(commands[0]["args"]["destination"], {"new_row": {"name": "Bass", "instrument_id": "mixroom.sub_bass"}})

    async def test_a_named_row_keeps_its_instrument(self):
        _, snap, manifest = _world()
        commands, error = await realize_commands(
            [{"name": "compose", "args": {"role": "bass", "length_bars": 2, "destination": {"row_id": 1}}}],
            snapshot=snap, manifest=manifest, user_text="", digest=None, run_id="run-1b",
            writer=lambda brief, errors: _line("1/4 5/4 1/4 5/4 | 1/8 5/8", 2),
        )
        self.assertIsNone(error)
        self.assertEqual(commands[0]["args"]["destination"], {"row_id": 1})

    async def test_rewriting_a_clip_starts_from_its_notes_and_replaces_them(self):
        _, snap, manifest = _world()
        clip = next(c for c in snap["clips"] if c["clip_id"] == "clip_bass_1")
        seen = {}

        def writer(brief, errors):
            seen.update(brief)
            return _line("1/4 5/4 1/4 5/4 | 1/8 5/8", 2)

        commands, error = await realize_commands(
            [{"name": "compose", "args": {"role": "bass", "clip_id": "clip_bass_1", "brief": "busier, more syncopated"}}],
            snapshot=snap, manifest=manifest, user_text="", digest=None, run_id="run-1c", writer=writer,
        )
        self.assertIsNone(error)
        self.assertEqual(seen["user_text"], "busier, more syncopated")
        self.assertEqual(len(seen["source"]["notes"]), len(clip["midi_notes"]))
        self.assertEqual(seen["target"]["start_beat"], clip["start_beat"])
        self.assertEqual([c["name"] for c in commands], ["midi.replace_notes"])
        self.assertEqual(commands[0]["args"]["clip_id"], "clip_bass_1")
        notes = commands[0]["args"]["notes"]
        self.assertTrue(notes)
        self.assertTrue(all(n["start_beat"] + n["length_beats"] <= clip["length_beats"] + 1e-6 for n in notes))

    async def test_compose_refuses_an_audio_clip(self):
        _, snap, manifest = _world()
        commands, error = await realize_commands(
            [{"name": "compose", "args": {"role": "melody", "clip_id": "clip_vox_1", "brief": "x"}}],
            snapshot=snap, manifest=manifest, user_text="", digest=None, run_id="run-1d", writer=lambda b, e: _line("1/4", 4),
        )
        self.assertEqual(commands, [])
        self.assertIn("MIDI clips only", error or "")

    async def test_out_of_range_line_is_rejected_and_then_repaired(self):
        _, snap, manifest = _world()
        calls = {"n": 0}

        def writer(brief, errors):
            calls["n"] += 1
            return _line("1/4 5/4 | 1/4 5/4", 5 if not errors else 2)

        commands, error = await realize_commands(
            [{"name": "compose", "args": {"role": "bass", "length_bars": 2}}],
            snapshot=snap, manifest=manifest, user_text="write a bassline", digest=None, run_id="run-2", writer=writer,
        )
        self.assertIsNone(error)
        self.assertEqual(calls["n"], 2)
        self.assertTrue(all(note["pitch"] <= 60 for note in commands[0]["args"]["notes"]))

    async def test_a_bad_spec_three_times_returns_no_commands(self):
        _, snap, manifest = _world()
        commands, error = await realize_commands(
            [{"name": "project.set_tempo", "args": {"bpm": 100}}, {"name": "compose", "args": {"role": "bass", "length_bars": 2}}],
            snapshot=snap, manifest=manifest, user_text="tempo and a bassline", digest=None, run_id="run-3",
            writer=lambda brief, errors: _line("1/4", 5),
        )
        self.assertEqual(commands, [])
        self.assertIn("didn't change", error or "")

    def test_drum_grid_uses_the_kit_and_tiles(self):
        _, _, manifest = _world()
        kit = next(item for item in manifest["instruments"] if item["instrument_id"] == "mixroom.drum_kit_lofi")
        brief = {
            "role": "drums",
            "project": {"key": "A", "scale": "minor", "meter": {"numerator": 4, "denominator": 4}, "tempo_bpm": 90},
            "target": {"destination": {"row_id": 0}, "start_beat": 0, "length_bars": 2},
            "density": "low",
            "constraints": {"max_notes": 256, "instrument_id": kit["instrument_id"]},
        }
        spec = {
            "role": "drums",
            "instrument": {"instrument_id": kit["instrument_id"], "reason": "kit"},
            "notation": {"kind": "drums", "drums": {"steps_per_bar": 16, "lanes": {"kick": "x...x...x...x..."}}},
            "performance": {"swing": 0},
        }
        result = validate(spec, brief, manifest)
        self.assertTrue(result.ok, result.errors)
        self.assertGreaterEqual(sum(1 for note in result.notes if note["pitch"] == 36), 8)

    def test_an_808_without_lane_names_still_renders_kick(self):
        manifest = {"instruments": [{"instrument_id": "sfz.fischer.tr_808", "name": "Mixroom 808 Drum Kit"}]}
        brief = {
            "role": "drums",
            "project": {"key": "C", "scale": "major", "meter": {"numerator": 4, "denominator": 4}, "tempo_bpm": 100},
            "target": {"destination": {"new_row": {"name": "Drums"}}, "start_beat": 0, "length_bars": 1},
            "density": "med",
            "constraints": {"max_notes": 256, "instrument_id": "sfz.fischer.tr_808"},
        }
        spec = {
            "role": "drums",
            "instrument": {"instrument_id": "sfz.fischer.tr_808", "reason": "808"},
            "notation": {"kind": "drums", "drums": {"steps_per_bar": 16, "lanes": {"kick": "x...............", "snare": "....x...........", "hat_closed": "x...x...x...x...", "bd": "x..............."}}},
            "performance": {"swing": 0},
        }
        result = validate(spec, brief, manifest)
        self.assertTrue(result.ok, result.errors)
        pitches = {note["pitch"] for note in result.notes}
        self.assertTrue({36, 38, 42} <= pitches)
        text = system_prompt({"role": "drums", "style_tags": ["lofi"], "constraints": {}}, manifest)
        self.assertIn("sfz.fischer.tr_808", text)
        self.assertIn("lanes=clap,crash,hat_closed,hat_open,kick,", text)

    def test_pad_progression_stays_in_a_minor(self):
        _, _, manifest = _world()
        brief = {
            "role": "pad",
            "project": {"key": "A", "scale": "minor", "meter": {"numerator": 4, "denominator": 4}, "tempo_bpm": 90},
            "target": {"destination": {"new_row": {"name": "Pad"}}, "start_beat": 0, "length_bars": 8},
            "density": "low",
            "constraints": {"max_notes": 256, "instrument_id": "mixroom.warm_pad"},
        }
        spec = {
            "role": "pad",
            "instrument": {"instrument_id": "mixroom.warm_pad", "reason": "pad"},
            "notation": {
                "kind": "chords",
                "chords": {
                    "harmony": {"harmonic_rhythm_beats": 8, "progression": [{"chord": "Am"}, {"chord": "F"}, {"chord": "C"}, {"chord": "G"}]},
                    "voicing": "pad",
                    "rhythm": "x---------------",
                    "octave_center": 4,
                },
            },
            "performance": {"velocity": "soft", "humanize": 0},
        }
        result = validate(spec, brief, manifest)
        self.assertTrue(result.ok, result.errors)
        self.assertTrue(result.notes)
        self.assertGreaterEqual(result.in_key_ratio, 0.9)

    def test_prompt_keeps_the_matching_genre_and_role(self):
        _, snap, manifest = _world()
        from ai_agent.composer.brief import build_brief

        brief = build_brief({"role": "drums", "style_tags": ["house"], "length_bars": 4}, snap, manifest, user_text="house drums", digest=None, run_id="run-4")
        text = system_prompt(brief, manifest)
        self.assertIn("house", text.lower())
        self.assertIn("kick", text)
        self.assertNotIn("Follow the kick and the chord roots", text)
