"""Search the pattern library and prove a row is safe to store.

Postgres is the stored copy after ingest. If it is empty or unreachable, search
falls back to the curated set in this process. A failure returns no hits rather
than failing the compose.
"""
from __future__ import annotations

import json
from dataclasses import replace
from typing import Any

from sqlalchemy import bindparam, text
from sqlalchemy.ext.asyncio import create_async_engine
from sqlalchemy.pool import NullPool

from ..config import get_settings
from ..docs.embed import LEXICAL, embed_text
from ..knowledge.genres import GENRES
from ..observability.logging import get_logger
from .brief import ROLES
from .library import LICENSES, Pattern, curated_patterns, embed_source
from .validate import validate

log = get_logger("composer")

_GENRES = frozenset(row["genre"] for row in GENRES)
_KIND = {
    "drums": "drums",
    "bass": "line",
    "melody": "line",
    "lead": "line",
    "chords": "chords",
    "pad": "chords",
    "arp": "arp",
}
_INSTRUMENT = {
    "drums": "mixroom.drum_kit_lofi",
    "bass": "mixroom.sub_bass",
    "chords": "mixroom.ep_keys",
    "pad": "mixroom.warm_pad",
    "melody": "mixroom.pluck",
    "lead": "mixroom.pluck",
    "arp": "mixroom.pluck",
}
_DENOMINATORS = frozenset({1, 2, 4, 8, 16})
_warned = False


def genre_of(tags: list[Any]) -> str | None:
    """Same aliases the composer prompt uses for style tags."""
    for tag in tags:
        raw = str(tag).lower().strip()
        cleaned = raw.replace("-", "_").replace(" ", "_")
        if raw in {"r&b", "rnb", "r and b"} or cleaned in {"r_and_b", "rnb"}:
            return "rnb"
        if cleaned in {"hiphop", "hip_hop"}:
            return "hip_hop"
        if cleaned in {"lo_fi", "lofi"}:
            return "lofi"
        if cleaned in _GENRES:
            return cleaned
    return None


class MemoryPatternStore:
    def __init__(self, patterns: list[Pattern] | tuple[Pattern, ...] | None = None, model: str = LEXICAL):
        self.model = model
        self.rows = list(curated_patterns() if patterns is None else patterns)
        self._vectors = {row.pattern_id: embed_text(embed_source(row), model) for row in self.rows}

    async def search(self, brief: dict[str, Any], *, limit: int = 5) -> list[Pattern]:
        return _rank(self.rows, brief, vectors=self._vectors, model=self.model, limit=limit)


class PostgresPatternStore:
    """Lexical (or stored) vectors. Connection trouble returns an empty list."""

    def __init__(self, model: str | None = None):
        self.model = model or get_settings().pattern_embedding_model

    async def search(self, brief: dict[str, Any], *, limit: int = 5) -> list[Pattern]:
        try:
            return await self._search(brief, limit=limit)
        except Exception as exc:
            _warn(exc)
            return []

    async def _search(self, brief: dict[str, Any], *, limit: int) -> list[Pattern]:
        roles = sorted(_roles(str(brief.get("role") or "")))
        if not roles:
            return []
        query = _query(brief)
        literal = "[" + ",".join(f"{value:.6f}" for value in embed_text(query, self.model)) + "]"
        sql = text(
            """
            SELECT id, role, genres, tempo_min, tempo_max, meter_numerator, meter_denominator,
                   energy, notation, description, license, source,
                   1 - (embedding <=> CAST(:q AS vector)) AS score
            FROM patterns
            WHERE embedding_model = :model AND role = ANY(string_to_array(:roles, ','))
            ORDER BY embedding <=> CAST(:q AS vector)
            LIMIT :limit
            """
        )
        engine = create_async_engine(
            get_settings().database_url,
            poolclass=NullPool,
            connect_args={"timeout": 0.4, "command_timeout": 2},
        )
        try:
            async with engine.connect() as conn:
                found = (await conn.execute(sql, {
                    "q": literal, "model": self.model, "roles": ",".join(roles), "limit": max(limit * 8, 40),
                })).mappings().all()
        finally:
            await engine.dispose()
        rows = []
        vectors: dict[str, list[float]] = {}
        for record in found:
            row = _from_record(record)
            rows.append(row)
            vectors[row.pattern_id] = embed_text(embed_source(row), self.model)
        lexical = embed_text(query, self.model)
        return _rank(rows, brief, vectors=vectors, model=self.model, limit=limit, query_vector=lexical)


async def retrieve_patterns(brief: dict[str, Any], *, store: Any | None = None, limit: int = 5) -> list[Pattern]:
    if store is not None:
        return await store.search(brief, limit=limit)
    stored = await PostgresPatternStore().search(brief, limit=limit)
    if stored:
        return stored
    return await MemoryPatternStore().search(brief, limit=limit)


