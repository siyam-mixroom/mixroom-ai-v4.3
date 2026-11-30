"""Loads the shared contract files (backend/ai_agent/contracts/) once and exposes
validators. Standard library + jsonschema only, so it can be used by the fake
client and tests without the service dependencies.
"""
from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path
from typing import Any

from jsonschema import Draft7Validator, RefResolver

CONTRACTS_DIR = Path(__file__).resolve().parent.parent / "contracts"


@dataclass(frozen=True)
class CommandSpec:
    name: str
    domain: str
    description: str
    params: dict[str, Any]
    destructive: bool
    mutating: bool
    execution: str  # transactional | staged_job | immediate
    output: str | None
    source: str


@dataclass(frozen=True)
class QuerySpec:
    name: str
    description: str
    params: dict[str, Any]
    returns: str
    when_estimated: str = ""


def wire_command_params(command: dict[str, Any]) -> dict[str, Any]:
    params = command["params"]
    if "internal_destination" not in command:
        return params
    properties = params["properties"]
    destination = properties["destination"]
    return {**params, "properties": {**properties, "destination": {
        **destination, "anyOf": [*destination["anyOf"], command["internal_destination"]],
    }}}


class Contracts:
    def __init__(self, directory: Path = CONTRACTS_DIR):
        self.directory = directory
        catalog = json.loads((directory / "command_catalog.json").read_text())
        self.catalog_version: str = catalog["schema_version"]
        self.commands: dict[str, CommandSpec] = {
            c["name"]: CommandSpec(c["name"], c["domain"], c["description"], c["params"], c["destructive"],
                                   c["mutating"], c["execution"], c.get("output"), c["source"])
            for c in catalog["commands"]
        }
        queries = json.loads((directory / "queries.json").read_text())
        self.queries: dict[str, QuerySpec] = {
            q["name"]: QuerySpec(q["name"], q["description"], q["params"], q["returns"], q.get("when_estimated") or "")
            for q in queries["queries"]
        }
        self.schemas: dict[str, dict[str, Any]] = {}
        store: dict[str, Any] = {}
        for path in sorted(directory.glob("*.schema.json")):
            schema = json.loads(path.read_text())
            self.schemas[path.name] = schema
            store[schema["$id"]] = schema
            store[path.name] = schema
        self._store = store
        self._arg_validators = {name: Draft7Validator(spec.params) for name, spec in self.commands.items()}
        self._wire_validators = {c["name"]: Draft7Validator(wire_command_params(c))
                                 for c in catalog["commands"] if "internal_destination" in c}
        self._query_validators = {name: Draft7Validator(spec.params) for name, spec in self.queries.items()}
        self.frames = self._validator("ws_frames.schema.json")
        self.manifest = self._validator("capability_manifest.schema.json")

    def _validator(self, file: str, defn: str | None = None) -> Draft7Validator:
        schema = self.schemas[file]
        resolver = RefResolver(base_uri=schema["$id"], referrer=schema, store=self._store)
        if defn:
            return Draft7Validator({"$ref": f"{schema['$id']}#/$defs/{defn}"}, resolver=resolver)
        return Draft7Validator(schema, resolver=resolver)

    def definition_validator(self, file: str, defn: str) -> Draft7Validator:
        return self._validator(file, defn)

    # ---- validation helpers -------------------------------------------------
    def validate_args(self, command: str, args: dict[str, Any], *, internal: bool = False) -> list[str]:
        v = (self._wire_validators.get(command) if internal else None) or self._arg_validators.get(command)
        if v is None:
            return [f"unknown command {command}"]
        return [readable_error(e) for e in sorted(v.iter_errors(args), key=lambda e: [str(p) for p in e.path])]

    def validate_query_args(self, query: str, args: dict[str, Any]) -> list[str]:
        v = self._query_validators.get(query)
        if v is None:
            return [f"unknown query {query}"]
        return [e.message for e in v.iter_errors(args)]

    def validate_frame(self, frame: dict[str, Any]) -> list[str]:
        return [e.message for e in self.frames.iter_errors(frame)]

    def validate_manifest(self, manifest: dict[str, Any]) -> list[str]:
        errors = [e.message for e in self.manifest.iter_errors(manifest)]
        unknown_cmds = sorted(set(manifest.get("commands", [])) - set(self.commands))
        unknown_q = sorted(set(manifest.get("queries", [])) - set(self.queries))
        if unknown_cmds:
            errors.append(f"unknown commands in manifest: {unknown_cmds}")
        if unknown_q:
            errors.append(f"unknown queries in manifest: {unknown_q}")
        return errors

    @staticmethod
    def manifest_hash(manifest: dict[str, Any]) -> str:
        raw = json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode()
        return hashlib.sha256(raw).hexdigest()[:24]


def readable_error(error: Any) -> str:
    """A schema error the model can act on: where it is, and for a choice of shapes, which field sets are allowed."""
    where = "".join(f"[{p}]" if isinstance(p, int) else (f".{p}" if i else str(p)) for i, p in enumerate(error.absolute_path))
    prefix = f"{where}: " if where else ""
    if error.validator in ("anyOf", "oneOf") and isinstance(error.validator_value, list):
        branches = error.validator_value
        if isinstance(error.instance, dict):
            fits = [i for i, b in enumerate(branches) if isinstance(b, dict) and b.get("required")
                    and set(b["required"]) <= set(error.instance)]
            inner = [e for e in error.context or [] if e.schema_path and e.schema_path[0] in fits]
            if len(fits) == 1 and inner:
                return readable_error(inner[0])
        sets = [" + ".join(b.get("required") or []) for b in branches if isinstance(b, dict) and b.get("type") == "object"]
        if sets and len(sets) == len(branches):
            return f"{prefix}send exactly one of these field sets: {'; '.join(sets)}"
        if error.context:
            from jsonschema.exceptions import best_match

            best = best_match(error.context)
            if best is not None:
                return readable_error(best)
    return f"{prefix}{error.message}"


@lru_cache
def get_contracts() -> Contracts:
    return Contracts()
