"""The catalog of ready-made apps (Apps in the app).

An app is an assistant (how it chats, in its instructions) and the routines that run as
it: after each conversation, or at a time. Installing one makes both
(routers/apps.py). Names, summaries and examples are what the store shows (English,
like the app); the instructions are in the user's language, since the runs answer in it.
"""

from dataclasses import dataclass

AFTER = {"kind": "after_conversation"}


@dataclass(frozen=True)
class AppPart:
    """A routine of the app: when it runs and what it does, per language."""

    schedule: dict
    instruction: dict[str, str]
    mode: str = "always"


@dataclass(frozen=True)
class CatalogApp:
    key: str
    name: str
    emoji: str
    category: str  # Work | Memory | Health | Learn
    summary: str
    description: str
    instructions: dict[str, str]
    parts: tuple[AppPart, ...] = ()
    # What it can use, as the store says it ("Calendar"); nothing to connect when empty
    needs: tuple[str, ...] = ()
    # What a result looks like, line by line
    example: tuple[str, ...] = ()
    featured: bool = False

    def text(self, language: str) -> tuple[str, list[tuple[dict, str, str]]]:
        """Its instructions and its parts' (schedule, instruction, mode), in `language`."""
        lang = "it" if language == "it" else "en"
        parts = [(p.schedule, p.instruction[lang], p.mode) for p in self.parts]
        return self.instructions[lang], parts


