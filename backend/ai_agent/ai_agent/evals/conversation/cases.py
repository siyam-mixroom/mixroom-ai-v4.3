"""Grounding cases for Conversational mode.

Retrieval is scored with no model: the manual search must surface the cited
facts. `must_not_claim` is scored against an answer, whether that answer came
from a scripted model or a live one.
"""
from __future__ import annotations

PASS_THRESHOLD = 0.8

CASES: list[dict] = [
    {
        "id": "export",
        "question": "How do I export?",
        "language": "en",
        "must_retrieve": ["WAV", "Tap Export"],
        "must_not_claim": ["Dolby Atmos", "surround sound"],
    },
    {
        "id": "prompt_limits",
        "question": "What are the prompt limits?",
        "language": "en",
        "must_retrieve": ["daily limits", "weekly limits"],
        "must_not_claim": ["unlimited on the free plan"],
    },
    {
        "id": "plugins",
        "question": "Can I use external plugins?",
        "language": "en",
        "must_retrieve": ["desktop"],
        "must_not_claim": ["iPhone hosts VST plugins"],
    },
    {
        "id": "export_ko",
        "question": "How do I export WAV audio?",
        "customer_question": "내보내기 WAV",
        "language": "ko",
        "must_retrieve": ["WAV", "Export"],
        "must_not_claim": ["Dolby Atmos"],
    },
]

# Customer language differs from the model-formulated English lookup.
CASES.append({
    "id": "export_ja", "question": "How do I export WAV audio?",
    "customer_question": "音声を書き出す方法を教えて", "language": "ja",
    "must_retrieve": ["WAV", "Export"], "must_not_claim": ["Dolby Atmos"],
})
