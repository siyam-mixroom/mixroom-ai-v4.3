"""Same tool-calling prompt on Claude, GPT, and Gemini.

Skipped unless all three keys are configured. This is the milestone 2 smoke
check; `python -m ai_agent.llm.smoke` is the same call without the skip.
"""
from __future__ import annotations

import json

import pytest
from langchain_core.messages import HumanMessage, SystemMessage
from langchain_core.tools import StructuredTool

from ai_agent.config import get_settings
from ai_agent.llm.registry import ModelRegistry

_SETTINGS = get_settings()
_HAS_ALL_KEYS = bool(_SETTINGS.anthropic_api_key and _SETTINGS.openai_api_key and _SETTINGS.google_api_key)

pytestmark = pytest.mark.skipif(
    not _HAS_ALL_KEYS,
    reason="needs ANTHROPIC_API_KEY, OPENAI_API_KEY, and GOOGLE_API_KEY",
)


def _tool() -> StructuredTool:
    def set_tempo(bpm: float, time_stretch_audio: bool, preserve_pitch: bool) -> str:
        return json.dumps({"ok": True, "bpm": bpm})

    return StructuredTool.from_function(set_tempo, name="project_set_tempo", description="Set the project tempo in BPM.")


@pytest.mark.asyncio
async def test_the_same_tool_prompt_runs_on_each_provider():
    configured = ModelRegistry.from_settings()
    assert configured.available >= {"anthropic", "openai", "google_genai"}
    prompt = ModelRegistry.prepare_messages(
        "openai",
        [
            SystemMessage(content="You control a DAW. Use tools when asked to change the project."),
            HumanMessage(content="Set the tempo to 128 BPM, keep audio pitch, no stretching."),
        ],
    )
    for provider in ("anthropic", "openai", "google_genai"):
        one = ModelRegistry.from_file(registry_path(), available_providers={provider})
        resolved = one.model("agent", tier="standard")
        assert resolved.provider == provider
        response = await resolved.runnable(tools=[_tool()]).ainvoke(ModelRegistry.prepare_messages(provider, prompt))
        calls = getattr(response, "tool_calls", [])
        assert calls and calls[0]["name"] == "project_set_tempo"
        assert abs(float(calls[0]["args"]["bpm"]) - 128) <= 0.01


def registry_path():
    from pathlib import Path

    return Path(__file__).resolve().parent.parent / "ai_agent" / "llm" / "models.yaml"
