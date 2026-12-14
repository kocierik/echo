from sqlalchemy import Integer, String, Text
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, TimestampMixin, UUIDPrimaryKey

# What Privacy offers: a day, a week, a month, a year
AUDIO_RETENTION_CHOICES = (1, 7, 30, 365)


class User(UUIDPrimaryKey, TimestampMixin, Base):
    """An account: signing in with it gives a phone its own API key."""

    __tablename__ = "users"

    # Stored stripped and lower-cased (normalize_email)
    email: Mapped[str] = mapped_column(String(320), nullable=False, unique=True)
    # Argon2id (app/services/accounts/passwords.py); "" for an account made with Google, which has
    # no password (verify_password is always false for it)
    password_hash: Mapped[str] = mapped_column(Text, nullable=False)
    # Google's id for the person ("sub"), once they signed in with Google
    google_subject: Mapped[str | None] = mapped_column(
        String(255), nullable=True, unique=True, index=True
    )
    # The language the user speaks: the wearable's transcription and the app's dictation
    language: Mapped[str] = mapped_column(String(5), nullable=False, server_default="it")
    # Other languages the user hears around them (services/ai/language.py HEARD_LANGUAGES):
    # with any, transcription recognises which one each segment is in
    other_languages: Mapped[list[str]] = mapped_column(
        JSONB,
        nullable=False,
        server_default="[]",
        default=list,
    )
    # What the app calls the user ("Good afternoon, Erik"); none until they give one
    name: Mapped[str | None] = mapped_column(String(100), nullable=True)
    # The user's own instructions to Echo, added to every answer (services/memory/personal.py)
    instructions: Mapped[str | None] = mapped_column(Text, nullable=True)
    # The plan: speech a month, web searches, routines (services/accounts/plans.py); set by the
    # operator with `make set-plan` until payments exist
    plan: Mapped[str] = mapped_column(String(20), nullable=False, server_default="free")
    # Days its transcribed audio is kept (Privacy), one of AUDIO_RETENTION_CHOICES; none:
    # the server's completed_audio_retention_hours (workers/retention.py)
    audio_retention_days: Mapped[int | None] = mapped_column(Integer, nullable=True)
