"""Query API: natural language search over personal memory with RAG."""

import asyncio
import json
import logging
import re
import uuid
from collections.abc import Awaitable, Callable
from contextlib import suppress
from dataclasses import dataclass
from datetime import datetime

import redis.asyncio as aioredis
from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from app.actions.agent import NO_APPS, run_action_agent
from app.actions.audit import AuditRecorder, restore_audit
from app.actions.availability import route_request
from app.actions.composio_provider import get_action_provider
from app.actions.phone_provider import with_phone_apps
from app.actions.provider import ActionProviderError
from app.actions.saved_tools import SavedContext
from app.actions.whatsapp_provider import with_whatsapp
from app.core.auth import get_current_user_id
from app.core.config import settings
from app.core.database import get_db, get_session_factory
from app.core.rate_limit import limiter
from app.core.runs import run_scope
from app.models.assistant import Assistant
from app.models.chat_session import ChatSession
from app.services.agents import assistants as assistants_service
from app.services.agents.assistants import AssistantError
from app.services.ai.embedding_openai import get_embedding_service
from app.services.ai.language import clear_language, detect_language
from app.services.ai.llm_base import LLMMessage
from app.services.ai.llm_openai import get_llm_intent_service, get_llm_query_service
from app.services.ai.web_search import search_tool_for
from app.services.memory.about_echo import about_echo_for
from app.services.memory.chat_history import load_thread_history, record_turn
from app.services.memory.memory_answers import (
    answer_without_memory,
    as_utc,
    format_date_filter,
    generate_answer,
    rag_system_prompt,
)
from app.services.memory.memory_retrieval import retrieve_memory_context
from app.services.memory.personal import personal_context
from app.services.memory.temporal import DateRange, extract_date_range

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/query", tags=["query"])

# Session TTL: 30 minutes of inactivity
# A client_request_id is answered once: the marker holds "processing", then the response.
REQUEST_MARKER_TTL_SECONDS = 10 * 60
_PROCESSING = "processing"
# A comment on a quiet stream this often: well under the phone's 90 s stall timeout
HEARTBEAT_SECONDS = 10.0
# Stored for a request whose action agent failed: tools may have run, so a retry of the
# same client_request_id gets this answer instead of running them again.
_UNFINISHED = {
    "en": (
        "I couldn't finish this request. Some steps may have run — check Profile → Activity "
        "before asking again."
    ),
    "it": (
        "Non sono riuscito a completare la richiesta. Alcuni passaggi potrebbero essere "
        "stati eseguiti: controlla Profile → Activity prima di riprovare."
    ),
}


@dataclass
class _Progress:
    """How far one request got, for the retry marker when it fails."""

    session_id: str | None = None
    agent_started: bool = False


# Receives each piece of a streamed answer
TokenCallback = Callable[[str], Awaitable[None]]


class QueryRequest(BaseModel):
    question: str
    top_k: int = 5
    date_from: datetime | None = None
    date_to: datetime | None = None
    session_id: str | None = None
    # A chat with an assistant (Profile → Assistants): it always answers through the agent
    assistant_id: str | None = None
    # Same id for a retry of the same user message: the answer is not computed twice.
    client_request_id: str | None = Field(default=None, max_length=100)


class SourceChunk(BaseModel):
    conversation_id: uuid.UUID
    chunk_id: uuid.UUID
    text: str
    similarity: float
    # The conversation's title and start, to label the source
    title: str | None = None
    started_at: datetime | None = None

    model_config = {"from_attributes": True}


class PendingActionOut(BaseModel):
    id: uuid.UUID
    summary: str
    status: str
    expires_at: datetime


class WebSource(BaseModel):
    """A page a web search found and the answer cites (never part of the memory)."""

    title: str | None = None
    url: str


class QueryResponse(BaseModel):
    answer: str
    sources: list[SourceChunk]
    session_id: str
    date_filter: dict | None = None
    pending_action: PendingActionOut | None = None
    web_sources: list[WebSource] = []
    # What the answer saved or changed in Saved ({"id", "title", "list", "address"}): Ask
    # shows a chip opening it
    saved: list[dict] = []
    # What an assistant added to its notes in this answer: Ask shows "Added to its notes"
    noted: list[str] = []


