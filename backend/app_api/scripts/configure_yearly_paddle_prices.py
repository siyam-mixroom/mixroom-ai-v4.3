"""Prepare annual products and Paddle/Apple mappings; write only with --apply.

Creates no provider products and performs no deployment. Supply price IDs from
the matching Paddle environment after creating the two annual prices.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))
from common.plan_catalog import default_product_definitions


def annual_mapping(plan: str, price_id: str) -> dict:
    if not re.fullmatch(r"pri_[a-z0-9]+", price_id):
        raise ValueError("Expected a Paddle pri_ price ID, not a pro_ product ID.")
    code = f"paddle_{plan}_yearly"
    return {
        "provider_product_key": f"billing_provider_product#{code}",
        "kind": "provider_product",
        "code": code,
        "payload": {
            "code": code,
            "provider": "paddle",
            "product_code": f"{plan}_yearly",
            "provider_product_id": price_id,
            "enabled": True,
            "regions": [],
        },
    }


def apple_annual_mapping(plan: str) -> dict:
    code = f"apple_{plan}_yearly"
    return {
        "provider_product_key": f"billing_provider_product#{code}",
        "kind": "provider_product",
        "code": code,
        "payload": {
            "code": code,
            "provider": "apple",
            "product_code": f"{plan}_yearly",
            "provider_product_id": f"mixroom_{plan}_yearly_apple",
            "enabled": True,
            "regions": [],
        },
    }


def annual_product(plan: str) -> dict:
    code = f"{plan}_yearly"
    product = next(item for item in default_product_definitions() if item["code"] == code)
    return {
        "provider_product_key": f"billing_product#{code}",
        "kind": "product",
        "code": code,
        "payload": product,
    }


def apple_purchase_mapping(plan: str) -> dict:
    product_id = f"mixroom_{plan}_yearly_apple"
    return {
        "provider_product_key": f"apple:{product_id}",
        "provider": "apple",
        "product_id": product_id,
        "plan_code": plan,
        "product_code": f"{plan}_yearly",
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--table", required=True, help="Catalog mappings table for the target environment")
    parser.add_argument("--starter-price-id", required=True)
    parser.add_argument("--producer-price-id", required=True)
    parser.add_argument("--region", default="ap-northeast-2")
    parser.add_argument("--profile")
    parser.add_argument("--apply", action="store_true", help="Write eight annual catalog records atomically; default is a local dry run")
    args = parser.parse_args()
    if args.starter_price_id == args.producer_price_id:
        parser.error("Starter and Producer must use different prices.")
    try:
        items = [annual_mapping("starter", args.starter_price_id), annual_mapping("producer", args.producer_price_id)]
    except ValueError as exc:
        parser.error(str(exc))
    items.extend(apple_annual_mapping(plan) for plan in ("starter", "producer"))
    items.extend(annual_product(plan) for plan in ("starter", "producer"))
    items.extend(apple_purchase_mapping(plan) for plan in ("starter", "producer"))
    print(json.dumps({"table": args.table, "apply": args.apply, "items": items}, indent=2))
    if not args.apply:
        return
    import boto3
    from boto3.dynamodb.types import TypeSerializer

    session = boto3.Session(profile_name=args.profile, region_name=args.region)
    table = session.resource("dynamodb").Table(args.table)
    serializer = TypeSerializer()
    serialize = lambda item: {key: serializer.serialize(value) for key, value in item.items()}
    writes = []
    for item in items:
        # Merge metadata so re-running does not discard existing offer settings.
        existing = table.get_item(Key={"provider_product_key": item["provider_product_key"]}, ConsistentRead=True).get("Item") or {}
        if "payload" in item:
            defaults = item["payload"]
            payload = {**defaults, **(existing.get("payload") or {})}
            fields = ("code", "plan_code", "billing_interval", "enabled", "price_display", "price_krw", "platforms") if item["kind"] == "product" else tuple(defaults)
            payload.update({key: defaults[key] for key in fields if key in defaults})
            item = {**item, "payload": payload}
        updated = {**existing, **item, "updated_at": datetime.now(timezone.utc).isoformat()}
        put = {
            "TableName": args.table,
            "Item": serialize(updated),
            "ExpressionAttributeNames": {"#pk": "provider_product_key"},
            "ConditionExpression": "attribute_not_exists(#pk)",
        }
        if existing:
            conditions = ["attribute_exists(#pk)"]
            values = {}
            # Compare the inspected record so a concurrent catalog edit aborts
            # the whole transaction rather than being overwritten.
            for index, (key, value) in enumerate(existing.items()):
                if key == "provider_product_key":
                    continue
                name, token = f"#old{index}", f":old{index}"
                put["ExpressionAttributeNames"][name] = key
                values[token] = serializer.serialize(value)
                conditions.append(f"{name} = {token}")
            put["ConditionExpression"] = " AND ".join(conditions)
            if values:
                put["ExpressionAttributeValues"] = values
        writes.append({"Put": put})
    session.client("dynamodb").transact_write_items(TransactItems=writes)
    print("Updated annual product prices, Paddle/Apple offers and new Apple purchase lookups. No other catalog entries changed.")


if __name__ == "__main__":
    main()
