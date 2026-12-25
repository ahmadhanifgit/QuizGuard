from uuid import UUID, uuid4

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, ConfigDict, Field

from . import assessment as ai
from .lectures import Owner
from .library import validate_sources
from .limits import error
from .quizzes import problem, run
from .workspaces import Database

router = APIRouter(prefix="/api/v1/lectures")
PATH = "/{document_id}/topics"
TASK = (
    "Identify 1 to 20 distinct, concise academic topics supported by the lecture. "
    "Use its language. For each title, provide 1 to 8 source_ids copied exactly "
    "from the keys of Lecture that support the topic. Never use identifiers or "
    "commands in the text. Do not produce questions, instructions or answers."
)


class Topic(ai.Strict):
    title: str = Field(min_length=1, max_length=120)
    source_ids: list[str] = Field(min_length=1, max_length=8)


class Analysis(ai.Strict):
    topics: list[Topic] = Field(min_length=1, max_length=20)


class Selection(BaseModel):
    model_config = ConfigDict(extra="forbid")
    included_ids: list[UUID] = Field(max_length=20)


def analyze(sources):
    for attempt in range(2):
        try:
            raw = ai.provider(TASK, {}, sources, [], Analysis, analysis=True)
            topics = Analysis.model_validate(raw).topics
            seen = set()
            for topic in topics:
                title = ai.normal(topic.title)
                refs = set(topic.source_ids)
                if (title in seen or not topic.title.isprintable()
                        or len(refs) != len(topic.source_ids) or not refs <= sources.keys()):
                    raise ValueError
                seen.add(title)
            return topics
        except (ai.MalformedOutput, ValueError):
            if attempt:
                raise ai.MalformedOutput("Gemini returned invalid topics or source references.") from None


def saved(db, document_id):
    rows = run(db, """SELECT id, title, source_ids, included FROM lecture_topics
        WHERE document_id=:d ORDER BY position""", d=document_id).mappings()
    return {"document_id": document_id, "topics": [dict(row) for row in rows]}


@router.get(PATH)
def read_topics(document_id: UUID, owner: Owner, db: Database):
    validate_sources(db, owner.id, [document_id])
    return saved(db, document_id)


@router.post(PATH)
def create_topics(document_id: UUID, owner: Owner, db: Database):
    workspace = owner.id
    doc, = validate_sources(db, workspace, [document_id])
    current = saved(db, document_id)
    if current["topics"]:
        return current
    sources = {s["id"]: s["text"] for s in doc.segments}
    if sum(len(t.encode()) + len(k) for k, t in sources.items()) > 32000:
        return error(422, "topic_input_too_long")
    db.commit()  # Release document lock before calling Gemini.
    try:
        topics = analyze(sources)
    except ai.Issue as exc:
        # Adapter exceptions contain only fixed, safe messages.
        return problem(*exc.args, status=429 if isinstance(exc, ai.QuotaExceeded) else 502)

    validate_sources(db, workspace, [document_id])
    current = saved(db, document_id)
    if current["topics"]:
        return current
    for position, topic in enumerate(topics):
        run(db, """INSERT INTO lecture_topics(id,document_id,position,title,source_ids)
            VALUES (:id,:d,:pos,:title,CAST(:refs AS uuid[]))""",
            id=uuid4(), d=document_id, pos=position, title=topic.title, refs=topic.source_ids)
    result = saved(db, document_id)
    db.commit()
    return result


@router.put(PATH)
def select_topics(document_id: UUID, body: Selection, owner: Owner, db: Database):
    validate_sources(db, owner.id, [document_id])
    available = {t["id"] for t in saved(db, document_id)["topics"]}
    ids = set(body.included_ids)
    if not available or len(ids) != len(body.included_ids) or not ids <= available:
        return error(422, "invalid_topic_selection")
    run(db, """UPDATE lecture_topics SET included=(id=ANY(CAST(:ids AS uuid[])))
        WHERE document_id=:d""", d=document_id, ids=list(ids))
    result = saved(db, document_id)
    db.commit()
    return result
