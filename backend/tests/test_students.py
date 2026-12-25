from uuid import uuid4
import pytest
import httpx
from fastapi import HTTPException
from pydantic import ValidationError
from app import students, rooms
from app.database import database_url


def test_room_code_rejects_forged_identity():
    assert rooms.RoomCode(code="ABCD2345").code == "ABCD2345"
    with pytest.raises(ValidationError):
        rooms.RoomCode(code="ABCD2345", name="Someone", roll="test")


def test_session(monkeypatch):
    uid = uuid4()
    monkeypatch.setenv("SUPABASE_URL", "https://demo.supabase.co")
    monkeypatch.setitem(students.public, "SUPABASE_PUBLISHABLE_KEY", "test")
    payload = {"id": str(uid), "user_metadata": {}}
    def get(url, **kwargs):
        assert kwargs["headers"]["Authorization"] == "Bearer test"
        return httpx.Response(200, json=payload, request=httpx.Request("GET", url))
    monkeypatch.setattr(httpx, "get", get)
    for auth, status in [(None, 401), ("Bearer test", 403)]:
        with pytest.raises(HTTPException) as error:
            students.identity(auth)
        assert error.value.status_code == status
    payload["email_confirmed_at"] = "2026-12-24"
    assert students.identity("Bearer test") == (uid, {})


def test_local_database_isolation(monkeypatch):
    monkeypatch.setenv("QUIZGUARD_DB", "supabase")
    assert database_url("quizguard_test").host == "127.0.0.1"
