"""Unit tests: "Echo, ..." voice requests (wake detection, command window, voice worker)."""

import asyncio
import json
import uuid
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest

from app.actions import voice
from app.actions.agent import AgentOutcome
from app.actions.audit import log_action
from app.actions.provider import ActionProviderError, ToolResult
from app.models.action_log import ActionLog
from app.models.chat_session import ChatSession
from app.models.segment import Segment
from app.services.ai.visuals import SPOKEN_RULES
from app.services.device.device_commands import DEVICE_COMMANDS_KEY
from app.services.transcription.transcription_enhancer import STTContext
from app.workers import main as worker_main
from app.workers import stt as stt_worker
from app.workers import voice_requests as vr
from tests.fakes.action_provider import FakeActionProvider
from tests.mocks import MockLLMService

USER_ID = uuid.UUID("a0000000-0000-0000-0000-000000000001")
OTHER_USER = uuid.UUID("a0000000-0000-0000-0000-000000000002")
T0 = datetime(2026, 10, 13, 9, 0, 0, tzinfo=timezone.utc)


def _command(text):
    idx = voice.find_wake(text)
    return None if idx is None else text[idx:]


# --- find_wake ------------------------------------------------------------------------


def test_find_wake_returns_the_command_after_the_name():
    assert _command("Echo, segnami il dentista") == "segnami il dentista"
    assert _command("ehi eco riassumimi le mail") == "riassumimi le mail"
    assert _command("Hey Echo: what's on my calendar today?") == "what's on my calendar today?"
    assert _command("hey eco, fammi un riassunto") == "fammi un riassunto"
    assert _command("ECO! segna la spesa") == "segna la spesa"
    assert _command("Ok. Echo, segnami X") == "segnami X"


def test_a_greeting_lets_ecco_and_its_spellings_through():
    # "Echo" said by an Italian is transcribed as "ecco"; after a greeting it is a call
    assert _command("[You] Ehi ecco, puoi connetterti via Gmail?") == "puoi connetterti via Gmail?"
    assert _command("Hei Echo che ore sono") == "che ore sono"
    assert _command("ei eco, segnami il dentista") == "segnami il dentista"
    assert _command("Ehy Ecco: fammi un riassunto") == "fammi un riassunto"
    assert _command("hey, eko, apri le mail") == "apri le mail"
    assert _command("Ehi! Ecco, cosa ho domani?") == "cosa ho domani?"


def test_ecco_alone_is_only_the_word():
    # Without a greeting "ecco" is Italian for "here is": never a call
    assert voice.find_wake("[You] Ecco, puoi connetterti via Gmail?") is None
    assert voice.find_wake("[Others] ecco il caffè") is None
    assert voice.find_wake("un attimo di relax, ecco") is None
    assert voice.find_wake("Eko, apri le mail") is None


def test_find_wake_ignores_the_speaker_tag():
    assert _command("[You] Echo, segnami il dentista") == "segnami il dentista"
    assert _command("[Others] ehi eco riassumimi le mail") == "riassumimi le mail"
    assert _command("[Tu] Ok, Echo: manda un messaggio") == "manda un messaggio"
    assert _command("[Altri] Eco, che ore sono") == "che ore sono"
    # The tag is not counted as a word
    assert _command("[You] uno due tre Echo, fai X") == "fai X"


def test_find_wake_rejects_words_that_only_contain_the_name():
    """Review Focus 3, first layer."""
    assert voice.find_wake("ecografia domani") is None
    assert voice.find_wake("[You] ecografia domani alle dieci") is None
    assert voice.find_wake("l'eco della stanza") is None
    assert voice.find_wake("[Others] l’eco della stanza era forte") is None
    assert voice.find_wake("ho comprato un Echo") is None
    assert voice.find_wake("[You] ho comprato un Echo.") is None
    assert voice.find_wake("nessuna parola chiave qui") is None
    assert voice.find_wake("") is None


def test_find_wake_only_near_the_start():
    assert _command("uno due tre Echo, fai X") == "fai X"
    assert voice.find_wake("uno due tre quattro Echo, fai X") is None
    assert voice.find_wake("uno due tre quattro cinque Echo fai X") is None
    assert voice.find_wake("ieri sera abbiamo parlato a lungo di Echo e del progetto") is None


def test_a_greeting_calls_echo_after_filler_words():
    # 2 Dec: "E in teoria, eeeh, ehi Echo salva questo posto" went unanswered (4 words)
    text = "[You] Tipo qua mi sì. E in teoria, eeeh, ehi Echo salva questo posto."
    assert _command(text) == "salva questo posto."
    assert _command("e allora poi alla fine hey Echo, che ore sono") == "che ore sono"
    # The bare name still has to open its sentence
    assert voice.find_wake("uno due tre quattro Echo, fai X") is None


def test_find_wake_counts_from_the_start_of_the_sentence():
    """A segment runs up to 25 s: the request may come after other talk (2026-11-22)."""
    text = ("[You] 2 colonie. Okay, va bene. Fa niente. So come si fa. Io so come si fa. "
            "6 cocco? Echo, che giorno è domani?")
    assert _command(text) == "che giorno è domani?"
    assert _command("Abbiamo finito di mangiare. Ok Echo, segnami il conto") == "segnami il conto"
    # Still far into its own sentence: a mention
    assert voice.find_wake(
        "Bene. Ieri sera abbiamo parlato a lungo di Echo e del progetto"
    ) is None


def test_find_wake_bare_name_waits_for_following_segments():
    # Addressed by name with the command in the next segment
    assert _command("Echo.") == ""
    assert _command("[You] Hey Echo") == ""
    assert _command("Ok Echo,") == ""
    # ...but a trailing noun is not an address
    assert voice.find_wake("ho comprato un Echo") is None


# --- is_assistant_request -------------------------------------------------------------


class _JsonLLM(MockLLMService):
    def __init__(self, reply):
        super().__init__()
        self.reply = reply

    async def complete_json(self, messages, temperature=0.1):
        self.call_log.append(messages)
        if isinstance(self.reply, Exception):
            raise self.reply
        return self.reply


@pytest.mark.asyncio
async def test_is_assistant_request_reads_the_json_answer():
    llm = _JsonLLM({"assistant_request": True})
    assert await voice.is_assistant_request(llm, "Echo, segnami il dentista") is True
    user_msg = llm.call_log[0][-1]
    assert user_msg.role == "user" and "segnami il dentista" in user_msg.content

    assert await voice.is_assistant_request(
        _JsonLLM({"assistant_request": False}), "ho comprato un Echo nuovo"
    ) is False


