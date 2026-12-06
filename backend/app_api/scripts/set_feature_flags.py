#!/usr/bin/env python3
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from src.common.feature_flags import FEATURE_FLAG_NAMES, FeatureFlagsRepository


def _parse_bool(value: str) -> bool:
    normalized = value.strip().lower()
    if normalized in {"true", "1", "yes", "y", "on"}:
        return True
    if normalized in {"false", "0", "no", "n", "off"}:
        return False
    raise argparse.ArgumentTypeError("Expected true or false.")


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Print or apply a patch to Mixroom feature flags."
    )
    parser.add_argument(
        "--stage",
        default="prod",
        help="Stage suffix used when deriving the DynamoDB table name.",
    )
    parser.add_argument(
        "--table-name",
        default="",
        help="Override the DynamoDB table name instead of deriving it from --stage.",
    )
    for flag in sorted(FEATURE_FLAG_NAMES):
        parser.add_argument(
            f"--{flag.replace('_', '-')}",
            type=_parse_bool,
            help=f"Set {flag}. Use true or false.",
        )
    parser.add_argument("--updated-by-user-id", default="script")
    parser.add_argument("--updated-by-email", default="andrew@mixroom.ai")
    parser.add_argument(
        "--apply",
        action="store_true",
        help="Apply the patch using a conditional update.",
    )
    args = parser.parse_args()
    patch = {
        flag: value
        for flag in sorted(FEATURE_FLAG_NAMES)
        if (value := getattr(args, flag)) is not None
    }
    if not patch:
        parser.error("Specify at least one feature flag.")
    table_name = args.table_name or f"mixroom-feature-flags-{args.stage}"
    if not args.apply:
        print(json.dumps({"table_name": table_name, "flags_patch": patch}, indent=2))
        return 0

    from botocore.exceptions import ClientError

    try:
        FeatureFlagsRepository(table_name=table_name).update_flags(
            flags=patch,
            updated_by_user_id=args.updated_by_user_id,
            updated_by_email=args.updated_by_email,
        )
    except ClientError as error:
        print(f"Feature flag update failed: {error}", file=sys.stderr)
        return 1
    print(f"Updated selected feature flags in {table_name}.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
