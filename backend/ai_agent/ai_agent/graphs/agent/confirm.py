"""Yes or no for a destructive batch. Only an explicit confirm applies it."""
from __future__ import annotations

import json
from typing import Any

CONFIRM_OPTIONS = [{"option_id": "confirm", "label": "Apply"}, {"option_id": "cancel", "label": "Cancel"}]
_YES = frozenset({"confirm", "yes", "apply", "ok", "y"})


def is_confirmed(answer: Any) -> bool:
    """Fail closed. Only an explicit confirm applies a destructive batch."""
    if not isinstance(answer, dict):
        return isinstance(answer, str) and answer.strip().lower() in _YES
    kind = answer.get("kind")
    if kind == "option":
        return answer.get("option_id") in _YES
    if kind == "approval":
        return bool(answer.get("approved"))
    if kind == "text":
        return str(answer.get("text") or "").strip().lower() in _YES
    return False


def confirmation_prompt(reason: str, commands: list[dict[str, Any]]) -> str:
    lines = [reason.strip() or "This change removes or overwrites something."]
    for cmd in commands:
        preview = json.dumps(cmd.get("args") or {}, separators=(",", ":"))
        if len(preview) > 140:
            preview = preview[:137] + "..."
        lines.append(f"• {cmd['name']} {preview}")
    return "\n".join(lines)[:2000]