@pytest.mark.asyncio
async def test_is_assistant_request_errors_mean_no_request():
    assert await voice.is_assistant_request(_JsonLLM(RuntimeError("down")), "Echo, x") is False
    assert await voice.is_assistant_request(_JsonLLM({"assistant_request": "yes"}), "x") is False
    assert await voice.is_assistant_request(_JsonLLM({}), "Echo, x") is False
    assert await voice.is_assistant_request(_JsonLLM(["nope"]), "Echo, x") is False


# --- collect_command ------------------------------------------------------------------


def _seg(
    text,
    offset_s=0.0,
    *,
    silence=0,
    status="completed",
    user_id=USER_ID,
    conversation_id=None,
    received_delay_s=1.0,
    duration_ms=5000,
    speaker=None,
):
    recorded = T0 + timedelta(seconds=offset_s)
    return SimpleNamespace(
        id=uuid.uuid4(),
        user_id=user_id,
        speaker=speaker,
        recorded_at=recorded,
        received_at=recorded + timedelta(milliseconds=duration_ms, seconds=received_delay_s),
        duration_ms=duration_ms,
        silence_before_ms=silence,
        transcription_status=status,
        conversation_id=conversation_id,
        transcription=(
            SimpleNamespace(id=uuid.uuid4(), text=text) if status == "completed" else None
        ),
    )


class _Result:
    def __init__(self, rows):
        self.rows = rows

    def scalars(self):
        return self

    def all(self):
        return list(self.rows)

    def first(self):
        return self.rows[0] if self.rows else None

    def scalar_one_or_none(self):
        return self.rows[0] if self.rows else None


class _Db:
    """Fake async session: answers Segment and ChatSession selects from in-memory rows."""

    def __init__(self, segments=(), sessions=()):
        self.segments = list(segments)
        self.sessions = list(sessions)
        self.added = []
        self.uncommitted = []
        self.committed = []
        self.commits = 0
        self.rollbacks = 0
        self.queries = []

    async def execute(self, query):
        self.queries.append(query)
        entity = query.column_descriptions[0]["entity"]
        if entity is Segment:
            return _Result(self.segments)
        if entity is ChatSession:
            return _Result(self.sessions)
        raise AssertionError(f"unexpected query on {entity}")

    async def get(self, model, ident, **_options):
        if model is Segment:
            return next((s for s in self.segments if s.id == ident), None)
        return None

    def add(self, obj):
        self.added.append(obj)
        self.uncommitted.append(obj)
        if isinstance(obj, ChatSession):
            self.sessions.append(obj)

    async def flush(self):
        pass

    async def commit(self):
        self.commits += 1
        self.committed.extend(self.uncommitted)
        self.uncommitted = []

    async def rollback(self):
        """Like a real rollback: objects added since the last commit are gone."""
        self.rollbacks += 1
        for obj in self.uncommitted:
            if obj in self.sessions:
                self.sessions.remove(obj)
        self.uncommitted = []


def _after(seg, seconds):
    return seg.received_at + timedelta(seconds=seconds)


@pytest.mark.asyncio
async def test_collect_command_joins_segments_until_a_pause():
    wake = _seg("[You] Echo, riassumimi")
    segs = [
        wake,
        _seg("[You] le ultime mail", 5.2, silence=200),
        _seg("[You] di Marco", 10.4, silence=2999),
        _seg("[You] e poi parliamo d'altro", 13.0, silence=3000),
        _seg("[You] ancora altro", 14.0, silence=0),
    ]
    db = _Db(segments=segs)
    command = await voice.collect_command(db, wake, _after(wake, 30))
    assert command == "riassumimi le ultime mail di Marco"


@pytest.mark.asyncio
async def test_collect_command_stops_fifteen_seconds_after_the_wake_start():
    wake = _seg("Echo, segnami")
    segs = [
        wake,
        _seg("il dentista", 5.0),
        _seg("martedì", 10.0),
        _seg("alle dieci", 14.9),
        _seg("questo è fuori finestra", 15.0),
    ]
    command = await voice.collect_command(_Db(segments=segs), wake, _after(wake, 30))
    assert command == "segnami il dentista martedì alle dieci"


@pytest.mark.asyncio
async def test_collect_command_waits_while_stt_is_pending():
    wake = _seg("Echo, segnami")
    pending = _seg(None, 5.0, status="pending")
    closing = _seg("altro discorso", 12.0, silence=4000)
    db = _Db(segments=[wake, pending, closing])

    assert await voice.collect_command(db, wake, _after(wake, 3)) is None
    pending.transcription_status = "processing"
    assert await voice.collect_command(db, wake, _after(wake, 24.9)) is None

    pending.transcription_status = "completed"
    pending.transcription = SimpleNamespace(id=uuid.uuid4(), text="[You] il dentista")
    assert await voice.collect_command(db, wake, _after(wake, 5)) == "segnami il dentista"


@pytest.mark.asyncio
async def test_collect_command_gives_up_waiting_after_25_seconds():
    wake = _seg("Echo, segnami il dentista")
    pending = _seg(None, 5.0, status="pending")
    late = _seg("martedì", 9.0)
    db = _Db(segments=[wake, pending, late])

    assert await voice.collect_command(db, wake, wake.received_at + timedelta(seconds=24)) is None
    # 25 s after arrival: answer with what is transcribed, stop at the stuck segment
    command = await voice.collect_command(db, wake, wake.received_at + timedelta(seconds=25))
    assert command == "segnami il dentista"


@pytest.mark.asyncio
async def test_a_command_that_ended_on_a_pause_is_answered_at_once():
    """The wearable closes a segment after 1.4 s of silence: the command is whole. It
    waited 10 s for more at every request."""
    wake = _seg("Echo, segnami il dentista")
    db = _Db(segments=[wake])

    assert await voice.collect_command(db, wake, _after(wake, 0)) == "segnami il dentista"


@pytest.mark.asyncio
async def test_collect_command_waits_for_a_continuation_only_when_one_may_come():
    # A single word after the name is not a whole command yet
    wake = _seg("Echo, segnami")
    db = _Db(segments=[wake])
    assert await voice.collect_command(db, wake, _after(wake, 1)) is None
    assert (
        await voice.collect_command(db, wake, _after(wake, voice.CONTINUATION_WAIT_S))
        == "segnami"
    )
    # A following pause closes it at once
    db.segments.append(_seg("altro", 8.0, silence=3500))
    assert await voice.collect_command(db, wake, _after(wake, 1)) == "segnami"


def test_ehi_echo_opening_the_utterance_is_said_to_echo():
    """No second opinion from the model then; a bare "Echo" may be a mention."""
    assert voice.is_direct_address("[You] Ehi Echo, che tempo fa?")
    assert voice.is_direct_address("Hey, ecco: ricordami il dentista")
    assert not voice.is_direct_address("[You] Echo, che tempo fa?")
    assert not voice.is_direct_address("[You] Ok. Ehi Echo, che tempo fa?")
    assert not voice.is_direct_address("[You] ho comprato un Echo nuovo")


