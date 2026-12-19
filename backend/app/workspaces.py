import hashlib
import re
import secrets
from datetime import datetime
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Response
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from .database import Workspace, session

router = APIRouter(prefix="/api/v1/teacher-workspaces")
Database = Annotated[Session, Depends(session)]
bearer = HTTPBearer(auto_error=False)


class WorkspaceView(BaseModel):
    id: UUID
    created_at: datetime


class CreatedWorkspace(WorkspaceView):
    management_token: str = Field(repr=False)


def digest(token: str) -> str:
    return hashlib.sha256(token.encode("ascii")).hexdigest()


def owned_workspace(
    workspace_id: UUID, db: Database,
    authorization: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer)],
) -> Workspace:
    token = authorization.credentials if authorization else ""
    if not re.fullmatch(r"[A-Za-z0-9_-]{43}", token):
        raise HTTPException(401, "invalid_credential", headers={"WWW-Authenticate": "Bearer"})
    workspace = db.get(Workspace, workspace_id)
    if workspace is None or not secrets.compare_digest(workspace.token_hash, digest(token)):
        raise HTTPException(403, "workspace_denied")
    return workspace


@router.post("", status_code=201)
def create_workspace(db: Database, response: Response) -> CreatedWorkspace:
    token = secrets.token_urlsafe(32)
    workspace = Workspace(token_hash=digest(token))
    db.add(workspace)
    db.commit()
    response.headers["Cache-Control"] = "no-store"
    return CreatedWorkspace(id=workspace.id, created_at=workspace.created_at,
                            management_token=token)


@router.get("/{workspace_id}")
def read_workspace(workspace: Annotated[Workspace, Depends(owned_workspace)]) -> WorkspaceView:
    return WorkspaceView(id=workspace.id, created_at=workspace.created_at)
