"""The user's WhatsApp as an app the action agent reads, through the bridge
(services/phone/whatsapp_bridge.py): recent private chats and a chat's messages, from the
bridge's memory (7 days at most). Read-only: nothing is ever sent.

`with_whatsapp` adds it to any provider (Composio, the phone's apps, none) only while
the user's WhatsApp is linked, asked of the bridge once a minute: otherwise, or on a
server without a bridge, the provider is returned as it is.
"""

import logging
import uuid
from datetime import datetime
from zoneinfo import ZoneInfo

from app.actions.policy import toolkit_of
from app.actions.provider import AccountNotConnectedError, ActionProviderError, ToolResult
from app.core.config import settings
from app.services.phone import whatsapp_bridge
from app.services.phone.whatsapp_bridge import BridgeError

logger = logging.getLogger(__name__)

WHATSAPP_NAMES = {"whatsapp": "WhatsApp"}
LINKED_KEY = "whatsapp:linked:{user_id}"
LINKED_TTL_S = 60
# A bridge that did not answer is not asked again for this long (no 3 s wait each time)
UNREACHABLE_TTL_S = 30

LIST_CHATS = "WHATSAPP_LIST_CHATS"
READ_CHAT = "WHATSAPP_READ_CHAT"

# How the answer shows them: Markdown the app renders, clearer than prose
SHOW_CHATS = (
    "Show them as a Markdown list, one line per chat: '- **Name** · when · the last "
    "message' (when as 'today 14:05', 'yesterday', 'Mon 3 Nov'); the user's own last "
    "message starts with 'You:' in the user's language. A phone number as the name is "
    "someone not in the user's contacts: write it as given."
)
SHOW_MESSAGES = (
    "Show them as a chat transcript in Markdown, not as prose: for each chat its name in "
    "bold on its own line; the day on its own line in italics when it changes ('_Mon 3 "
    "Nov_'); then one line per message: '- 14:05 · **Name**: the message', the user's own "
    "as **You** in the user's language. Keep the messages' own words. With more than 20, "
    "say the earlier ones in one sentence first and show the last 20. A phone number as "
    "the name is someone not in the user's contacts: write it as given."
)

TOOLS = [
    {
        "type": "function",
        "function": {
            "name": LIST_CHATS,
            "description": (
                "List the user's recent private WhatsApp chats (no groups), newest first: "
                "the person, when the last message came and what it said. Only the last "
                "7 days are known."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "limit": {"type": "integer", "description": "How many chats (1-50)."},
                },
                "required": [],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": READ_CHAT,
            "description": (
                "Read the messages of the user's private WhatsApp chat with someone, oldest "
                "first, each with who wrote it ('you' for the user) and when. Only the last "
                "7 days are known. Use it for 'what did Marco write me', 'did Ada answer'."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "person": {
                        "type": "string",
                        "description": "The person's name or part of it, as the user said it.",
                    },
                    "chat": {
                        "type": "string",
                        "description": "A chat id from WHATSAPP_LIST_CHATS, instead of a name.",
                    },
                    "since": {
                        "type": "string",
                        "description": "ISO date-time: only messages from then on.",
                    },
                    "limit": {"type": "integer", "description": "The latest N messages (1-200)."},
                },
                "required": [],
            },
        },
    },
]


def _local(value: str | None) -> str | None:
    """A bridge time (UTC) in the user's time zone, so "at 9" means their 9."""
    if not value:
        return value
    try:
        moment = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return value
    return moment.astimezone(ZoneInfo(settings.user_timezone)).isoformat()


def _since(value: str | None) -> str | None:
    """The model's "since": without a zone it is the user's local time."""
    if not value:
        return None
    try:
        moment = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=ZoneInfo(settings.user_timezone))
    return moment.isoformat()


def _by_chat(messages: list[dict]) -> list[dict]:
    """The messages under their chat (its name once), oldest first in each."""
    chats: dict[str, dict] = {}
    for m in messages:
        chat = chats.setdefault(
            m.get("chat") or "", {"name": m.get("name"), "chat": m.get("chat"), "messages": []}
        )
        chat["messages"].append({
            "from": "you" if m.get("from_me") else m.get("name"),
            "at": _local(m.get("at")),
            "text": m.get("text"),
        })
    return list(chats.values())


def _count(value, default: int, most: int) -> int:
    try:
        number = int(value)
    except (TypeError, ValueError):
        return default
    return max(1, min(number, most))


