"""Skill selection, curated examples, and preference normalization. No model and no Postgres."""
from __future__ import annotations

import asyncio

from ai_agent.knowledge.examples import MemoryExampleStore, curated_examples
from ai_agent.knowledge.genres import GENRES
from ai_agent.knowledge.ingest import check_knowledge
from ai_agent.knowledge.preferences import MIX_PROFILES, PreferencesIn, normalize
from ai_agent.skills.loader import PINNED, SkillContext, select


def test_knowledge_check_is_clean():
    assert check_knowledge() == []


def test_pinned_rules_survive_a_tiny_budget():
    chosen = select("quick_action", SkillContext(agent="quick_action"), budget_tokens=1)
    assert [module.path for module in chosen] == list(PINNED)


def test_genre_and_role_filters():
    lofi = {module.path for module in select("goal", SkillContext(agent="goal", genre="lofi"))}
    assert "goal/arrangement/lofi" in lofi
    assert "goal/arrangement/house" not in lofi
    drums = {module.path for module in select("composer", SkillContext(agent="composer", genre="house", role="drums"))}
    assert "composer/drums" in drums
    assert "composer/house" in drums
    assert "composer/bass" not in drums
    assert "composer/lofi" not in drums


def test_six_genres_match_arrangement_skills():
    assert len(GENRES) == 6
    names = {row["genre"] for row in GENRES}
    assert names == {"lofi", "hip_hop", "pop", "house", "rock", "rnb"}
    for row in GENRES:
        assert row["mix_targets"]["mix_profile"] in MIX_PROFILES


def test_tempo_example_is_the_nearest():
    store = MemoryExampleStore(curated_examples())
    hits = asyncio.run(store.search("Please set the tempo to 100"))
    assert hits
    assert "tempo" in hits[0].request.lower()


def test_preferences_accept_mix_profile_labels():
    saved = normalize(PreferencesIn(genres=["Lo-fi", "Lo-fi"], instruments=["warm pad"], mix_profile="Warm & Spacious", language="ko"))
    assert saved["genres"] == ["Lo-fi"]
    assert saved["mix_profile"] == "warm_spacious"
    assert saved["language"] == "ko"
    try:
        normalize(PreferencesIn(mix_profile="huge"))
    except ValueError as e:
        assert "mix_profile" in str(e)
    else:
        raise AssertionError("expected an unknown mix profile to fail")