CATALOG: tuple[CatalogApp, ...] = (
    CatalogApp(
        key="meeting_notes",
        name="Meeting notes",
        emoji="📝",
        category="Work",
        summary="Decisions and to-dos, after every meeting",
        description=(
            "After a conversation with others, Echo writes down what was decided and who "
            "does what, saved with the conversation. Ask it later: “What did we decide "
            "with Luca?”"
        ),
        instructions={
            "en": "You keep my meeting notes: decisions, to-dos and who owns them. Answer "
            "from my conversations, briefly, with who said what and when.",
            "it": "Tieni i miei verbali delle riunioni: decisioni, cose da fare e chi se ne "
            "occupa. Rispondi dalle mie conversazioni, in breve, con chi ha detto cosa e quando.",
        },
        parts=(
            AppPart(AFTER, {
                "en": "If this conversation was a meeting or a work talk with others, list "
                "the decisions taken and the to-dos with who owns them and by when. If it "
                "was not, say nothing.",
                "it": "Se questa conversazione era una riunione o un discorso di lavoro con "
                "altri, elenca le decisioni prese e le cose da fare con chi se ne occupa e "
                "entro quando. Se non lo era, non dire niente.",
            }, "only_if"),
            AppPart({"kind": "weekly", "time": "17:00", "days": [5]}, {
                "en": "List the to-dos from this week's meetings that are still open.",
                "it": "Elenca le cose da fare emerse nelle riunioni di questa settimana che "
                "sono ancora aperte.",
            }, "only_if"),
        ),
        needs=("Gmail, to send the notes",),
        example=(
            "Budget call · 3 to-dos",
            "• You: send the quote to Marco by Friday",
            "• Luca: book the room for the 12th",
            "• Decided: launch moves to January",
        ),
        featured=True,
    ),
    CatalogApp(
        key="promises",
        name="Promises",
        emoji="🤝",
        category="Memory",
        summary="What you promised and were asked",
        description=(
            "After each conversation Echo notes what you promised and what others asked "
            "of you, and every evening tells you what is still open."
        ),
        instructions={
            "en": "You keep track of what I promised and what I was asked. Answer from my "
            "conversations: what, to whom, by when, and whether it looks done.",
            "it": "Tieni traccia di cosa ho promesso e di cosa mi hanno chiesto. Rispondi "
            "dalle mie conversazioni: cosa, a chi, entro quando, e se sembra fatto.",
        },
        parts=(
            AppPart(AFTER, {
                "en": "List what I promised in this conversation and what I was asked to "
                "do, with who and by when. If nothing, say nothing.",
                "it": "Elenca cosa ho promesso in questa conversazione e cosa mi hanno "
                "chiesto di fare, con chi ed entro quando. Se niente, non dire niente.",
            }, "only_if"),
            AppPart({"kind": "daily", "time": "18:00"}, {
                "en": "Remind me of the promises and requests from today still open.",
                "it": "Ricordami le promesse e le richieste di oggi ancora aperte.",
            }, "only_if"),
        ),
        example=(
            "From your coffee with Marco",
            "• You promised: send the quote by Friday",
            "• Asked of you: call Sara back",
        ),
    ),
    CatalogApp(
        key="morning_brief",
        name="Morning brief",
        emoji="☀️",
        category="Work",
        summary="Weather and your day, at 7",
        description=(
            "Every morning at 7, the weather where you are and what is in your calendar today."
        ),
        instructions={
            "en": "You prepare my mornings: weather, the day's events, what to bring.",
            "it": "Prepari le mie mattine: meteo, gli impegni del giorno, cosa portare.",
        },
        parts=(
            AppPart({"kind": "daily", "time": "07:00"}, {
                "en": "Tell me today's weather where I am and what is in my calendar today.",
                "it": "Dimmi il meteo di oggi dove sono e cosa ho in calendario oggi.",
            }),
        ),
        needs=("Calendar",),
        example=("Sunny, 6 to 14 °C", "• 10:00 Budget call", "• 18:30 Gym"),
    ),
    CatalogApp(
        key="english_coach",
        name="English coach",
        emoji="🇬🇧",
        category="Learn",
        summary="Fixes what you said in English, after you talk",
        description=(
            "When you speak English, Echo picks your mistakes after the conversation and "
            "shows the right way to say it. Ask it to practise any time."
        ),
        instructions={
            "en": "You are my English coach: patient, concrete, one correction at a time, "
            "with the right sentence and why.",
            "it": "Sei il mio coach di inglese: paziente, concreto, una correzione alla "
            "volta, con la frase giusta e il perché.",
        },
        parts=(
            AppPart(AFTER, {
                "en": "If I spoke English in this conversation, pick up to three mistakes I "
                "made and give the right sentence for each. If I did not, say nothing.",
                "it": "Se in questa conversazione ho parlato inglese, scegli fino a tre "
                "errori che ho fatto e dai per ognuno la frase giusta. Se no, non dire niente.",
            }, "only_if"),
        ),
        example=("“I am agree” → “I agree”", "“Since two years” → “For two years”"),
    ),
    CatalogApp(
        key="workout_log",
        name="Workout log",
        emoji="🏋️",
        category="Health",
        summary="Your training from what you say",
        description=(
            "Echo notes the exercises you mention and how you felt, and on Sundays sums up "
            "your week of training."
        ),
        instructions={
            "en": "You are a calm coach who keeps my workout log from what I say: exercises, "
            "sets, minutes, how I felt. General guidance only, never medical advice.",
            "it": "Sei un coach tranquillo che tiene il mio diario di allenamento da quello "
            "che dico: esercizi, serie, minuti, come mi sono sentito. Solo consigli generali, "
            "mai medici.",
        },
        parts=(
            AppPart(AFTER, {
                "en": "If I talked about a workout in this conversation, note what I did and "
                "how I felt. If not, say nothing.",
                "it": "Se in questa conversazione ho parlato di un allenamento, annota cosa "
                "ho fatto e come mi sono sentito. Se no, non dire niente.",
            }, "only_if"),
            AppPart({"kind": "weekly", "time": "19:00", "days": [7]}, {
                "en": "Sum up my week of training and what I skipped.",
                "it": "Riassumi la mia settimana di allenamento e cosa ho saltato.",
            }),
        ),
        needs=("Apple Health",),
        example=("This week: 3 runs, 1 gym", "• Skipped: Thursday's run"),
    ),
    CatalogApp(
        key="gratitude",
        name="Good things",
        emoji="🌱",
        category="Memory",
        summary="Three good moments, every evening",
        description="Every evening, three good moments of your day, taken from what you said.",
        instructions={
            "en": "You help me notice the good things in my days, warmly and briefly.",
            "it": "Mi aiuti a notare le cose belle delle mie giornate, con calore e in breve.",
        },
        parts=(
            AppPart({"kind": "daily", "time": "21:30"}, {
                "en": "From today's conversations, tell me three good moments of my day.",
                "it": "Dalle conversazioni di oggi, dimmi tre momenti belli della mia giornata.",
            }, "only_if"),
        ),
        example=("• Lunch with Sara", "• The budget call went well", "• A walk by the sea"),
    ),
)

BY_KEY = {entry.key: entry for entry in CATALOG}
CATEGORIES = ("Work", "Memory", "Health", "Learn")
