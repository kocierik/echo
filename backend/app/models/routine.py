import uuid
from datetime import datetime, timezone

from sqlalchemy import Boolean, DateTime, ForeignKey, Index, String, Text
from sqlalchemy.dialects.postgresql import JSONB, UUID
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, UUIDPrimaryKey


class Routine(UUIDPrimaryKey, Base):
    """Something Echo does on its own at a time the user asked for (services/agents/routines.py).

    Created by asking Echo; run by workers/routines.py at `next_run_at` (UTC), the
    schedule's wall time in `timezone`. Each run is a RoutineRun; `mode` decides whether a
    run reports every time, only when its condition holds, or only what is new.
    """

    __tablename__ = "routines"
    __table_args__ = (Index("ix_routines_due", "active", "next_run_at"),)

    user_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), nullable=False, index=True)
    # The request in the user's words: "dimmi che tempo fa a Milano"
    instruction: Mapped[str] = mapped_column(Text, nullable=False)
    # Its short name, "Meteo Milano"; none before 053 (the app shows the instruction)
    title: Mapped[str | None] = mapped_column(String(60), nullable=True)
    # {"kind", "time", "days"?, "day_of_month"?} (services/routines.validate_schedule)
    schedule: Mapped[dict] = mapped_column(JSONB, nullable=False)
    timezone: Mapped[str] = mapped_column(String(64), nullable=False)
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    next_run_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    last_run_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    # "always" | "only_if" | "only_new" (services/agents/routine_results.py)
    mode: Mapped[str] = mapped_column(
        String(10), nullable=False, default="always", server_default="always"
    )
    # The assistant it belongs to (Profile → Assistants); none: plain Echo
    assistant_id: Mapped[uuid.UUID | None] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("assistants.id", name="fk_routines_assistant", ondelete="SET NULL"),
        nullable=True,
    )
    # The latest run's status: "reported" | "nothing" | "failed" | "skipped" ("ok" before 026)
    last_status: Mapped[str | None] = mapped_column(String(10), nullable=True)
    last_answer: Mapped[str | None] = mapped_column(Text, nullable=True)
    # Where it was asked for: "chat" | "voice" | "catalog"
    source: Mapped[str] = mapped_column(String(10), nullable=False)
    # The catalog entry it was added from (services/agents/routine_catalog.py); none when asked for
    catalog_key: Mapped[str | None] = mapped_column(String(40), nullable=True)
    # A routine run by conversations: the end of the last one it ran on (from its creation)
    last_conversation_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=lambda: datetime.now(timezone.utc)
    )
