"""✨ Improve rewrites a few words of an assistant's instructions."""

import pytest

from app.main import app
from app.routers import assistants as assistants_router


class _Llm:
    def __init__(self, answer=None, fail=False):
        self.answer = answer or {}
        self.fail = fail
        self.asked: list = []

    async def complete_json(self, messages, temperature=0.1):
        self.asked.append(messages)
        if self.fail:
            raise RuntimeError("model down")
        return self.answer


@pytest.fixture
def llm():
    fake = _Llm()
    app.dependency_overrides[assistants_router.builder_llm] = lambda: fake
    yield fake
    app.dependency_overrides.pop(assistants_router.builder_llm, None)


async def _post(client, auth_headers, path, body):
    return await client.post(f"/api/assistants/{path}", headers=auth_headers, json=body)


async def test_improve_rewrites_a_few_words(client, auth_headers, llm):
    llm.answer = {"instructions": "Sei il mio coach di corsa: annota ogni uscita."}

    response = await _post(
        client, auth_headers, "improve", {"name": "Corsa", "instructions": "aiutami a correre"}
    )

    assert response.json() == {"instructions": "Sei il mio coach di corsa: annota ogni uscita."}
    assert "aiutami a correre" in llm.asked[0][-1].content
    too_short = await _post(client, auth_headers, "improve", {"instructions": "a"})
    assert too_short.status_code == 422
