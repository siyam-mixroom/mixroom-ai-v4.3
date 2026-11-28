"""CommandBatch: the checked shape of one undo step.

The agent collects command tool calls into this object before it applies them.

`args_json` is a string on purpose. Gemini's response schema rejects free-form
objects, and the three providers already agree on strings. Callers parse it
and then validate against the command catalog.
"""
from __future__ import annotations

import json
from typing import Any

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator


class PlannedCommand(BaseModel):
    model_config = ConfigDict(extra="ignore")
    name: str = Field(description="Catalog command name, for example project.set_tempo. Use compose for a new drums, bass, chords, pad, melody, lead, or arp part.")
    args_json: str = Field(default="{}", description="JSON object of arguments. Use {} when the command takes none.")

    @model_validator(mode="before")
    @classmethod
    def _lift_args(cls, data: Any) -> Any:
        if isinstance(data, dict) and "args" in data and not data.get("args_json"):
            args = data["args"]
            lifted = json.dumps(args) if not isinstance(args, str) else args
            data = {**data, "args_json": lifted}
        return data

    @field_validator("args_json", mode="before")
    @classmethod
    def _stringify(cls, value: Any) -> str:
        if value is None or value == "":
            return "{}"
        if isinstance(value, str):
            return value
        return json.dumps(value)

    def parsed_args(self) -> dict[str, Any]:
        try:
            parsed = json.loads(self.args_json or "{}")
        except json.JSONDecodeError as e:
            raise ValueError(f"args_json is not JSON ({e.msg})") from e
        if not isinstance(parsed, dict):
            raise ValueError("args_json must be a JSON object")
        return parsed


class CommandBatch(BaseModel):
    model_config = ConfigDict(extra="ignore")
    commands: list[PlannedCommand] = Field(
        default_factory=list,
        max_length=16,
        description="Ordered commands applied as one undo step. Empty when nothing should change.",
    )
    reason: str = Field(max_length=800, description="One sentence for the user, in the language of their request.")

    @classmethod
    def from_commands(cls, commands: list[dict[str, Any]], reason: str = "reference") -> CommandBatch:
        return cls(commands=[PlannedCommand.model_validate({"name": c["name"], "args": c.get("args") or {}})
                             for c in commands], reason=reason)


def coerce_batch(raw: Any) -> CommandBatch:
    if isinstance(raw, CommandBatch):
        return raw
    if isinstance(raw, dict):
        return CommandBatch.model_validate(raw)
    if hasattr(raw, "model_dump"):
        return CommandBatch.model_validate(raw.model_dump())
    raise TypeError(f"planner returned {type(raw).__name__}, expected CommandBatch")
