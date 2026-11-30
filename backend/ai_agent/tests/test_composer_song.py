"""Song structure, timed role evidence, and native-only balance input."""
from __future__ import annotations

from ai_agent.composer.blueprint import normalize_blueprint, section_phrases
from ai_agent.composer.brief import choose_song_instrument
from ai_agent.composer.models import MidiNote, contract_problems
from ai_agent.composer.section_evaluation import section_review
from ai_agent.composer.validate import validate
from ai_agent.graphs.goal.mix import measured_role_balance
from ai_agent.graphs.goal.plan import setup_commands

PROJECT = {"key": "C", "scale": "major", "tempo_bpm": 120, "meter": {"numerator": 4, "denominator": 4}}


def test_ordered_phrases_preserve_ties_repeat_and_three_bar_tail():
    line = {"kind": "line", "line": {"tokens": "C4/16 | ~ C4/8 r/8", "articulation": "legato"}}
    spec = {"spec_id": "s", "brief_id": "b", "role": "melody", "summary": "Phrases",
            "instrument": {"instrument_id": "mixroom.fm_keys", "reason": "fixture"},
            "notation": {"kind": "phrases", "phrases": [
                {"bars": 2, "notation": line, "velocity": "soft"},
                {"bars": 2, "repeat_of": 0, "velocity": "hard"},
                {"bars": 2, "notation": {"kind": "rest"}},
                {"bars": 1, "notation": {"kind": "line", "line": {"tokens": "E4/4 r/12"}}},
            ]}, "performance": {}}
    manifest = {"instruments": [{"instrument_id": "mixroom.fm_keys", "kind": "builtin", "playable_pitch_ranges": [[0, 127]]}]}
    brief = {"role": "melody", "target": {"length_bars": 7, "destination": {}}, "project": PROJECT}
    assert contract_problems("CompositionSpec", spec) == []
    result = validate(spec, brief, manifest)
    assert result.ok, result.errors
    assert [note["start_beat"] for note in result.notes] == [0., 8., 24.]
    assert [note["length_beats"] for note in result.notes[:2]] == [6., 6.]
    assert result.notes[1]["velocity"] > result.notes[0]["velocity"]
    line["line"]["tokens"] = "C4/36"
    bad = validate(spec, brief, manifest)
    assert not bad.ok and "extends beyond its phrase" in bad.errors[0]
    assert [entry["bars"] for entry in section_phrases(15, 4, "outro")] == [4, 4, 4, 3]


def test_section_evidence_checks_sounding_notes_and_marks_missing_tracks():
    triad = [MidiNote(pitch=pitch, start_beat=start, length_beats=1.5, velocity=.6) for pitch in (60, 64, 67) for start in (0., 2.)]
    base = {"name": "A", "start_beat": 0., "length_bars": 2, "expected_tracks": ["keys", "pad", "kick"],
            "harmony": {"harmonic_rhythm_beats": 4, "progression": [{"chord": "C"}]}}
    layered = {**base, "tracks": {"keys": ("chords", triad), "pad": ("pad", triad)}}
    spaced = {**base, "name": "B", "start_beat": 8., "tracks": {"keys": ("chords", triad), "pad": (
        "pad", [MidiNote(pitch=72, start_beat=.5, length_beats=3, velocity=.5)])}}
    result = section_review([layered, spaced], PROJECT, 2)
    first, second = result["sections"]
    assert first["missing_tracks"] == ["kick"] and first["coverage"] == "bounded"
    assert first["findings"][0]["code"] == "possible_redundant_doubling"
    assert second["findings"] == []
    assert first["roles"]["keys"]["duration_harmony"]["compared_note_beats"] > 0
    assert result["transitions"][0]["gap_beats"] == 0


def test_measured_role_balance_ignores_estimates_and_allows_only_supported_attentuation():
    plan = {"rows": [{"role": role, "row_name": name} for role, name in (("chords", "Keys"), ("pad", "Air"), ("melody", "Lead"))]}
    rows = [
        {"name": "Keys", "row_id": 2, "analysis": {"waveform": {"scope": "row_2", "project_revision": "fresh",
                                                               "loudness": {"integrated_lufs": -18.}}}},
        {"name": "Air", "row_id": 3, "analysis": {"waveform": {"scope": "row_3", "project_revision": "fresh",
                                                              "loudness": {"integrated_lufs": -17.5}}}},
        {"name": "Lead", "row_id": 4, "analysis": {"integrated_lufs_est": -10.}},
    ]
    data = {"rows": rows, "state_digest": "fresh"}
    assert measured_role_balance(data, plan, "fresh") == [{"name": "row.adjust_gain_db", "args": {"row_id": 3, "delta_db": -2.5}}]
    assert measured_role_balance(data, plan, "stale") == []


def test_verified_palette_and_estimated_key_are_checked_before_setup():
    presets = [{"instrument_id": "sfz.guitar.clean_electric", "name": "Electric Guitar", "playable_pitch_ranges": [[40, 86]]},
               {"instrument_id": "mixroom.fm_keys", "name": "FM Keys", "playable_pitch_ranges": [[0, 127]]}]
    manifest = {"instruments": presets, "commands": ["project.set_key"]}
    assert choose_song_instrument(manifest, "chords", [], "soft keys", "background") == "mixroom.fm_keys"
    assert choose_song_instrument(manifest, "chords", [], "sfz.guitar.clean_electric", "background") == "sfz.guitar.clean_electric"
    assert choose_song_instrument(manifest, "chords", [], "sfz.absent", "background") is None
    blueprint = normalize_blueprint({"phrase_bars": 4.0}, "Fixture")
    assert isinstance(blueprint["phrase_bars"], int)
    snapshot = {"project": {**PROJECT, "key": "C major", "key_source": "estimate"}}
    assert setup_commands({"project": PROJECT}, snapshot, manifest) == [{"name": "project.set_key", "args": {"tonic": "C", "mode": "major"}}]


def test_background_harmonic_floor_refuses_sustained_wrong_motif_but_allows_passing_tones():
    manifest = {"instruments": [{"instrument_id": "mixroom.fm_keys", "kind": "builtin", "playable_pitch_ranges": [[0, 127]]}]}
    brief = {"project": PROJECT, "role": "melody", "target": {"length_bars": 2, "destination": {}},
             "harmony_origin": "approved_plan", "song_direction": {"intended_use": "background"},
             "harmony": {"harmonic_rhythm_beats": 4, "progression": [{"chord": "C"}]}}
    spec = {"role": "melody", "instrument": {"instrument_id": "mixroom.fm_keys"},
            "notation": {"kind": "line", "line": {"tokens": "F#4/12 r/4"}}}
    result = validate(spec, brief, manifest)
    assert not result.ok and "does not fit the requested C" in result.errors[0]
    spec["notation"]["line"]["tokens"] = "C4/6 F#4/1 G4/5 r/4"
    assert validate(spec, brief, manifest).ok
