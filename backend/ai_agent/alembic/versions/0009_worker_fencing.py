"""Persist the active worker fence across Redis failover."""
from sqlalchemy import Column, String, inspect

from alembic import op

revision = "0009"
down_revision = "0008"


def upgrade() -> None:
    if "worker_lease" not in {column["name"] for column in inspect(op.get_bind()).get_columns("runs")}:
        op.add_column("runs", Column("worker_lease", String(64), nullable=True))


def downgrade() -> None:
    op.drop_column("runs", "worker_lease")
