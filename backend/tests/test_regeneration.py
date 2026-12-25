from uuid import uuid4

import pytest

from app import assessment as ai
from test_lectures import base, owner, pdf, upload, workspace
from test_quiz import fake, setup, start


def operation(version):
    return {"version":version, "operation_id":str(uuid4())}


def replace(url, quiz, index):
    return url + "/questions/" + quiz["question_ids"][index] + "/regenerate"


@pytest.mark.parametrize("index", [0, 4])
def test_replace(client, setup, monkeypatch, index):
    teacher, _, url = setup
    monkeypatch.setattr(ai, "provider", fake)
    before = start(client, setup).json()
    calls = []

    def ask(*args):
        calls.append(args[3])
        data = fake(*args)
        data["questions"][0]["stem"] = "What attracts two masses?"
        return data

    monkeypatch.setattr(ai, "provider", ask)
    path = replace(url, before, index)
    op = operation(2)
    assert client.post(path, json=op, **workspace(client)).status_code == 404
    assert client.post(path, json=operation(1), **teacher).status_code == 409
    after = client.post(path, json=op, **teacher).json()
    assert after["version"] == 3 and after["quotas"] == before["quotas"]
    for i, question in enumerate(before["questions"]):
        if i == index:
            assert after["questions"][i] == dict(question, stem="What attracts two masses?")
            assert after["question_ids"][i] != before["question_ids"][i]
        else:
            assert after["questions"][i] == question
            assert after["question_ids"][i] == before["question_ids"][i]
    assert client.post(path, json=op, **teacher).json() == after
    assert client.post(replace(url, after, 1), json=op, **teacher).status_code == 409
    assert len(calls) == len(calls[0]) == 1
    assert client.post(url+"/finalize", json={"version":3}, **teacher).status_code == 200
    assert client.post(replace(url, after, index), json=operation(3), **teacher).status_code == 409


@pytest.mark.parametrize("bad", [{"stem":"Gravity 1?"}, {"marks":100}, {"topic":"Foreign"}, {}])
def test_invalid_preserves_original(client, setup, monkeypatch, bad):
    teacher, _, url = setup
    monkeypatch.setattr(ai, "provider", fake)
    before = start(client, setup).json()
    def ask(*args):
        result = fake(*args)
        result["questions"][0].update(bad)
        return result
    monkeypatch.setattr(ai, "provider", ask)
    response = client.post(replace(url,before,0), json=operation(2), **teacher)
    assert response.status_code == 422
    assert client.get(url, **teacher).json() == before


def test_concurrent_edit_wins(client, setup, monkeypatch):
    teacher, _, url = setup
    monkeypatch.setattr(ai, "provider", fake)
    before = start(client, setup).json()

    def ask(*args):
        rows = before["questions"]
        rows[1]["stem"] = "A simultaneous teacher edit?"
        saved = client.put(url+"/questions", json={"version":2,"questions":rows}, **teacher)
        assert saved.status_code == 200
        result = fake(*args)
        result["questions"][0]["stem"] = "A late model response?"
        return result

    monkeypatch.setattr(ai, "provider", ask)
    response = client.post(replace(url,before,0), json=operation(2), **teacher)
    assert response.status_code == 422 and "Draft changed" in response.text
    assert client.get(url, **teacher).json()["questions"] == before["questions"]


def prepare(client, owner, count=2):
    doc = upload(client, owner, pdf(
        "Speed equals distance divided by time. An object moving 60 metres in 10 seconds travels at 6 m/s.",
        "Photosynthesis converts sunlight, carbon dioxide and water into glucose and oxygen."
    )).json()
    path = base+"/"+doc["id"]+"/topics"
    result = client.post(path, **owner)
    assert result.status_code == 200, result.text
    topics = result.json()["topics"]
    first = doc["segments"][0]["id"]
    ids = [t["id"] for t in topics if t["source_ids"] == [first]]
    assert ids and len(ids) < len(topics)
    assert client.put(path,json={"included_ids":ids[:1]},**owner).status_code == 200
    config = dict(title="Science",count=count,marks=count*2,minutes=10,difficulty="Easy",
                  mcq=50,theory=50,document_ids=[doc["id"]])
    draft = client.post("/api/v1/quizzes",json=config,**owner).json()
    return "/api/v1/quizzes/"+draft["id"], draft, ids[0]


def test_filters(client, owner, monkeypatch):
    calls = []
    def ask(*args, **kwargs):
        if kwargs.get("analysis"):
            return {"topics":[{"title":title,"source_ids":[key]} for title,key in
                              zip(["Speed","Photosynthesis"],args[2])]}
        calls.append(args[2])
        return fake(*args)
    monkeypatch.setattr(ai,"provider",ask)
    url,draft,first = prepare(client,owner,1)
    ids = [t["id"] for t in draft["topics"]]
    for selection in ([], ids, [str(uuid4())], [first,first]):
        result = client.post(url+"/generate",json=dict(operation(1),topic_ids=selection),**owner)
        assert result.status_code == 422 and result.json()["issues"]
    assert not calls
    generated = client.post(url+"/generate",json=operation(1),**owner).json()
    assert generated["selected_topic_ids"] == [first]
    assert generated["questions"][0]["topic"] == "Speed"
    assert "Photosynthesis" not in str(calls)
    url,draft,_ = prepare(client,owner,1)
    selection = [draft["topics"][1]["id"]]
    result = client.post(url+"/generate",json=dict(operation(1),topic_ids=selection),**owner).json()
    assert result["questions"][0]["topic"] == "Photosynthesis"
    assert "Speed" not in str(calls[-1])
