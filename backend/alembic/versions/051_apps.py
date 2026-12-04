"""Apps: an assistant with its routines, installed from the catalog or made in the app.

Revision ID: 051
Revises: 050
Create Date: 2026-12-04

An app is the assistant it chats as and the routines that run as it (Apps in the app).
The assistant keeps a one-line summary and, when installed from the catalog, its key. A
routine's run made on a conversation remembers which one, so the conversation shows what
the user's apps found in it ("From your apps").
"""

from typing import Sequence, Union

import sqlalchemy as sa
from sqlalchemy import inspect as sa_inspect
from sqlalchemy.dialects.postgresql import UUID

from alembic import op

revision: str = "051"
down_revision: Union[str, None] = "050"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    inspector = sa_inspect(op.get_bind())
    assistant_columns = {c["name"] for c in inspector.get_columns("assistants")}
    if "summary" not in assistant_columns:
        op.add_column(
            "assistants",
            sa.Column("summary", sa.String(120), nullable=False, server_default=""),
        )
    if "catalog_key" not in assistant_columns:
        op.add_column("assistants", sa.Column("catalog_key", sa.String(40), nullable=True))
    if "conversation_id" not in {c["name"] for c in inspector.get_columns("routine_runs")}:
        op.add_column(
            "routine_runs",
            sa.Column(
                "conversation_id",
                UUID(as_uuid=True),
                sa.ForeignKey("conversations.id", ondelete="SET NULL"),
                nullable=True,
            ),
        )
        op.create_index("ix_routine_runs_conversation_id", "routine_runs", ["conversation_id"])


def downgrade() -> None:
    op.drop_index("ix_routine_runs_conversation_id", table_name="routine_runs")
    op.drop_column("routine_runs", "conversation_id")
    op.drop_column("assistants", "catalog_key")
    op.drop_column("assistants", "summary")
