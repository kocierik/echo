"""Voice fingerprints from 3D-Speaker CAM++: 512 numbers instead of WeSpeaker's 256.

Revision ID: 049
Revises: 048
Create Date: 2026-11-28

Fingerprints of two models cannot be compared, so the old ones go: segments lose theirs
(`make reembed-voices` makes new ones for the segments whose audio is still kept, and
rebuilds the profiles from their confirmed segments), the turns' copies go, and voice
profiles keep their name and person but have no fingerprint until the voice is named
again (the column becomes nullable). Labels already on segments stay as they are.
"""

from typing import Sequence, Union

from pgvector.sqlalchemy import Vector

from alembic import op

revision: str = "049"
down_revision: Union[str, None] = "048"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.execute("UPDATE segments SET voice_embedding = NULL WHERE voice_embedding IS NOT NULL")
    op.alter_column("segments", "voice_embedding", type_=Vector(512))
    op.alter_column("voice_profiles", "embedding", nullable=True)
    op.execute("UPDATE voice_profiles SET embedding = NULL, sample_count = 0")
    op.alter_column("voice_profiles", "embedding", type_=Vector(512))
    # The turns' fingerprints, kept for naming one turn, are of the old model too
    op.execute(
        """
        UPDATE transcriptions SET turns = (
            SELECT jsonb_agg(turn - 'embedding') FROM jsonb_array_elements(turns) AS turn
        )
        WHERE jsonb_typeof(turns) = 'array'
        """
    )


def downgrade() -> None:
    # The new fingerprints mean nothing to the old model: profiles go, segments keep labels
    op.execute("UPDATE segments SET voice_embedding = NULL, voice_profile_id = NULL")
    op.alter_column("segments", "voice_embedding", type_=Vector(256))
    op.execute("DELETE FROM voice_profiles")
    op.alter_column("voice_profiles", "embedding", type_=Vector(256), nullable=False)