def check_patterns(rows: list[Pattern] | tuple[Pattern, ...] | None = None) -> list[str]:
    """Problems that should stop ingest. The curated call also checks coverage."""
    owned = rows is None
    patterns = list(curated_patterns() if owned else rows)
    problems: list[str] = []
    if owned:
        problems.extend(_coverage(patterns))
    seen: set[str] = set()
    slugs: set[str] = set()
    manifest = _manifest()
    for pattern in patterns:
        label = pattern.slug or pattern.pattern_id
        if pattern.pattern_id in seen:
            problems.append(f"{label}: duplicate id")
        seen.add(pattern.pattern_id)
        if pattern.slug in slugs:
            problems.append(f"{label}: duplicate slug")
        slugs.add(pattern.slug)
        problems.extend(_row_problems(pattern, manifest))
    return problems


def _coverage(patterns: list[Pattern]) -> list[str]:
    problems = []
    if not patterns:
        return ["the pattern library is empty"]
    for genre in sorted(_GENRES):
        if not any(pattern.role == "drums" and genre in pattern.genres for pattern in patterns):
            problems.append(f"{genre} has no drum pattern")
    for role in ("drums", "bass", "chords", "melody"):
        if not any(pattern.role == role for pattern in patterns):
            problems.append(f"no {role} pattern")
    return problems


def _row_problems(pattern: Pattern, manifest: dict[str, Any] | None) -> list[str]:
    label = pattern.slug or pattern.pattern_id
    problems: list[str] = []
    if pattern.license not in LICENSES:
        problems.append(f"{label}: license {pattern.license!r} is not allowed")
    if pattern.role not in ROLES:
        problems.append(f"{label}: role {pattern.role!r} is not a composer role")
    unknown = [genre for genre in pattern.genres if genre not in _GENRES]
    if not pattern.genres or unknown:
        problems.append(f"{label}: genres must be among {', '.join(sorted(_GENRES))}")
    if pattern.tempo_min <= 0 or pattern.tempo_max < pattern.tempo_min:
        problems.append(f"{label}: tempo range is invalid")
    if pattern.meter_numerator < 1 or pattern.meter_denominator not in _DENOMINATORS:
        problems.append(f"{label}: meter is invalid")
    if not 0 <= pattern.energy <= 1:
        problems.append(f"{label}: energy must be from 0 to 1")
    if not pattern.description.strip():
        problems.append(f"{label}: description is empty")
    if not pattern.source.strip():
        problems.append(f"{label}: source is empty")
    kind = (pattern.notation or {}).get("kind")
    if kind != _KIND.get(pattern.role):
        problems.append(f"{label}: notation {kind} does not match role {pattern.role}")
        return problems
    if manifest is None:
        problems.append(f"{label}: instrument catalog is unavailable")
        return problems
    spec = {
        "role": pattern.role,
        "instrument": {"instrument_id": _INSTRUMENT[pattern.role], "reason": "library"},
        "notation": pattern.notation,
        "performance": {"swing": 0, "velocity": "med", "humanize": 0},
    }
    result = validate(spec, _brief(pattern), manifest)
    if not result.ok:
        problems.append(f"{label}: {'; '.join(result.errors)}")
    return problems


def _brief(pattern: Pattern) -> dict[str, Any]:
    scale = str((pattern.notation or {}).get("scale") or "minor")
    tonic = "C" if scale == "major" else "A"
    return {
        "role": pattern.role,
        "project": {
            "key": tonic,
            "scale": scale,
            "meter": {"numerator": pattern.meter_numerator, "denominator": pattern.meter_denominator},
            "tempo_bpm": (pattern.tempo_min + pattern.tempo_max) / 2,
        },
        "target": {"destination": {"new_row": {"name": pattern.role}}, "start_beat": 0, "length_bars": 4},
        "density": "high",
        "constraints": {"max_notes": 256, "instrument_id": _INSTRUMENT[pattern.role]},
    }


def _manifest() -> dict[str, Any] | None:
    try:
        from fake_daw.catalog import INSTRUMENTS
    except ImportError:
        return None
    return {"instruments": INSTRUMENTS}


def _rank(
    rows: list[Pattern],
    brief: dict[str, Any],
    *,
    vectors: dict[str, list[float]],
    model: str,
    limit: int,
    query_vector: list[float] | None = None,
) -> list[Pattern]:
    roles = _roles(str(brief.get("role") or ""))
    genre = genre_of(list(brief.get("style_tags") or []))
    project = brief.get("project") or {}
    tempo = float(project.get("tempo_bpm") or 0)
    energy = float(brief.get("energy") or 0.5)
    meter = project.get("meter") or {}
    query_vector = query_vector if query_vector is not None else embed_text(_query(brief), model)
    scored: list[tuple[float, Pattern]] = []
    for row in rows:
        if row.role not in roles:
            continue
        score = _dot(query_vector, vectors.get(row.pattern_id) or [])
        if genre and genre in row.genres:
            score += 0.55
        if row.tempo_min <= tempo <= row.tempo_max:
            score += 0.3
        else:
            middle = (row.tempo_min + row.tempo_max) / 2
            score -= min(0.6, abs(tempo - middle) / 200)
        score -= abs(row.energy - energy) * 0.15
        if int(meter.get("numerator") or 4) == row.meter_numerator and int(meter.get("denominator") or 4) == row.meter_denominator:
            score += 0.05
        if score > 0:
            scored.append((score, row))
    scored.sort(key=lambda item: item[0], reverse=True)
    return [replace(row, score=round(score, 4)) for score, row in scored[:limit]]