# Words that may introduce a request on a connected tool (prefix match, IT + EN).
# Messages without them skip the provider and the intent check and go straight to RAG.
# With them, one intent check (app.actions.availability.route_request) decides.
_TOOL_HINT = re.compile(
    r"\b(calendar|calendario|agenda|event|appuntament|appointment|riunion|meeting|"
    r"call\b|impegn|programma|schedul|fiss|prenot|organizz|segna|crea|aggiung|add\b|"
    r"book|spost|rimand|anticip|posticip|resched|move|cancell|elimin|annull|delete|"
    r"remove|cancel|rinomin|rename|modific|cambi|change|"
    r"e?-?mail|posta|gmail|slack|telegram|messag|todoist|task|notion|nota\b|note\b|"
    r"inbox|ricordami|ricordarmi|ricordamel|remind|promemoria|"
    # Routines: something regular, or the routines themselves
    r"ogni\b|tutti i giorni|tutte le (mattine|sere)|every\b|each (day|morning|evening|week)|"
    r"daily|weekly|monthly|routine|incaric|smetti|stop\b|"
    # Saved: keeping things to find again, and what was spent on them
    r"salv|ricordati|parcheggi|park|save\b|keep\b|tieni|speso|spent|spend|scontrin|"
    # About you: a fact to remember or forget
    r"dimentic|forget|remember|"
    r"receipt|togli)",
    re.IGNORECASE,
)

# What someone wrote or answered: WhatsApp, only on a server with its bridge
_WHATSAPP_HINT = re.compile(
    r"\b(whatsapp|chat|scritt|scrive|scriss|scriv|wrote|write|written|texted|"
    r"rispost|rispond|answer|repl|mandat|sent me|messaggi)",
    re.IGNORECASE,
)


def _mentions_tools(text: str) -> bool:
    if _TOOL_HINT.search(text):
        return True
    return bool(settings.whatsapp_bridge_url and _WHATSAPP_HINT.search(text))


def might_need_tools(question: str, history: list[dict]) -> bool:
    """Cheap pre-check before spending a provider call and the intent check."""
    if _mentions_tools(question):
        return True
    last_assistant = next(
        (m for m in reversed(history) if m.get("role") == "assistant"), None
    )
    return bool(last_assistant and last_assistant.get("actions"))