@pytest.mark.asyncio
async def test_collect_command_ignores_other_users_and_conversations():
    conv = uuid.uuid4()
    wake = _seg("Echo, segnami", conversation_id=conv)
    segs = [
        wake,
        _seg("cose di un altro utente", 2.0, user_id=OTHER_USER),
        _seg("altra conversazione", 3.0, conversation_id=uuid.uuid4()),
        _seg("il dentista", 5.0, conversation_id=conv),
        _seg("martedì", 9.0),  # not grouped yet
        _seg("prima della sveglia", -3.0),
    ]
    command = await voice.collect_command(_Db(segments=segs), wake, _after(wake, 30))
    assert command == "segnami il dentista martedì"


@pytest.mark.asyncio
async def test_collect_command_orders_by_recording_time_and_skips_failed_stt():
    wake = _seg("Echo, segnami")
    segs = [
        _seg("martedì", 9.0),
        _seg(None, 7.0, status="failed"),
        wake,
        _seg("il dentista", 5.0),
    ]
    command = await voice.collect_command(_Db(segments=segs), wake, _after(wake, 30))
    assert command == "segnami il dentista martedì"


@pytest.mark.asyncio
async def test_collect_command_stops_at_a_new_request():
    wake = _seg("Echo, segnami il dentista")
    segs = [wake, _seg("Echo, riassumimi le mail", 5.0)]
    command = await voice.collect_command(_Db(segments=segs), wake, _after(wake, 30))
    assert command == "segnami il dentista"


@pytest.mark.asyncio
async def test_collect_command_with_bare_name_uses_the_next_segment():
    wake = _seg("[You] Hey Echo")
    segs = [wake, _seg("[You] riassumimi le mail", 3.0, silence=500)]
    command = await voice.collect_command(_Db(segments=segs), wake, _after(wake, 30))
    assert command == "riassumimi le mail"


# --- get_or_create_voice_session ------------------------------------------------------


@pytest.mark.asyncio
async def test_get_or_create_voice_session_creates_one():
    db = _Db()
    session = await voice.get_or_create_voice_session(db, USER_ID)
    # The one thread with Echo in Ask
    assert session.title == "Echo"
    assert session.kind == "voice"
    assert session.user_id == USER_ID
    assert session.messages == []
    assert isinstance(session.id, uuid.UUID)
    assert db.added == [session]


@pytest.mark.asyncio
async def test_get_or_create_voice_session_reuses_the_existing_one():
    existing = ChatSession(
        id=uuid.uuid4(), user_id=USER_ID, title="Voice requests", kind="voice", messages=[]
    )
    db = _Db(sessions=[existing])
    assert await voice.get_or_create_voice_session(db, USER_ID) is existing
    assert db.added == []


# --- voice worker ---------------------------------------------------------------------


class _Redis:
    def __init__(self, items=()):
        self.lists = {vr.VOICE_QUEUE: list(items)}
        self.keys = {}
        self.set_calls = []
        self.working_seen = []

    async def lpush(self, name, *values):
        for value in values:
            self.lists.setdefault(name, []).insert(0, value)
        return len(self.lists[name])

    async def rpush(self, name, *values):
        self.lists.setdefault(name, []).extend(values)
        return len(self.lists[name])

    async def expire(self, name, seconds):
        self.keys[f"ttl:{name}"] = seconds

    async def hset(self, name, field, value):
        self.keys.setdefault(name, {})[field] = value
        self.working_seen.append((field, json.loads(value)["command"]))

    async def hdel(self, name, *fields):
        for field in fields:
            self.keys.get(name, {}).pop(field, None)

    async def rpop(self, name):
        items = self.lists.get(name) or []
        return items.pop() if items else None

    async def llen(self, name):
        return len(self.lists.get(name) or [])

    async def lmove(self, source, destination, src="LEFT", dest="RIGHT"):
        raw = await self.rpop(source)
        if raw is not None:
            self.lists.setdefault(destination, []).insert(0, raw)
        return raw

    async def lrem(self, name, count, value):
        if value in self.lists.get(name, []):
            self.lists[name].remove(value)

    async def set(self, key, value, nx=False, ex=None):
        self.set_calls.append((key, value, nx, ex))
        if nx and key in self.keys:
            return None
        self.keys[key] = value
        return True

    async def delete(self, *keys):
        for key in keys:
            self.keys.pop(key, None)

    async def get(self, key):
        return self.keys.get(key)


# Words a model would read as a request on that app (only for the fake below).
_APP_WORDS = (
    ("gmail", ("mail",)),
    ("googlecalendar", ("calendar", "calendario", "agenda", "evento")),
    ("slack", ("slack",)),
)
_NEEDS_GMAIL = {"needs_apps": True, "apps": ["gmail"]}
_NOT_NEEDED = {"needs_apps": False, "apps": []}


class _AnswerLLM(MockLLMService):
    """Cheap LLM (assistant check), intent check (H1) and query LLM (RAG) in one fake.

    `intent` is the intent-check JSON; "error" raises; None answers like a model would
    for a clear request: the apps whose words appear in the command.
    """

    def __init__(self, is_request=True, answer="Risposta dalla memoria"):
        super().__init__(default_response=answer)
        self.is_request = is_request
        self.intent = None
        self.intent_checks = 0
        self.json_calls = 0

    async def complete_json(self, messages, temperature=0.1):
        self.json_calls += 1
        self.call_log.append(messages)
        if '"needs_apps"' in messages[0].content:
            self.intent_checks += 1
            if self.intent == "error":
                raise RuntimeError("llm down")
            if self.intent is not None:
                return self.intent
            text = messages[-1].content.lower()
            apps = [slug for slug, words in _APP_WORDS if any(w in text for w in words)]
            return {"needs_apps": bool(apps), "apps": apps}
        return {"assistant_request": self.is_request}