class WhatsAppProvider:
    """The two read tools, run against the bridge."""

    def __init__(self, bridge: whatsapp_bridge.WhatsAppBridge):
        self._bridge = bridge

    async def connected_toolkits(self, user_id: str, **kwargs) -> list[str]:
        return ["whatsapp"]

    async def tools_for(self, user_id: str, toolkits: list[str]) -> list[dict]:
        return list(TOOLS) if "whatsapp" in toolkits else []

    async def execute(self, user_id: str, tool: str, arguments: dict) -> ToolResult:
        owner = uuid.UUID(user_id)
        try:
            if tool == LIST_CHATS:
                chats = await self._bridge.chats(owner, _count(arguments.get("limit"), 20, 50))
                for chat in chats:
                    chat["last_at"] = _local(chat.get("last_at"))
                return ToolResult(ok=True, data={"chats": chats, "how_to_show": SHOW_CHATS})
            if tool == READ_CHAT:
                person = str(arguments.get("person") or "").strip() or None
                chat = str(arguments.get("chat") or "").strip() or None
                if person is None and chat is None:
                    return ToolResult(ok=False, error="person or chat is required")
                messages = await self._bridge.messages(
                    owner,
                    chat=chat,
                    name=None if chat else person,
                    since=_since(str(arguments.get("since") or "").strip() or None),
                    limit=_count(arguments.get("limit"), 100, 200),
                )
                if not messages:
                    return ToolResult(ok=True, data={
                        "chats": [],
                        "note": "No messages from this person in the last 7 days.",
                    })
                return ToolResult(ok=True, data={
                    "chats": _by_chat(messages),
                    "how_to_show": SHOW_MESSAGES,
                })
        except BridgeError as exc:
            return ToolResult(ok=False, error=f"WhatsApp could not be read: {exc}")
        return ToolResult(ok=False, error=f"Unknown tool: {tool}")


class WithWhatsApp:
    """Another provider (or none) plus WhatsApp."""

    def __init__(self, inner, whatsapp: WhatsAppProvider):
        self._inner = inner
        self._whatsapp = whatsapp

    def __getattr__(self, name):
        # Managing connections (Profile → Apps) stays the inner provider's
        if self._inner is None:
            raise AttributeError(name)
        return getattr(self._inner, name)

    async def connected_toolkits(self, user_id: str, **kwargs) -> list[str]:
        apps: list[str] = []
        if self._inner is not None:
            try:
                apps = await self._inner.connected_toolkits(user_id, **kwargs)
            except ActionProviderError:
                # The other apps are down: WhatsApp still answers
                logger.warning("Action provider unreachable; WhatsApp only", exc_info=True)
        return [*apps, *(["whatsapp"] if "whatsapp" not in apps else [])]

    async def tools_for(self, user_id: str, toolkits: list[str]) -> list[dict]:
        others = [t for t in toolkits if t != "whatsapp"]
        tools: list[dict] = []
        if others and self._inner is not None:
            try:
                tools = await self._inner.tools_for(user_id, others)
            except ActionProviderError:
                logger.warning("Action provider unreachable; WhatsApp only", exc_info=True)
        return [*tools, *(await self._whatsapp.tools_for(user_id, toolkits))]

    async def execute(self, user_id: str, tool: str, arguments: dict) -> ToolResult:
        if toolkit_of(tool) == "whatsapp":
            return await self._whatsapp.execute(user_id, tool, arguments)
        if self._inner is None:
            raise AccountNotConnectedError(toolkit_of(tool))
        return await self._inner.execute(user_id, tool, arguments)


async def whatsapp_linked(redis_client, user_id: uuid.UUID) -> bool:
    """Whether the user's WhatsApp is linked; the bridge is asked once a minute."""
    bridge = whatsapp_bridge.get_bridge()
    if bridge is None:
        return False
    key = LINKED_KEY.format(user_id=user_id)
    try:
        cached = await redis_client.get(key) if redis_client is not None else None
    except Exception:
        cached = None
    if cached is not None:
        return (cached.decode() if isinstance(cached, bytes) else str(cached)) == "1"
    ttl = LINKED_TTL_S
    try:
        linked = (await bridge.status(user_id)).get("state") == "linked"
    except BridgeError:
        logger.warning("WhatsApp bridge unreachable", exc_info=True)
        linked, ttl = False, UNREACHABLE_TTL_S
    try:
        if redis_client is not None:
            await redis_client.set(key, "1" if linked else "0", ex=ttl)
    except Exception:
        pass
    return linked


async def forget_linked(redis_client, user_id: uuid.UUID) -> None:
    """After linking or unlinking: the next request asks the bridge again."""
    try:
        if redis_client is not None:
            await redis_client.delete(LINKED_KEY.format(user_id=user_id))
    except Exception:
        pass


async def with_whatsapp(provider, redis_client, user_id: uuid.UUID):
    """`provider` plus WhatsApp while it is linked; otherwise `provider` itself."""
    if not await whatsapp_linked(redis_client, user_id):
        return provider
    return WithWhatsApp(provider, WhatsAppProvider(whatsapp_bridge.get_bridge()))
