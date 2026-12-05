"""Making an assistant from a description (Profile → Assistants → New).

As Lindy and Gemini's Gems: the user says in words what it should do for them (a
template, when chosen, is the starting point); Echo writes the proposal (name, emoji,
instructions, first notes), which the user changes in place and saves. "Improve" turns
a few words of instructions into full ones.
"""

import logging
import re

from app.services.agents.assistants import (
    DEFAULT_EMOJI,
    MAX_INSTRUCTIONS,
    MAX_NAME,
    AssistantError,
)
from app.services.ai.llm_base import LLMMessage

logger = logging.getLogger(__name__)

# What the user writes (or dictates) to describe an assistant
MAX_DESCRIPTION = 2000
# What a proposal may use of the limit: room is left for the user
PROPOSED_INSTRUCTIONS = 1200


def _lang(language: str) -> str:
    return "it" if language == "it" else "en"


def _clean_emoji(value, fallback: str) -> str:
    emoji = str(value or "").strip()[:8]
    # Letters are a word, not an emoji
    return emoji if emoji and not re.search(r"[A-Za-z0-9]", emoji) else fallback


async def improve(llm, language: str, *, name: str, instructions: str) -> str:
    """A few words of instructions made into full ones, keeping everything they say."""
    instructions = (instructions or "").strip()
    if len(instructions) < 3:
        raise AssistantError("Write a few words first")
    language_name = "Italian" if _lang(language) == "it" else "English"
    messages = [
        LLMMessage(role="system", content=(
            "Rewrite the user's instructions for their personal assistant (inside Echo, a "
            "memory app that hears their day) into clear, complete ones: its role, what to "
            "keep in its notes, how to answer, what to watch for. Keep every wish the user "
            "wrote, add nothing they would not want, second person (\"You are my...\"), "
            f"in {language_name}, at most {PROPOSED_INSTRUCTIONS} characters, plain text.\n"
            'Answer in JSON: {"instructions": "..."}'
        )),
        LLMMessage(
            role="user",
            content=f"Assistant: {name or '(no name yet)'}\n\n{instructions[:MAX_INSTRUCTIONS]}",
        ),
    ]
    try:
        result = await llm.complete_json(messages, temperature=0.3)
    except Exception as exc:
        logger.warning("Could not improve instructions", exc_info=True)
        raise AssistantError("Echo could not rewrite them now: try again", 503) from exc
    better = str(result.get("instructions") or "").strip()[:MAX_INSTRUCTIONS]
    if not better:
        raise AssistantError("Echo could not rewrite them now: try again", 503)
    return better



# A routine an app draft proposes, at a time: the schedule kinds the app offers
_DRAFT_KINDS = ("daily", "weekdays", "weekly")


def _draft_part(value, *, timed: bool) -> dict | None:
    if not isinstance(value, dict):
        return None
    instruction = " ".join(str(value.get("instruction") or "").split())[:500]
    if not instruction:
        return None
    if not timed:
        return {"instruction": instruction}
    kind = value.get("kind") if value.get("kind") in _DRAFT_KINDS else "daily"
    time = str(value.get("time") or "")
    if not re.fullmatch(r"([01]\d|2[0-3]):[0-5]\d", time):
        time = "18:00"
    schedule: dict = {"kind": kind, "time": time}
    if kind == "weekly":
        days = [d for d in value.get("days") or [] if isinstance(d, int) and 1 <= d <= 7]
        schedule["days"] = sorted(set(days)) or [7]
    return {"instruction": instruction, "schedule": schedule}


async def draft_app(llm, language: str, *, description: str) -> dict:
    """An app from one sentence ("Write it"): {name, emoji, summary, instructions,
    after_conversation: {instruction} | None, scheduled: {instruction, schedule} | None}."""
    described = (description or "").strip()[:MAX_DESCRIPTION]
    if len(described) < 3:
        raise AssistantError("Say in a sentence what the app should do")
    language_name = "Italian" if _lang(language) == "it" else "English"
    messages = [
        LLMMessage(role="system", content=(
            "You design a small app inside Echo, a memory app that hears the user's day. An "
            "app has up to three parts: what it does after each conversation (reading the "
            "transcript), what it does at a time (daily, weekdays or weekly), and how it "
            "answers in chat. From the user's sentence write, in "
            f"{language_name}:\n"
            f"- name: 1-3 words, at most {MAX_NAME} characters; emoji: one, for the topic;\n"
            "- summary: what it does, at most 60 characters;\n"
            "- instructions: for its chat, in the second person (\"You are my...\"), "
            "concrete, at most 600 characters;\n"
            "- after_conversation: {\"instruction\"} in the first person as the user would "
            "ask (\"List what I promised...\"), ending with \"If nothing, say nothing.\"; "
            "null when the sentence needs nothing after conversations;\n"
            "- scheduled: {\"instruction\", \"kind\": daily|weekdays|weekly, \"time\": "
            "\"HH:MM\", \"days\": [1-7, Monday is 1, only for weekly]}; null when the "
            "sentence needs nothing at a time.\n"
            "Keep every wish in the sentence and add nothing the user would not want. Health: "
            "general guidance only.\n"
            'Answer in JSON: {"name": "", "emoji": "", "summary": "", "instructions": "", '
            '"after_conversation": null, "scheduled": null}'
        )),
        LLMMessage(role="user", content=described),
    ]
    try:
        result = await llm.complete_json(messages, temperature=0.4)
    except Exception as exc:
        logger.warning("Could not draft an app", exc_info=True)
        raise AssistantError("Echo could not write it now: try again", 503) from exc
    name = " ".join(str(result.get("name") or "").split())[:MAX_NAME]
    instructions = str(result.get("instructions") or "").strip()[:MAX_INSTRUCTIONS]
    if not name or not instructions:
        raise AssistantError("Echo could not write it now: try again", 503)
    return {
        "name": name,
        "emoji": _clean_emoji(result.get("emoji"), DEFAULT_EMOJI),
        "summary": " ".join(str(result.get("summary") or "").split())[:120],
        "instructions": instructions,
        "after_conversation": _draft_part(result.get("after_conversation"), timed=False),
        "scheduled": _draft_part(result.get("scheduled"), timed=True),
    }
