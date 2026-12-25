import time
from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

import pytest
from sqlalchemy import text

from test_rooms import room, setup, join, rooms

url = "/api/v1/participant/attempt"


def begin(client, room, **policy):
    _, body, teacher = room
    data = client.post(rooms, json={**body, **policy}, **teacher).json()
    path = rooms + "/" + data["room_id"]
    user = dict(headers={"Authorization": "Bearer " +
                         join(client, data["code"], "1").json()["participant_token"]})
    state = client.post(path + "/start", **teacher).json()
    paper = client.post(url, **user).json()
    assert state["integrity_mode"] == paper["integrity_mode"] == policy.get("integrity_mode", "Standard")
    return user, paper["attempt_id"], lambda: client.get(path + "/teacher-state", **teacher).json()["roster"][0]


def signal(client, user, aid, eid=None):
    return client.post(url + "/violations", json=dict(kind="BACKGROUND", attempt_id=aid,
                       event_id=str(eid or uuid4())), **user)


@pytest.mark.parametrize("mode,n", [("Relaxed", 4), ("Standard", 3), ("Strict", 1)])
def test_policy(client, room, mode, n):
    user, aid, roster = begin(client, room, integrity_mode=mode)
    assert signal(client, user, str(uuid4())).status_code == 409
    for i in range(1, n + 1):
        eid = uuid4()
        for _ in range(2):
            data = signal(client, user, aid, eid).json()
            assert data["incident_count"] == i
            assert (data["submit_reason"] == "SECURITY_POLICY") == (mode != "Relaxed" and i == n)
    receipt = client.post(url + "/submit", **user).json()
    again = signal(client, user, aid).json()
    assert again["submitted_at"] == receipt["submitted_at"] and again["incident_count"] == n
    row = roster()
    assert row["submit_reason"] == receipt["submit_reason"]
    assert [e["decision"] for e in row["incidents"]] == (
        ["RECORDED"]*4 if mode == "Relaxed" else ["WARNING"]*(n-1)+["SUBMITTED"])
    assert all(e["recorded_at"] and e["kind"] == "BACKGROUND" for e in row["incidents"])


def test_race(client, room):
    user, aid, roster = begin(client, room, integrity_mode="Strict")
    with ThreadPoolExecutor(2) as pool:
        pending = pool.submit(signal, client, user, aid)
        receipt = client.post(url+"/submit", **user).json()
        assert pending.result().json()["submitted_at"] == receipt["submitted_at"]
    assert len(roster()["incidents"]) == int(receipt["submit_reason"] == "SECURITY_POLICY")


@pytest.mark.parametrize("grace", [None, 60])
def test_disconnect(client, room, migrated, grace):
    user, aid, roster = begin(client, room, grace_seconds=grace)
    def absent(seconds):
        with migrated.begin() as conn:
            conn.execute(text("""UPDATE participants SET last_seen_at=clock_timestamp()
                - make_interval(secs=>:s) WHERE id=(SELECT participant_id FROM attempts WHERE id=:a)"""),
                dict(a=aid, s=seconds))
    absent(35)
    assert roster()["status"] == "DISCONNECTED"
    beat = client.post(url+"/heartbeat", **user).json()
    assert beat["status"] == "IN_PROGRESS" and "questions" not in beat
    assert roster()["status"] == "JOINED"
    absent(65)
    data = client.post(url, **user).json()
    assert data["attempt_id"] == aid and not data["incident_count"]
    assert data["submit_reason"] == ("CONNECTION_POLICY" if grace else None)
    assert not roster()["incidents"]


def test_worker_finalizes_absent_without_request(client, room, migrated):
    user, aid, _ = begin(client, room, grace_seconds=60)
    paper = client.get(url, **user).json()
    question = next(q for q in paper["questions"] if not q["options"])
    assert client.put(url + "/answers/" + question["id"], **user,
                      json=dict(revision=0, answer_text="saved")).status_code == 200
    with migrated.begin() as db:
        db.execute(text("""UPDATE participants SET last_seen_at=clock_timestamp()-interval '70 seconds'
            WHERE id=(SELECT participant_id FROM attempts WHERE id=:id)"""), dict(id=aid))
    until = time.monotonic() + 15
    while time.monotonic() < until:
        with migrated.connect() as db:
            row = db.execute(text("""SELECT submit_reason, answer_text FROM attempts a
                JOIN student_answers s ON a.id=s.attempt_id WHERE a.id=:id"""), dict(id=aid)).one()
        if row.submit_reason:
            break
        time.sleep(0.25)
    assert tuple(row) == ("CONNECTION_POLICY", "saved")
    assert client.post(url + "/heartbeat", **user).json()["submit_reason"] == "CONNECTION_POLICY"


def test_invalid_policy(client, room):
    _, body, teacher = room
    for bad in ({"grace_seconds": 59}, {"grace_seconds": True}, {"integrity_mode": "unknown"}):
        assert client.post(rooms, json={**body, **bad}, **teacher).status_code == 422
