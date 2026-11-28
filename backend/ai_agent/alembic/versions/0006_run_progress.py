"""Persist the latest task plan for the active conversation run.

Revision ID: 0006
Revises: 0005
"""
from sqlalchemy import JSON, Column, inspect

from alembic import op

revision = "0006"
down_revision = "0005"
branch_labels = None
depends_on = None


def upgrade() -> None:
    if "task_plan" not in {column["name"] for column in inspect(op.get_bind()).get_columns("runs")}:
        op.add_column("runs", Column("task_plan", JSON, nullable=True))


def downgrade() -> None:
    op.drop_column("runs", "task_plan")
