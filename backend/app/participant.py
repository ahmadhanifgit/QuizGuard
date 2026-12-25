import re
from typing import Annotated

from fastapi import Depends, HTTPException
from fastapi.security import HTTPAuthorizationCredentials

from .quizzes import run
from .workspaces import Database, bearer, digest


def participant(db: Database, authorization: Annotated[
        HTTPAuthorizationCredentials | None, Depends(bearer)]):
    token = authorization.credentials if authorization else ""
    if not re.fullmatch(r"[A-Za-z0-9_-]{43}", token):
        raise HTTPException(401, "invalid_credential")
    row = run(db, """SELECT p.id, p.room_id, r.workspace_id FROM participants p
        JOIN quiz_rooms r ON r.id=p.room_id WHERE token_hash=:h""", h=digest(token)).first()
    if not row:
        raise HTTPException(401, "invalid_credential")
    return row
