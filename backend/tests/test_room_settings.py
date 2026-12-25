from sqlalchemy import text

from test_rooms import room, setup, rooms, join
from test_attempts import url


def test_settings(client, room, migrated):
    _, body, teacher = room
    for bad in ({"participant_limit": 0}, {"participant_limit": 201},
                {"participant_limit": True}, {"allow_late_join": "false"}):
        assert client.post(rooms, json={**body, **bad}, **teacher).status_code == 422
    settings = dict(allow_late_join=True, participant_limit=1, shuffle_questions=True,
                    shuffle_options=True, integrity_mode="Strict", grace_seconds=120)
    created = client.post(rooms, json={**body, **settings}, **teacher).json()
    path = rooms + "/" + created["room_id"]
    old = join(client, created["code"], "10").json()
    remove = path + "/remove/" + old["participant_id"]
    assert client.post(remove, **teacher).json()["roster"] == []
    token = {"Authorization":"Bearer "+old["participant_token"]}
    assert client.get("/api/v1/participant/room-state", headers=token).status_code == 401
    start = client.post(path+"/start", **teacher).json()
    assert all(start[k] == v for k,v in settings.items())
    assert client.patch(path, json={"participant_limit":5}, **teacher).status_code in (404,405)
    assert client.post(url, headers=token).status_code == 401
    late = join(client, created["code"], "10").json()
    assert late["deadline_at"] == start["deadline_at"] and late["server_time"] > start["start_at"]
    assert client.post(path+"/remove/"+late["participant_id"], **teacher).status_code == 409
    assert join(client, created["code"], "20").json()["error"]["code"] == "room_full"
    user = dict(headers={"Authorization":"Bearer "+late["participant_token"]})
    assert client.post(url, **user).json()["deadline_at"] == start["deadline_at"]
    state = client.get(path+"/teacher-state", **teacher).json()
    assert all(state[k] == v for k,v in settings.items())
    row = state["roster"][0]
    assert row["attempt_status"] == "IN_PROGRESS" and "answers" not in row
    with migrated.begin() as db:
        db.execute(text("UPDATE quiz_rooms SET deadline_at=clock_timestamp() WHERE id=:id"),
                   dict(id=created["room_id"]))
    assert join(client, created["code"], "30").status_code == 404
    assert client.get(path+"/teacher-state", **teacher).json()["roster"][0]["submit_reason"] == "TIME_EXPIRED"