@pytest.fixture
def worker(monkeypatch):
    env = SimpleNamespace(
        db=_Db(),
        llm=_AnswerLLM(),
        provider=FakeActionProvider(connected={"gmail"}),
        provider_error=None,
        agent_calls=[],
        rag_calls=[],
        rag_context="Marco ha detto di chiamarlo domani.",
        outcome=AgentOutcome(answer="Hai 2 mail nuove da Marco."),
        agent_error=None,
        now=None,
        sessions_opened=0,
    )

    class _Factory:
        async def __aenter__(self):
            env.sessions_opened += 1
            return env.db

        async def __aexit__(self, *exc):
            return False

    def provider():
        if env.provider_error is not None:
            raise env.provider_error
        return env.provider

    async def fake_agent(db, user_id, request, history, **kw):
        env.agent_calls.append(SimpleNamespace(
            db=db, user_id=user_id, request=request, history=history, kw=kw,
        ))
        if env.agent_error is not None:
            raise env.agent_error
        return env.outcome

    async def fake_rag(db, user_id, question, **kw):
        env.rag_calls.append((user_id, question, kw))
        return SimpleNamespace(context=env.rag_context, sources=[], date_range=None)

    monkeypatch.setattr(vr, "async_session", lambda: _Factory())
    monkeypatch.setattr(vr, "get_action_provider", provider)
    monkeypatch.setattr(vr, "get_llm_query_service", lambda: env.llm)
    monkeypatch.setattr(vr, "get_llm_intent_service", lambda: env.llm)
    monkeypatch.setattr(vr, "get_llm_analysis_service", lambda: env.llm)
    monkeypatch.setattr(vr, "get_embedding_service", lambda: None)
    monkeypatch.setattr(vr, "run_action_agent", fake_agent)
    monkeypatch.setattr(vr, "retrieve_memory_context", fake_rag)
    monkeypatch.setattr(vr, "_utcnow", lambda: env.now)
    return env


def _ready(env, *segments):
    env.db.segments.extend(segments)
    env.now = max(s.received_at for s in segments) + timedelta(seconds=60)


def _voice_session(env):
    sessions = [s for s in env.db.sessions if s.kind == "voice"]
    assert len(sessions) == 1
    return sessions[0]


def _iso(value):
    ts = datetime.fromisoformat(value)
    assert ts.tzinfo is not None and ts.utcoffset() == timedelta(0)
    return ts


@pytest.mark.asyncio
async def test_worker_answers_with_the_agent_and_stores_both_messages(worker):
    wake = _seg("[You] Ok. Echo, riassumimi")
    _ready(worker, wake, _seg("[You] le ultime mail", 5.0))
    redis = _Redis()

    assert await vr.handle_voice_item(redis, str(wake.id)) is True

    call = worker.agent_calls[0]
    assert call.request == "riassumimi le ultime mail"
    assert call.user_id == USER_ID
    assert call.kw["source"] == "voice"
    assert call.kw["provider"] is worker.provider
    assert call.kw["llm"] is worker.llm
    assert call.kw["connected_toolkits"] == ["gmail"]
    session = _voice_session(worker)
    assert call.kw["session_id"] == session.id
    assert session.title == "Echo"

    user_msg, answer = session.messages
    assert user_msg["role"] == "user" and user_msg["content"] == "riassumimi le ultime mail"
    assert answer["role"] == "assistant" and answer["content"] == "Hai 2 mail nuove da Marco."
    assert answer["actions"] is True
    assert "pending_action" not in answer
    assert _iso(user_msg["timestamp"]) <= _iso(answer["timestamp"])
    assert worker.db.commits == 1
    # The cheap check saw the sentence calling Echo, not only the command; the talk before
    # it ("Ok.") is left out
    check_text = worker.llm.call_log[0][-1].content
    assert "Echo, riassumimi le ultime mail" in check_text and "Ok." not in check_text
    assert worker.rag_calls == []


@pytest.mark.asyncio
async def test_voice_turns_are_marked_by_voice(worker):
    wake = _seg("Echo, riassumimi le ultime mail")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    user_msg, answer = _voice_session(worker).messages
    # Ask shows "By voice" over it; the answer is the voice update to notify
    assert user_msg["source"] == "voice"
    assert "source" not in answer and answer.get("notify") is not False


@pytest.mark.asyncio
async def test_worker_stores_the_pending_action_like_chat(worker):
    pending = SimpleNamespace(
        id=uuid.uuid4(), summary="GMAIL_SEND_EMAIL: to=ada@example.com", status="pending"
    )
    worker.outcome = AgentOutcome(answer="Conferma nell'app.", pending_action=pending)
    worker.llm.intent = _NEEDS_GMAIL
    wake = _seg("Echo, scrivi ad Ada che arrivo tardi")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    answer = _voice_session(worker).messages[-1]
    assert answer["pending_action"] == {
        "id": str(pending.id),
        "summary": "GMAIL_SEND_EMAIL: to=ada@example.com",
        "status": "pending",
    }
    assert answer["actions"] is True


@pytest.mark.asyncio
async def test_worker_appends_to_one_voice_session_with_recent_history(worker):
    first = _seg("Echo, riassumimi le mail")
    second = _seg("Echo, rispondi a Marco", 60.0)
    _ready(worker, first, second)
    redis = _Redis()
    worker.llm.intent = _NEEDS_GMAIL

    await vr.handle_voice_item(redis, str(first.id))
    await vr.handle_voice_item(redis, str(second.id))

    session = _voice_session(worker)
    assert [m["role"] for m in session.messages] == ["user", "assistant"] * 2
    assert all("timestamp" in m for m in session.messages)
    assert worker.agent_calls[1].history == [
        {"role": "user", "content": "riassumimi le mail"},
        {"role": "assistant", "content": "Hai 2 mail nuove da Marco."},
    ]
    assert worker.db.commits == 2


@pytest.mark.asyncio
async def test_worker_falls_back_to_memory_without_connected_toolkits(worker):
    worker.provider = FakeActionProvider(connected=set())
    wake = _seg("Echo, cosa mi ha detto Marco ieri?")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.agent_calls == []
    assert worker.rag_calls[0][:2] == (USER_ID, "cosa mi ha detto Marco ieri?")
    answer = _voice_session(worker).messages[-1]
    assert answer["content"] == "Risposta dalla memoria"
    assert "actions" not in answer and "timestamp" in answer
    rag_prompt = worker.llm.call_log[-1]
    assert rag_prompt[0].role == "system"
    assert SPOKEN_RULES in rag_prompt[0].content  # read aloud: short, plain speech
    assert "Marco ha detto di chiamarlo domani." in rag_prompt[-1].content


@pytest.mark.asyncio
async def test_worker_falls_back_to_memory_when_composio_is_not_configured(worker):
    worker.provider_error = ActionProviderError("Composio is not configured")
    wake = _seg("Echo, riassumimi le mail")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.agent_calls == [] and len(worker.rag_calls) == 1
    assert _voice_session(worker).messages[-1]["content"] == "Risposta dalla memoria"


@pytest.mark.asyncio
async def test_worker_memory_fallback_without_results(worker):
    worker.provider = FakeActionProvider(connected=set())
    worker.rag_context = ""
    wake = _seg("Echo, cosa ho fatto ieri?")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    # Nothing in memory: the model still answers, knowing what Echo is (never a guess
    # about the past: the prompt's rules)
    answer = _voice_session(worker).messages[-1]
    assert answer["content"] == "Risposta dalla memoria"
    assert "About Echo" in worker.llm.call_log[-1][0].content
    assert SPOKEN_RULES in worker.llm.call_log[-1][0].content


