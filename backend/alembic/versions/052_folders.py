"""Folders: Saved's lists become folders, notes or checklists, with documents in them.

Revision ID: 052
Revises: 051
Create Date: 2026-12-04

A list is now a folder the user can also make and change in the app: of notes (as
before) or a checklist, whose things are ticked off (`saved_items.done_at`). A folder has
a colour, and may take what the user mentions in a conversation (`auto_add`). A document
may be filed in a folder (`documents.list_id`); deleting the folder leaves it unfiled.
"""

from typing import Sequence, Union

import sqlalchemy as sa
from sqlalchemy import inspect as sa_inspect
from sqlalchemy.dialects.postgresql import UUID

from alembic import op

revision: str = "052"
down_revision: Union[str, None] = "051"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    inspector = sa_inspect(op.get_bind())
    lists = {c["name"] for c in inspector.get_columns("saved_lists")}
    if "kind" not in lists:
        op.add_column(
            "saved_lists",
            sa.Column("kind", sa.String(10), nullable=False, server_default="notes"),
        )
    if "color" not in lists:
        op.add_column("saved_lists", sa.Column("color", sa.String(12), nullable=True))
    if "auto_add" not in lists:
        op.add_column(
            "saved_lists",
            sa.Column("auto_add", sa.Boolean(), nullable=False, server_default=sa.false()),
        )
    if "done_at" not in {c["name"] for c in inspector.get_columns("saved_items")}:
        op.add_column(
            "saved_items", sa.Column("done_at", sa.DateTime(timezone=True), nullable=True)
        )
    if "list_id" not in {c["name"] for c in inspector.get_columns("documents")}:
        op.add_column(
            "documents",
            sa.Column(
                "list_id",
                UUID(as_uuid=True),
                sa.ForeignKey("saved_lists.id", ondelete="SET NULL"),
                nullable=True,
            ),
        )
        op.create_index("ix_documents_list_id", "documents", ["list_id"])


def downgrade() -> None:
    op.drop_index("ix_documents_list_id", table_name="documents")
    op.drop_column("documents", "list_id")
    op.drop_column("saved_items", "done_at")
    op.drop_column("saved_lists", "auto_add")
    op.drop_column("saved_lists", "color")
    op.drop_column("saved_lists", "kind")
