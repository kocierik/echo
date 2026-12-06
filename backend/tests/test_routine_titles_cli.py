import uuid
from datetime import datetime, timedelta, timezone

from app.cli.routine_titles import title_routines
from app.models.routine import Routine
from tests.conftest import TEST_USER_ID
from tests.conftest import test_session as _sessions


def _routine(instruction, title=None):
    return Routine(
        id=uuid.uuid4(), user_id=TEST_USER_ID, instruction=instruction, title=title,
        schedule={"kind": "daily", "time": "07:00"}, timezone="Europe/Rome",
        next_run_at=datetime.now(timezone.utc) + timedelta(hours=3), source="voice",
    )


async def test_only_the_untitled_routines_get_a_title(db_session):
    untitled, failing, titled = (
        _routine("Dimmi il meteo a Riccione"),
        _routine("Riassumi la settimana"),
        _routine("Elenca le cose da fare", title="Cose da fare"),
    )
    db_session.add_all([untitled, failing, titled])
    await db_session.commit()

    answers = {untitled.instruction: {"title": "  Meteo Riccione " + "x" * 80},
               failing.instruction: RuntimeError("down")}

    class _ByInstruction:
        async def complete_json(self, messages, temperature=0.1):
            answer = answers[messages[-1].content]
            if isinstance(answer, Exception):
                raise answer
            return answer

    assert await title_routines(session_factory=_sessions, llm_service=_ByInstruction()) == 1

    for routine in (untitled, failing, titled):
        await db_session.refresh(routine)
    assert untitled.title == ("Meteo Riccione " + "x" * 80)[:60]
    assert failing.title is None
    assert titled.title == "Cose da fare"
