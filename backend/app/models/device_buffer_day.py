import uuid
from datetime import date, datetime, timezone

from sqlalchemy import Date, DateTime, Integer
from sqlalchemy.dialects.postgresql import UUID
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base


def _now() -> datetime:
    return datetime.now(timezone.utc)


class DeviceBufferDay(Base):
    """A day of the wearable's buffers, as the phone reports them (PUT /device/buffer): how
    full its memory and microSD got, to learn whether the card is ever needed."""

    __tablename__ = "device_buffer_days"

    user_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), primary_key=True)
    day: Mapped[date] = mapped_column(Date, primary_key=True)
    # Speech waiting in the wearable's memory (PSRAM) at its fullest
    max_memory_kb: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    # The wearable's lost-segment counter at its highest (it restarts at 0 with the wearable)
    max_dropped: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    # The card: null all day when there is none
    card_total_mb: Mapped[int | None] = mapped_column(Integer, nullable=True)
    min_card_free_mb: Mapped[int | None] = mapped_column(Integer, nullable=True)
    max_card_pending_kb: Mapped[int | None] = mapped_column(Integer, nullable=True)
    reports: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, default=_now, onupdate=_now
    )
