"""A routine's short name: "Meteo Milano", shown in place of its whole instruction.

Revision ID: 053
Revises: 052
Create Date: 2026-12-05

Written by the model when it creates the routine (ECHO_CREATE_ROUTINE's `title`), or the
catalog entry's name. Routines made before have none: the app shows their instruction.
"""

from typing import Sequence, Union

import sqlalchemy as sa
from sqlalchemy import inspect as sa_inspect

from alembic import op

revision: str = "053"
down_revision: Union[str, None] = "052"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    columns = {c["name"] for c in sa_inspect(op.get_bind()).get_columns("routines")}
    if "title" not in columns:
        op.add_column("routines", sa.Column("title", sa.String(60), nullable=True))


def downgrade() -> None:
    op.drop_column("routines", "title")
