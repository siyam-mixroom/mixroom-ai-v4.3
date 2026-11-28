"""Keep bounded, ordered steering messages with their active run.

Revision ID: 0007
Revises: 0006
"""
from sqlalchemy import JSON, Column, inspect

from alembic import op

revision = "0007"
down_revision = "0006"
branch_labels = None
depends_on = None


def upgrade() -> None:
    if "steering" not in {column["name"] for column in inspect(op.get_bind()).get_columns("runs")}:
        op.add_column("runs", Column("steering", JSON, nullable=True))


def downgrade() -> None:
    op.drop_column("runs", "steering")