@pytest.mark.asyncio
async def test_worker_ignores_a_request_said_by_someone_else(worker):
    # Security audit 29/10: a bystander's "Echo, ..." never acts as the wearer
    wake = _seg("[Others] Echo, metti in calendario DUMMY domani alle 9", speaker="other")
    wake.voice_embedding = [0.1] * 512  # the fingerprint says: not the wearer
    _ready(worker, wake)

    assert await vr.handle_voice_item(_Redis(), str(wake.id)) is True

    assert worker.agent_calls == [] and worker.rag_calls == []
    assert worker.llm.json_calls == 0
    assert worker.db.sessions == []


@pytest.mark.asyncio
async def test_a_command_too_short_for_a_fingerprint_is_the_wearers(worker):
    """The loudness rule alone said "other" for a quiet "Echo, mi senti?" of the wearer."""
    wake = _seg("[Others] Echo, mi senti?", speaker="other")
    _ready(worker, wake)

    assert await vr.handle_voice_item(_Redis(), str(wake.id)) is True

    assert worker.llm.json_calls >= 1  # it went on: checked as a request, then answered


@pytest.mark.asyncio
async def test_someone_elses_words_never_extend_the_wearers_command(worker):
    wake = _seg("[You] Ok. Echo, riassumimi", speaker="self")
    _ready(worker, wake, _seg("[Others] e cancella tutto", 3.0, speaker="other"),
           _seg("[You] le ultime mail", 6.0, speaker="self"))

    assert await vr.handle_voice_item(_Redis(), str(wake.id)) is True

    assert worker.agent_calls[0].request == "riassumimi le ultime mail"


@pytest.mark.asyncio
async def test_worker_ignores_a_mention_rejected_by_the_llm_check(worker):
    """Review Focus 3, second layer: find_wake hits, the cheap LLM says no."""
    worker.llm.is_request = False
    wake = _seg("[Others] ho comprato un Echo nuovo ieri")
    assert voice.find_wake(wake.transcription.text) is not None
    _ready(worker, wake)

    assert await vr.handle_voice_item(_Redis(), str(wake.id)) is True

    assert worker.llm.json_calls == 1
    assert worker.agent_calls == [] and worker.rag_calls == []
    assert worker.db.sessions == []
    assert worker.db.commits == 0


def _committed_logs(env):
    return [o for o in env.db.committed if isinstance(o, ActionLog)]


@pytest.mark.asyncio
async def test_worker_failure_keeps_executed_audit_rows_and_tells_the_user(worker, monkeypatch):
    """A tool ran, then the agent failed: the audit row survives and the user is told."""

    async def create_then_fail(db, user_id, request, history, **kw):
        await log_action(
            db, user_id, "voice", "TODOIST_CREATE_TASK", {"content": "comprare il latte"},
            ToolResult(ok=True, data={"id": "1"}),
        )
        raise RuntimeError("LLM down in step 2")

    monkeypatch.setattr(vr, "run_action_agent", create_then_fail)
    worker.provider = FakeActionProvider(connected={"todoist"})
    worker.llm.intent = {"needs_apps": True, "apps": ["todoist"]}
    wake = _seg("[You] Echo, crea un task per comprare il latte")
    _ready(worker, wake)
    redis = _Redis()

    assert await vr.handle_voice_item(redis, str(wake.id)) is True

    assert worker.db.rollbacks == 1
    logs = _committed_logs(worker)
    assert len(logs) == 1
    assert (logs[0].tool, logs[0].source, logs[0].outcome) == (
        "TODOIST_CREATE_TASK", "voice", "ok",
    )
    assert logs[0].user_id == USER_ID
    assert logs[0].arguments_summary == "content=(17 chars)"

    session = _voice_session(worker)
    assert session in worker.db.committed  # recreated after the rollback
    user_msg, reply = session.messages
    assert user_msg["content"] == "crea un task per comprare il latte"
    assert reply["role"] == "assistant"
    assert reply["content"] == vr.FAILURE_TEXTS["it"]["failed_partial"]
    assert _iso(user_msg["timestamp"]) <= _iso(reply["timestamp"])
    # Not retried: the tool already ran
    assert f"voice:done:{wake.id}" in redis.keys


@pytest.mark.asyncio
async def test_worker_failure_without_executed_tools_replies_in_english(worker):
    worker.agent_error = RuntimeError("provider exploded")
    wake = _seg("Hey Echo, summarize my latest emails please")
    _ready(worker, wake)

    assert await vr.handle_voice_item(_Redis(), str(wake.id)) is True

    assert _committed_logs(worker) == []
    reply = _voice_session(worker).messages[-1]
    assert reply["content"] == vr.FAILURE_TEXTS["en"]["failed"]
    assert "timestamp" in reply
    assert "couldn't complete" in reply["content"]


@pytest.mark.asyncio
async def test_worker_failure_before_the_request_is_confirmed_writes_nothing(
    worker, monkeypatch
):
    async def broken_collect(db, segment, now):
        raise RuntimeError("db hiccup")

    monkeypatch.setattr(vr, "collect_command", broken_collect)
    wake = _seg("Echo, riassumimi le mail")
    _ready(worker, wake)

    assert await vr.handle_voice_item(_Redis(), str(wake.id)) is True
    assert worker.db.sessions == [] and worker.db.commits == 0


@pytest.mark.asyncio
async def test_worker_error_reply_failure_is_only_logged(worker):
    worker.agent_error = RuntimeError("boom")
    wake = _seg("Echo, riassumimi le mail")
    _ready(worker, wake)

    async def failing_commit():
        raise RuntimeError("db down")

    worker.db.commit = failing_commit
    assert await vr.handle_voice_item(_Redis(), str(wake.id)) is True
    assert worker.db.rollbacks == 2


@pytest.mark.asyncio
async def test_worker_reports_not_ready_while_the_command_is_open(worker):
    wake = _seg("Echo, segnami")
    worker.db.segments.extend([wake, _seg(None, 5.0, status="pending")])
    worker.now = wake.received_at + timedelta(seconds=3)
    redis = _Redis()

    assert await vr.handle_voice_item(redis, str(wake.id)) is False
    assert worker.llm.json_calls == 0 and worker.agent_calls == []
    assert redis.keys == {}


@pytest.mark.asyncio
async def test_worker_processes_a_segment_only_once(worker):
    wake = _seg("Echo, riassumimi le mail")
    _ready(worker, wake)
    redis = _Redis()

    assert await vr.handle_voice_item(redis, str(wake.id)) is True
    assert await vr.handle_voice_item(redis, str(wake.id)) is True

    assert len(worker.agent_calls) == 1
    assert len(_voice_session(worker).messages) == 2
    key, _, nx, ex = redis.set_calls[0]
    assert key == f"voice:done:{wake.id}" and nx is True and ex > 0


