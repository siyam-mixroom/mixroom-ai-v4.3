"""Synthetic rating sessions exercise imports and are never written as pilot data."""
from copy import deepcopy

import pytest

from ai_agent.evals.composer.refinement_listening import FAMILIES, PILOT_SCHEMA, SCORES, corpus_identity, summarize


@pytest.fixture
def corpus():
    public, private = [], []
    for index in range(12):
        excerpt = f"excerpt-{index + 1:02d}"
        raw = ["a" * 64, "b" * 64]
        matched = ["c" * 64, "d" * 64]
        public.append({"excerpt": excerpt, "task": "Synthetic fixture request", "audio": {"raw": raw, "level_matched": matched}})
        private.append({"excerpt": excerpt, "family": FAMILIES[index // 4], "variant": index % 4,
                        "A": "original", "B": "candidate", "measurements": {"takes": [
                            {"measurements": {"sha256": digest}} for digest in matched]},
                        "native_comparison": {"baseline": {"sha256": raw[0]}, "candidate": {"sha256": raw[1]}}})
    header = {"schema": PILOT_SCHEMA, "corpus": corpus_identity(public)}
    return {**header, "excerpts": private}, {**header, "excerpts": public}


def session(key, listener="synthetic", indices=(1,), preference="B"):
    return {"schema": PILOT_SCHEMA, "corpus": key["corpus"], "listener": listener,
            "ratings": [{"excerpt": f"excerpt-{index:02d}", "preference": preference, "playback_mode": "raw",
                         "comments": "", **dict.fromkeys(SCORES)} for index in indices]}


@pytest.mark.parametrize(("field", "value"), [
    ("fulfillment_A", 999), ("coherence_B", -2), ("fulfillment_A", "5"), ("coherence_A", True),
    ("comments", []), ("comments", "a" * 1501), ("unknown", 1), ("excerpt", "excerpt-13"),
])
def test_malformed_ratings_are_rejected(corpus, field, value):
    key, manifest = corpus
    rating = session(key)
    rating["ratings"][0][field] = value
    with pytest.raises(ValueError):
        summarize(key, [rating], manifest=manifest)


def test_requires_complete_record_and_correct_corpus(corpus):
    key, manifest = corpus
    rating = session(key)
    del rating["ratings"][0]["comments"]
    with pytest.raises(ValueError):
        summarize(key, [rating], manifest=manifest)
    rating = session(key)
    rating["corpus"] = "f" * 64
    with pytest.raises(ValueError):
        summarize(key, [rating], manifest=manifest)
    for field, value in [("A", "candidate"), ("excerpt", "excerpt-02"), ("variant", 2)]:
        invalid = deepcopy(key)
        invalid["excerpts"][0][field] = value
        with pytest.raises(ValueError):
            summarize(invalid, [], manifest=manifest)


def test_duplicate_judgments_are_rejected_across_playback_modes(corpus):
    key, manifest = corpus
    a, b = session(key), session(key, listener=" synthetic ")
    b["ratings"][0]["playback_mode"] = "level_matched"
    with pytest.raises(ValueError):
        summarize(key, [a, b], manifest=manifest)
    a["ratings"].extend(b["ratings"])
    with pytest.raises(ValueError):
        summarize(key, [a], manifest=manifest)


def test_pilot_requires_three_independent_judgments_per_excerpt(corpus):
    key, manifest = corpus
    partial = summarize(key, [session(key, str(i), (i,)) for i in range(1, 4)], manifest=manifest)
    assert partial["listeners"] == partial["judgments"] == 3
    assert len(partial["missing_excerpts"]) == 9 and len(partial["under_covered_excerpts"]) == 12
    assert not partial["pilot_complete"]

    sessions = [session(key, str(i), range(1, 13), choice) for i, choice in enumerate(("A", "B", "cannot_judge"))]
    sessions[0]["ratings"][0]["preference"] = "tie"
    sessions[1]["ratings"][1]["preference"] = "both_unacceptable"
    complete = summarize(key, sessions, manifest=manifest)
    assert complete["pilot_complete"] and complete["judgments"] == 36 and not complete["missing_excerpts"]
    assert complete["by_excerpt"]["excerpt-01"] == {
        "listeners": 3, "missing_scores": 12, "win": 1, "tie": 1, "loss": 0,
        "both_unacceptable": 0, "cannot_judge": 1, "disagreement": True,
    }
    assert complete["by_family"][FAMILIES[0]]["both_unacceptable"] == 1
    assert complete["by_family"][FAMILIES[0]]["loss"] == 3
