import asyncio
import json
import logging
from contextlib import asynccontextmanager
from random import SystemRandom
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy.exc import SQLAlchemyError
from starlette.concurrency import run_in_threadpool

from .database import session
from .limits import error
from .participant import participant
from .quizzes import run
from .workspaces import Database

router = APIRouter(prefix="/api/v1/participant/attempt")
rng = SystemRandom()


class Answer(BaseModel):
    model_config = ConfigDict(extra="forbid")
    revision: int = Field(strict=True, ge=0, lt=2147483647)
    option_id: UUID | None = None
    answer_text: str | None = Field(default=None, max_length=5000, pattern=r"^[^\x00]*$")
    review: bool = False


def finalize_attempt(db, room_id, reason, at, participant=None):
    # Caller holds the room lock. A repeated transition leaves the receipt intact.
    run(db, """UPDATE attempts SET status='SUBMITTED', submitted_at=:at,
        submit_reason=:reason WHERE room_id=:room AND status='IN_PROGRESS'
        AND participant_id=coalesce(:participant,participant_id)""",
        at=at, reason=reason, room=room_id, participant=participant)


def expire(db, room_id, deadline):
    run(db, """UPDATE quiz_rooms SET status='CLOSED', closed_at=:deadline
        WHERE id=:room""", room=room_id, deadline=deadline)
    finalize_attempt(db, room_id, "TIME_EXPIRED", deadline)


def enforce_absence(db, room, now):
    # Resolve the earliest cutoff before accepting a late reconnect or teacher end.
    if room.status != "ACTIVE" or room.grace_seconds is None:
        return
    rows = run(db, """SELECT p.id, p.last_seen_at + make_interval(secs=>:seconds) AS cutoff
        FROM participants p JOIN attempts a ON a.participant_id=p.id
        WHERE p.room_id=:r AND a.status='IN_PROGRESS'""",
        seconds=room.grace_seconds, r=room.id)
    for row in rows:
        if row.cutoff <= now and row.cutoff < room.deadline_at:
            finalize_attempt(db, room.id, "CONNECTION_POLICY", row.cutoff, row.id)


def reconcile(db):
    for room in run(db, """SELECT * FROM quiz_rooms WHERE status='ACTIVE'
            AND (deadline_at<=clock_timestamp() OR grace_seconds IS NOT NULL)
            FOR UPDATE SKIP LOCKED""").all():
        now = run(db, "SELECT clock_timestamp()").scalar_one()
        enforce_absence(db, room, now)
        if now >= room.deadline_at:
            expire(db, room.id, room.deadline_at)
    db.commit()


class Signal(BaseModel):
    model_config = ConfigDict(extra="forbid")
    attempt_id: UUID
    event_id: UUID
    kind: Literal["BACKGROUND"]


def record_signal(db, room, attempt, event, now):
    threshold = {"Relaxed": None, "Standard": 3, "Strict": 1}[room.integrity_mode]
    count = run(db, "SELECT count(*) FROM violations WHERE attempt_id=:a", a=attempt.id).scalar_one()
    decision = "RECORDED" if threshold is None else (
        "SUBMITTED" if count + 1 >= threshold else "WARNING")
    inserted = run(db, """INSERT INTO violations(attempt_id,event_id,kind,recorded_at,decision)
        VALUES(:attempt_id,:event_id,:kind,:now,:decision) ON CONFLICT DO NOTHING RETURNING event_id""",
        **event.model_dump(), now=now, decision=decision).first()
    if inserted and decision == "SUBMITTED":
        finalize_attempt(db, room.id, "SECURITY_POLICY", now, attempt.participant_id)


def sweep(app):
    try:
        for db in app.dependency_overrides.get(session, session)():
            reconcile(db)
    except SQLAlchemyError as exc:
        logging.warning("Deadline reconciliation failed (%s), retrying", type(exc).__name__)


@asynccontextmanager
async def lifespan(app):
    async def periodic():
        while True:
            await asyncio.sleep(5)
            await run_in_threadpool(sweep, app)

    await run_in_threadpool(sweep, app)
    async with asyncio.TaskGroup() as group:
        worker = group.create_task(periodic())
        try:
            yield
        finally:
            worker.cancel()


def paper(db, room):
    questions = []
    for row in run(db, """SELECT q.id,q.data,o.id AS oid,o.label FROM questions q
            LEFT JOIN question_options o ON o.question_id=q.id
            WHERE q.quiz_id=:quiz ORDER BY q.position,o.position""", quiz=room.quiz_id):
        if not questions or questions[-1]["id"] != str(row.id):
            questions.append(dict(id=str(row.id), options=[],
                                  **{k: row.data[k] for k in ("stem", "kind", "marks")}))
        if row.oid:
            questions[-1]["options"].append(dict(id=str(row.oid), label=row.label))
    if room.shuffle_questions:
        rng.shuffle(questions)
    if room.shuffle_options:
        for question in questions:
            rng.shuffle(question["options"])
    return questions


