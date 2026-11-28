"""Validated, explicit boundary for customer reference content; never index metadata."""
from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import date
from pathlib import Path
from urllib.parse import unquote

import yaml

ROOT = Path(__file__).resolve().parents[2] / 'knowledge_base'
_ID = re.compile(r'^[a-z][a-z0-9-]*$')
_SENSITIVE = re.compile(
    r'(?i)(?:-----BEGIN [A-Z ]*PRIVATE KEY-----|\bAKIA[A-Z0-9]{16}\b|'
    r'\b(?:sk-|ghp_|github_pat_)[a-zA-Z0-9_-]{16,}|'
    r'\beyJ[a-zA-Z0-9_-]+\.[a-zA-Z0-9_-]+\.[a-zA-Z0-9_-]+|'
    r'https?://|(?:plugin|file)://|arn:aws:|/Users/|/home/|[A-Z]:\\|backend/|docs/engineering/|\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b|'
    r'(?:api[_ -]?key|password|secret|access[_ -]?token)\s*[:=]\s*\S+)'
)
_LINK = re.compile(r'(?<!!)\[[^\]]*\]\(([^)]+)\)')
_HEAD = re.compile(r'^#{1,3} +(.+?)\s*$', re.M)


@dataclass(frozen=True)
class Article:
    id: str
    path: Path
    title: str
    category: str
    reviewed_on: date
    body: str

    @property
    def source(self) -> str:
        return f'mixroom-help:{self.id}'


@dataclass(frozen=True)
class Catalog:
    revision: str
    articles: tuple[Article, ...]

    def stale(self, today: date | None = None) -> list[str]:
        today = today or date.today()
        return [a.id for a in self.articles if (today - a.reviewed_on).days > 90]


def _inside(root: Path, relative: str) -> Path:
    if Path(relative).is_absolute():
        raise ValueError('knowledge paths must be relative')
    path = (root / relative).resolve()
    if not path.is_relative_to(root) or path.suffix != '.md' or not path.is_file():
        raise ValueError(f'invalid knowledge article path: {relative}')
    return path


def load_catalog(root: Path | None = None) -> Catalog:
    root = (root or ROOT).resolve()
    catalog_path = root / 'catalog.yaml'
    if not catalog_path.resolve().is_relative_to(root):
        raise ValueError('catalog must remain inside the knowledge directory')
    data = yaml.safe_load(catalog_path.read_text(encoding='utf-8'))
    if not isinstance(data, dict) or data.get('schema_version') != 1 or data.get('language') != 'en':
        raise ValueError('knowledge catalog must use schema 1 and English')
    revision = data.get('revision')
    if not isinstance(revision, str) or not re.fullmatch(r'[a-zA-Z0-9.-]{1,64}', revision):
        raise ValueError('invalid collection revision')
    rows = data.get('articles')
    if not isinstance(rows, list) or not rows:
        raise ValueError('knowledge catalog has no articles')
    articles: list[Article] = []
    ids: set[str] = set()
    paths: set[Path] = set()
    today = date.today()
    for row in rows:
        if not isinstance(row, dict):
            raise ValueError('invalid article metadata')
        aid = row.get('id', '')
        if not isinstance(aid, str) or not _ID.fullmatch(aid) or aid in ids:
            raise ValueError('invalid or duplicate article ID')
        if row.get('status') != 'approved':
            raise ValueError(f'{aid}: only approved articles may be listed')
        if row.get('category') not in {'daw', 'music', 'help'}:
            raise ValueError(f'{aid}: invalid category')
        for field in ('title', 'owner', 'review_basis'):
            if not isinstance(row.get(field), str) or not row[field].strip():
                raise ValueError(f'{aid}: missing {field}')
        refs = row.get('verification_refs')
        if not isinstance(refs, list) or not refs or not all(isinstance(ref, str) and ref.strip() for ref in refs):
            raise ValueError(f'{aid}: missing verification references')
        try:
            reviewed = date.fromisoformat(str(row['reviewed_on']))
        except (KeyError, ValueError) as exc:
            raise ValueError(f'{aid}: invalid review date') from exc
        if reviewed > today:
            raise ValueError(f'{aid}: review date is in the future')
        relative = row.get('path')
        if not isinstance(relative, str) or Path(relative).parts != (row['category'], f'{aid}.md'):
            raise ValueError(f'{aid}: path must match category')
        path = _inside(root, relative)
        if path.parent != root / row['category']:
            raise ValueError(f'{aid}: resolved article must remain in its category')
        if path in paths:
            raise ValueError(f'{aid}: duplicate article path')
        body = path.read_text(encoding='utf-8').strip()
        if not body.startswith(f'# {row["title"]}\n') or len(body) < 80:
            raise ValueError(f'{aid}: missing title or empty content')
        if _SENSITIVE.search(body) or _SENSITIVE.search(row['title']):
            raise ValueError(f'{aid}: potentially sensitive or external content requires review')
        if '```' in body or '![' in body or '<script' in body.lower():
            raise ValueError(f'{aid}: code, embedded media, or scripts are not article content')
        headings = _HEAD.findall(body)
        if len(headings) != len(set(h.casefold() for h in headings)):
            raise ValueError(f'{aid}: duplicate headings')
        ids.add(aid)
        paths.add(path)
        articles.append(Article(aid, path, row['title'], row['category'], reviewed, body))
    for article in articles:
        for target in _LINK.findall(article.body):
            relative, _, anchor = target.partition('#')
            target_path = _inside(root, str((article.path.parent / unquote(relative)).relative_to(root))) if relative else article.path
            if target_path not in paths:
                raise ValueError(f'{article.id}: link is not an approved article')
            if anchor:
                headings = _HEAD.findall(target_path.read_text(encoding='utf-8'))
                slugs = {re.sub(r'[^\w -]', '', h.lower()).replace(' ', '-') for h in headings}
                if anchor not in slugs:
                    raise ValueError(f'{article.id}: broken heading link')
    return Catalog(revision, tuple(articles))
