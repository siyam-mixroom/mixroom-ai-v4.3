"""Section-aware chunks from the approved customer knowledge base only."""
from __future__ import annotations

import re
import uuid
from dataclasses import dataclass
from pathlib import Path

from .catalog import ROOT, load_catalog

MAX_CHARS = 1800
_HEADING = re.compile(r'^#{1,3} +(.+?)\s*$')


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
        return f'{self.heading}\n{self.text}'


@dataclass(frozen=True)
class Faq:
    """Legacy type retained for callers; the current corpus never generates FAQs."""
    id: str
    question: str
    answer: str
    tags: tuple[str, ...]
    language: str
    section: int | None
    source: str

    @property
    def search_text(self) -> str:
        return f'{self.question}\n{self.answer}'


def chunk_markdown(text: str, *, source: str, language: str, audience: str) -> list[Chunk]:
    title = ''
    h2 = ''
    heading = ''
    buffer: list[str] = []
    sections: list[tuple[str, str]] = []
    for line in text.splitlines():
        match = _HEADING.match(line)
        if match:
            if '\n'.join(buffer).strip():
                sections.append((heading, '\n'.join(buffer).strip()))
            buffer = []
            level = len(line.split(' ', 1)[0])
            if level == 1:
                title = match[1]
                heading = title
            elif level == 2:
                h2 = match[1]
                heading = f'{title} / {h2}'
            else:
                heading = f'{title} / {h2} / {match[1]}'
        else:
            buffer.append(line)
    if '\n'.join(buffer).strip():
        sections.append((heading, '\n'.join(buffer).strip()))
    out: list[Chunk] = []
    for heading, body in sections:
        for ordinal, piece in enumerate(_windows(body)):
            # Changed prose gets a new ID: a stale database index cannot serve it.
            cid = uuid.uuid5(uuid.NAMESPACE_URL, f'mixroom.docs:{source}|{heading}|{ordinal}|{piece}').hex
            out.append(Chunk(cid, source, heading, language, audience, piece, None, ordinal))
    return out


def load_corpus(root: Path | None = None) -> tuple[list[Chunk], list[Faq]]:
    catalog = load_catalog(root or ROOT)
    chunks: list[Chunk] = []
    for article in catalog.articles:
        chunks.extend(chunk_markdown(article.body, source=article.source, language='en', audience='user'))
    return chunks, []


def _windows(body: str) -> list[str]:
    pieces: list[str] = []
    current = ''
    # Split paragraphs first, then lines/steps, then a long single line on words.
    for paragraph in re.split(r'\n\n+', body):
        for line in paragraph.splitlines():
            remaining = line
            while remaining:
                if len(remaining) > MAX_CHARS:
                    cut = remaining.rfind(' ', 0, MAX_CHARS + 1)
                    if cut < 1:
                        cut = MAX_CHARS
                    part, remaining = remaining[:cut], remaining[cut:].lstrip()
                else:
                    part, remaining = remaining, ''
                separator = '\n' if re.match(r'^(?:\d+\.|-) ', part) else '\n\n'
                if current and len(current) + len(separator) + len(part) > MAX_CHARS:
                    pieces.append(current)
                    current = ''
                current = current + separator + part if current else part
    if current:
        pieces.append(current)
    return pieces
