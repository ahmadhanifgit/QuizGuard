from uuid import UUID

from fastapi import APIRouter, HTTPException, Response
from pydantic import BaseModel, ConfigDict
from sqlalchemy import delete, select
from sqlalchemy.exc import IntegrityError

from . import lectures
from .database import LectureDocument, LectureSelection, Workspace
from .lectures import Owner, Summary
from .workspaces import Database

router = APIRouter(prefix="/api/v1/lectures")


class Selection(BaseModel):
    model_config = ConfigDict(extra="forbid")
    document_ids: list[UUID]


class Item(Summary):
    selectable: bool = False


class Library(Selection):
    limit: int
    items: list[Item]


def selectable(doc):
    return (doc.status == "READY" and not doc.error
            and any(s["text"].strip() for s in doc.segments))


def lock_workspace(db, owner):
    # Serialize selection changes and deletion even if no selection exists yet.
    db.execute(select(Workspace.id).where(Workspace.id == owner.id).with_for_update())


@router.get("/library")
def library(response: Response, db: Database, owner: Owner) -> Library:
    response.headers["Cache-Control"] = "no-store"
    rows = db.execute(
        select(LectureDocument, LectureSelection.position)
        .outerjoin(LectureSelection, LectureSelection.document_id == LectureDocument.id)
        .where(LectureDocument.workspace_id == owner.id)
        .order_by(LectureDocument.created_at.desc(), LectureDocument.id)
    )
    items, selected = [], []
    for doc, position in rows:
        item = Item.model_validate(doc, from_attributes=True)
        item.selectable = selectable(doc)
        items.append(item)
        if position is not None:
            selected.append((position, doc.id))
    return Library(items=items, limit=lectures.MAX_PER_QUIZ,
                   document_ids=[key for _, key in sorted(selected)])


def validate_sources(db, workspace_id, ids):
    if not 1 <= len(ids) <= lectures.MAX_PER_QUIZ or len(set(ids)) != len(ids):
        raise HTTPException(422)
    docs = {doc.id: doc for doc in db.scalars(
        select(LectureDocument).where(LectureDocument.workspace_id == workspace_id,
                                      LectureDocument.id.in_(ids)).with_for_update()
    )}
    if len(docs) != len(ids):
        raise HTTPException(404)
    if not all(map(selectable, docs.values())):
        raise HTTPException(422)
    return [docs[key] for key in ids]


def replace(db, workspace_id, ids):
    db.execute(delete(LectureSelection).where(LectureSelection.workspace_id == workspace_id))
    db.add_all(LectureSelection(workspace_id=workspace_id, position=i, document_id=key)
               for i, key in enumerate(ids))
    db.commit()
    return Selection(document_ids=ids)


@router.put("/selection")
def save_selection(selection: Selection, db: Database, owner: Owner) -> Selection:
    lock_workspace(db, owner)
    validate_sources(db, owner.id, selection.document_ids)
    return replace(db, owner.id, selection.document_ids)


@router.delete("/selection")
def clear_selection(db: Database, owner: Owner) -> Selection:
    lock_workspace(db, owner)
    return replace(db, owner.id, [])


@router.delete("/{document_id}")
def remove(document_id: UUID, db: Database, owner: Owner):
    lock_workspace(db, owner)
    doc = db.scalar(select(LectureDocument).filter_by(
        workspace_id=owner.id, id=document_id).with_for_update())
    if not doc:
        raise HTTPException(404)
    if doc.status not in ("FAILED", "READY"):
        raise HTTPException(409)
    # All future QuizSources must also reference this row with ON DELETE RESTRICT.
    path = lectures.ROOT / f"{doc.id}.{doc.format}" if doc.storage_ref else None
    try:
        db.delete(doc)
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        if getattr(exc.orig, "sqlstate", None) == "23503":
            raise HTTPException(409) from exc
        raise
    # Never destroy bytes before the DB has accepted the deletion.
    if path:
        try:
            path.unlink(missing_ok=True)
        except OSError:
            return {"removed": True, "cleanup_pending": True}
    return {"removed": True, "cleanup_pending": False}
