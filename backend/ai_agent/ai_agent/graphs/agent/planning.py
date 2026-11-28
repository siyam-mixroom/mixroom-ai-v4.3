"""A checkpointed working plan. The agent still chooses and executes tools."""
from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator


class PlanStep(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: str = Field(min_length=1, max_length=40)
    description: str = Field(min_length=1, max_length=220)
    depends_on: list[str] = Field(default_factory=list, max_length=10)
    status: Literal["pending", "in_progress", "completed", "blocked"] = "pending"
    evidence: str = Field(default="", max_length=400)
    evidence_refs: list[str] = Field(default_factory=list, max_length=8)
    criteria: list[int] = Field(default_factory=list, max_length=8)


class PlanUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    expected_revision: int = Field(ge=0)
    objective: str = Field(min_length=1, max_length=300)
    acceptance_criteria: list[str] = Field(min_length=1, max_length=8)
    steps: list[PlanStep] = Field(min_length=1, max_length=12)

    @model_validator(mode="after")
    def validate_dependencies(self) -> PlanUpdate:
        if any(not item.strip() or len(item) > 250 for item in self.acceptance_criteria):
            raise ValueError("Acceptance criteria must be 1–250 characters.")
        by_id = {step.id: step for step in self.steps}
        if len(by_id) != len(self.steps):
            raise ValueError("Step IDs must be unique.")
        remaining = set(by_id)
        while remaining:
            ready = {key for key in remaining if set(by_id[key].depends_on) <= by_id.keys() - remaining}
            if not ready:
                raise ValueError("Dependencies must reference existing steps and cannot form a cycle.")
            remaining -= ready
        for step in self.steps:
            if step.status in {"completed", "blocked"} and not step.evidence.strip():
                raise ValueError("Completed and blocked steps need evidence.")
            if step.status == "completed" and any(by_id[key].status != "completed" for key in step.depends_on):
                raise ValueError("Complete dependencies before marking a step completed.")
            if any(index < 1 or index > len(self.acceptance_criteria) for index in step.criteria):
                raise ValueError("Criteria references are numbered from 1 and must exist in this plan.")
        return self
