from unittest.mock import AsyncMock

import pytest

from ai_agent.bridge.daw_bridge import BridgeError

from .hosted_house_acceptance import measure_house


@pytest.mark.parametrize(("case", "status"), [
    ("missing", "unavailable"), ("render_failed", "unavailable"), ("silence", "failed"),
    ("wrong_window", "unavailable"), ("old_digest", "unavailable"), ("changed_project", "unavailable"),
    ("valid", "verified"),
])
async def test_house_requires_fresh_scoped_audibility_on_the_verified_roles(case, status):
    placement = {"end_beat": 8, "parts": [
        {"role": role, "range_beats": [0, 8], "clip_ids": [clip_id]}
        for role, clip_id in [("bass", "sub"), ("drums", "kit")]
    ]}
    snapshot = {"state_digest": "fresh", "project": {"tempo_bpm": 120},
                "rows": [{"row_id": 7, "name": "Sub"}, {"row_id": 8, "name": "Trap Kit"}],
                "clips": [{"clip_id": clip, "row_id": row, "kind": "midi", "note_count": 8,
                           "start_beat": 0, "length_beats": 8} for clip, row in [("sub", 7), ("kit", 8)]]}
    bridge = AsyncMock(run_id="run")
    bridge.snapshot.side_effect = [snapshot, {**snapshot, "state_digest": "changed"} if case == "changed_project" else snapshot]

    def measured(row):
        return {"row_id": row, "analysis": {"source": "render", "waveform": {
            "range_beats": [0, 4] if row == 7 and case == "wrong_window" else [0, 8],
            "project_revision": "old" if row == 7 and case == "old_digest" else "fresh",
            "run_id": "run", "scope": "authenticated-scope", "query_id": "query", "sha256": "f" * 64,
            "render_config": "juce_solo_pre_master_pcm16_v1",
            "loudness": {"integrated_lufs": None if row == 7 and case == "silence" else -18.},
        }}}

    bridge.query.return_value = {} if case == "missing" else {"rows": [measured(7), measured(8)]}
    if case == "render_failed":
        bridge.query.side_effect = BridgeError("query_failed", "could not render")
    result = await measure_house(bridge, placement)
    assert result["status"] == status
    bridge.query.assert_awaited_once_with("analysis.rows", {"row_ids": [7, 8], "range": {"start_beat": 0, "end_beat": 8}}, timeout_s=35)
    if status == "verified":
        assert {(entry["role"], entry["row_id"]) for entry in result["windows"]} == {("bass", 7), ("drums", 8)}
