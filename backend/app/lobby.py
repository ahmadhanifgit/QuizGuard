from datetime import timedelta
from uuid import UUID

from fastapi import APIRouter, Depends

from .attempts import enforce_absence, finalize_attempt
from .participant import participant
from .lectures import Owner
from .limits import error
from .quizzes import run
from .rooms import metadata
from .workspaces import Database

router = APIRouter(prefix="/api/v1")


def snapshot(db, room_id, *, workspace=None, participant=None, action=None):
    # Lock in the same order as join. Read the clock only after acquiring the lock.
    room = run(db, """SELECT r.*, q.config FROM quiz_rooms r
        JOIN quizzes q USING(assessment_id)
        WHERE r.id=:id AND r.workspace_id=:w FOR UPDATE OF r""",
        id=room_id, w=workspace).first()
    if not room:
        return error(404, "room_unavailable")
    # A removal may have committed between authentication and the room lock.
    if participant is not None and not run(db, """SELECT 1 FROM participants
            WHERE id=:p AND room_id=:r""", p=participant, r=room_id).scalar():
        return error(401, "invalid_credential")
    now = run(db, "SELECT clock_timestamp()").scalar_one()
    enforce_absence(db, room, now)
    state, start, deadline, closed = room.status, room.start_at, room.deadline_at, room.closed_at
    cutoff = room.expires_at if state == "WAITING" else deadline
    if state != "CLOSED" and cutoff and now >= cutoff:
        state, closed = "CLOSED", cutoff

    conflict = False
    if action == "start":
        if state == "WAITING":
            state, start = "ACTIVE", now
            deadline = start + timedelta(minutes=room.config["minutes"])
        elif state == "CLOSED":
            conflict = True
    elif action == "end" and state != "CLOSED":
        if state == "ACTIVE":
            state, closed = "CLOSED", now
        else:
            conflict = True
    if state != room.status:
        run(db, """UPDATE quiz_rooms SET status=:state, start_at=:start,
            deadline_at=:deadline, closed_at=:closed WHERE id=:id""",
            state=state, start=start, deadline=deadline, closed=closed, id=room_id)
        if state == "CLOSED" and room.status == "ACTIVE":
            finalize_attempt(db, room_id, "TIME_EXPIRED" if closed == deadline else "TEACHER_ENDED", closed)
    if conflict:
        db.commit()
        return error(409, "room_transition")

    result = metadata(room, room.config)
    result.update(state=state, start_at=start, deadline_at=deadline,
                  closed_at=closed, server_time=now)
    if participant is None:
        rows = run(db, """SELECT p.id AS participant_id, display_name AS name, roll,
            joined_at, last_seen_at, coalesce(a.status,'NOT_STARTED') AS attempt_status,
            a.submit_reason, a.submitted_at,
            (SELECT coalesce(json_agg(json_build_object('kind',kind,'recorded_at',recorded_at,
             'decision',decision) ORDER BY recorded_at),'[]') FROM violations v
             WHERE v.attempt_id=a.id) AS incidents
            FROM participants p LEFT JOIN attempts a ON a.participant_id=p.id
            WHERE p.room_id=:id ORDER BY joined_at, p.id""", id=room_id).mappings()
        result["code"] = room.code
        result["roster"] = [
            dict(row, status="SUBMITTED" if row.submit_reason else
                 "DISCONNECTED" if (closed or now) - row.last_seen_at >= timedelta(seconds=30)
                 else "JOINED") for row in rows
        ]
    else:
        if state != "CLOSED":
            run(db, """UPDATE participants SET last_seen_at=:now WHERE id=:id
                AND NOT EXISTS (SELECT 1 FROM attempts WHERE participant_id=:id)""",
                now=now, id=participant)
        if state == "ACTIVE":
            result.update(instructions=room.config.get("instructions", ""),
                          marks=room.config["marks"])
    db.commit()
    return result


@router.get("/rooms/{room_id}/teacher-state")
def teacher_state(room_id: UUID, owner: Owner, db: Database):
    return snapshot(db, room_id, workspace=owner.id)


@router.post("/rooms/{room_id}/start")
def start_room(room_id: UUID, owner: Owner, db: Database):
    return snapshot(db, room_id, workspace=owner.id, action="start")


@router.post("/rooms/{room_id}/end")
def end_room(room_id: UUID, owner: Owner, db: Database):
    return snapshot(db, room_id, workspace=owner.id, action="end")


@router.get("/participant/room-state")
def participant_state(db: Database, row=Depends(participant)):
    return snapshot(db, row.room_id, workspace=row.workspace_id, participant=row.id)


@router.post("/rooms/{room_id}/remove/{participant_id}")
def remove_participant(room_id: UUID, participant_id: UUID, owner: Owner, db: Database):
    room = run(db, """SELECT id FROM quiz_rooms WHERE id=:r AND workspace_id=:w
        AND status='WAITING' AND expires_at>clock_timestamp() FOR UPDATE""",
        r=room_id, w=owner.id).first()
    if not room:
        return error(409, "room_transition")
    run(db, "DELETE FROM participants WHERE room_id=:r AND id=:p", r=room_id, p=participant_id)
    return snapshot(db, room_id, workspace=owner.id)
