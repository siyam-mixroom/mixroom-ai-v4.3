"""Load genre profiles.

    python -m ai_agent.knowledge.ingest --check
    python -m ai_agent.knowledge.ingest

`--check` never touches the database. It confirms the skill modules and the six
genre profiles. Writing also clears the retired curated action examples.
"""
from __future__ import annotations

import argparse
import json
import re
import sys

from sqlalchemy import bindparam, create_engine, text

from ..skills.loader import SkillContext, load_skills, select
from .genres import GENRES
from .preferences import MIX_PROFILES

_AGENTS = frozenset({"shared", "agent", "goal", "composer"})
_DOTTED = re.compile(r"(?<![\w.])[a-z]+\.[a-z_]+(?![\w.])")


def check_knowledge() -> list[str]:
    problems: list[str] = []
    modules = load_skills()
    paths = {module.path for module in modules}
    for required in ("shared/v3_rules", "shared/language"):
        if required not in paths:
            problems.append(f"missing skill {required}")
    for module in modules:
        if module.agent not in _AGENTS:
            problems.append(f"{module.path} has agent {module.agent!r}")
        if not module.body.strip():
            problems.append(f"{module.path} is empty")
    from ..contracts import get_contracts

    contracts = get_contracts()
    dotted = set(contracts.commands) | set(contracts.queries)
    for module in modules:
        named = sorted(name for name in _DOTTED.findall(module.body) if name in dotted)
        if named:
            problems.append(f"{module.path} names {', '.join(named)}; use the agent tool names")
    agent = {module.path for module in select("agent", SkillContext(agent="agent", platform="macos", language="en"))}
    for required in ("agent/parts", "agent/mixing", "agent/help", "shared/v3_rules"):
        if required not in agent:
            problems.append(f"agent selection dropped {required}")
    lofi = {module.path for module in select("goal", SkillContext(agent="goal", genre="lofi"))}
    if "goal/arrangement/lofi" not in lofi or "goal/arrangement/house" in lofi:
        problems.append("lofi goal selection did not keep the lofi arrangement only")
    if not (5 <= len(GENRES) <= 6):
        problems.append(f"expected 5 or 6 genre profiles, found {len(GENRES)}")
    names = [row["genre"] for row in GENRES]
    if len(names) != len(set(names)):
        problems.append("duplicate genre names")
    for row in GENRES:
        if row["tempo_min"] >= row["tempo_max"]:
            problems.append(f"{row['genre']} tempo range is empty")
        profile = (row["mix_targets"] or {}).get("mix_profile")
        if profile not in MIX_PROFILES:
            problems.append(f"{row['genre']} mix profile {profile!r} is not a One-Button Mix id")
        if f"goal/arrangement/{row['genre']}" not in paths:
            problems.append(f"no arrangement skill for {row['genre']}")
    return problems


def write_knowledge() -> int:
    from ..docs.ingest import sync_url

    engine = create_engine(sync_url())
    drop_genres = text("DELETE FROM genre_profiles WHERE genre NOT IN :ids").bindparams(bindparam("ids", expanding=True))
    with engine.begin() as conn:
        for row in GENRES:
            conn.execute(text(
                """
                INSERT INTO genre_profiles
                    (genre, structure_templates, tempo_min, tempo_max, instrumentation, mix_targets, created_at, updated_at)
                VALUES
                    (:genre, CAST(:structure AS json), :tempo_min, :tempo_max, CAST(:instrumentation AS json), CAST(:mix AS json), NOW(), NOW())
                ON CONFLICT (genre) DO UPDATE SET
                    structure_templates = EXCLUDED.structure_templates,
                    tempo_min = EXCLUDED.tempo_min,
                    tempo_max = EXCLUDED.tempo_max,
                    instrumentation = EXCLUDED.instrumentation,
                    mix_targets = EXCLUDED.mix_targets,
                    updated_at = NOW()
                """
            ), {
                "genre": row["genre"],
                "structure": json.dumps(row["structure_templates"]),
                "tempo_min": row["tempo_min"],
                "tempo_max": row["tempo_max"],
                "instrumentation": json.dumps(row["instrumentation"]),
                "mix": json.dumps(row["mix_targets"]),
            })
        conn.execute(drop_genres, {"ids": [row["genre"] for row in GENRES]})
        conn.execute(text("DELETE FROM action_examples WHERE source = 'curated'"))
    return len(GENRES)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Index genre profiles")
    parser.add_argument("--check", action="store_true", help="validate skills and seeds and do not write")
    args = parser.parse_args(argv)
    problems = check_knowledge()
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    if args.check:
        print(f"ok knowledge ({len(load_skills())} skills, {len(GENRES)} genres)")
        return 0
    genres = write_knowledge()
    print(f"indexed {genres} genre profiles")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
