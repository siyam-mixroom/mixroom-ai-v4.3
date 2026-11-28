"""Select Markdown skill modules for one agent (PLAN.md §3.11).

Front matter tags decide what matches the session. The rendered text is part of
the stable system prefix, so selection uses platform, language, genre, and role,
not the wording of a single turn. `shared/v3_rules` and `shared/language` are
always kept.
"""
from __future__ import annotations

from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path
from typing import Any

import yaml

PINNED = ("shared/v3_rules", "shared/language")
_ANY = frozenset({"", "any", "*"})


@dataclass(frozen=True)
class SkillContext:
    agent: str
    platform: str | None = None
    language: str | None = None
    genre: str | None = None
    role: str | None = None


@dataclass(frozen=True)
class SkillModule:
    path: str
    agent: str
    title: str
    body: str
    tags: tuple[str, ...]
    genre: str | None
    role: str | None
    platform: str | None
    language: str | None

    @property
    def tokens(self) -> int:
        return count_tokens_text(self.body)


def count_tokens_text(text: str) -> int:
    return max(1, len(text) // 4)


def skills_root() -> Path:
    return Path(__file__).resolve().parent


@lru_cache(maxsize=1)
def load_skills() -> tuple[SkillModule, ...]:
    modules: list[SkillModule] = []
    root = skills_root()
    for path in sorted(root.rglob("*.md")):
        modules.append(_parse(path, root))
    return tuple(modules)


def select(agent: str, context: SkillContext | None = None, *, budget_tokens: int | None = None) -> list[SkillModule]:
    """Return matching modules, pinned rules first, within the token budget."""
    ctx = context or SkillContext(agent=agent)
    if budget_tokens is None:
        from ..config import get_settings

        budget_tokens = get_settings().skill_token_budget
    matched = [module for module in load_skills() if _matches(module, agent, ctx)]
    pinned = [module for name in PINNED for module in matched if module.path == name]
    rest = [module for module in matched if module.path not in PINNED]
    rest.sort(key=lambda module: (0 if module.agent == "shared" else 1, module.path))
    chosen: list[SkillModule] = []
    used = 0
    for module in pinned + rest:
        if module in chosen:
            continue
        if chosen and module.path not in PINNED and used + module.tokens > budget_tokens:
            continue
        chosen.append(module)
        used += module.tokens
    return chosen


def render(modules: list[SkillModule]) -> str:
    parts = [f"## {module.title}\n{module.body.strip()}" for module in modules if module.body.strip()]
    return "\n\n".join(parts)


def _matches(module: SkillModule, agent: str, ctx: SkillContext) -> bool:
    if module.agent not in {agent, "shared"}:
        return False
    if not _tag_ok(module.platform, ctx.platform):
        return False
    if not _tag_ok(module.language, ctx.language):
        return False
    if module.genre and _norm(module.genre) != _norm(ctx.genre):
        return False
    if module.role and _norm(module.role) != _norm(ctx.role):
        return False
    return True


def _tag_ok(required: str | None, actual: str | None) -> bool:
    if required is None or _norm(required) in _ANY:
        return True
    if actual is None or _norm(actual) in _ANY:
        return True
    return _norm(required) == _norm(actual)


def _norm(value: str | None) -> str:
    return (value or "").strip().lower().replace("-", "_").replace(" ", "_")


def _parse(path: Path, root: Path) -> SkillModule:
    raw = path.read_text(encoding="utf-8")
    meta, body = _front_matter(raw)
    rel = path.relative_to(root).with_suffix("").as_posix()
    agent = str(meta.get("agent") or "").strip()
    title = str(meta.get("title") or path.stem.replace("_", " ").title())
    tags = meta.get("tags") or []
    if isinstance(tags, str):
        tags = [tags]
    return SkillModule(
        path=rel,
        agent=agent,
        title=title,
        body=body.strip(),
        tags=tuple(str(tag) for tag in tags),
        genre=_optional(meta.get("genre")),
        role=_optional(meta.get("role")),
        platform=_optional(meta.get("platform")),
        language=_optional(meta.get("language")),
    )


def _front_matter(raw: str) -> tuple[dict[str, Any], str]:
    if not raw.startswith("---"):
        return {}, raw
    end = raw.find("\n---", 3)
    if end < 0:
        return {}, raw
    loaded = yaml.safe_load(raw[3:end]) or {}
    if not isinstance(loaded, dict):
        return {}, raw[end + 4:]
    return loaded, raw[end + 4:]


def _optional(value: Any) -> str | None:
    if value is None:
        return None
    text = str(value).strip()
    return text or None


def clear_cache() -> None:
    load_skills.cache_clear()
