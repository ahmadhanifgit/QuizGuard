from typing import Literal
import secrets
import unicodedata
from uuid import UUID, uuid4

from fastapi import APIRouter, Header
from .database import CLOUD
from .students import student_profile
from pydantic import BaseModel, ConfigDict, Field, field_validator

from .lectures import Owner
from .limits import error
from .quizzes import run
from .workspaces import Database, digest

router = APIRouter(prefix="/api/v1/rooms")
ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"


class CreateRoom(BaseModel):
    model_config = ConfigDict(extra="forbid")
    assessment_id: UUID
    participant_limit: int = Field(40, strict=True, ge=1, le=200)
    allow_late_join: bool = Field(False, strict=True)
    shuffle_questions: bool = False
    shuffle_options: bool = False
    integrity_mode: Literal["Relaxed", "Standard", "Strict"] = "Standard"
    grace_seconds: int | None = Field(None, strict=True, ge=60, le=3600)


class RoomCode(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    code: str = Field(pattern=r"^[A-Za-z2-9]{8}$")


class JoinRoom(RoomCode):
    name: str = Field(min_length=1, max_length=100)
    roll: str = Field(min_length=1, max_length=50)

    @field_validator("name", "roll")
    @classmethod
    def clean(cls, value):
        if not value.isprintable():
            raise ValueError("Invalid identity")
        return " ".join(value.split())


def metadata(room, config):
    return dict(room_id=room.id, state=room.status, title=config["title"],
                minutes=config["minutes"], participant_limit=room.participant_limit,
                expires_at=room.expires_at, integrity_mode=room.integrity_mode,
                grace_seconds=room.grace_seconds, allow_late_join=room.allow_late_join,
                shuffle_questions=room.shuffle_questions, shuffle_options=room.shuffle_options)


@router.post("", status_code=201)
def create_room(body: CreateRoom, owner: Owner, db: Database):
    config = run(db, """SELECT config FROM quizzes WHERE assessment_id=:a
        AND workspace_id=:w AND status='FINALIZED'""",
        a=body.assessment_id, w=owner.id).scalar()
    if not config:
        return error(404, "assessment_unavailable")
    for _ in range(5):
        code = "".join(secrets.choice(ALPHABET) for _ in range(8))
        room = run(db, """INSERT INTO quiz_rooms(id, assessment_id, workspace_id, code,
            shuffle_questions, shuffle_options, integrity_mode, grace_seconds,
            participant_limit, allow_late_join)
            VALUES (:id,:a,:w,:code,:sq,:so,:mode,:grace,:cap,:late) ON CONFLICT(code) DO NOTHING RETURNING *""",
            cap=body.participant_limit, late=body.allow_late_join,
            mode=body.integrity_mode, grace=body.grace_seconds,
            sq=body.shuffle_questions, so=body.shuffle_options,
            id=uuid4(), a=body.assessment_id, w=owner.id, code=code).first()
        if room:
            db.commit()
            return dict(metadata(room, config), code=code)
    return error(503, "code_unavailable")


@router.post("/join", status_code=201)
def join_room(body: RoomCode if CLOUD else JoinRoom, db: Database,
              authorization: str | None = Header(None)):
    student_id = None
    if CLOUD:
        profile = student_profile(db, authorization)
        student_id = profile.id
        body = JoinRoom(code=body.code, name=profile.display_name, roll=profile.roll)
    # Serialize reservations per room. Count in a new statement after the lock
    # so READ COMMITTED sees the previous reservation even when we had to wait.
    room = run(db, """SELECT r.*, q.config FROM quiz_rooms r
        JOIN quizzes q USING(assessment_id) WHERE r.code=:code FOR UPDATE OF r""",
        code=body.code.upper()).first()
    if not room or room.status == "CLOSED":
        return error(404, "room_unavailable")
    cutoff = room.expires_at if room.status == "WAITING" else room.deadline_at
    if (room.status == "ACTIVE" and not room.allow_late_join) or not cutoff or run(
        db, "SELECT clock_timestamp() >= :cutoff", cutoff=cutoff
    ).scalar():
        return error(404, "room_unavailable")
    roll = "".join(unicodedata.normalize("NFKC", body.roll).casefold().split())
    seats = run(db, """SELECT count(*) AS used, bool_or(normalized_roll=:roll OR student_id=:student) AS duplicate
        FROM participants WHERE room_id=:room""", room=room.id, roll=roll, student=student_id).one()
    if seats.used >= room.participant_limit:
        return error(409, "room_full")
    if seats.duplicate:
        return error(409, "duplicate_roll")
    token = secrets.token_urlsafe(32)
    participant = uuid4()
    inserted = run(db, """INSERT INTO participants
        (id,room_id,display_name,roll,normalized_roll,token_hash,student_id)
        SELECT :id,:room,:name,:raw,:roll,:digest,:student WHERE clock_timestamp()<:cutoff
        RETURNING id""", student=student_id, cutoff=cutoff,
        id=participant, room=room.id, name=body.name, raw=body.roll,
        roll=roll, digest=digest(token)).first()
    if not inserted:
        return error(404, "room_unavailable")
    data = metadata(room, room.config)
    if room.status == "ACTIVE":
        data.update(start_at=room.start_at, deadline_at=room.deadline_at,
                    server_time=run(db,"SELECT clock_timestamp()").scalar_one(),
                    instructions=room.config.get("instructions", ""), marks=room.config["marks"])
    db.commit()
    return dict(data, participant_id=participant, participant_token=token)


if CLOUD:
    @router.get("/student-profile")
    def my_profile(db: Database, authorization: str | None = Header(None)):
        profile = student_profile(db, authorization)
        db.commit()
        return {"id": str(profile.id), "name": profile.display_name, "roll": profile.roll}