def _roles(role: str) -> set[str]:
    extra = {
        "pad": {"pad", "chords"},
        "chords": {"chords", "pad"},
        "lead": {"lead", "melody"},
        "melody": {"melody", "lead"},
        "arp": {"arp", "chords"},
    }
    return extra.get(role, {role})


def _query(brief: dict[str, Any]) -> str:
    genre = genre_of(list(brief.get("style_tags") or [])) or ""
    return " ".join(part for part in (str(brief.get("role") or ""), genre, str(brief.get("user_text") or "")) if part)


def _dot(left: list[float], right: list[float]) -> float:
    if not left or not right or len(left) != len(right):
        return 0.0
    return sum(a * b for a, b in zip(left, right, strict=True))


def _from_record(record: Any) -> Pattern:
    genres = _json(record["genres"]) or []
    notation = _json(record["notation"]) or {}
    return Pattern(
        pattern_id=str(record["id"]),
        slug=str(record["id"]),
        role=str(record["role"]),
        genres=tuple(str(genre) for genre in genres),
        tempo_min=float(record["tempo_min"]),
        tempo_max=float(record["tempo_max"]),
        meter_numerator=int(record["meter_numerator"]),
        meter_denominator=int(record["meter_denominator"]),
        energy=float(record["energy"]),
        notation=notation if isinstance(notation, dict) else {},
        description=str(record["description"]),
        license=str(record["license"]),
        source=str(record["source"]),
        score=float(record["score"] or 0),
    )


def _json(value: Any) -> Any:
    if isinstance(value, str):
        return json.loads(value)
    return value


def _warn(exc: Exception) -> None:
    global _warned
    if _warned:
        return
    _warned = True
    log.warning("pattern.search_failed", error=str(exc))


def _literal(vector: list[float]) -> str:
    return "[" + ",".join(f"{value:.6f}" for value in vector) + "]"


def write_patterns(rows: list[Pattern], *, model: str) -> int:
    from sqlalchemy import create_engine

    from ..docs.ingest import sync_url

    if not rows:
        return 0
    engine = create_engine(sync_url())
    remove = text(
        """
        DELETE FROM patterns
        WHERE source IN :sources AND embedding_model = :model AND id NOT IN :ids
        """
    ).bindparams(bindparam("sources", expanding=True), bindparam("ids", expanding=True))
    insert = text(
        """
        INSERT INTO patterns (
            id, role, genres, tempo_min, tempo_max, meter_numerator, meter_denominator,
            energy, notation, description, embedding, embedding_model, license, source, created_at
        ) VALUES (
            :id, :role, CAST(:genres AS json), :tempo_min, :tempo_max, :meter_numerator, :meter_denominator,
            :energy, CAST(:notation AS json), :description, CAST(:embedding AS vector), :model, :license, :source, NOW()
        )
        ON CONFLICT (id) DO UPDATE SET
            role = EXCLUDED.role,
            genres = EXCLUDED.genres,
            tempo_min = EXCLUDED.tempo_min,
            tempo_max = EXCLUDED.tempo_max,
            meter_numerator = EXCLUDED.meter_numerator,
            meter_denominator = EXCLUDED.meter_denominator,
            energy = EXCLUDED.energy,
            notation = EXCLUDED.notation,
            description = EXCLUDED.description,
            embedding = EXCLUDED.embedding,
            embedding_model = EXCLUDED.embedding_model,
            license = EXCLUDED.license,
            source = EXCLUDED.source
        """
    )
    with engine.begin() as conn:
        for row in rows:
            conn.execute(insert, {
                "id": row.pattern_id,
                "role": row.role,
                "genres": json.dumps(list(row.genres)),
                "tempo_min": row.tempo_min,
                "tempo_max": row.tempo_max,
                "meter_numerator": row.meter_numerator,
                "meter_denominator": row.meter_denominator,
                "energy": row.energy,
                "notation": json.dumps(row.notation),
                "description": row.description,
                "embedding": _literal(embed_text(embed_source(row), model)),
                "model": model,
                "license": row.license,
                "source": row.source,
            })
        conn.execute(remove, {
            "sources": sorted({row.source for row in rows}),
            "model": model,
            "ids": [row.pattern_id for row in rows],
        })
    return len(rows)