@router.post("", response_model=QueryResponse)
@limiter.limit("20/minute")
async def query_memory(
    request: Request,
    body: QueryRequest,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """Query the user's memory using natural language.

    Supports multi-turn follow-up via session_id:
    - First request: omit session_id → a new session is created
    - Follow-up: include session_id from previous response → continues the conversation

    Performs RAG with optional temporal filtering:
    1. Extract date range from question (or use explicit date_from/date_to)
    2. Embed the question
    3. Find similar chunks via pgvector (filtered by date if applicable)
    4. Find relevant entities
    5. Assemble context + history and generate answer with LLM

    With `client_request_id`, a repeated request returns the stored response (409 while
    the first one is still running) so a client retry never runs an action twice. The
    session is committed before the response is stored; if the action agent was started
    and anything fails, a retry gets a fixed "couldn't finish" answer instead of a rerun.
    Either way, the audit rows of tools that already ran are committed after a failure.
    """
    redis_client = request.app.state.redis
    key, stored = await _claim_request(redis_client, user_id, body)
    if stored is not None:
        return stored
    return await _answer_and_store(redis_client, key, body, user_id, db)


@router.post("/stream")
@limiter.limit("20/minute")
async def query_memory_stream(
    request: Request,
    body: QueryRequest,
    user_id: uuid.UUID = Depends(get_current_user_id),
    session_factory: async_sessionmaker = Depends(get_session_factory),
):
    """`POST /api/query` as Server-Sent Events, so the answer shows while it is written.

    Events: `token` ({"text"}) for each piece of a memory answer, then `done` with the
    full QueryResponse, or `error` ({"status", "detail"}). Answers from the action agent
    and fixed notices arrive whole in `done`; until then, comment lines (`: …`) every
    HEARTBEAT_SECONDS keep the connection alive. Retries with the same `client_request_id`
    behave as in `POST /api/query` (409 before the stream starts). If the client goes
    away, the answer is still completed and stored for its retry.
    """
    redis_client = request.app.state.redis
    key, stored = await _claim_request(redis_client, user_id, body)
    queue: asyncio.Queue[tuple[str, str]] = asyncio.Queue()

    async def on_token(piece: str) -> None:
        await queue.put(("token", json.dumps({"text": piece})))

    async def answer() -> None:
        async with session_factory() as db:
            try:
                response = await _answer_and_store(
                    redis_client, key, body, user_id, db, on_token
                )
                await db.commit()
                await queue.put(("done", response.model_dump_json()))
            except HTTPException as exc:
                await db.rollback()
                error = {"status": exc.status_code, "detail": exc.detail}
                await queue.put(("error", json.dumps(error)))
            except Exception:
                logger.exception("Streaming query failed")
                await db.rollback()
                error = {"status": 500, "detail": "Echo could not answer. Try again."}
                await queue.put(("error", json.dumps(error)))

    async def events():
        if stored is not None:
            yield _sse("done", stored.model_dump_json())
            return
        # Not tied to this generator: a client that disconnects does not cancel it
        task = asyncio.create_task(answer())
        _RUNNING.add(task)
        task.add_done_callback(_RUNNING.discard)
        # Comments the client skips: bytes at once (a proxy may hold the headers until
        # the body starts), then while the agent or a web search runs with nothing to
        # send, so the phone does not take the silence for a dead connection
        yield ": working\n\n"
        while True:
            try:
                kind, data = await asyncio.wait_for(queue.get(), HEARTBEAT_SECONDS)
            except asyncio.TimeoutError:
                yield ": keep-alive\n\n"
                continue
            yield _sse(kind, data)
            if kind != "token":
                return

    return StreamingResponse(
        events(),
        media_type="text/event-stream",
        headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"},
    )


# Streaming answers still running (a reference keeps them from being collected)
_RUNNING: set[asyncio.Task] = set()


def _sse(event: str, data: str) -> str:
    return f"event: {event}\ndata: {data}\n\n"


async def _claim_request(
    redis_client: aioredis.Redis, user_id: uuid.UUID, body: QueryRequest
) -> tuple[str | None, QueryResponse | None]:
    """Mark a request with a client_request_id as running.

    Returns its marker key and, when it already finished, the stored answer to replay;
    raises 409 while the first attempt is still running.
    """
    if not body.client_request_id:
        return None, None
    key = f"query:req:{user_id}:{body.client_request_id}"
    if await redis_client.set(key, _PROCESSING, nx=True, ex=REQUEST_MARKER_TTL_SECONDS):
        return key, None
    stored = await redis_client.get(key)
    if isinstance(stored, bytes):
        stored = stored.decode()
    if stored and stored != _PROCESSING:
        return key, QueryResponse.model_validate_json(stored)
    raise HTTPException(status_code=409, detail="Still working on it")


async def _answer_and_store(
    redis_client: aioredis.Redis,
    key: str | None,
    body: QueryRequest,
    user_id: uuid.UUID,
    db: AsyncSession,
    on_token: TokenCallback | None = None,
) -> QueryResponse:
    """Answer, then store the answer under the request's marker for its retries."""
    recorder = AuditRecorder(db)
    progress = _Progress()
    try:
        # One tracked run per question: its model calls are its steps (make runs)
        async with run_scope(user_id, "chat"):
            response = await _answer_query(
                redis_client, body, user_id, recorder, progress, on_token
            )
        if key is not None:
            # The turn and any pending action are saved before the answer can be replayed
            await db.commit()
    except BaseException:
        if progress.agent_started:
            # Tools may already have run: keep their audit rows (get_db rolls back), and a
            # retry gets "couldn't finish", never a rerun
            await _commit_executed_audit(db, recorder)
            if key is not None:
                await _store_unfinished(redis_client, key, body.question, progress.session_id)
        elif key is not None:
            # Nothing ran: let the client retry instead of a 10-minute 409.
            await redis_client.delete(key)
        raise
    if key is not None:
        await redis_client.set(key, response.model_dump_json(), ex=REQUEST_MARKER_TTL_SECONDS)
    return response


async def _commit_executed_audit(db: AsyncSession, recorder: AuditRecorder) -> None:
    """After a failure on the agent path: roll back, re-add the audit rows, commit."""
    snapshot = recorder.snapshot_audit()  # read before the rollback discards the rows
    if not snapshot:
        return
    try:
        await db.rollback()
        restore_audit(db, snapshot)
        await db.commit()
    except Exception:
        logger.exception("Could not save the audit rows of a failed request")
        with suppress(Exception):
            await db.rollback()


async def _store_unfinished(
    redis_client: aioredis.Redis, key: str, question: str, session_id: str | None
) -> None:
    response = QueryResponse(
        answer=_UNFINISHED[detect_language(question)],
        sources=[],
        session_id=session_id or "",
        date_filter=None,
    )
    try:
        await redis_client.set(key, response.model_dump_json(), ex=REQUEST_MARKER_TTL_SECONDS)
    except Exception:
        # The "processing" marker stays: retries get 409 until it expires, never a rerun
        logger.warning("Could not store the unfinished answer", exc_info=True)


async def _answer_query(
    redis_client: aioredis.Redis,
    body: QueryRequest,
    user_id: uuid.UUID,
    db: AsyncSession,
    progress: _Progress | None = None,
    on_token: TokenCallback | None = None,
) -> QueryResponse:
    """Answer one question. With `on_token`, a memory answer is passed on as it is written."""
    progress = progress or _Progress()
    # Resolve or create session
    if body.session_id:
        try:
            session_uuid = uuid.UUID(body.session_id)
        except ValueError:
            raise HTTPException(status_code=422, detail="session_id must be a UUID")
    else:
        session_uuid = uuid.uuid4()
    session_id = str(session_uuid)
    progress.session_id = session_id
    # The stored session when there is one (the thread holds voice turns Redis never saw)
    history = (
        await load_thread_history(redis_client, db, user_id, session_uuid)
        if body.session_id
        else []
    )

    assistant = None
    if body.assistant_id:
        try:
            assistant = await assistants_service.owned(db, user_id, uuid.UUID(body.assistant_id))
        except (ValueError, AssistantError):
            raise HTTPException(status_code=404, detail="Assistant not found")
    elif body.session_id:
        # A reopened chat continues with its assistant (none once it was deleted)
        stored = (
            await db.execute(
                select(ChatSession.assistant_id).where(
                    ChatSession.id == session_uuid, ChatSession.user_id == user_id
                )
            )
        ).scalar_one_or_none()
        if stored is not None:
            assistant = await db.get(Assistant, stored)
    assistant_id = assistant.id if assistant is not None else None

    # --- Tool requests (Gmail, Calendar, Slack, ...) go to the action agent ---
    llm_service = get_llm_query_service()
    if assistant is not None or might_need_tools(body.question, history):
        provider = None
        connected: list[str] = []
        apps: list[str] | None = None
        use_agent = False
        try:
            provider = get_action_provider()
        except ActionProviderError:
            # Composio not configured on this server: only the iPhone's apps, if any
            logger.info("Action provider not configured")
        provider = await with_phone_apps(provider, redis_client, user_id)
        # The user's WhatsApp, while it is linked
        provider = await with_whatsapp(provider, redis_client, user_id)
        if assistant is not None:
            # An assistant's chat always goes to the agent: its notes, its documents, all
            # the connected apps
            provider, use_agent = provider or NO_APPS, True
            # The apps' tools only when this question or the one before it speaks of them
            # ("manda una mail…", "e anche a Marco"): a meal or a night's sleep needs none
            last_question = next(
                (m.get("content") for m in reversed(history) if m.get("role") == "user"), ""
            )
            apps = []
            if _mentions_tools(body.question) or _mentions_tools(str(last_question or "")):
                try:
                    apps = await provider.connected_toolkits(str(user_id))
                except ActionProviderError:
                    # Its notes and the memory need no app: it answers without them
                    logger.warning("Action provider unreachable", exc_info=True)
        elif provider is not None:
            reachable: list[str] | None = None
            try:
                connected = await provider.connected_toolkits(str(user_id))
                reachable = connected
            except ActionProviderError:
                logger.warning("Action provider unreachable", exc_info=True)
            route = await route_request(
                get_llm_intent_service(), body.question, history, reachable
            )
            if route.kind == "notice":
                await record_turn(
                    redis_client, db, user_id, session_id, history, body.question,
                    route.notice, {"actions": True},
                )
                return QueryResponse(
                    answer=route.notice, sources=[], session_id=session_id, date_filter=None
                )
            use_agent = route.kind == "agent"
            apps = connected if route.apps is None else route.apps
        else:
            # No app to act in: only a routine (Echo's own tools) goes to the agent
            route = await route_request(get_llm_intent_service(), body.question, history, [])
            if route.kind == "agent":
                provider, use_agent = NO_APPS, True
                apps = route.apps
        if use_agent:
            progress.agent_started = True
            outcome = await run_action_agent(
                db,
                user_id,
                body.question,
                history,
                session_id=session_uuid,
                source="chat",
                provider=provider,
                llm=llm_service,
                connected_toolkits=apps,
                # The phone for a place, this chat for its last photo
                saved=SavedContext(
                    redis_client=redis_client,
                    chat_session_id=session_uuid,
                    embedding_service=get_embedding_service(),
                ),
                assistant=assistant,
            )
            pending = outcome.pending_action
            extra: dict = {"actions": True}
            pending_out = None
            if pending is not None:
                extra["pending_action"] = {
                    "id": str(pending.id),
                    "summary": pending.summary,
                    "status": "pending",
                }
                pending_out = PendingActionOut(
                    id=pending.id,
                    summary=pending.summary,
                    status=pending.status,
                    expires_at=pending.expires_at,
                )
            if outcome.web_sources:
                extra["citations"] = outcome.web_sources
            if outcome.saved:
                extra["saved"] = outcome.saved
            if outcome.noted:
                extra["noted"] = outcome.noted
            await record_turn(
                redis_client, db, user_id, session_id, history, body.question,
                outcome.answer, extra, assistant_id=assistant_id,
            )
            return QueryResponse(
                answer=outcome.answer,
                sources=[],
                session_id=session_id,
                date_filter=None,
                pending_action=pending_out,
                web_sources=outcome.web_sources,
                saved=outcome.saved,
                noted=outcome.noted,
            )

    # 1. Determine date filter: explicit params take priority, then NLP extraction
    date_range = None
    if body.date_from or body.date_to:
        # Either end may be open; naive values are treated as UTC
        date_range = DateRange(
            date_from=as_utc(body.date_from),
            date_to=as_utc(body.date_to),
        )
    else:
        date_range = extract_date_range(body.question)

    # 2. Retrieve memory (embed, chunk search, re-ranking, entities, summaries)
    memory = await retrieve_memory_context(
        db,
        user_id,
        body.question,
        top_k=body.top_k,
        date_range=date_range,
        embedding_service=get_embedding_service(),
    )

    about = await about_echo_for(redis_client, user_id)
    search = await search_tool_for(llm_service, user_id)
    personal = await personal_context(db, user_id)
    if not memory.context:
        # A question about Echo, a general or a live one still gets an answer (the
        # prompt's rules)
        result = await answer_without_memory(
            llm_service, body.question, history, date_range, about, on_token, search,
            personal, visuals=True,
        )
        # Save to history even for empty results
        await record_turn(
            redis_client, db, user_id, session_id, history, body.question, result.text,
            _cited(result.web_sources),
        )

        return QueryResponse(
            answer=result.text,
            sources=[],
            session_id=session_id,
            date_filter=format_date_filter(date_range),
            web_sources=result.web_sources,
        )

    context = memory.context
    sources = [SourceChunk(**src) for src in memory.sources]

    # 7. Generate answer via LLM (with conversation history)
    system_prompt = rag_system_prompt(
        date_range, about, clear_language(body.question), can_search=search is not None,
        personal=personal, visuals=True,
    )

    messages = [LLMMessage(role="system", content=system_prompt)]

    # Add conversation history for multi-turn context
    for msg in history:
        messages.append(LLMMessage(role=msg["role"], content=msg["content"]))

    # Add current question with fresh RAG context
    user_message = f"Context from memory:\n\n{context}\n\n---\n\nQuestion: {body.question}"
    messages.append(LLMMessage(role="user", content=user_message))

    result = await generate_answer(llm_service, messages, on_token=on_token, search=search)

    # Save to session history (store clean question, not the RAG-augmented one)
    # and persist to Postgres for permanent chat history
    await record_turn(
        redis_client, db, user_id, session_id, history, body.question, result.text,
        _cited(result.web_sources),
    )

    return QueryResponse(
        answer=result.text,
        sources=sources,
        session_id=session_id,
        date_filter=format_date_filter(date_range),
        web_sources=result.web_sources,
    )


def _cited(web_sources: list[dict]) -> dict | None:
    """The assistant message's extra keys: the web pages cited, for the history."""
    return {"citations": web_sources} if web_sources else None


