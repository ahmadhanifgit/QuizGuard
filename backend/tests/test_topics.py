from uuid import uuid4

import pytest
from sqlalchemy import text

from app import assessment as ai
from test_lectures import base, owner, pdf, upload, workspace


@pytest.fixture
def lecture(client, owner):
    doc = upload(client, owner, pdf("Gravity attracts masses.", "Force equals mass times acceleration.")).json()
    return base + "/" + doc["id"] + "/topics", [s["id"] for s in doc["segments"]]


def test_review(client, owner, lecture, migrated, monkeypatch):
    path, refs = lecture
    other = workspace(client)
    assert client.get(path, **owner).json()["topics"] == []
    for method in (client.get, client.post):
        assert method(path, **other).status_code == 404
    assert client.put(path, json={"included_ids":[]}, **other).status_code == 404
    calls = []

    def ask(task, config, sources, slots, schema, **kwargs):
        assert list(sources) == refs and kwargs["analysis"]
        calls.append(1)
        if len(calls) == 1:
            raise ai.MalformedOutput("Invalid JSON")
        return {"topics":[{"title": title, "source_ids":[ref]}
                          for title, ref in zip(["Gravity", "Force"], refs)]}

    monkeypatch.setattr(ai, "provider", ask)
    response = client.post(path, **owner)
    assert response.status_code == 200 and response.headers["cache-control"] == "no-store"
    topics = response.json()["topics"]
    assert [t["source_ids"][0] for t in topics] == refs
    assert all(t["included"] for t in topics)
    first = topics[0]["id"]
    for ids in ([first], [], [first]):
        saved = client.put(path, json={"included_ids": ids}, **owner).json()
        assert [t["id"] for t in saved["topics"] if t["included"]] == ids
    for invalid in ([first, first], [str(uuid4())]):
        assert client.put(path, json={"included_ids": invalid}, **owner).status_code == 422
    assert client.get(path, **owner).json() == client.post(path, **owner).json() == saved
    assert len(calls) == 2
    assert client.delete(path.removesuffix("/topics"), **owner).status_code == 200
    with migrated.connect() as conn:
        assert conn.scalar(text("SELECT count(*) FROM lecture_topics WHERE id=:id"), {"id":first}) == 0


@pytest.mark.parametrize("failure", ["foreign", "quota", "empty", "duplicate"])
def test_invalid(client, owner, lecture, monkeypatch, failure):
    path, refs = lecture
    calls = []

    def ask(*args, **kwargs):
        calls.append(1)
        if failure == "quota":
            raise ai.QuotaExceeded("Provider quota reached. Retry later.")
        topic = {"title":"Gravity", "source_ids":[str(uuid4()) if failure=="foreign" else refs[0]]}
        return {"topics": [] if failure=="empty" else [topic]*(2 if failure=="duplicate" else 1)}

    monkeypatch.setattr(ai, "provider", ask)
    response = client.post(path, **owner)
    assert response.status_code == (429 if failure=="quota" else 502)
    assert len(calls) == (1 if failure=="quota" else 2)
    assert client.get(path, **owner).json()["topics"] == []


def test_size(client, owner):
    doc = client.post(base+"/text", params=owner["params"], content="A"*32001,
                      headers={**owner["headers"], "Content-Type":"text/plain"}).json()
    assert client.post(base+"/"+doc["id"]+"/topics", **owner).status_code == 422
