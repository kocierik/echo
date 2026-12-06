"""Gives a title to the routines made before they had one (migration 053).

Run once: python -m app.cli.routine_titles. Routines made since get theirs from the model
that makes them (ECHO_CREATE_ROUTINE); this asks the same of each untitled one.
"""

import asyncio
import logging

from sqlalchemy import select

from app.services.ai.llm_base import LLMMessage

logger = logging.getLogger(__name__)

_PROMPT = (
    "Name this routine of a personal assistant in 2-4 words, in the language of its "
    "instruction, as a list would show it: 'Meteo Milano', 'Decisions after meetings'. "
    'Answer in JSON: {"title": "..."}'
)


async def title_routines(*, session_factory=None, llm_service=None) -> int:
    if session_factory is None:
        from app.core.database import async_session

        session_factory = async_session
    if llm_service is None:
        from app.services.ai.llm_openai import get_llm_analysis_service

        llm_service = get_llm_analysis_service()

    from app.models.routine import Routine

    titled = 0
    async with session_factory() as db:
        for routine in await db.scalars(select(Routine).where(Routine.title.is_(None))):
            messages = [
                LLMMessage(role="system", content=_PROMPT),
                LLMMessage(role="user", content=routine.instruction[:1000]),
            ]
            try:
                result = await llm_service.complete_json(messages, temperature=0.2)
            except Exception:
                logger.warning("No title for routine %s", routine.id, exc_info=True)
                continue
            title = str(result.get("title") or "").strip()[:60]
            if title:
                routine.title = title
                titled += 1
        await db.commit()
    return titled


def main() -> None:
    print(asyncio.run(title_routines()))


if __name__ == "__main__":
    main()