def handle(db, user, *, start=False, submit=False, question=None, answer=None, event=None, heartbeat=False):
    room = run(db, """SELECT r.*,q.id AS quiz_id FROM quiz_rooms r
        JOIN quizzes q USING(assessment_id) WHERE r.id=:id FOR UPDATE OF r""",
        id=user.room_id).one()
    if not run(db, "SELECT 1 FROM participants WHERE id=:p AND room_id=:r",
               p=user.id, r=room.id).scalar():
        return error(401, "invalid_credential")
    now = run(db, "SELECT clock_timestamp()").scalar_one()
    enforce_absence(db, room, now)
    expired = room.status == "ACTIVE" and now >= room.deadline_at
    if expired:
        expire(db, room.id, room.deadline_at)
    active = room.status == "ACTIVE" and not expired
    attempt = run(db, "SELECT * FROM attempts WHERE participant_id=:p", p=user.id).first()
    if event and (not attempt or event.attempt_id != attempt.id):
        db.commit()
        return error(409, "attempt_unavailable")
    if active and (not attempt or attempt.status == "IN_PROGRESS"):
        run(db, "UPDATE participants SET last_seen_at=:now WHERE id=:id", now=now, id=user.id)
    if not attempt and start and active:
        attempt = run(db, """INSERT INTO attempts(participant_id,room_id,start_at,deadline_at,questions)
            SELECT :p,:r,clock_timestamp(),:d,cast(:data AS jsonb)
            WHERE clock_timestamp()<:d RETURNING *""", p=user.id, r=room.id,
            d=room.deadline_at, data=json.dumps(paper(db, room))).first()
    if not attempt:
        db.commit()
        return error(409, "attempt_unavailable")
    if event and active and attempt.status == "IN_PROGRESS":
        record_signal(db, room, attempt, event, now)
        attempt = run(db, "SELECT * FROM attempts WHERE id=:id", id=attempt.id).one()
    if submit and active and attempt.status == "IN_PROGRESS":
        finalize_attempt(db, room.id, "MANUAL", now, user.id)
        attempt = run(db, "SELECT * FROM attempts WHERE id=:id", id=attempt.id).one()
    result = dict(attempt_id=attempt.id, status=attempt.status, server_time=now,
                  deadline_at=attempt.deadline_at, submitted_at=attempt.submitted_at,
                  submit_reason=attempt.submit_reason)
    if not answer:
        result.update(integrity_mode=room.integrity_mode, grace_seconds=room.grace_seconds,
                      incident_count=run(db, "SELECT count(*) FROM violations WHERE attempt_id=:a",
                                         a=attempt.id).scalar_one())
    if event or heartbeat or attempt.status == "SUBMITTED" or not active:
        db.commit()
        return error(409, "attempt_closed") if answer else result
    if answer:
        q = next((q for q in attempt.questions if q["id"] == str(question)), None)
        if not q or (q["options"] and answer.answer_text is not None) or (
                answer.option_id and str(answer.option_id) not in [o["id"] for o in q["options"]]):
            return error(422, "invalid_answer")
        previous = run(db, """SELECT revision FROM student_answers
            WHERE attempt_id=:a AND question_id=:q""", a=attempt.id, q=question).scalar()
        if (previous or 0) != answer.revision:
            return error(409, "stale_revision")
        saved = run(db, """INSERT INTO student_answers
            SELECT :a,:q,:option_id,:answer_text,:review,:revision+1,clock_timestamp()
            WHERE clock_timestamp()<:deadline
            ON CONFLICT(attempt_id,question_id) DO UPDATE SET option_id=excluded.option_id,
            answer_text=excluded.answer_text,review=excluded.review,
            revision=excluded.revision,saved_at=excluded.saved_at RETURNING revision,saved_at""",
            a=attempt.id, q=question, deadline=room.deadline_at, **answer.model_dump()).first()
        if not saved:
            expire(db, room.id, room.deadline_at)
            db.commit()
            return error(409, "attempt_closed")
        result = dict(saved._mapping)
    else:
        result["questions"] = attempt.questions
        result["answers"] = [dict(row) for row in run(db, """SELECT question_id,option_id,
            answer_text,review,revision,saved_at FROM student_answers WHERE attempt_id=:a""",
            a=attempt.id).mappings()]
    db.commit()
    return result



User = Annotated[object, Depends(participant)]


@router.post("")
def begin(db: Database, user: User):
    return handle(db, user, start=True)


@router.get("")
@router.get("/questions")
def restore(db: Database, user: User):
    return handle(db, user)


@router.put("/answers/{question_id}")
def save(question_id: UUID, answer: Answer, db: Database, user: User):
    return handle(db, user, question=question_id, answer=answer)


@router.post("/submit")
def submit(db: Database, user: User):
    return handle(db, user, submit=True)


@router.post("/violations")
def report(event: Signal, db: Database, user: User):
    return handle(db, user, event=event)


@router.post("/heartbeat")
def heartbeat(db: Database, user: User):
    return handle(db, user, heartbeat=True)
