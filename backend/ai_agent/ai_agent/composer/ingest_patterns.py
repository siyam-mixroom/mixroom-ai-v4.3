"""Index the pattern library.

`--check` validates the curated set and an optional MIDI CSV. It does not write.
The curated rows are original Mixroom patterns. A CSV may add MIDI only when its
license is mixroom-original, licensed, or public-domain.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

from ..docs.embed import LEXICAL
from .library import curated_patterns
from .midi_import import load_midi_csv
from .patterns import check_patterns, write_patterns


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Index Mixroom-owned, licensed, or public-domain patterns")
    parser.add_argument("--check", action="store_true", help="validate the library and do not write")
    parser.add_argument("--embed", choices=("lexical", "provider"), default="lexical")
    parser.add_argument("--midi-csv", type=Path, help="tags CSV whose midi column points at local MIDI files")
    args = parser.parse_args(argv)
    problems = check_patterns()
    imported = []
    if args.midi_csv:
        imported, csv_problems = load_midi_csv(args.midi_csv)
        problems.extend(csv_problems)
        if imported:
            problems.extend(check_patterns(imported))
        known = {row.slug for row in curated_patterns()}
        problems.extend(f"{row.slug}: duplicates a curated pattern" for row in imported if row.slug in known)
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    if args.check:
        print(f"ok patterns ({len(curated_patterns())} curated)")
        return 0
    model = LEXICAL if args.embed == "lexical" else _provider_model()
    count = write_patterns([*curated_patterns(), *imported], model=model)
    print(f"indexed {count} patterns with {model}")
    print(f"set PATTERN_EMBEDDING_MODEL={model} so search uses the same vectors")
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
