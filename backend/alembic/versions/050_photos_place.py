"""Where a photo was taken, as the phone names it ("Place Masséna, Nice").

Revision ID: 050
Revises: 049
Create Date: 2026-11-29

Sent by the app with the image when Echo may already read the position (it never asks
for a photo): the vision model and the web search are told where the user is, so "what
statue is this?" looks in the right city, and memory says where the photo was taken.
"""

from typing import Sequence, Union

import sqlalchemy as sa
from sqlalchemy import inspect as sa_inspect

from alembic import op

revision: str = "050"
down_revision: Union[str, None] = "049"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    inspector = sa_inspect(op.get_bind())
    if "place" not in {c["name"] for c in inspector.get_columns("photos")}:
        op.add_column("photos", sa.Column("place", sa.String(200), nullable=True))


def downgrade() -> None:
    op.drop_column("photos", "place")
