"""Compare complete Flutter expanded logs by test file and normalized test name."""
from __future__ import annotations

import argparse
import json
import re
from pathlib import Path
from typing import Any

_FAILURE = re.compile(r"^\d+:\d+ \+\d+(?: [~-]\d+)*: .*?/(test/[^:]+): (.+?) \[E\]$")
_TERMINAL = re.compile(r"^\d+:\d+ \+(\d+)(?: ~(\d+))?(?: -(\d+))?: (?:Some tests failed\.|All tests passed!)$")


def failures(path: Path) -> tuple[set[tuple[str, str]], dict[str, int]]:
    failed: set[tuple[str, str]] = set()
    terminal = None
    with path.open(errors="replace") as stream:
        for line in stream:
            line = line.rstrip()
            if match := _FAILURE.match(line):
                name = re.sub(r"Invitation Destination \d+", "Invitation Destination (fixture)", match[2])
                failed.add((match[1], name))
            if match := _TERMINAL.match(line):
                terminal = match.groups()
    if terminal is None:
        raise ValueError(f"Flutter did not finish in {path.name}.")
    totals: dict[str, int] = dict(zip(("passed", "skipped", "failed"), (int(value or 0) for value in terminal), strict=True))
    if len(failed) != totals["failed"]:
        raise ValueError(f"Flutter's named failures do not match its terminal count in {path.name}.")
    return failed, totals


def compare(base: Path, head: Path) -> dict[str, Any]:
    before, before_totals = failures(base)
    after, after_totals = failures(head)
    return {"baseline": before_totals, "candidate": after_totals, "unchanged_failures": sorted(before & after),
            "added_failures": sorted(after - before), "resolved_failures": sorted(before - after)}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    report = compare(args.baseline, args.candidate)
    args.output.write_text(json.dumps(report, indent=2) + "\n")
    if report["added_failures"]:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