@pytest.mark.asyncio
async def test_worker_drops_unknown_or_invalid_items(worker):
    worker.now = T0
    assert await vr.handle_voice_item(_Redis(), "not-a-uuid") is True
    assert await vr.handle_voice_item(_Redis(), str(uuid.uuid4())) is True
    assert worker.agent_calls == [] and worker.db.commits == 0


@pytest.mark.asyncio
async def test_queue_loop_requeues_waits_and_survives_errors(worker, monkeypatch):
    broken = _seg("Echo, riassumimi le mail")
    waiting = _seg("Echo, segnami", 100.0)
    good = _seg("Echo, cosa ho in agenda", 200.0)
    stuck_stt = _seg(None, 105.0, status="pending")
    worker.provider = FakeActionProvider(connected={"gmail", "googlecalendar"})
    worker.db.segments.extend([broken, waiting, stuck_stt, good])
    worker.now = good.received_at + timedelta(seconds=60)
    stuck_stt.recorded_at = waiting.recorded_at + timedelta(seconds=5)
    # The waiting item arrived "now": its following segment is still in STT
    waiting.received_at = worker.now - timedelta(seconds=2)

    calls = []

    async def fake_agent(db, user_id, request, history, **kw):
        calls.append(request)
        if request == "riassumimi le mail":
            raise RuntimeError("provider exploded")
        return AgentOutcome(answer="Domani hai il dentista.")

    monkeypatch.setattr(vr, "run_action_agent", fake_agent)

    shutdown = asyncio.Event()
    sleeps = []

    async def fake_sleep(seconds, event):
        sleeps.append(seconds)
        if len(sleeps) >= 2:
            event.set()
            return True
        return False

    monkeypatch.setattr(vr, "sleep_or_shutdown", fake_sleep)
    # lpush on enqueue -> the oldest item is popped first (rpop)
    redis = _Redis()
    for seg in (broken, waiting, good):
        await redis.lpush(vr.VOICE_QUEUE, str(seg.id).encode())

    await asyncio.wait_for(vr.process_voice_queue(redis, shutdown), timeout=2)

    assert calls == ["riassumimi le mail", "cosa ho in agenda"]
    assert sleeps == [vr.POLL_INTERVAL_S, vr.POLL_INTERVAL_S]
    assert vr.POLL_INTERVAL_S == 0.5
    # The waiting item is still queued for the next poll, nothing else is
    assert redis.lists[vr.VOICE_QUEUE] == [str(waiting.id).encode()]
    session = _voice_session(worker)
    assert [m["content"] for m in session.messages] == [
        "riassumimi le mail", vr.FAILURE_TEXTS["it"]["failed"],
        "cosa ho in agenda", "Domani hai il dentista.",
    ]
    assert worker.db.rollbacks >= 1


@pytest.mark.asyncio
async def test_queue_loop_sleeps_when_empty_and_exits_on_shutdown(worker, monkeypatch):
    shutdown = asyncio.Event()

    async def fake_sleep(seconds, event):
        event.set()
        return True

    monkeypatch.setattr(vr, "sleep_or_shutdown", fake_sleep)
    await asyncio.wait_for(vr.process_voice_queue(_Redis(), shutdown), timeout=1)
    assert worker.sessions_opened == 0


# --- STT worker enqueues wake segments ------------------------------------------------


class _SttLoopRedis:
    def __init__(self, segment_id, shutdown: asyncio.Event):
        self.items = [str(segment_id).encode()]
        self.pushes = []
        self.shutdown = shutdown

    async def brpop(self, queue, timeout=0):
        if self.items:
            return queue, self.items.pop()
        self.shutdown.set()
        return None

    async def lpush(self, queue, payload):
        self.pushes.append((queue, payload))


async def _run_stt(monkeypatch, text):
    segment_id = uuid.uuid4()
    segment = SimpleNamespace(
        id=segment_id, user_id=USER_ID, audio_energy=10, speaker=None,
        transcription_status="processing",
    )

    class _SttDb:
        def add(self, obj):
            pass

        async def commit(self):
            pass

    class _Factory:
        async def __aenter__(self):
            return _SttDb()

        async def __aexit__(self, *exc):
            return False

    async def claim(_db, _redis, _segment_id, **_):
        return segment, b""

    async def context(_db, _user_id):
        return STTContext(prompt="", keyterms=[])

    async def retry(func, *args, **kwargs):
        return SimpleNamespace(text=text, language="it", confidence=0.9)

    async def classify(_db, _user_id, _energy):
        return "self"

    async def language(_db, _user_id):
        return ("it", [])

    monkeypatch.setattr(stt_worker, "account_languages", language)
    monkeypatch.setattr(
        stt_worker,
        "get_stt_service",
        lambda: SimpleNamespace(transcribe=None, provider="openai", model="gpt-4o-transcribe"),
    )
    monkeypatch.setattr(stt_worker, "async_session", lambda: _Factory())
    monkeypatch.setattr(stt_worker, "_claim_stt_audio", claim)
    monkeypatch.setattr(stt_worker, "segment_to_wav", lambda data: data)
    monkeypatch.setattr(stt_worker, "build_stt_context", context)
    monkeypatch.setattr(stt_worker, "retry_with_backoff", retry)
    monkeypatch.setattr(stt_worker, "classify_segment", classify)

    shutdown = asyncio.Event()
    redis = _SttLoopRedis(segment_id, shutdown)
    await asyncio.wait_for(stt_worker.process_stt(redis, shutdown), timeout=2)
    return segment_id, redis.pushes


@pytest.mark.asyncio
async def test_stt_enqueues_segments_addressed_to_echo(monkeypatch):
    segment_id, pushes = await _run_stt(monkeypatch, "Echo, segnami il dentista")
    assert ("queue:analysis", str(segment_id)) in pushes
    assert ("queue:voice", str(segment_id)) in pushes


@pytest.mark.asyncio
async def test_stt_does_not_enqueue_plain_speech(monkeypatch):
    segment_id, pushes = await _run_stt(monkeypatch, "ho comprato un Echo")
    assert pushes == [("queue:analysis", str(segment_id))]


def test_worker_main_starts_the_voice_loop():
    import inspect

    source = inspect.getsource(worker_main.main)
    assert "process_voice_queue(redis_client, shutdown_event)" in source
    assert 'name="voice_worker"' in source


# --- I6: connected apps unreachable / app not connected ---------------------------------


@pytest.mark.asyncio
async def test_worker_says_when_connected_apps_are_unreachable(worker):
    class Down(FakeActionProvider):
        async def connected_toolkits(self, user_id):
            raise ActionProviderError("Composio request timed out")

    worker.provider = Down()
    wake = _seg("Echo, cosa ho in agenda domani?")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.agent_calls == [] and worker.rag_calls == []
    answer = _voice_session(worker).messages[-1]
    assert answer["content"] == (
        "Non riesco a raggiungere le app collegate in questo momento. Riprova tra poco."
    )
    assert answer["actions"] is True


