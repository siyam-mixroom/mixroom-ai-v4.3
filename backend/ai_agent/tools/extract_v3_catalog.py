#!/usr/bin/env python3
"""Generate contracts/command_catalog.json from the V3 contract assets.

The V4 command catalog is the V3 vocabulary (55 typed commands with strict
argument schemas, owned by backend/llm_proxy/src/common/v3_contract_assets/)
plus a small set of new commands defined in contracts/new_commands.json.

Run from the repo root or this directory:

    python backend/ai_agent/tools/extract_v3_catalog.py

Re-run whenever the V3 assets or new_commands.json change. The output is
committed so the backend and the Flutter client can read a single file.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
AI_AGENT_DIR = HERE.parent
REPO_ROOT = AI_AGENT_DIR.parent.parent
V3_ASSETS = REPO_ROOT / "backend/llm_proxy/src/common/v3_contract_assets"
CAPABILITIES_YAML = REPO_ROOT / "tool/ai_v3_eval/v3_capabilities.yaml"
NEW_COMMANDS = AI_AGENT_DIR / "contracts/new_commands.json"
DESCRIPTIONS = AI_AGENT_DIR / "contracts/command_descriptions.json"
OUTPUT = AI_AGENT_DIR / "contracts/command_catalog.json"

# Commands that delete or overwrite user material. The client asks for
# confirmation before a batch containing any of these (PLAN.md §3.5 Mode 2).
DESTRUCTIVE = {
    "row.delete",
    "clip.delete",
    "midi.replace_notes",
    "sample.replace",
    "automation.clear",
    "effect.remove",
    "project.export",  # may overwrite an existing file
}

# Commands that run as staged jobs with progress instead of inside the
# atomic transaction (ADR 0002 §9 "External and asynchronous work").
STAGED_JOBS = {
    "clip.separate_stems",
    "clip.convert_to_midi",
    "project.export",
}

# Commands that do not change project state.
NON_MUTATING_PREFIXES = ("transport.", "row.select")

# Commands whose output creates a resource later commands can reference.
OUTPUT_PORTS = {
    "row.create": "row",
    "group.create": "group",
    "midi.create_clip": "midi_clip",
    "clip.duplicate_to": "clip",
    "clip.split_at": "clips",
    "clip.separate_stems": "clips",
    "clip.convert_to_midi": "midi_clip",
    "sample.place": "clip",
}


def load_v3_commands() -> list[dict]:
    tool = json.loads((V3_ASSETS / "v3_submit_plan_tool.json").read_text())
    items = tool["parameters"]["properties"]["commands"]["items"]["anyOf"]
    commands = []
    for item in items:
        name = item["properties"]["type"]["enum"][0]
        args = item["properties"]["arguments"]
        commands.append({"name": name, "params": args, "source": "v3"})
    return commands


def load_family_map() -> dict[str, dict]:
    """Map command name -> {family, status, disposition} from the capability inventory."""
    try:
        import yaml  # type: ignore
    except ImportError:
        print("PyYAML not installed; family metadata omitted", file=sys.stderr)
        return {}
    data = yaml.safe_load(CAPABILITIES_YAML.read_text())
    op_index: dict[str, dict] = {}
    for fam in data.get("direct_action_families", []):
        for op in fam.get("operations", []) or []:
            op_id = op.get("id") if isinstance(op, dict) else None
            if op_id:
                op_index[op_id] = {
                    "family": fam.get("family"),
                    "status": op.get("status"),
                    "disposition": (op.get("v3") or {}).get("disposition"),
                }
    result: dict[str, dict] = {}
    for entry in data.get("v3_prototype_commands", []):
        maps_to = entry.get("maps_to")
        targets = maps_to if isinstance(maps_to, list) else [maps_to]
        meta = {"maps_to": targets, "family": None, "statuses": []}
        for t in targets:
            info = op_index.get(t)
            if info:
                meta["family"] = meta["family"] or info["family"]
                if info["status"]:
                    meta["statuses"].append(info["status"])
        result[entry["command"]] = meta
    return result


def classify(name: str) -> dict:
    mutating = not name.startswith(NON_MUTATING_PREFIXES)
    return {
        "destructive": name in DESTRUCTIVE,
        "mutating": mutating,
        "execution": "staged_job" if name in STAGED_JOBS else ("transactional" if mutating else "immediate"),
        "output": OUTPUT_PORTS.get(name),
    }


def main() -> int:
    commands = load_v3_commands()
    families = load_family_map()
    descriptions = json.loads(DESCRIPTIONS.read_text())["descriptions"] if DESCRIPTIONS.exists() else {}
    new_commands = json.loads(NEW_COMMANDS.read_text())["commands"] if NEW_COMMANDS.exists() else []
    for cmd in new_commands:
        cmd.setdefault("source", "v4")
    all_commands = commands + new_commands

    catalog = []
    seen = set()
    for cmd in all_commands:
        name = cmd["name"]
        if name in seen:
            raise SystemExit(f"duplicate command {name}")
        seen.add(name)
        entry = {
            "name": name,
            "domain": name.split(".", 1)[0],
            "description": cmd.get("description") or descriptions.get(name) or cmd["params"].get("description") or "",
            "params": cmd["params"],
            "source": cmd["source"],
            **classify(name),
        }
        fam = families.get(name)
        if fam:
            entry["family"] = fam["family"]
            entry["v1_statuses"] = sorted(set(fam["statuses"]))
        if cmd.get("destructive") is not None and cmd["source"] == "v4":
            entry["destructive"] = cmd["destructive"]
        if cmd.get("execution") and cmd["source"] == "v4":
            entry["execution"] = cmd["execution"]
        catalog.append(entry)

    missing = [c["name"] for c in catalog if not c["description"]]
    if missing:
        raise SystemExit(f"commands without description: {missing}")

    catalog.sort(key=lambda c: (c["domain"], c["name"]))
    out = {
        "schema_version": "ai_v4_command_catalog_1",
        "generated_by": "backend/ai_agent/tools/extract_v3_catalog.py",
        "v3_plan_schema_version": json.loads((V3_ASSETS / "v3_contract_metadata.json").read_text()).get("plan_schema_version"),
        "command_count": len(catalog),
        "commands": catalog,
    }
    OUTPUT.write_text(json.dumps(out, indent=2) + "\n")
    print(f"wrote {OUTPUT.relative_to(REPO_ROOT)} with {len(catalog)} commands "
          f"({len(commands)} from V3, {len(new_commands)} new)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
