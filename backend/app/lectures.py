import os
from datetime import datetime
from pathlib import Path
from threading import Lock
from typing import Annotated
from urllib.parse import unquote
from uuid import UUID, uuid4

import pymupdf
from fastapi import APIRouter, Depends, HTTPException, Request, Response
from pydantic import BaseModel, Field
from sqlalchemy import select

from . import office
from .database import LectureDocument as Document, Workspace
from .limits import error
from .workspaces import Database, owned_workspace

router = APIRouter(prefix="/api/v1/lectures")
Owner = Annotated[Workspace, Depends(owned_workspace)]
ROOT = Path(__file__).resolve().parents[1] / "private_storage"
MAX_BYTES = int(os.getenv("LECTURE_MAX_BYTES", "10485760"))
MAX_PAGES = int(os.getenv("LECTURE_MAX_PAGES", "300"))
MAX_CHARS = int(os.getenv("LECTURE_MAX_CHARS", "300000"))
MAX_PER_QUIZ = int(os.getenv("LECTURE_MAX_PER_QUIZ", "5"))
pdf_lock = Lock()
pymupdf.TOOLS.mupdf_display_errors(False)
pymupdf.TOOLS.mupdf_display_warnings(False)


class Summary(BaseModel):
    id: UUID
    filename: str
    format: str
    size_bytes: int
    status: str
    error: str | None
    created_at: datetime


class Segment(BaseModel):
    id: UUID
    page: int | None
    slide: int | None = Field(default=None, exclude_if=lambda v: v is None)
    paragraph: int | None = Field(default=None, exclude_if=lambda v: v is None)
    text: str


class Detail(Summary):
    segments: list[Segment]


def segment(text, page=None):
    return dict(id=str(uuid4()), page=page, text=text)


def extract(data):
    # Serialize access to MuPDF within this demo process.
    with pdf_lock:
        try:
            with pymupdf.open(stream=data, filetype="pdf") as pdf:
                if pdf.needs_pass or pdf.metadata.get("encryption"):
                    return [], "encrypted_pdf"
                if pdf.is_repaired:
                    return [], "broken_pdf"
                if len(pdf) > MAX_PAGES:
                    return [], "lecture_too_long"
                pages = []
                total = 0
                for number, page in enumerate(pdf, 1):
                    text = page.get_text().replace("\x00", "").strip()
                    total += len(text)
                    if total > MAX_CHARS:
                        return [], "lecture_too_long"
                    if text:
                        pages.append(segment(text, number))
                return pages, None if pages else "no_selectable_text"
        except Exception:
            return [], "broken_pdf"
        finally:
            pymupdf.TOOLS.reset_mupdf_warnings()


async def body(request: Request, owner: Owner):
    data = bytearray()
    async for chunk in request.stream():
        if len(data) + len(chunk) > MAX_BYTES:
            raise HTTPException(413)
        data.extend(chunk)
    return bytes(data)


Payload = Annotated[bytes, Depends(body)]


def save(db, owner, response, name, data, segments, failure=None, *, kind="text"):
    doc = Document(id=uuid4(), workspace_id=owner.id, filename=name,
                   format=kind, size_bytes=len(data),
                   status="FAILED" if failure else "READY", error=failure,
                   segments=segments)
    created = None
    try:
        if kind != "text" and not failure:
            ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
            doc.storage_ref = f"{doc.id}.{kind}"
            path = ROOT / doc.storage_ref
            with path.open("xb") as output:
                created = path
                output.write(data)
        db.add(doc)
        db.flush()
        view = Detail.model_validate(doc, from_attributes=True)
        db.commit()
    except Exception as exc:
        if created:
            created.unlink(missing_ok=True)
        if isinstance(exc, OSError):
            return error(503, "storage_unavailable")
        raise
    if failure:
        return error(422, failure)
    response.headers["Cache-Control"] = "no-store"
    return view


@router.post("/upload", status_code=201, response_model=Detail)
def upload(request: Request, response: Response, db: Database, owner: Owner, data: Payload):
    name = unquote(request.headers.get("x-filename", "")).strip()
    kind = Path(name).suffix.lower().lstrip(".")
    types = {"pdf": "application/pdf", **office.MIME}
    if (kind not in types or len(name) > 200 or not name.isprintable()
            or "/" in name or "\\" in name or request.headers.get("content-type") != types[kind]):
        return error(415, "unsupported_lecture")
    if not data:
        return error(422, f"empty_{kind}")
    if kind in office.MIME:
        if not data.startswith(b"PK\x03\x04"):
            return error(415, f"{kind}_required")
        parts, failure = office.extract(data, kind, MAX_PAGES, MAX_CHARS)
        key = "slide" if kind == "pptx" else "paragraph"
        segments = [{**segment(text), key: number} for number, text in parts]
        return save(db, owner, response, name, data, segments, failure, kind=kind)
    if not data.startswith(b"%PDF-"):
        return error(415, "pdf_required")
    pages, failure = extract(data)
    return save(db, owner, response, name, data, pages, failure, kind="pdf")


@router.post("/text", status_code=201, response_model=Detail)
def paste(request: Request, response: Response, db: Database, owner: Owner, data: Payload):
    if request.headers.get("content-type", "").split(";")[0] != "text/plain":
        return error(415, "text_required")
    try:
        text = data.decode("utf-8").strip()
    except UnicodeError:
        return error(422, "invalid_text")
    if not text or "\x00" in text:
        return error(422, "invalid_text")
    if len(text) > MAX_CHARS:
        return error(422, "lecture_too_long")
    return save(db, owner, response, "Pasted notes", data, [segment(text)])


@router.get("")
def lectures(response: Response, db: Database, owner: Owner) -> list[Summary]:
    response.headers["Cache-Control"] = "no-store"
    return db.scalars(select(Document).where(Document.workspace_id == owner.id)
                      .order_by(Document.created_at.desc())).all()


@router.get("/{document_id}")
def detail(document_id: UUID, response: Response, db: Database, owner: Owner) -> Detail:
    doc = db.scalar(select(Document).filter_by(id=document_id, workspace_id=owner.id))
    if doc is None:
        raise HTTPException(404)
    response.headers["Cache-Control"] = "no-store"
    return doc
