#!/usr/bin/env python3
"""Validate the contract files and a few sample instances.

Works with jsonschema >= 3.2 (Draft 7 validator; the schemas avoid 2020-12-only
keywords so this stays true). Run: python backend/ai_agent/tools/check_contracts.py
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

from jsonschema import Draft7Validator, RefResolver

CONTRACTS = Path(__file__).resolve().parent.parent / "contracts"


def load_schemas() -> tuple[dict, dict]:
    schemas, store = {}, {}
    for path in sorted(CONTRACTS.glob("*.schema.json")):
        schema = json.loads(path.read_text())
        Draft7Validator.check_schema(schema)
        schemas[path.name] = schema
        store[schema["$id"]] = schema
        store[path.name] = schema
    return schemas, store


def validator_for(schemas: dict, store: dict, file: str, defn: str | None = None) -> Draft7Validator:
    schema = schemas[file]
    resolver = RefResolver(base_uri=schema["$id"], referrer=schema, store=store)
    if defn:
        return Draft7Validator({"$ref": f"{schema['$id']}#/$defs/{defn}"}, resolver=resolver)
    return Draft7Validator(schema, resolver=resolver)


SAMPLES = {
    ("composition.schema.json", "CompositionBrief"): {
        "brief_id": "b1", "project_digest": "d",
        "project": {"key": "A", "scale": "minor", "meter": {"numerator": 4, "denominator": 4}, "tempo_bpm": 90},
        "target": {"destination": {"new_row": {"name": "Pad", "instrument_hint": "warm pad"}}, "start_beat": 0, "length_bars": 8},
        "role": "pad", "style_tags": ["lofi"], "mood_tags": ["chill"], "energy": 0.3, "density": "low", "user_text": "soft pad",
    },
    ("composition.schema.json", "CompositionSpec"): {
        "spec_id": "s1", "brief_id": "b1", "role": "pad",
        "instrument": {"instrument_id": "mixroom.pad", "reason": "warm"},
        "notation": {"kind": "chords", "chords": {"harmony": {"harmonic_rhythm_beats": 8, "progression": [{"chord": "Am"}, {"chord": "F"}, {"chord": "C"}, {"chord": "G"}]}, "voicing": "pad", "rhythm": "x---------------"}},
        "performance": {"velocity": "soft", "humanize": 0.3}, "summary": "Soft Am F C G pad",
    },
    ("song_plan.schema.json", "SongPlan"): {
        "plan_id": "p", "kind": "song", "title": "Lofi",
        "project": {"key": "A", "scale": "minor", "meter": {"numerator": 4, "denominator": 4}, "tempo_bpm": 85, "length_bars": 32},
        "sections": [{"name": "A", "function": "loop", "start_bar": 1, "length_bars": 8, "energy": 0.4, "parts": [{"role": "drums", "row_name": "Drums"}]}],
        "mix": {"profile": "warm_spacious", "targets": {"integrated_lufs": -14}}, "summary": "x", "feasibility": {"ok": True, "notes": []},
    },
}

FRAME_SAMPLES = [
    {"type": "ping", "v": 1, "t": 1},
    {"type": "command.exec_batch", "v": 1, "batch_id": "b", "run_id": "r", "transaction_id": "t",
     "commands": [{"command_id": "c1", "name": "project.set_tempo", "args": {"bpm": 120}}], "requires_confirmation": False},
    {"type": "hello", "v": 1, "access_token": "x", "project_id": "p", "locale": "en",
     "capability_manifest": {"schema_version": "ai_v4_capability_manifest_1", "app_version": "1.4.4+10", "platform": "macos",
                             "commands": ["row.create"], "queries": ["project.snapshot"], "instruments": [], "effects": [],
                             "limits": {"max_rows": 64, "max_notes_per_command": 256, "max_commands_per_batch": 16}}},
]

FRAME_SAMPLES.extend([
    {**FRAME_SAMPLES[2], "replay": True, "resume": {"run_id": "r", "last_applied_command_id": None, "cursor": "100-1"}},
    {**FRAME_SAMPLES[1], "project_id": "p", "cursor": "100-2"},
    {"type": "command.result", "v": 1, "batch_id": "b", "run_id": "r", "project_id": "p", "ok": True,
     "state_digest": "revision", "receipts": [{"command_id": "c1", "ok": True}]},
    {"type": "user.choice", "v": 1, "run_id": "r", "project_id": "p", "question_id": "q",
     "answer": {"kind": "approval", "approved": True}},
    {"type": "user.steer", "v": 1, "run_id": "r", "project_id": "p", "steering_id": "s", "text": "Adjust the chorus."},
    {"type": "steering.ack", "v": 1, "run_id": "r", "project_id": "p", "steering_id": "s", "accepted": True},
])



def main() -> int:
    schemas, store = load_schemas()
    failures = 0

    catalog = json.loads((CONTRACTS / "command_catalog.json").read_text())
    names = set()
    for cmd in catalog["commands"]:
        Draft7Validator.check_schema(cmd["params"])
        if "internal_destination" in cmd:
            Draft7Validator.check_schema(cmd["internal_destination"])
        if not cmd["description"]:
            print(f"FAIL {cmd['name']}: missing description")
            failures += 1
        names.add(cmd["name"])
    if len(names) != catalog["command_count"]:
        print("FAIL catalog count mismatch")
        failures += 1
    print(f"ok command_catalog.json ({len(names)} commands)")

    queries = json.loads((CONTRACTS / "queries.json").read_text())
    for q in queries["queries"]:
        Draft7Validator.check_schema(q["params"])
    print(f"ok queries.json ({len(queries['queries'])} queries)")

    for (file, defn), sample in SAMPLES.items():
        errors = [e.message for e in validator_for(schemas, store, file, defn).iter_errors(sample)]
        if errors:
            print(f"FAIL {file}#{defn}: {errors[:2]}")
            failures += 1
        else:
            print(f"ok {file}#{defn} sample")

    frames = validator_for(schemas, store, "ws_frames.schema.json")
    for sample in FRAME_SAMPLES:
        errors = [e.message for e in frames.iter_errors(sample)]
        if errors:
            print(f"FAIL frame {sample['type']}: {errors[:1]}")
            failures += 1
        else:
            print(f"ok frame {sample['type']}")
    if not list(frames.iter_errors({"type": "hello", "v": 1})):
        print("FAIL frames: incomplete hello accepted")
        failures += 1

    print("contracts OK" if not failures else f"{failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
