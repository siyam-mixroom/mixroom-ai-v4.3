"""Persist request identity and terminal replies.

Revision ID: 0005
Revises: 0004
"""
from sqlalchemy import JSON, Column, Integer, String, inspect

from alembic import op

revision = "0005"
down_revision = "0004"
branch_labels = None
depends_on = None


def upgrade() -> None:
    schema = inspect(op.get_bind())
    columns = {column["name"] for column in schema.get_columns("runs")}
    for name in ("message_id", "request_payload", "auth_session_id", "device_id", "terminal_frame"):
        if name not in columns:
            field_type = JSON() if name in {"request_payload", "terminal_frame"} else String(128)
            op.add_column("runs", Column(name, field_type, nullable=True))
    if "active_ms" not in columns:
        op.add_column("runs", Column("active_ms", Integer, server_default="0", nullable=False))
    if "ix_runs_message" not in {index["name"] for index in schema.get_indexes("runs")}:
        op.create_index("ix_runs_message", "runs", ["user_id", "project_id", "message_id"], unique=True)


def downgrade() -> None:
    op.drop_index("ix_runs_message", table_name="runs")
    columns = {column["name"] for column in inspect(op.get_bind()).get_columns("runs")}
    for name in ("message_id", "request_payload", "auth_session_id", "device_id", "terminal_frame", "active_ms"):
        if name in columns:
            op.drop_column("runs", name)
