"""How long an account keeps its transcribed audio, as the user chose it in Privacy.

Revision ID: 055
Revises: 054
Create Date: 2026-12-13

Null: the server's COMPLETED_AUDIO_RETENTION_HOURS, as before. Additive only.
"""

from typing import Sequence, Union

import sqlalchemy as sa
from sqlalchemy import inspect as sa_inspect

from alembic import op

revision: str = "055"
down_revision: Union[str, None] = "054"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    columns = {c["name"] for c in sa_inspect(op.get_bind()).get_columns("users")}
    if "audio_retention_days" not in columns:
        op.add_column("users", sa.Column("audio_retention_days", sa.Integer(), nullable=True))


def downgrade() -> None:
    op.drop_column("users", "audio_retention_days")
