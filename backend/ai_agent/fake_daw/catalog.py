"""Static catalogs for the fake device: a representative subset of Mixroom's
36 built-in + 21 SFZ instruments, the 17 built-in effects, and a small sample
library. Shapes match AiV3CoreContextBuilder / the capability manifest schema.
"""
from __future__ import annotations

DRUM_NOTE_NAMES = {
    "36": "kick", "38": "snare", "42": "hat_closed", "46": "hat_open", "39": "clap", "37": "rim",
    "45": "tom_lo", "47": "tom_mid", "50": "tom_hi", "49": "crash", "51": "ride", "54": "perc1", "56": "perc2",
}

INSTRUMENTS: list[dict] = [
    {"instrument_id": "mixroom.analog_poly", "name": "Analog Poly", "kind": "builtin", "categories": ["synth", "pad", "chords"], "playable_pitch_ranges": [[24, 108]]},
    {"instrument_id": "mixroom.warm_pad", "name": "Warm Pad", "kind": "builtin", "categories": ["pad"], "playable_pitch_ranges": [[36, 96]]},
    {"instrument_id": "mixroom.pluck", "name": "Bright Pluck", "kind": "builtin", "categories": ["lead", "arp", "pluck"], "playable_pitch_ranges": [[36, 108]]},
    {"instrument_id": "mixroom.sub_bass", "name": "Sub Bass", "kind": "builtin", "categories": ["bass"], "playable_pitch_ranges": [[24, 60]]},
    {"instrument_id": "mixroom.bass_808", "name": "808 Bass", "kind": "builtin", "categories": ["bass", "808"], "playable_pitch_ranges": [[24, 64]]},
    {"instrument_id": "mixroom.ep_keys", "name": "Electric Piano", "kind": "builtin", "categories": ["keys", "chords"], "playable_pitch_ranges": [[28, 103]]},
    {"instrument_id": "mixroom.drum_kit_808", "name": "808 Drum Kit", "kind": "builtin", "categories": ["drums", "kit"], "playable_pitch_ranges": [[36, 56]], "note_names": DRUM_NOTE_NAMES},
    {"instrument_id": "mixroom.drum_kit_acoustic", "name": "Acoustic Kit", "kind": "builtin", "categories": ["drums", "kit"], "playable_pitch_ranges": [[36, 56]], "note_names": DRUM_NOTE_NAMES},
    {"instrument_id": "mixroom.drum_kit_lofi", "name": "Lo-fi Kit", "kind": "builtin", "categories": ["drums", "kit", "lofi"], "playable_pitch_ranges": [[36, 56]], "note_names": DRUM_NOTE_NAMES},
    {"instrument_id": "mixroom.sampler", "name": "Sampler", "kind": "builtin", "categories": ["sampler"], "playable_pitch_ranges": [[0, 127]]},
    {"instrument_id": "sfz.vsco_strings", "name": "VSCO Strings", "kind": "sfz", "categories": ["strings", "pad", "cinematic"], "playable_pitch_ranges": [[36, 96]]},
    {"instrument_id": "sfz.vsco_piano", "name": "VSCO Piano", "kind": "sfz", "categories": ["keys", "piano", "chords"], "playable_pitch_ranges": [[21, 108]]},
    {"instrument_id": "sfz.freepats_brass", "name": "FreePats Brass", "kind": "sfz", "categories": ["brass"], "playable_pitch_ranges": [[40, 84]]},
    {"instrument_id": "sfz.tr808", "name": "TR-808", "kind": "sfz", "categories": ["drums", "kit", "808"], "playable_pitch_ranges": [[36, 56]], "note_names": DRUM_NOTE_NAMES},
]

EFFECTS: list[dict] = [
    {"effect_id": eid, "name": name, "parameters": [{"parameter_id": p, "range": [0, 1]} for p in params]}
    for eid, name, params in [
        ("mixroom.eq", "EQ", ["low_gain", "low_mid_gain", "high_mid_gain", "high_gain", "low_cut", "high_cut"]),
        ("mixroom.compressor", "Compressor", ["threshold", "ratio", "attack", "release", "makeup"]),
        ("mixroom.reverb", "Reverb", ["mix", "size", "damping", "pre_delay"]),
        ("mixroom.delay", "Delay", ["mix", "time", "feedback", "tone"]),
        ("mixroom.limiter", "Limiter", ["ceiling", "release"]),
        ("mixroom.clipper", "Clipper", ["drive", "ceiling"]),
        ("mixroom.deesser", "De-esser", ["threshold", "frequency"]),
        ("mixroom.distortion", "Distortion", ["drive", "tone", "mix"]),
        ("mixroom.chorus", "Chorus", ["mix", "rate", "depth"]),
        ("mixroom.phone_cleanup", "Phone Mic Cleanup", ["amount"]),
    ]
]

LIBRARY: list[dict] = [
    {"asset_id": "sample:kick808", "name": "808 Kick Punchy", "role": "drums", "sub_role": "kick", "bpm": None, "length_beats": 0.5, "tags": ["808", "punchy", "one_shot"]},
    {"asset_id": "sample:snare_lofi", "name": "Lo-fi Snare", "role": "drums", "sub_role": "snare", "bpm": None, "length_beats": 0.5, "tags": ["lofi", "dusty", "one_shot"]},
    {"asset_id": "sample:hat_tight", "name": "Tight Hat", "role": "drums", "sub_role": "hat", "bpm": None, "length_beats": 0.25, "tags": ["tight", "one_shot"]},
    {"asset_id": "sample:loop_lofi_85", "name": "Lo-fi Drum Loop 85", "role": "drums", "sub_role": "loop", "bpm": 85, "length_beats": 8, "tags": ["lofi", "loop", "swing"]},
    {"asset_id": "sample:loop_trap_140", "name": "Trap Drum Loop 140", "role": "drums", "sub_role": "loop", "bpm": 140, "length_beats": 8, "tags": ["trap", "loop", "hihat_rolls"]},
    {"asset_id": "sample:vinyl_crackle", "name": "Vinyl Crackle", "role": "fx", "sub_role": "texture", "bpm": None, "length_beats": 16, "tags": ["lofi", "texture", "noise"]},
    {"asset_id": "sample:riser_4bar", "name": "Riser 4 bars", "role": "fx", "sub_role": "riser", "bpm": 128, "length_beats": 16, "tags": ["riser", "transition", "edm"]},
    {"asset_id": "sample:vox_chop_am", "name": "Vocal Chop Am", "role": "vocals", "sub_role": "chop", "bpm": 120, "length_beats": 4, "tags": ["vocal", "chop", "a_minor"]},
]


def instrument(instrument_id: str) -> dict | None:
    return next((i for i in INSTRUMENTS if i["instrument_id"] == instrument_id), None)


def effect(effect_id: str) -> dict | None:
    return next((e for e in EFFECTS if e["effect_id"] == effect_id), None)


def asset(asset_id: str) -> dict | None:
    return next((a for a in LIBRARY if a["asset_id"] == asset_id), None)
