from concurrent.futures import ThreadPoolExecutor
from threading import Barrier

import pytest
from sqlalchemy import text

from app import assessment
from app.workspaces import digest
from test_quiz import auth, fake, setup, start

rooms = "/api/v1/rooms"


@pytest.fixture
def room(client, setup, monkeypatch):
    teacher, _, url = setup
    monkeypatch.setattr(assessment, "provider", fake)
    assert start(client, setup).status_code == 200
    assert client.post(rooms, json={"assessment_id": url.split("/")[-1]}, **teacher).status_code == 404
    frozen = client.post(url + "/finalize", json={"version": 2}, **teacher).json()
    body = {"assessment_id": frozen["assessment_id"]}
    assert client.post(rooms, json=body, **auth(client)).status_code == 404
    response = client.post(rooms, json=body, **teacher)
    assert response.status_code == 201
    data = response.json()
    assert data["state"] == "WAITING" and data["participant_limit"] == 40
    assert data["title"] == "Physics" and data["minutes"] == 10
    return data, body, teacher


def join(client, code, roll):
    return client.post(rooms + "/join", json=dict(code=code, name="Test Student", roll=roll))


def test_join(client, room, migrated):
    data, body, teacher = room
    code = data["code"]
    assert join(client, "AAAAAAAA" if code != "AAAAAAAA" else "BBBBBBBB", "1").status_code == 404
    assert join(client, code, "  ").status_code == 422
    first = join(client, code.lower(), " Ab 12 ")
    assert first.status_code == 201 and first.headers["cache-control"] == "no-store"
    assert set(first.json()) == (set(data) - {"code"}) | {"participant_token", "participant_id"}
    token = first.json()["participant_token"]
    assert join(client, code, "aB12").json()["error"]["code"] == "duplicate_roll"
    second = join(client, code, "13")
    assert second.status_code == 201 and second.json()["participant_token"] != token
    with migrated.connect() as conn:
        assert conn.scalar(text("SELECT count(*) FROM participants WHERE token_hash=:h"),
                           {"h": digest(token)}) == 1
    for secret in (token, code):
        assert client.post(rooms, params=teacher["params"], json=body,
                           headers={"Authorization": "Bearer " + secret}).status_code in (401, 403)


@pytest.mark.parametrize("change", ["status='ACTIVE'", "status='CLOSED'", "expires_at=now()"])
def test_unavailable(client, room, migrated, change):
    with migrated.begin() as conn:
        conn.execute(text(f"UPDATE quiz_rooms SET {change} WHERE code=:code"), {"code": room[0]["code"]})
    assert join(client, room[0]["code"], "1").status_code == 404


def test_last_seat(client, room, migrated):
    code = room[0]["code"]
    with migrated.begin() as conn:
        conn.execute(text("UPDATE quiz_rooms SET participant_limit=1 WHERE code=:c"), {"c": code})
    barrier = Barrier(2)

    def reserve(roll):
        barrier.wait(timeout=5)
        return join(client, code, roll).status_code

    with ThreadPoolExecutor(2) as pool:
        assert sorted(pool.map(reserve, ["1", "2"])) == [201, 409]
    assert join(client, code, "3").json()["error"]["code"] == "room_full"


def test_guess_limit(client, monkeypatch):
    monkeypatch.setattr('app.limits.monotonic', lambda: 100)
    for _ in range(120):
        assert join(client, "AAAAAAAI", "1").status_code == 404
    assert join(client, "AAAAAAAI", "1").status_code == 429


def test_lobby(client, room, migrated):
    from datetime import datetime, timedelta

    data, _, teacher = room
    path = rooms + "/" + data["room_id"]
    state = path + "/teacher-state"
    poll = "/api/v1/participant/room-state"
    students = [{"Authorization": "Bearer " + join(client, data["code"], roll).json()["participant_token"]}
                for roll in ("1", "2")]
    for headers in students:
        response = client.get(poll, headers=headers)
        assert response.headers["cache-control"] == "no-store"
        assert response.json()["state"] == "WAITING"
        assert not {"roster", "instructions", "questions", "code"} & response.json().keys()
        assert client.post(path + "/start", params=teacher["params"], headers=headers).status_code == 403
    assert client.get(poll, headers=teacher["headers"]).status_code == 401
    assert client.get(poll).status_code == 401
    foreign = auth(client)
    assert client.get(state, **foreign).status_code == 404
    assert client.post(path + "/end", **foreign).status_code == 404
    assert client.post(path + "/end", **teacher).status_code == 409
    with migrated.begin() as conn:
        conn.execute(text("UPDATE participants SET last_seen_at=now()-interval '1 minute' WHERE room_id=:id"),
                     {"id": data["room_id"]})
    assert client.get(state, **teacher).json()["roster"][0]["status"] == "DISCONNECTED"
    client.get(poll, headers=students[0])
    roster = client.get(state, **teacher).json()["roster"]
    assert [p["roll"] for p in roster] == ["1", "2"]
    assert [p["status"] for p in roster] == ["JOINED", "DISCONNECTED"]

    with ThreadPoolExecutor(2) as pool:
        results = list(pool.map(lambda _: client.post(path + "/start", **teacher).json(), range(2)))
    first = results[0]
    assert datetime.fromisoformat(first["deadline_at"]) - datetime.fromisoformat(first["start_at"]) == timedelta(minutes=10)
    for response in results + [client.get(poll, headers=h).json() for h in students]:
        assert response["state"] == "ACTIVE"
        assert response["start_at"] == first["start_at"]
        assert response["deadline_at"] == first["deadline_at"]
    active = client.get(poll, headers=students[0]).json()
    assert "instructions" in active and "roster" not in active and "questions" not in active
    assert join(client, data["code"], "3").status_code == 404
    closed = client.post(path + "/end", **teacher).json()
    assert closed["closed_at"] == client.post(path + "/end", **teacher).json()["closed_at"]
    assert client.post(path + "/start", **teacher).status_code == 409
    assert join(client, data["code"], "3").status_code == 404
    for headers in students:
        assert client.get(poll, headers=headers).json()["state"] == "CLOSED"


def test_deadline(client, room, migrated):
    data, _, teacher = room
    path = rooms + "/" + data["room_id"]
    token = join(client, data["code"], "1").json()["participant_token"]
    client.post(path + "/start", **teacher)
    with migrated.begin() as conn:
        conn.execute(text("""UPDATE quiz_rooms SET start_at=now()-interval '11 minutes',
            deadline_at=now()-interval '1 minute' WHERE id=:id"""), {"id": data["room_id"]})
    result = client.get("/api/v1/participant/room-state", headers={"Authorization":"Bearer "+token}).json()
    assert result["state"] == "CLOSED" and result["closed_at"] == result["deadline_at"]
    assert "instructions" not in result
    assert client.get(path + "/teacher-state", **teacher).json()["state"] == "CLOSED"
