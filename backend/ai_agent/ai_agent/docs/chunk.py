"""Split the user manuals and selected engineering docs into retrievable chunks.

Audience comes from the path. `docs/engineering/evidence/`, `docs/engineering/adr/`,
and anything with "legal" in the filename are left out: they are not answers
for a user, and the ADR tree includes roadmap text.
"""
from __future__ import annotations

import re
import uuid
from dataclasses import dataclass
from pathlib import Path

_HEADING = re.compile(r"^(#{1,3}) +(.+?)\s*$")
_SECTION = re.compile(r"^(\d+)\.\s+")
_IMAGE = re.compile(r"!\[([^\]]*)\]\(([^)]+)\)")
_MAX_CHARS = 1800
FAQ_SECTIONS = range(21, 28)


@dataclass(frozen=True)
class Chunk:
    id: str
    source: str
    heading: str
    language: str
    audience: str
    text: str
    section: int | None
    ordinal: int

    @property
    def search_text(self) -> str:
        return f"{self.heading}\n{self.text}"


@dataclass(frozen=True)
class Faq:
    id: str
    question: str
    answer: str
    tags: tuple[str, ...]
    language: str
    section: int | None
    source: str

    @property
    def search_text(self) -> str:
        return f"{self.question}\n{self.answer}"


def find_repo(start: Path | None = None) -> Path:
    here = (start or Path.cwd()).resolve()
    for candidate in (here, *here.parents):
        if (candidate / "docs" / "MIXROOM_DAW_USER_MANUAL_EN.md").exists():
            return candidate
    raise FileNotFoundError("docs/MIXROOM_DAW_USER_MANUAL_EN.md not found from " + str(here))


def language_for(path: Path) -> str:
    name = path.name
    if name.endswith("_KO.md"):
        return "ko"
    return "en"


def audience_for(path: Path) -> str | None:
    """`user`, `engineering`, or None when the file must not be indexed."""
    parts = path.as_posix()
    if "/evidence/" in parts or "/adr/" in parts or "legal" in path.name.lower():
        return None
    if "/engineering/" in parts:
        return "engineering"
    return "user"


def default_sources(repo: Path) -> list[Path]:
    docs = repo / "docs"
    found = [
        docs / "MIXROOM_DAW_USER_MANUAL_EN.md",
        docs / "MIXROOM_DAW_USER_MANUAL_KO.md",
    ]
    engineering = docs / "engineering"
    if engineering.is_dir():
        found.extend(sorted(p for p in engineering.rglob("*.md") if audience_for(p) is not None))
    return [p for p in found if p.is_file() and audience_for(p) is not None]


def chunk_markdown(text: str, *, source: str, language: str, audience: str) -> list[Chunk]:
    """Split on ## and ### headings. Long sections split again on blank lines."""
    h2: str | None = None
    h3: str | None = None
    section: int | None = None
    buffer: list[str] = []
    raw: list[tuple[str, int | None, str]] = []

    def flush() -> None:
        body = _normalize("\n".join(buffer))
        buffer.clear()
        if len(body) < 40:
            return
        heading = h2 or source
        if h3:
            heading = f"{heading} / {h3}"
        raw.append((heading, section, body))

    for line in text.splitlines():
        match = _HEADING.match(line)
        if match and len(match.group(1)) >= 2:
            flush()
            title = match.group(2).strip()
            if len(match.group(1)) == 2:
                h2, h3 = title, None
                numbered = _SECTION.match(title)
                section = int(numbered.group(1)) if numbered else None
            else:
                h3 = title
            continue
        buffer.append(line)
    flush()

    chunks: list[Chunk] = []
    for heading, sec, body in raw:
        for ordinal, piece in enumerate(_windows(body)):
            chunks.append(Chunk(
                id=_stable(source, heading, ordinal),
                source=source, heading=heading, language=language, audience=audience,
                text=piece, section=sec, ordinal=ordinal,
            ))
    return chunks


def faq_from_chunks(chunks: list[Chunk]) -> list[Faq]:
    """One entry per heading inside manual sections 21–27."""
    grouped: dict[tuple[str, str], list[Chunk]] = {}
    for chunk in chunks:
        if chunk.section not in FAQ_SECTIONS:
            continue
        grouped.setdefault((chunk.source, chunk.heading), []).append(chunk)
    faqs: list[Faq] = []
    for (source, heading), group in grouped.items():
        group.sort(key=lambda c: c.ordinal)
        question = heading.split(" / ")[-1]
        question = _SECTION.sub("", question).strip() or heading
        answer = "\n\n".join(c.text for c in group)[:4000]
        section = group[0].section
        language = group[0].language
        faqs.append(Faq(
            id=_stable(source, heading, 0, kind="faq"),
            question=question[:300], answer=answer,
            tags=(f"section-{section}", language),
            language=language, section=section, source=source,
        ))
    return faqs


def load_corpus(repo: Path | None = None) -> tuple[list[Chunk], list[Faq]]:
    root = repo or find_repo()
    chunks: list[Chunk] = []
    for path in default_sources(root):
        audience = audience_for(path)
        if audience is None:
            continue
        rel = path.relative_to(root).as_posix()
        chunks.extend(chunk_markdown(path.read_text(encoding="utf-8"), source=rel, language=language_for(path), audience=audience))
    return chunks, faq_from_chunks(chunks)


def _normalize(text: str) -> str:
    def image(match: re.Match[str]) -> str:
        alt, src = match.group(1).strip(), match.group(2).strip()
        return f"image: {src}" + (f" ({alt})" if alt else "")

    cleaned = _IMAGE.sub(image, text)
    cleaned = re.sub(r"\n{3,}", "\n\n", cleaned).strip()
    return cleaned


def _windows(body: str) -> list[str]:
    if len(body) <= _MAX_CHARS:
        return [body]
    parts: list[str] = []
    current: list[str] = []
    size = 0
    for para in re.split(r"\n\n+", body):
        if current and size + len(para) > _MAX_CHARS:
            parts.append("\n\n".join(current))
            current, size = [], 0
        current.append(para)
        size += len(para) + 2
    if current:
        parts.append("\n\n".join(current))
    return [p for p in parts if len(p) >= 40] or [body[:_MAX_CHARS]]


def _stable(*parts: object, kind: str = "doc") -> str:
    key = kind + "|" + "|".join(str(p) for p in parts)
    return uuid.uuid5(uuid.NAMESPACE_URL, "mixroom.docs:" + key).hex
