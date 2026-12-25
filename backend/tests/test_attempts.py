import random
import time
from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

import pytest
from sqlalchemy import text
from sqlalchemy.orm import Session

from app import attempts
from test_rooms import room, setup, rooms, join

url = "/api/v1/participant/attempt"


@pytest.fixture
def active(client, room, migrated, monkeypatch):
    _, body, teacher = room
    data = client.post(rooms, json=dict(**body, shuffle_questions=True, shuffle_options=True),
                       **teacher).json()
    users = [dict(headers={"Authorization": "Bearer " + join(client, data["code"], roll)
                  .json()["participant_token"]}) for roll in ("1", "2")]
    assert client.post(url, **users[0]).status_code == 409
    monkeypatch.setattr(attempts, "rng", random.Random(42))
    path = rooms + "/" + data["room_id"]
    assert client.post(path + "/start", **teacher).status_code == 200
    return users, path, teacher


def test_paper(client, active, migrated):
    (a, b), _, teacher = active
    assert client.post(url, **teacher).status_code == 401
    first = client.post(url, **a).json()
    assert client.get(url, **b).status_code == 409
    second = client.post(url, **b).json()
    assert first["attempt_id"] != second["attempt_id"]
    qs = first["questions"]
    assert qs == client.get(url + "/questions", **a).json()["questions"]
    assert [q["id"] for q in qs] != [q["id"] for q in second["questions"]]
    assert all(set(q) == {"id","stem","marks","kind","options"} for q in qs)
    mcqs = [q for q in qs if q["options"]]
    assert any(q["options"] != next(x["options"] for x in second["questions"]
               if x["id"] == q["id"]) for q in mcqs)
    for q in qs:
        path = url + "/answers/" + q["id"]
        body = dict(revision=0, review=True)
        if q["options"]:
            assert all(set(o) == {"label","id"} for o in q["options"])
            with migrated.connect() as conn:
                correct = conn.scalar(text("SELECT id FROM question_options WHERE question_id=:q AND is_correct"),
                                      dict(q=q["id"]))
            body["option_id"] = next(o["id"] for o in q["options"] if o["id"] == str(correct))
        else:
            body["answer_text"] = "Gravity"
        assert client.put(path, json=body, **a).json()["revision"] == 1
        assert client.put(path, json=body, **a).status_code == 409
    assert client.get(url, **b).json()["answers"] == []
    restored = client.post(url, **a).json()
    assert len(restored["answers"]) == len(qs)
    assert all(x["review"] for x in restored["answers"])
    with migrated.connect() as conn:
        assert conn.scalar(text("""SELECT count(*) FROM student_answers a JOIN question_options o
            ON o.id=a.option_id WHERE a.attempt_id=:id AND o.is_correct"""),
            dict(id=first["attempt_id"])) == 2
    for key in (mcqs[0]["id"], str(uuid4())):
        assert client.put(url+"/answers/"+key, json=dict(revision=1,
            option_id=mcqs[1]["options"][0]["id"]), **a).status_code == 422


@pytest.mark.parametrize("mode", ["manual", "end", "timeout", "request"])
def test_finish(client, active, migrated, mode):
    (a, b), path, teacher = active
    paper = client.post(url, **a).json()
    q = next(x for x in paper["questions"] if not x["options"])
    def save():
        return client.put(url+"/answers/"+q["id"], json=dict(revision=0,answer_text="ok"), **a)
    def submit():
        return client.post(url+"/submit", **a).json()
    if mode == "manual":
        with ThreadPoolExecutor(2) as pool:
            race = pool.submit(save)
            receipt = submit()
            assert race.result().status_code in (200,409)
        assert receipt["submit_reason"] == "MANUAL"
    elif mode == "end":
        assert client.post(path+"/end", **teacher).status_code == 200
    else:
        with migrated.begin() as conn:
            conn.execute(text("UPDATE quiz_rooms SET deadline_at=now() WHERE id=:r"),
                         dict(r=path.split("/")[-1]))
        if mode == "timeout":
            with Session(migrated) as db:
                # No participant requests or direct calls to the reconciliation service.
                until = time.monotonic() + 12
                while time.monotonic() < until:
                    if db.scalar(text("SELECT submitted_at FROM attempts WHERE id=:a"),
                                 dict(a=paper["attempt_id"])):
                        break
                    time.sleep(0.2)
                assert db.scalar(text("SELECT status FROM attempts WHERE id=:a"),
                                 dict(a=paper["attempt_id"])) == "SUBMITTED"
        assert save().status_code == 409
    if mode != "manual":
        assert client.post(url, **b).status_code == 409
        receipt = client.get(url, **a).json()
        assert receipt["submit_reason"] == ("TEACHER_ENDED" if mode == "end" else "TIME_EXPIRED")
    assert save().status_code == 409
    assert receipt["submitted_at"] == submit()["submitted_at"]
    assert "questions" not in receipt
