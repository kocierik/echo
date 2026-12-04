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
    MAX_NOTES,
    AssistantError,
    template,
)
from app.services.ai.llm_base import LLMMessage

logger = logging.getLogger(__name__)

# Answers given alongside a description (older apps)
MAX_ANSWERS = 8
# What the user writes (or dictates) to describe an assistant
MAX_DESCRIPTION = 2000
# What a proposal may use of the limits: room is left for the user and for the notes
# the assistant adds itself
PROPOSED_INSTRUCTIONS = 1200
PROPOSED_NOTES = 600


def _lang(language: str) -> str:
    return "it" if language == "it" else "en"


def _clean_emoji(value, fallback: str) -> str:
    emoji = str(value or "").strip()[:8]
    # Letters are a word, not an emoji
    return emoji if emoji and not re.search(r"[A-Za-z0-9]", emoji) else fallback


def _clean_notes(value) -> str:
    lines = value if isinstance(value, list) else str(value or "").splitlines()
    kept = []
    for line in lines:
        line = " ".join(str(line).split()).lstrip("-• ").strip()
        if line:
            kept.append(f"- {line[:200]}")
    notes = ""
    for line in kept[:6]:
        if len(notes) + len(line) + 1 > PROPOSED_NOTES:
            break
        notes = f"{notes}\n{line}" if notes else line
    return notes


def _answers_text(answers: list[dict]) -> str:
    lines = []
    for item in answers[:MAX_ANSWERS]:
        question = " ".join(str(item.get("question") or "").split())[:200]
        answer = " ".join(str(item.get("answer") or "").split())[:500]
        if question and answer:
            lines.append(f"Q: {question}\nA: {answer}")
    return "\n".join(lines) or "(no answers)"


async def compose(
    llm, language: str, *, key: str | None, topic: str | None, answers: list[dict]
) -> dict:
    """The proposal from the answers: {name, emoji, instructions, notes}."""
    lang = _lang(language)
    base = template(key, language) if key else None
    language_name = "Italian" if lang == "it" else "English"
    described = (topic or "").strip()[:MAX_DESCRIPTION]
    parts = []
    if described:
        parts.append(f"The user's description of what it should do for them:\n{described}")
    if base:
        parts.append(
            f'Start from this template ("{base["name"]}" {base["emoji"]}) and keep what it '
            f"says, adapted to the description:\n{base['instructions']}"
        )
    if not parts:
        raise AssistantError("Say what the assistant should do")
    start = "\n\n".join(parts)
    messages = [
        LLMMessage(role="system", content=(
            "You write a personal assistant for the user, inside a memory app that hears "
            "their day (Echo). From the user's description (and the template or answers, when "
            "given) write, in "
            f"{language_name}:\n"
            f"- name: 1-3 words, at most {MAX_NAME} characters;\n"
            "- emoji: one emoji for the topic;\n"
            "- instructions: addressed to the assistant in the second person (\"You are "
            "my...\"), from the user's point of view: its role, what to note in its notes, "
            "how to answer (the tone the user asked, else short and warm), what to watch "
            "for and remind; concrete, keeping every wish the user wrote and adding nothing "
            f"they would not want, at most {PROPOSED_INSTRUCTIONS} characters, plain text;\n"
            "- notes: the facts the user gave worth keeping (goal, limits, times, budget, "
            "exam dates), one short line each, at most 6 lines; none when there are none.\n"
            "Health topics: general guidance only, never diagnoses or prescriptions. Money: "
            "no investment advice.\n"
            'Answer in JSON: {"name": "...", "emoji": "...", "instructions": "...", '
            '"notes": ["..."]}'
        )),
        LLMMessage(
            role="user", content=f"{start}\n\nThe user's answers:\n{_answers_text(answers)}"
        ),
    ]
    try:
        result = await llm.complete_json(messages, temperature=0.4)
    except Exception as exc:
        logger.warning("Could not write an assistant", exc_info=True)
        raise AssistantError("Echo could not write it now: try again", 503) from exc
    name = " ".join(str(result.get("name") or "").split())[:MAX_NAME] or (
        base["name"] if base else ""
    )
    instructions = str(result.get("instructions") or "").strip()[:MAX_INSTRUCTIONS]
    if not instructions:
        if base is None:
            raise AssistantError("Echo could not write it now: try again", 503)
        instructions = base["instructions"]
    return {
        "name": name or ("Assistente" if lang == "it" else "Assistant"),
        "emoji": _clean_emoji(result.get("emoji"), base["emoji"] if base else DEFAULT_EMOJI),
        "instructions": instructions,
        "notes": _clean_notes(result.get("notes"))[:MAX_NOTES],
    }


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
