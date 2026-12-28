"""Which conversations are worth finding again, and the voices worth a name in them.

Revision ID: 056
Revises: 055
Create Date: 2026-12-22

Null `relevant`: not judged, shown as before. Additive only.
"""

from typing import Sequence, Union

import sqlalchemy as sa
from sqlalchemy import inspect as sa_inspect
from sqlalchemy.dialects.postgresql import JSONB

from alembic import op

revision: str = "056"
down_revision: Union[str, None] = "055"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    columns = {c["name"] for c in sa_inspect(op.get_bind()).get_columns("conversations")}
    if "relevant" not in columns:
        op.add_column("conversations", sa.Column("relevant", sa.Boolean(), nullable=True))
    if "voice_questions" not in columns:
        op.add_column("conversations", sa.Column("voice_questions", JSONB(), nullable=True))
    if "summary_stale" not in columns:
        op.add_column("conversations", sa.Column(
            "summary_stale", sa.Boolean(), nullable=False, server_default=sa.false()
        ))


def downgrade() -> None:
    op.drop_column("conversations", "summary_stale")
    op.drop_column("conversations", "voice_questions")
    op.drop_column("conversations", "relevant")
