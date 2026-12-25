import os
import re
from pathlib import Path
from uuid import UUID

import httpx
from dotenv import dotenv_values
from fastapi import HTTPException
from sqlalchemy import text

public = dotenv_values(Path(__file__).resolve().parents[2] / ".env")


def identity(authorization):
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(401, "student_login_required")
    url = os.getenv("SUPABASE_URL", "").rstrip("/")
    key = public.get("SUPABASE_PUBLISHABLE_KEY")
    if not key or not re.fullmatch(r"https://[a-z0-9]+\.supabase\.co", url):
        raise HTTPException(503, "auth_configuration")
    try:
        response = httpx.get(url + "/auth/v1/user", timeout=8,
                             headers={"apikey": key, "Authorization": authorization})
        if response.status_code in (401, 403):
            raise HTTPException(401, "student_login_required")
        response.raise_for_status()
        data = response.json()
        if not data.get("email_confirmed_at") or data.get("is_anonymous"):
            raise HTTPException(403, "confirm_email")
        return UUID(data["id"]), data.get("user_metadata") or {}
    except (httpx.HTTPError, ValueError, KeyError, UnicodeError):
        raise HTTPException(503, "auth_unavailable") from None


def student_profile(db, authorization):
    uid, meta = identity(authorization)
    query = text("SELECT id, display_name, roll FROM student_profiles WHERE id=:id")
    existing = db.execute(query, {"id": uid}).first()
    if existing:
        return existing
    fields = {"id": uid}
    for key, limit in (("full_name", 100), ("registration_number", 50)):
        value = meta.get(key)
        if not isinstance(value, str) or not value.strip() or not value.isprintable() or len(value) > limit:
            raise HTTPException(403, "student_profile_required")
        fields[key] = " ".join(value.split())
    db.execute(text("""INSERT INTO student_profiles(id, display_name, roll)
        VALUES (:id,:full_name,:registration_number) ON CONFLICT(id) DO NOTHING"""), fields)
    return db.execute(query, {"id": uid}).one()
