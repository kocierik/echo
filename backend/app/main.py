import asyncio
import hmac
import logging
import os
import uuid
from contextlib import asynccontextmanager

import redis.asyncio as aioredis
from fastapi import Depends, FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from slowapi import _rate_limit_exceeded_handler
from slowapi.errors import RateLimitExceeded
from sqlalchemy import text

from app.actions.composio_provider import preload_sdk
from app.core.auth import client_address, get_current_user_id
from app.core.config import settings
from app.core.database import async_session, engine
from app.core.logging import new_correlation_id, setup_logging
from app.core.metrics import metrics
from app.core.rate_limit import limiter
from app.core.runs import startup_close_interrupted
from app.mcp import tools as _mcp_tools  # noqa: F401  (registers the tools)
from app.mcp.server import mcp_endpoint
from app.routers import (
    actions,
    admin,
    apps,
    assistants,
    auth,
    beta,
    chat_sessions,
    conversations,
    demo,
    device,
    digest,
    documents,
    entities,
    export,
    facts,
    feedback,
    firmware,
    memory_graph,
    notifications,
    people,
    photos,
    places,
    plan,
    query,
    routine_runs,
    routines,
    saved,
    search,
    segments,
    speech,
    voices,
    whatsapp,
)
from app.routers import health as health_data  # /health is the server's own check

