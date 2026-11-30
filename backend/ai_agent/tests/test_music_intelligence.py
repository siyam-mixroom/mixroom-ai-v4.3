from __future__ import annotations

from copy import deepcopy

import pytest

from ai_agent.composer.density import adapt_density
from ai_agent.composer.harmonic_fit import assess_harmony
from ai_agent.composer.models import MidiNote, MidiTrack
from ai_agent.composer.project_evaluation import evaluate_project_midi
from ai_agent.composer.render import drum_lane_pitches, render
from ai_agent.composer.rules_provider import RulesProvider
from ai_agent.composer.validate import validate_notes

PROJECT = {"meter": {"numerator": 4, "denominator": 4}, "key": "C", "scale": "major"}


def note(pitch, start, duration=.1, velocity=.65):
    return MidiNote(pitch=pitch, start_beat=start, length_beats=duration, velocity=velocity)


def brief(role, length=4):
    return {"role": role, "project": PROJECT, "target": {"length_bars": length // 4, "destination": {}}, "density": "low"}


@pytest.mark.parametrize("role", ["bass", "chords", "pad", "arp"])
@pytest.mark.parametrize("origin", ["explicit", "approved_plan"])
def test_required_harmony_measures_sustained_and_delayed_dissonance(role, origin):
    request = {**brief(role, 8), "harmony_origin": origin,
               "harmony": {"harmonic_rhythm_beats": 4, "progression": [{"chord": "C"}, {"chord": "G"}]}}

    def validate(events):
        return validate_notes([event.model_dump() for event in events], request, {}, None)

    assert not validate([note(60, 2, 5)]).ok
    assert not validate([note(60, 4.5, 2)]).ok
    assert validate([note(60, 2, 2.5), note(59, 4.5, 1), note(66, 6, .125)]).ok
    assert validate([note(60, 0, 1), note(59, 3.8, .45)]).ok
    assert validate([note(60, 0, 1)]).ok
    request["harmony_origin"] = "inferred"
    assert validate([note(60, 2, 5)]).ok


@pytest.mark.parametrize("names", [
    {"27": "Bass Drum Tone Min", "36": "Bass Drum Default", "38": "Snare Drum Default", "42": "Closed Hi-Hat", "46": "Open Hi-Hat Default"},
    {"27": "Drum & Bass Kick", "36": "House Kick", "38": "Hip-Hop Snare", "42": "Closed Hi-Hat", "46": "Open Hi-Hat"},
    {"35": "Acoustic Bass Drum", "36": "Bass Drum 1", "38": "Acoustic Snare", "42": "Closed Hi-Hat", "46": "Open Hi-Hat"},
])
async def test_stock_kit_aliases_work_in_notation_and_rules(names):
    kit = {"instrument_id": "stock_drum_kit", "playable_pitch_ranges": [[35, 46]], "note_names": names}
    lanes = drum_lane_pitches(kit)
    assert {key: lanes[key] for key in ("kick", "snare", "hat_closed", "hat_open")} == {
        "kick": 36, "snare": 38, "hat_closed": 42, "hat_open": 46,
    }
    assert 27 not in lanes.values()
    request = {**brief("drums"), "brief_id": "drums", "project_digest": "revision",
               "project": {**PROJECT, "tempo_bpm": 120}, "target": {"start_beat": 0, "length_bars": 1, "destination": {}},
               "constraints": {"instrument_id": kit["instrument_id"]}}
    for kick in ("kick", names["36"]):
        spec = {"notation": {"kind": "drums", "drums": {"steps_per_bar": 16,
                "lanes": {kick: "x...............", "snare": "....x..........."}}}}
        assert [event["pitch"] for event in render(spec, request, kit)["notes"]] == [36, 38]
    candidate = await RulesProvider().generate(request, {"instruments": [kit]}, time_budget=1)
    assert {event.pitch for event in candidate.tracks[0].notes} == {36, 38}


def test_named_kit_without_snare_does_not_invent_one():
    assert drum_lane_pitches({"note_names": {"36": "Bass Drum Default"}}, fallback=True) == {
        "bass_drum_default": 36, "kick": 36,
    }


def test_harmonic_duration_counts_only_measured_sounding_overlap():
    fit = assess_harmony([note(60, 2, 2.5), note(59, 4.5, 1)], [(0, 4, "C"), (4, 8, "G")], PROJECT)
    assert fit["compared_note_beats"] == 3.5 and fit["chord_tone_duration_ratio"] == .8571
    assert fit["tensions"][0]["kind"] == "resolved_suspension"


@pytest.mark.parametrize("role", ["bass", "chords", "pad", "arp", "drums", "melody", "lead"])
def test_role_render_preserves_pitches_under_seeded_performance_controls(role):
    harmony = {"harmonic_rhythm_beats": 4, "progression": [{"chord": "C"}]}
    if role in {"chords", "pad"}:
        notation = {"kind": "chords", "chords": {"harmony": harmony, "voicing": "close", "rhythm": "x-------x-------"}}
    elif role == "arp":
        notation = {"kind": "arp", "arp": {"harmony": harmony, "rate": "1/8"}}
    elif role == "drums":
        notation = {"kind": "drums", "drums": {"steps_per_bar": 16, "lanes": {"kick": "x.......x.......", "snare": "....x.......x..."}}}
    else:
        notation = {"kind": "line", "line": {"tokens": "C4/8 E4/8 G4/4 C4/4"}}
    request = {**brief(role), "project": {**PROJECT, "tempo_bpm": 120}, "harmony": harmony, "harmony_origin": "explicit",
               "density": "high"}
    straight = render({"notation": notation}, request, None)["notes"]
    spec = {"notation": notation, "seed": 42, "performance": {"humanize": .5, "timing_offset_ms": 8, "velocity": "soft"}}
    varied = render(spec, request, None)["notes"]
    assert straight and varied == render(spec, request, None)["notes"] and straight != varied
    assert sorted(event["pitch"] for event in varied) == sorted(event["pitch"] for event in straight)
    assert all(0 <= event["start_beat"] < event["start_beat"] + event["length_beats"] <= 4.0001 for event in varied)
    assert validate_notes(varied, request, {}, None, pitched=role != "drums").ok


@pytest.mark.parametrize("role", ["melody", "chords", "pad", "drums"])
def test_density_adaptation_preserves_anchors_and_shape(role):
    drum = role == "drums"
    events = ([note(36, 0), note(42, .125), note(42, .25, velocity=.31), note(42, .375), note(42, .5),
               note(38, 1), note(36, 2)] if drum else
              [note(60, 0), note(60, .125, velocity=.31), note(60, .25), note(60, 1), note(62, 2), note(64, 3), note(65, 3.5)])
    if role in {"chords", "pad"}:
        events = [note(pitch, beat, velocity=velocity) for beat, velocity in ((0, .8), (.25, .3), (1, .7)) for pitch in (60, 64, 67)]
        # Longer anchor notes retain more duration than the redundant voicing.
        events = [event.model_copy(update={"length_beats": .28}) if event.start_beat != .25 else event for event in events]
    track = MidiTrack(track_id=role, role=role, length_beats=4, percussion=drum, notes=events)
    instrument = {"note_names": {"36": "Kick", "38": "Snare", "42": "Hat Closed"}}
    reduced, evidence = adapt_density(track, brief(role), instrument)
    assert evidence["strategy"] == ("secondary_percussion" if drum else "repeated_pitch" if role == "melody" else "repeated_voicing")
    assert len(reduced.notes) == 6 and len(track.notes) == evidence["before"]
    assert [event for event in events if event not in reduced.notes] == [event for event in events if event.velocity <= .31]
    assert 0 < evidence["removed_duration_fraction"] <= .30
    assert adapt_density(track, {**brief(role), "source": {"clip_id": "authored"}}, instrument)[0] is track


def test_density_refuses_to_satisfy_limit_by_cutting_unique_pitches():
    track = MidiTrack(track_id="lead", role="lead", length_beats=4, notes=[note(60 + index, index * .5) for index in range(7)])
    candidate, evidence = adapt_density(track, brief("lead"), {})
    assert candidate is track and evidence["reason"] == "insufficient_redundant_attacks"


async def test_arrangement_samples_selected_references_and_late_sections_with_partial_coverage():
    rows = [{"row_id": index, "musical_role": role} for index, role in enumerate(("chords", "bass", "drums", "melody"))]
    clips = [{"clip_id": f"{section}:{row}", "row_id": row, "kind": "midi", "start_beat": 16 * section,
              "length_beats": 16, "note_count": 2, "midi_notes": [note(60, 0, 3).model_dump(), note(64, 4).model_dump()]}
             for section in range(5) for row in range(4)]
    data = {"state_digest": "observed", "project": {**PROJECT, "key": "C major"}, "rows": rows,
            "clips": [*clips, {"kind": "audio"}]}

    class Reader:
        async def snapshot(self, _profile):
            return deepcopy(data)

        async def query(self, *_args):
            pytest.fail("Complete inline notes should satisfy the read-only request")

    result = await evaluate_project_midi(Reader(), {"scope": "arrangement"}, {"clip_ids": ["2:0"]})
    assert result["ok"] and result["project_revision"] == "observed"
    assert result["evaluated_parts"] == 8 and not result["whole_song_comprehensive"]
    assert result["unmeasured_clip_types"] == {"audio": 1}
    assert "2:0" in {part["clip_id"] for part in result["parts"]}
    assert all(part["constraints"]["provider_validated"] is False for part in result["parts"])
    assert {part["role"] for part in result["parts"]} == {"chords", "bass", "drums", "melody"}
    assert all(result["analysis_window_coverage"][index]["measured_clips"] for index in (0, 2, 4))
    assert all(window["eligible_clips"] == window["measured_clips"] + window["unmeasured_clips"]
               for window in result["analysis_window_coverage"])
    assert result["measured_transitions"] and result["motif_repeats"]
    selected_row = await evaluate_project_midi(Reader(), {"scope": "arrangement"}, {"row_ids": [1]})
    sampled_roles = [part["role"] for part in selected_row["parts"]]
    assert sampled_roles[:2] == ["bass", "bass"]
    assert set(sampled_roles) == {"chords", "bass", "drums", "melody"}


@pytest.mark.parametrize(("role", "events", "code", "beat"), [
    ("melody", [note(60 + index % 2, index) for index in range(8)], "narrow_contour", 12),
    ("melody", [note(pitch, index) for index, pitch in enumerate((60, 72, 75, 74, 72, 71))], "octave_leaps", 13),
    ("chords", [note(pitch, 2, 2) for pitch in (40, 43, 47)], "tight_low_voicing", 14),
])
async def test_project_findings_use_absolute_beats_and_label_musical_preferences(role, events, code, beat):
    class Reader:
        async def snapshot(self, _profile):
            return {
                "state_digest": "observed", "project": PROJECT, "rows": [{"row_id": 7, "musical_role": role}],
                "clips": [{"clip_id": "source", "row_id": 7, "start_beat": 12, "length_beats": 8,
                           "kind": "midi", "note_count": len(events), "midi_notes": [event.model_dump() for event in events]}],
            }

    result = await evaluate_project_midi(Reader(), {"scope": "clip", "clip_id": "source"}, None)
    match = next(finding for finding in result["parts"][0]["findings"] if finding["code"] == code)
    assert (match["clip_id"], match["row_id"], match["beats"]) == ("source", 7, [beat])
    assert match["confidence"] == "heuristic" and match["severity"] == "preference"
    assert match["coverage"] == {"scope": "full_clip", "range_beats": [12, 20]}
    assert match["evidence"] and match["correction"]
