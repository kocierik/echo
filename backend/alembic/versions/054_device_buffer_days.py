"""A day of the wearable's buffers (PSRAM and microSD), as the phone reports them.

Revision ID: 054
Revises: 053
Create Date: 2026-12-05

Additive only: one new table; downgrade drops it.
"""

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import UUID

revision: str = "054"
down_revision: Union[str, None] = "053"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.create_table(
        "device_buffer_days",
        sa.Column("user_id", UUID(as_uuid=True), primary_key=True),
        sa.Column("day", sa.Date(), primary_key=True),
        sa.Column("max_memory_kb", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("max_dropped", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("card_total_mb", sa.Integer(), nullable=True),
        sa.Column("min_card_free_mb", sa.Integer(), nullable=True),
        sa.Column("max_card_pending_kb", sa.Integer(), nullable=True),
        sa.Column("reports", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )


def downgrade() -> None:
    op.drop_table("device_buffer_days")