# Configure structured JSON logging on import
setup_logging()


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Manage shared resources (Redis pool) across the app lifecycle."""
    # Startup: create shared Redis connection pool
    app.state.redis = aioredis.from_url(
        settings.redis_url,
        decode_responses=False,
        max_connections=20,
    )
    preload = asyncio.create_task(preload_sdk())
    # Tracked runs a previous api process left `running` (core/runs.py); never raises
    await startup_close_interrupted()
    yield
    # Shutdown: close the pool
    preload.cancel()
    await app.state.redis.aclose()


logger = logging.getLogger(__name__)

app = FastAPI(
    title="Echo - Second Brain API",
    description="Personal AI memory backend for the Second Brain wearable device.",
    version="0.1.0",
    lifespan=lifespan,
)

# One shared limiter (per API key, else per IP): the routers decorate with the same one
app.state.limiter = limiter
app.add_exception_handler(RateLimitExceeded, _rate_limit_exceeded_handler)

# CORS — allow configured origins (default: "*" for development)
cors_origins = [o.strip() for o in settings.cors_origins.split(",") if o.strip()]
app.add_middleware(
    CORSMiddleware,
    allow_origins=cors_origins,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
    expose_headers=["X-Correlation-ID"],
)


@app.middleware("http")
async def correlation_id_middleware(request: Request, call_next):
    """Assign a correlation ID to each request and track metrics."""
    import time

    cid = new_correlation_id()
    start = time.time()
    response = await call_next(request)
    duration = time.time() - start

    response.headers["X-Correlation-ID"] = cid

    # Track request metrics
    metrics.inc("http_requests_total")
    metrics.observe("http_request_duration_seconds", duration)
    if response.status_code >= 400:
        metrics.inc("http_errors_total")
    # What the phone sees as offline or signed out: failed or slow requests, by path
    # (the long poll waits by design)
    path = request.url.path
    if path.startswith("/api/") and path != "/api/device/commands" and (
        response.status_code >= 400 or duration > 2
    ):
        logger.warning(
            "%s %s -> %s in %.1fs from %s",
            request.method, path, response.status_code, duration, client_address(request),
        )

    return response

# API routes
app.include_router(auth.router, prefix=settings.api_prefix)
app.include_router(segments.router, prefix=settings.api_prefix)
app.include_router(query.router, prefix=settings.api_prefix)
app.include_router(conversations.router, prefix=settings.api_prefix)
app.include_router(chat_sessions.router, prefix=settings.api_prefix)
app.include_router(entities.router, prefix=settings.api_prefix)
app.include_router(export.router, prefix=settings.api_prefix)
app.include_router(digest.router, prefix=settings.api_prefix)
app.include_router(admin.router, prefix=settings.api_prefix)
app.include_router(feedback.router, prefix=settings.api_prefix)
app.include_router(notifications.router, prefix=settings.api_prefix)
app.include_router(actions.router, prefix=settings.api_prefix)
app.include_router(search.router, prefix=settings.api_prefix)
app.include_router(people.router, prefix=settings.api_prefix)
app.include_router(memory_graph.router, prefix=settings.api_prefix)
app.include_router(photos.router, prefix=settings.api_prefix)
app.include_router(voices.router, prefix=settings.api_prefix)
app.include_router(firmware.router, prefix=settings.api_prefix)
app.include_router(device.router, prefix=settings.api_prefix)
app.include_router(routines.router, prefix=settings.api_prefix)
app.include_router(apps.router, prefix=settings.api_prefix)
app.include_router(routine_runs.router, prefix=settings.api_prefix)
app.include_router(saved.router, prefix=settings.api_prefix)
app.include_router(places.router, prefix=settings.api_prefix)
app.include_router(plan.router, prefix=settings.api_prefix)
app.include_router(whatsapp.router, prefix=settings.api_prefix)
app.include_router(facts.router, prefix=settings.api_prefix)
app.include_router(documents.router, prefix=settings.api_prefix)
app.include_router(assistants.router, prefix=settings.api_prefix)
app.include_router(demo.router, prefix=settings.api_prefix)
app.include_router(health_data.router, prefix=settings.api_prefix)
app.include_router(speech.router, prefix=settings.api_prefix)
app.include_router(beta.router, prefix=settings.api_prefix)

# Connected apps (Claude, Cursor…): the memory over MCP, read-only (app/mcp/server.py)
for _mcp_path in ("/mcp", "/mcp/"):
    app.router.add_route(_mcp_path, mcp_endpoint, methods=["GET", "POST", "DELETE"])


@app.get("/health")
async def health(request: Request):
    """Health check: verifies PostgreSQL, Redis, queue depth, and circuit breaker."""
    from app.core.circuit_breaker import openai_breaker

    status = {"status": "ok", "postgres": "ok", "redis": "ok"}

    # Check PostgreSQL
    try:
        async with engine.connect() as conn:
            await conn.execute(text("SELECT 1"))
    except Exception as e:
        # Public: what is down, never why (hosts, users)
        logger.warning("Health: PostgreSQL unavailable: %s", e)
        status["postgres"] = "error"
        status["status"] = "degraded"

    # Check Redis + queue lengths
    try:
        redis_client = request.app.state.redis
        await redis_client.ping()

        # Queue depths — useful to detect worker lag
        stt_queue_len = await redis_client.llen("queue:stt") + await redis_client.llen(
            "queue:stt:live"
        )
        analysis_queue_len = await redis_client.llen("queue:analysis")
        dead_letter_len = await redis_client.llen("queue:dead-letter")

        status["queues"] = {
            "stt": stt_queue_len,
            "analysis": analysis_queue_len,
            "dead_letter": dead_letter_len,
        }

        # Warn if queues are backing up
        if stt_queue_len > 50 or analysis_queue_len > 50:
            status["status"] = "degraded"
            status["warning"] = "Queue backlog detected — worker may be slow or down"

    except Exception as e:
        logger.warning("Health: Redis unavailable: %s", e)
        status["redis"] = "error"
        status["status"] = "degraded"

    # Circuit breaker status
    status["circuit_breaker"] = openai_breaker.status()
    if openai_breaker.state.value == "open":
        status["status"] = "degraded"

    return status


@app.get("/api/stats")
async def stats(user_id: uuid.UUID = Depends(get_current_user_id)):
    """Counts and storage usage for the authenticated user's memory."""
    async with async_session() as db:
        result = await db.execute(
            text("""
            SELECT
                (SELECT count(*) FROM segments WHERE user_id = :uid) AS segments,
                (SELECT count(*) FROM transcriptions t
                    JOIN segments s ON s.id = t.segment_id
                    WHERE s.user_id = :uid) AS transcriptions,
                (SELECT count(*) FROM conversations WHERE user_id = :uid) AS conversations,
                (SELECT count(*) FROM entities WHERE user_id = :uid) AS entities,
                (SELECT count(*) FROM chunks c
                    JOIN conversations cv ON cv.id = c.conversation_id
                    WHERE cv.user_id = :uid) AS chunks,
                (SELECT coalesce(sum(audio_size_bytes), 0) FROM segments
                    WHERE user_id = :uid AND audio_path != '') AS audio_bytes
            """),
            {"uid": user_id},
        )
        row = result.one()

    return {
        "segments": row.segments,
        "transcriptions": row.transcriptions,
        "conversations": row.conversations,
        "entities": row.entities,
        "chunks": row.chunks,
        "audio_storage_mb": round(row.audio_bytes / (1024 * 1024), 2),
    }


async def _authorize_metrics(request: Request) -> None:
    """Bearer METRICS_TOKEN when configured (for Prometheus), else a valid API key."""
    from fastapi import HTTPException

    if settings.metrics_token:
        expected = f"Bearer {settings.metrics_token}"
        provided = request.headers.get("authorization", "")
        if hmac.compare_digest(provided.encode(), expected.encode()):
            return
    api_key = request.headers.get("x-api-key")
    if api_key:
        async with async_session() as db:
            await get_current_user_id(request, api_key=api_key, db=db)
        return
    raise HTTPException(status_code=401, detail="Not authenticated")


@app.get("/metrics", dependencies=[Depends(_authorize_metrics)])
async def prometheus_metrics():
    """Prometheus-compatible metrics endpoint."""
    from fastapi.responses import PlainTextResponse

    return PlainTextResponse(metrics.export(), media_type="text/plain")


# The website at /, after every route so none is shadowed
if os.path.isdir(settings.site_dir):
    from fastapi.staticfiles import StaticFiles

    app.mount("/", StaticFiles(directory=settings.site_dir, html=True), name="site")
