import json
from typing import Literal
from uuid import UUID, uuid4

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, ConfigDict, Field, model_validator
from sqlalchemy import text

from .library import validate_sources, lock_workspace
from .lectures import Owner
from .workspaces import Database

router = APIRouter(prefix="/api/v1/quizzes")


class Config(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    title: str = Field(min_length=1, max_length=150)
    instructions: str = Field(default="", max_length=2000)
    custom: str = Field(default="", max_length=1000)
    count: int = Field(strict=True, ge=1, le=30)
    marks: int = Field(strict=True, ge=1, le=3000)
    minutes: int = Field(strict=True, ge=1, le=120)
    difficulty: Literal["Easy", "Medium", "Hard", "Mixed"]
    mcq: int = Field(strict=True, ge=0, le=100)
    theory: int = Field(strict=True, ge=0, le=100)
    document_ids: list[UUID]

    @model_validator(mode="after")
    def budget(self):
        if self.marks < self.count:
            raise ValueError("marks")
        return self


def quotas(c):
    n = c["count"]
    m, t = [(n * c[k] + 50) // 100 for k in ("mcq", "theory")]
    both = (2*m*t+n)//(2*n)
    return [both, m-both, t-both, n-m-t+both]


def run(db, sql, **args):
    return db.execute(text(sql), args)


def owned(db, owner, qid, edit=False):
    row = run(db, """SELECT id,config,status,version,assessment_id,selected_topic_ids FROM quizzes
        WHERE id=:q AND workspace_id=:w FOR UPDATE""", q=qid, w=owner.id).mappings().first()
    if not row:
        raise HTTPException(404)
    if edit and row.status != "DRAFT":
        raise HTTPException(409)
    return dict(row)


def catalog(db, qid):
    return [dict(r) for r in run(db, """SELECT t.id::text AS id, t.title,
        t.document_id::text AS document_id, t.source_ids, t.included
        FROM lecture_topics t JOIN quiz_sources s ON s.document_id=t.document_id
        WHERE s.quiz_id=:q ORDER BY t.document_id,t.position""", q=qid).mappings()]


def view(db, owner, qid):
    row = owned(db, owner, qid)
    row["quotas"] = quotas(row["config"])
    questions = run(db, "SELECT id,data FROM questions WHERE quiz_id=:q ORDER BY position", q=qid).all()
    row["questions"] = [r.data for r in questions]
    row["question_ids"] = [r.id for r in questions]
    row["topics"] = catalog(db, qid)
    row["source_names"] = {str(d):name for d,name in run(db, """SELECT document_id,filename
        FROM quiz_sources JOIN lecture_documents ON id=document_id WHERE quiz_id=:q""",q=qid)}
    return row


@router.get("")
def index(db: Database, owner: Owner):
    return {"items": run(db, """SELECT id,config->>'title' AS title,status FROM quizzes
        WHERE workspace_id=:w ORDER BY created_at DESC""", w=owner.id).mappings().all()}


@router.get("/{qid}")
def read(qid: UUID, db: Database, owner: Owner):
    return view(db, owner, qid)


@router.post("", status_code=201)
def create(c: Config, db: Database, owner: Owner):
    return save(db, owner, uuid4(), c, True)


@router.put("/{qid}")
def update(qid: UUID, c: Config, db: Database, owner: Owner):
    return save(db, owner, qid, c, False)


def save(db, owner, qid, c, new):
    lock_workspace(db, owner)
    docs = validate_sources(db, owner.id, c.document_ids)
    if new:
        run(db, "INSERT INTO quizzes(id, workspace_id, config) VALUES(:q,:w,cast(:c as jsonb))",
            q=qid, w=owner.id, c=c.model_dump_json())
    else:
        owned(db, owner, qid, True)
        if view(db, owner, qid)["questions"]:
            raise HTTPException(409)
        run(db, "UPDATE quizzes SET config=cast(:c as jsonb), version=version+1 WHERE id=:q",
            q=qid, c=c.model_dump_json())
        run(db, "DELETE FROM quiz_sources WHERE quiz_id=:q", q=qid)
    for doc in docs:
        run(db, "INSERT INTO quiz_sources VALUES(:q,:d,cast(:s as jsonb))",
            q=qid, d=doc.id, s=json.dumps(doc.segments))
    result = view(db, owner, qid)
    db.commit()
    return result

from fastapi.responses import JSONResponse
from . import assessment as ai


def problem(*issues, status=422):
    return JSONResponse({"issues":issues},status_code=status)


def store_questions(db,qid,rows,position=None):
    if position is None:
        run(db,"DELETE FROM questions WHERE quiz_id=:q",q=qid)
    else:
        run(db,"DELETE FROM questions WHERE quiz_id=:q AND position=:p",q=qid,p=position)
    for i,r in enumerate(rows, start=position or 0):
        key = uuid4()
        run(db,"INSERT INTO questions VALUES(:k,:q,:i,cast(:r as jsonb))",
            k=key,q=qid,i=i,r=json.dumps(r))
        for j,label in enumerate(r["options"]):
            run(db,"INSERT INTO question_options VALUES(:k,:j,:l,:b)",k=key,j=j,l=label,b=j==r["correct"])
        for j,item in enumerate(r["rubric"]):
            run(db,"INSERT INTO grading_rubrics VALUES(:k,:j,:criterion,:points)",k=key,j=j,**item)
    run(db,"UPDATE quizzes SET version=version+1 WHERE id=:q",q=qid)


class Operation(BaseModel):
    model_config = ConfigDict(extra="forbid")
    operation_id: UUID
    version: int


class Generation(Operation):
    topic_ids: list[UUID] | None = Field(default=None, max_length=100)


@router.post("/{qid}/generate")
def generate(qid: UUID, op: Generation, db: Database, owner: Owner):
    return execute(db, owner, qid, op)


@router.post("/{qid}/questions/{question_id}/regenerate")
def regenerate(qid: UUID, question_id: UUID, op: Operation, db: Database, owner: Owner):
    return execute(db, owner, qid, op, question_id)


def prepare(db, qid, row, op, target):
    topics = catalog(db, qid)
    c = row["config"]
    if target is None:
        ids = op.topic_ids
        if ids is None and topics:
            ids = [t["id"] for t in topics if t["included"]]
    else:
        ids = row["selected_topic_ids"]
    selected = {str(key) for key in ids or []}
    allowed = [t for t in topics if t["id"] in selected]
    if ids is not None and (not allowed or len(allowed) != len(ids)):
        raise ai.Issue("Select at least one valid topic from these lectures. Each topic must be unique.")
    if target is None and len(allowed) > c["count"]:
        raise ai.Issue("More topics than questions. Select fewer topics or increase the question count.")
    if target is not None and allowed:
        allowed = [t for t in allowed if t["document_id"] == target["source"]
                   and t["title"] == target["topic"]]
        if not allowed:
            raise ai.Issue("The saved question does not match an included topic and source.")
    sources = {}
    for doc, parts in run(db,"SELECT document_id,snapshot FROM quiz_sources WHERE quiz_id=:q",q=qid):
        key = str(doc)
        if target is not None and key != target["source"]:
            continue
        if allowed:
            refs = {str(ref) for t in allowed if t["document_id"] == key for ref in t["source_ids"]}
            parts = [p for p in parts if p["id"] in refs]
        if parts:
            sources[key] = "\n".join(p["text"] for p in parts)
    if not sources or any(t["document_id"] not in sources for t in allowed):
        raise ai.Issue("Selected topics have no matching lecture text.")
    return allowed, sources


def execute(db, owner, qid, op, question_id=None):
    lock_workspace(db,owner)
    row = owned(db,owner,qid,True)
    args = dict(q=qid,o=op.operation_id)
    request = dict(op.model_dump(mode="json"), target=str(question_id) if question_id else None)
    run(db,"""UPDATE quiz_operations SET status='FAILED',issues='["Operation expired. Retry."]'
        WHERE quiz_id=:q AND status='RUNNING' AND created_at<now()-interval '5 minutes'""",q=qid)
    old = run(db,"SELECT * FROM quiz_operations WHERE quiz_id=:q AND operation_id=:o",**args).first()
    if old:
        if (old.request is None and (question_id or op.topic_ids is not None)) or (
                old.request is not None and old.request != request):
            return problem("Operation already used for another request.",status=409)
        db.commit()
        if old.status=="DONE":
            return view(db,owner,qid)
        return problem(*(old.issues or ["Still generating. Retry this operation shortly."]),
                       status=409 if not old.issues else 422)
    questions = run(db,"SELECT id,data FROM questions WHERE quiz_id=:q ORDER BY position",q=qid).all()
    if row["version"]!=op.version or (question_id is None and questions):
        raise HTTPException(409)
    target = next((r.data for r in questions if r.id == question_id), None)
    if question_id and not target:
        raise HTTPException(404)
    if run(db,"SELECT 1 FROM quiz_operations WHERE quiz_id=:q AND status='RUNNING'",q=qid).first():
        return problem("Generation in progress. Reopen the draft shortly.",status=409)
    if run(db,"""SELECT count(*) FROM quiz_operations o JOIN quizzes q ON q.id=o.quiz_id
        WHERE q.workspace_id=:w AND o.created_at>now()-interval '1 minute'""",w=owner.id).scalar()>=3:
        raise HTTPException(429)
    c = row["config"]
    try:
        allowed, sources = prepare(db, qid, row, op, target)
    except ai.Issue as exc:
        return problem(*exc.args)
    run(db,"""INSERT INTO quiz_operations(quiz_id,operation_id,model,prompt_version,status,request)
        VALUES(:q,:o,:m,2,'RUNNING',cast(:r as jsonb))""",m=ai.model_name(),r=json.dumps(request),**args)
    db.commit()
    try:
        if target is None:
            rows = ai.generate(c,quotas(c),sources,allowed)
        else:
            slot = {key:target[key] for key in ("index","kind","nature","marks","source","topic","difficulty")}
            rows = ai.write_slots(c, sources, [slot], [r.data["stem"] for r in questions])
        issues = []
    except ai.Issue as exc:
        rows,issues = [],list(exc.args)
    current = owned(db,owner,qid)
    if current["version"]!=op.version or current["status"]!="DRAFT":
        issues = ["Draft changed. Reopen it."]
    if not run(db,"""UPDATE quiz_operations SET status=:s,issues=cast(:i as jsonb),generated=:n
        WHERE quiz_id=:q AND operation_id=:o AND status='RUNNING' RETURNING operation_id""",
        s="FAILED" if issues else "DONE",i=json.dumps(issues),n=0 if issues else len(rows),**args).first():
        raise HTTPException(409)
    if issues:
        db.commit()
        return problem(*issues)
    if target is None and allowed:
        run(db, "UPDATE quizzes SET selected_topic_ids=cast(:ids AS uuid[]) WHERE id=:q",
            ids=[t["id"] for t in allowed], q=qid)
    store_questions(db,qid,rows,target["index"] if target else None)
    result = view(db,owner,qid)
    db.commit()
    return result


class Revision(BaseModel):
    version: int
    questions: list[dict] = Field(min_length=1,max_length=30)
    confirm: bool = False


def reviewed(c, questions):
    seen, rows = set(), []
    for i,raw in enumerate(questions):
        try:
            q = ai.Question.model_validate(raw)
            if (q.kind not in ("MCQ","Subjective") or q.nature not in ("Theory","Conceptual")
                or q.difficulty not in ("Easy","Medium","Hard") or q.source not in c["document_ids"]
                or not 0<len(q.topic)<=150 or q.marks<1):
                raise ValueError()
            rows.append(ai.check(dict(raw,index=i),{},seen))
        except (ValueError,ai.Issue) as exc:
            reason = str(exc) if isinstance(exc,ai.Issue) else "Check type, source, topic and marks."
            raise ai.Issue(f"Question {i+1}: {reason}") from None
    n=len(rows)
    updated=dict(c,count=n,marks=sum(r["marks"] for r in rows))
    if updated["marks"]>3000:
        raise ai.Issue("Maximum 3000 marks.")
    for key,field,value in [("mcq","kind","MCQ"),("theory","nature","Theory")]:
        total=sum(r[field]==value for r in rows)
        if (n*c[key]+50)//100!=total:
            updated[key]=(100*total+n//2)//n
    if any(r["difficulty"]!=c["difficulty"] for r in rows):
        updated["difficulty"]="Mixed"
    return updated,rows


@router.put("/{qid}/questions")
def edit(qid: UUID, change: Revision, db: Database, owner: Owner):
    row=owned(db,owner,qid,True)
    if row["version"]!=change.version:
        raise HTTPException(409)
    try:
        c,rows=reviewed(row["config"],change.questions)
    except ai.Issue as exc:
        return problem(*exc.args)
    if c!=row["config"] and not change.confirm:
        return {"confirm_config":c}
    run(db,"UPDATE quizzes SET config=cast(:c as jsonb) WHERE id=:q",q=qid,c=json.dumps(c))
    store_questions(db,qid,rows)
    result=view(db,owner,qid)
    db.commit()
    return result


class Freeze(BaseModel):
    version: int


@router.post("/{qid}/finalize")
def finalize(qid: UUID, change: Freeze, db: Database, owner: Owner):
    row=view(db,owner,qid)
    if row["version"]!=change.version:
        raise HTTPException(409)
    if row["status"]=="FINALIZED":
        return row
    if not row["questions"]:
        return problem("Add questions first.")
    try:
        c,_=reviewed(row["config"],row["questions"])
    except ai.Issue as exc:
        return problem(*exc.args)
    if c!=row["config"]:
        return problem("Confirm changes before finalizing.")
    run(db,"UPDATE quizzes SET status='FINALIZED', assessment_id=:a WHERE id=:q",q=qid,a=uuid4())
    result=view(db,owner,qid)
    db.commit()
    return result


def student_view(row):
    return {**{k:row["config"][k] for k in ("title","instructions","minutes","marks")},
            "assessment_id":row["assessment_id"],
            "questions":[{k:r[k] for k in ("index","stem","kind","options","marks")}
                         for r in row["questions"]]}