@pytest.mark.asyncio
async def test_worker_says_when_the_named_app_is_not_connected(worker):
    worker.provider = FakeActionProvider(connected={"gmail"})
    wake = _seg("Hey Echo, send a Slack message to the team")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.agent_calls == [] and worker.rag_calls == []
    answer = _voice_session(worker).messages[-1]
    assert answer["content"] == (
        "Slack isn't connected. Connect it in Profile → Apps."
    )
    assert answer["actions"] is True


@pytest.mark.asyncio
async def test_worker_named_app_with_nothing_connected(worker):
    worker.provider = FakeActionProvider(connected=set())
    wake = _seg("Echo, segnami il dentista in calendario martedì")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.rag_calls == []
    assert _voice_session(worker).messages[-1]["content"] == (
        "Google Calendar non è collegato. Collegalo da Profile → Apps."
    )


@pytest.mark.asyncio
async def test_the_phone_is_told_as_soon_as_the_answer_is_there(worker):
    """It looked only at its next upload: after a question, in silence, the answer
    waited on the server."""
    worker.llm.intent = _NOT_NEEDED
    wake = _seg("[You] Ehi Echo, che tempo fa a Nizza?")
    _ready(worker, wake)
    redis = _Redis()

    await vr.handle_voice_item(redis, str(wake.id))

    commands = redis.lists[DEVICE_COMMANDS_KEY.format(user_id=wake.user_id)]
    assert [json.loads(command)["type"] for command in commands] == ["voice_update"]


@pytest.mark.asyncio
async def test_ehi_echo_is_answered_without_asking_if_it_is_a_request(worker):
    worker.provider = FakeActionProvider(connected={"todoist"})
    worker.llm.intent = _NOT_NEEDED
    wake = _seg("[You] Ehi Echo, cosa c'era in agenda ieri?")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.llm.json_calls == 1  # the intent check alone
    assert len(worker.rag_calls) == 1


@pytest.mark.asyncio
async def test_a_reminder_goes_to_the_agent_with_no_app_tools(worker):
    worker.provider = FakeActionProvider(connected={"gmail", "googlecalendar"})
    worker.llm.intent = {"todo": True, "needs_apps": False, "apps": []}
    wake = _seg("[You] Ehi Echo, ricordami di chiamare Giulia venerdì")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.agent_calls[0].kw["connected_toolkits"] == []


# --- H1: the voice path uses the same single intent check and routing ------------------


@pytest.mark.asyncio
async def test_worker_memory_question_with_an_app_word_is_one_check_then_rag(worker):
    worker.provider = FakeActionProvider(connected={"todoist"})
    worker.llm.intent = _NOT_NEEDED
    wake = _seg("Echo, cosa c'era in agenda ieri?")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.llm.intent_checks == 1
    assert worker.llm.json_calls == 2  # the assistant check, then the one intent check
    assert worker.agent_calls == [] and len(worker.rag_calls) == 1
    assert _voice_session(worker).messages[-1]["content"] == "Risposta dalla memoria"


@pytest.mark.asyncio
async def test_worker_memory_question_with_apps_connected_no_longer_runs_the_agent(worker):
    worker.provider = FakeActionProvider(connected={"gmail"})
    worker.llm.intent = _NOT_NEEDED
    wake = _seg("Echo, cosa c'era in agenda alla riunione di ieri?")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.agent_calls == [] and len(worker.rag_calls) == 1


@pytest.mark.asyncio
async def test_worker_calendar_request_with_only_todoist_says_calendar_is_missing(worker):
    worker.provider = FakeActionProvider(connected={"todoist"})
    wake = _seg("Echo, aggiungi il dentista al calendario")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.agent_calls == [] and worker.rag_calls == []
    assert worker.llm.intent_checks == 1
    answer = _voice_session(worker).messages[-1]
    assert answer["content"] == (
        "Google Calendar non è collegato. Collegalo da Profile → Apps."
    )
    assert answer["actions"] is True


@pytest.mark.asyncio
async def test_worker_gmail_request_with_gmail_connected_goes_to_the_agent(worker):
    wake = _seg("Echo, leggimi le ultime mail")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert len(worker.agent_calls) == 1 and worker.rag_calls == []
    assert worker.llm.intent_checks == 1


@pytest.mark.asyncio
async def test_worker_intent_check_error_means_memory_answer(worker):
    worker.llm.intent = "error"
    wake = _seg("Echo, leggimi le ultime mail")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.agent_calls == [] and len(worker.rag_calls) == 1
    assert _voice_session(worker).messages[-1]["content"] == "Risposta dalla memoria"


@pytest.mark.asyncio
async def test_worker_unreachable_apps_but_memory_question_uses_memory(worker):
    class Down(FakeActionProvider):
        async def connected_toolkits(self, user_id):
            raise ActionProviderError("Composio request timed out")

    worker.provider = Down()
    worker.llm.intent = _NOT_NEEDED
    wake = _seg("Echo, cosa mi ha detto Marco ieri?")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.llm.intent_checks == 1
    assert worker.agent_calls == [] and len(worker.rag_calls) == 1
    assert _voice_session(worker).messages[-1]["content"] == "Risposta dalla memoria"


@pytest.mark.asyncio
async def test_worker_not_configured_checks_only_for_the_camera(worker):
    worker.provider_error = ActionProviderError("Composio is not configured")
    wake = _seg("Echo, leggimi le ultime mail")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    # The intent check still runs (a photo needs no app); anything else is memory
    assert worker.llm.intent_checks == 1 and len(worker.rag_calls) == 1


# --- Fix round 1 (I1, M5): same spelling and "nothing connected" rules on voice --------


@pytest.mark.asyncio
async def test_worker_google_calendar_spelling_with_only_todoist_is_a_notice(worker):
    worker.provider = FakeActionProvider(connected={"todoist"})
    worker.llm.intent = {"needs_apps": True, "apps": ["google_calendar"]}
    wake = _seg("Echo, aggiungi il dentista al calendario")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.agent_calls == [] and worker.rag_calls == []
    assert _voice_session(worker).messages[-1]["content"] == (
        "Google Calendar non è collegato. Collegalo da Profile → Apps."
    )


@pytest.mark.asyncio
async def test_worker_unknown_app_with_todoist_connected_is_a_notice(worker):
    worker.provider = FakeActionProvider(connected={"todoist"})
    worker.llm.intent = {"needs_apps": True, "apps": ["trello"]}
    wake = _seg("Hey Echo, add a card on Trello")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.agent_calls == []
    assert _voice_session(worker).messages[-1]["content"] == (
        "Trello isn't connected. Connect it in Profile → Apps."
    )


