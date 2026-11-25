"""Load genre profiles and the curated action-example bank.

    python -m ai_agent.knowledge.ingest --check
    python -m ai_agent.knowledge.ingest

`--check` never touches the database. It confirms the skill modules, the six
genre profiles, and that every curated command name is in the catalog.
"""
from __future__ import annotations

import argparse
import json
import sys

from sqlalchemy import bindparam, create_engine, text

from ..docs.embed import LEXICAL, embed_text
from ..skills.loader import SkillContext, load_skills, select
from .examples import curated_examples
from .genres import GENRES
from .preferences import MIX_PROFILES

_AGENTS = frozenset({"shared", "conversation", "quick_action", "goal", "composer"})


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
    conversation = {module.path for module in select("conversation", SkillContext(agent="conversation", platform="macos", language="en"))}
    if "conversation/howto" not in conversation or "shared/v3_rules" not in conversation:
        problems.append("conversation selection dropped howto or the pinned rules")
    quick = {module.path for module in select("quick_action", SkillContext(agent="quick_action"))}
    if "quick_action/mixer" not in quick or "quick_action/confirmation" not in quick:
        problems.append("quick action selection dropped mixer or confirmation")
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
    from ..contracts import get_contracts

    known = set(get_contracts().commands)
    examples = curated_examples()
    if not examples:
        problems.append("curated action examples are empty")
    for example in examples:
        if not example.request.strip() or not example.commands:
            problems.append(f"empty example {example.example_id}")
        for command in example.commands:
            if command.get("name") not in known:
                problems.append(f"example {example.example_id} uses unknown command {command.get('name')}")
    return problems


def write_knowledge(*, model: str) -> tuple[int, int]:
    from ..docs.ingest import sync_url

    examples = curated_examples()
    engine = create_engine(sync_url())
    drop_examples = text(
        "DELETE FROM action_examples WHERE source = 'curated' AND embedding_model = :model AND id NOT IN :ids"
    ).bindparams(bindparam("ids", expanding=True))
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
        for example in examples:
            conn.execute(text(
                """
                INSERT INTO action_examples
                    (id, request, snapshot_summary, commands, embedding, embedding_model, source)
                VALUES
                    (:id, :request, :summary, CAST(:commands AS json), CAST(:embedding AS vector), :model, :source)
                ON CONFLICT (id) DO UPDATE SET
                    request = EXCLUDED.request,
                    snapshot_summary = EXCLUDED.snapshot_summary,
                    commands = EXCLUDED.commands,
                    embedding = EXCLUDED.embedding,
                    embedding_model = EXCLUDED.embedding_model
                """
            ), {
                "id": example.example_id,
                "request": example.request,
                "summary": example.snapshot_summary,
                "commands": json.dumps(example.commands),
                "embedding": _literal(embed_text(example.request, model)),
                "model": model,
                "source": example.source,
            })
        if examples:
            conn.execute(drop_examples, {"model": model, "ids": [example.example_id for example in examples]})
    return len(GENRES), len(examples)


def _literal(vector: list[float]) -> str:
    return "[" + ",".join(f"{v:.6f}" for v in vector) + "]"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Index genre profiles and curated Quick Action examples")
    parser.add_argument("--check", action="store_true", help="validate skills and seeds and do not write")
    parser.add_argument("--embed", choices=("lexical", "provider"), default="lexical")
    args = parser.parse_args(argv)
    problems = check_knowledge()
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    if args.check:
        print(f"ok knowledge ({len(load_skills())} skills, {len(GENRES)} genres, {len(curated_examples())} examples)")
        return 0
    model = LEXICAL if args.embed == "lexical" else _provider_model()
    genres, examples = write_knowledge(model=model)
    print(f"indexed {genres} genre profiles and {examples} action examples with {model}")
    print(f"set EXAMPLE_EMBEDDING_MODEL={model} so search uses the same vectors")
    return 0


def _provider_model() -> str:
    from ..llm.registry import RegistryError, get_registry

    registry = get_registry()
    for ref in registry.embeddings:
        if ref.split(":", 1)[0] in registry.available:
            return ref
    raise RegistryError("no embedding provider is configured; rerun with --embed lexical")


if __name__ == "__main__":
    raise SystemExit(main())
