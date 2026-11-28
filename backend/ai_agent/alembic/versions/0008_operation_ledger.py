"""Keep issued edits and approval decisions across Redis loss.

Revision ID: 0008
Revises: 0007
"""
import sqlalchemy as sa

from alembic import op

revision = "0008"
down_revision = "0007"
branch_labels = None
depends_on = None


def upgrade() -> None:
    schema = sa.inspect(op.get_bind())
    if "pending_question_id" not in {column["name"] for column in schema.get_columns("runs")}:
        op.add_column("runs", sa.Column("pending_question_id", sa.String(128)))
    if "run_operations" not in schema.get_table_names():
        op.create_table(
            "run_operations",
            sa.Column("run_id", sa.String(36), sa.ForeignKey("runs.run_id", ondelete="CASCADE"), primary_key=True),
            sa.Column("operation_id", sa.String(128), primary_key=True),
            sa.Column("kind", sa.String(32), nullable=False),
            sa.Column("frame", sa.JSON, nullable=False),
            sa.Column("lease", sa.String(64)),
            sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
            sa.Column("receipt", sa.JSON),
        )


def downgrade() -> None:
    op.drop_table("run_operations")
    op.drop_column("runs", "pending_question_id")