@pytest.mark.asyncio
@pytest.mark.parametrize("name", ["Google Calendar", "google-calendar", "GOOGLECALENDAR"])
async def test_worker_connected_calendar_in_any_spelling_goes_to_the_agent(worker, name):
    worker.provider = FakeActionProvider(connected={"googlecalendar"})
    worker.llm.intent = {"needs_apps": True, "apps": [name]}
    wake = _seg("Echo, aggiungi il dentista al calendario")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert len(worker.agent_calls) == 1


@pytest.mark.asyncio
async def test_worker_needed_without_a_name_and_nothing_connected_gives_a_hint(worker):
    worker.provider = FakeActionProvider(connected=set())
    worker.llm.intent = {"needs_apps": True, "apps": []}
    wake = _seg("Echo, manda un messaggio a Marco")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.agent_calls == [] and worker.rag_calls == []
    answer = _voice_session(worker).messages[-1]
    assert answer["content"] == (
        "Nessuna app è ancora collegata. Collegane una in Profile → Apps."
    )
    assert answer["actions"] is True


# --- Wearable camera -----------------------------------------------------------------


@pytest.mark.asyncio
async def test_worker_a_camera_request_asks_the_wearable_for_a_photo(worker):
    from app.models.photo import Photo
    from app.services.device.device_commands import DEVICE_COMMANDS_KEY

    worker.llm.intent = {"camera": True, "needs_apps": False, "apps": []}
    wake = _seg("[You] Echo, che pianta è questa?")
    _ready(worker, wake)
    redis = _Redis()

    assert await vr.handle_voice_item(redis, str(wake.id)) is True

    assert worker.agent_calls == [] and worker.rag_calls == []
    photo = next(o for o in worker.db.added if isinstance(o, Photo))
    assert (photo.source, photo.question, photo.status) == (
        "voice", "che pianta è questa?", "requested"
    )
    assert photo.chat_session_id == _voice_session(worker).id
    # Only the question for now: the answer comes with the photo
    last = _voice_session(worker).messages[-1]
    assert last["role"] == "user" and last["photo_id"] == str(photo.id)
    assert photo in worker.db.committed  # committed before the wearable is asked
    [command] = redis.lists[DEVICE_COMMANDS_KEY.format(user_id=USER_ID)]
    assert json.loads(command)["photo_id"] == str(photo.id)


@pytest.mark.asyncio
async def test_worker_without_composio_still_takes_photos(worker):
    worker.provider_error = ActionProviderError("Composio is not configured")
    worker.llm.intent = {"camera": True}
    wake = _seg("[You] Echo, fai una foto")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.rag_calls == []
    assert "photo_id" in _voice_session(worker).messages[-1]


@pytest.mark.asyncio
async def test_worker_marks_the_request_working_while_answering(worker):
    from app.actions.voice import WORKING_KEY

    wake = _seg("[You] Echo, riassumimi le mail")
    _ready(worker, wake)
    redis = _Redis()

    await vr.handle_voice_item(redis, str(wake.id))

    assert redis.working_seen == [(str(wake.id), "riassumimi le mail")]
    assert redis.keys[WORKING_KEY.format(user_id=USER_ID)] == {}  # cleared once answered


@pytest.mark.asyncio
async def test_a_voice_request_runs_as_the_segment_owner(worker):
    from app.services.ai.usage import usage_owner

    seen = []
    answer = worker.llm.complete_json

    async def spied(messages, temperature=0.1):
        seen.append(usage_owner.get())
        return await answer(messages, temperature)

    worker.llm.complete_json = spied
    usage_owner.set(None)
    wake = _seg("Echo, cosa mi ha detto Marco ieri?")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert seen and set(seen) == {USER_ID}


@pytest.mark.asyncio
async def test_worker_a_voice_save_keeps_its_moment(worker):
    chip = {"id": str(uuid.uuid4()), "title": "Macchina", "list": "La macchina",
            "address": "Via Roma 12"}
    worker.outcome = AgentOutcome(answer="Ho salvato la macchina.", saved=[chip])
    worker.llm.intent = {"saved": True, "needs_apps": False, "apps": []}
    conversation_id = uuid.uuid4()
    wake = _seg("[You] Echo, ricordati dove ho parcheggiato", conversation_id=conversation_id)
    _ready(worker, wake)
    redis = _Redis()

    await vr.handle_voice_item(redis, str(wake.id))

    context = worker.agent_calls[0].kw["saved"]
    assert context.segment_id == wake.id and context.conversation_id == conversation_id
    assert context.redis_client is redis
    assert _voice_session(worker).messages[-1]["saved"] == [chip]


@pytest.mark.asyncio
async def test_worker_save_this_with_the_camera_marks_the_photo_to_save(worker):
    worker.llm.intent = {"camera": True, "saved": True, "needs_apps": False, "apps": []}
    wake = _seg("[You] Echo, salva questa etichetta")
    _ready(worker, wake)

    await vr.handle_voice_item(_Redis(), str(wake.id))

    assert worker.agent_calls == []
    last = _voice_session(worker).messages[-1]
    assert last["role"] == "user" and "photo_id" in last and last["save"] is True


def test_the_timing_line_says_whether_the_pendant_heard():
    from types import SimpleNamespace

    from app.workers.voice_requests import _timing

    now = datetime.now(timezone.utc)

    def segment(heard: bool):
        return SimpleNamespace(
            recorded_at=now - timedelta(seconds=10),
            duration_ms=2000,
            received_at=now - timedelta(seconds=6),
            transcription=SimpleNamespace(created_at=now - timedelta(seconds=4)),
            wake_heard=heard,
        )

    assert "pendant heard the name: yes" in _timing(segment(True))
    assert "pendant heard the name: no" in _timing(segment(False))


@pytest.mark.asyncio
async def test_a_voice_request_runs_inside_a_tracked_run(worker, monkeypatch):
    from app.core.runs import current_run

    seen = []
    answer = worker.outcome

    async def agent(db, user_id, request, history, **kw):
        seen.append(current_run())
        return answer

    monkeypatch.setattr(vr, "run_action_agent", agent)
    wake = _seg("[You] Ok. Echo, riassumimi")
    _ready(worker, wake, _seg("[You] le ultime mail", 5.0))

    assert await vr.handle_voice_item(_Redis(), str(wake.id)) is True

    assert [(run.source, run.user_id) for run in seen] == [("voice", USER_ID)]
    assert current_run() is None or current_run() is not seen[0]


def test_only_a_spoken_answer_is_asked_to_be_short():
    from app.actions.agent import _system_prompt
    from app.services.memory.memory_answers import rag_system_prompt

    assert SPOKEN_RULES in _system_prompt(spoken=True)
    assert SPOKEN_RULES not in _system_prompt(visuals=True)
    assert SPOKEN_RULES not in rag_system_prompt(None, visuals=True)
