"""Few-shot Quick Action bank (PLAN.md §3.11).

Curated rows come from the same gold plans the eval set uses. Accepted runs can
be added later with source `accepted_run`. Retrieval is lexical unless the
stored embedding_model says otherwise. Ids in an example are not ids for the
live project.
"""
from __future__ import annotations

import json
import uuid
from dataclasses import dataclass
from typing import Any, Protocol

from sqlalchemy import text

from ..docs.embed import embed_text
from ..observability.logging import get_logger

log = get_logger("knowledge")

_NAMESPACE = uuid.UUID("6ba7b811-9dad-11d1-80b4-00c04fd430c8")  # NAMESPACE_URL, stable across processes
DEMO_SUMMARY = "Demo project: tempo 90, rows Drums, Bass, Keys, Vocal."
CONTRACT_SUMMARY = "Contract project: audio row 1, MIDI row 2 on mixroom.pluck, one note at pitch 60."


@dataclass(frozen=True)
class Example:
    request: str
    commands: list[dict[str, Any]]
    snapshot_summary: str
    source: str
    score: float = 0.0
    example_id: str = ""


class ExampleStore(Protocol):
    async def search(self, query: str, *, limit: int = 5) -> list[Example]: ...


class MemoryExampleStore:
    def __init__(self, examples: list[Example], model: str = "lexical-v1"):
        self.examples = examples
        self.model = model
        self._vectors = [embed_text(example.request, model) for example in examples]

    async def search(self, query: str, *, limit: int = 5) -> list[Example]:
        query_vec = embed_text(query, self.model)
        scored = []
        for example, vec in zip(self.examples, self._vectors, strict=True):
            score = sum(a * b for a, b in zip(query_vec, vec, strict=True))
            scored.append(Example(example.request, example.commands, example.snapshot_summary, example.source, score, example.example_id))
        scored.sort(key=lambda item: item.score, reverse=True)
        return [item for item in scored if item.score > 0][:limit]


class PostgresExampleStore:
    def __init__(self, model: str | None = None):
        if model is None:
            from ..config import get_settings

            model = get_settings().example_embedding_model
        self.model = model

    async def search(self, query: str, *, limit: int = 5) -> list[Example]:
        try:
            return await self._search(query, limit=limit)
        except Exception as e:
            log.warning("examples.search_failed", error=str(e))
            return []

    async def _search(self, query: str, *, limit: int) -> list[Example]:
        from ..storage import db as database

        literal = "[" + ",".join(f"{v:.6f}" for v in embed_text(query, self.model)) + "]"
        sql = text(
            """
            SELECT id, request, snapshot_summary, commands, source,
                   1 - (embedding <=> CAST(:q AS vector)) AS score
            FROM action_examples
            WHERE embedding_model = :model
            ORDER BY embedding <=> CAST(:q AS vector)
            LIMIT :limit
            """
        )
        async with database.session() as s:
            rows = (await s.execute(sql, {"q": literal, "model": self.model, "limit": limit})).mappings().all()
        hits: list[Example] = []
        for row in rows:
            commands = row["commands"]
            if isinstance(commands, str):
                commands = json.loads(commands)
            hits.append(Example(
                str(row["request"]), list(commands or []), str(row["snapshot_summary"] or ""),
                str(row["source"]), float(row["score"]), str(row["id"]),
            ))
        return [hit for hit in hits if hit.score > 0]


def curated_examples() -> list[Example]:
    """Gold plans with a non-empty batch, plus the one accepted state-contract rewrite."""
    from ..evals.quick_action.cases import contract_cases, utterance_cases

    rows: list[Example] = []
    for case in utterance_cases():
        commands = list(case.get("reference") or [])
        if not commands:
            continue
        rows.append(_example(case["id"], case["utterance"], commands, DEMO_SUMMARY))
    for case in contract_cases():
        if not case.get("accepted"):
            continue
        rows.append(_example(
            case["id"],
            "Change the instrument to a warm pad and keep the existing note inside that instrument's range.",
            list(case["commands"]),
            CONTRACT_SUMMARY,
        ))
    return rows


def _example(case_id: str, request: str, commands: list[dict[str, Any]], summary: str) -> Example:
    example_id = str(uuid.uuid5(_NAMESPACE, f"mixroom.ai_agent:action_example:{case_id}"))
    return Example(request=request, commands=commands, snapshot_summary=summary, source="curated", example_id=example_id)
