import logging
from hashlib import sha256
from uuid import uuid4

from sqlalchemy import text
from app.main import limits

path = "/api/v1/teacher-workspaces"


def create(client):
    response = client.post(path)
    assert response.status_code == 201
    assert response.headers["cache-control"] == "no-store"
    body = response.json()
    assert set(body) == {"id", "created_at", "management_token"}
    return f"{path}/{body['id']}", body["management_token"]


def auth(token):
    return {"Authorization": f"Bearer {token}"}


def test_isolation(client):
    first, a = create(client)
    second, b = create(client)
    for url, own, foreign in [(first, a, b), (second, b, a)]:
        result = client.get(url, headers=auth(own))
        assert result.status_code == 200
        assert set(result.json()) == {"id", "created_at"}
        assert result.json()["id"] == url.split("/")[-1]
        denied = client.get(url, headers=auth(foreign))
        assert denied.status_code == 403
        assert denied.json() == {"error": {"code": "workspace_denied"}}
    assert client.get(f"{path}/{uuid4()}", headers=auth(a)).status_code == 403


def test_unauthorized(client):
    url, _ = create(client)
    for headers in [{}, auth("bad"), {"Authorization": "Basic invalid"}]:
        response = client.get(url, headers=headers)
        assert response.status_code == 401
        assert response.headers["www-authenticate"] == "Bearer"
    assert client.get(url, headers=auth("a" * 43)).status_code == 403


def test_hash_and_logs(client, migrated, caplog, capsys):
    caplog.set_level(logging.INFO)
    url, token = create(client)
    assert client.get(url, headers=auth(token)).status_code == 200
    with migrated.connect() as db:
        row = db.execute(text("SELECT * FROM teacher_workspaces WHERE id=:id"),
                         {"id": url.split("/")[-1]}).one()
    assert row.token_hash == sha256(token.encode()).hexdigest()
    captured = capsys.readouterr()
    leaked = token in (str(row) + caplog.text + captured.out + captured.err)
    assert not leaked


def test_limits(client, monkeypatch):
    assert client.post(path, content=b"x" * (limits.max_bytes + 1)).status_code == 413
    assert client.post(path, json={"id": "fake"}).status_code == 422
    assert client.get(path + "/bad").json() == {"error": {"code": "invalid_request"}}
    monkeypatch.setattr("app.limits.monotonic", lambda: 0)
    monkeypatch.setattr(limits, "create", 1)
    monkeypatch.setattr(limits, "read", 1)
    url, token = create(client)
    assert client.post(path).status_code == 429
    assert client.get(url, headers=auth(token)).status_code == 200
    assert client.get(url, headers=auth(token)).status_code == 429
    assert client.get("/health").status_code == 200
