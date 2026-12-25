from io import BytesIO
from uuid import UUID

import pytest
from docx import Document
from pptx import Presentation
from pptx.util import Inches
from sqlalchemy import text

from app import lectures, office
from test_lectures import base, owner, workspace


def fixture(kind, empty=False):
    output = BytesIO()
    if kind == "pptx":
        doc = Presentation()
        def blank():
            return doc.slides.add_slide(doc.slide_layouts[6])
        if not empty:
            group = blank().shapes.add_group_shape()
            group.shapes.add_textbox(0, 0, Inches(3), Inches(1)).text = "Orbit"
            blank()
            table = blank().shapes.add_table(1, 1, 0, 0, Inches(3), Inches(1)).table
            table.cell(0, 0).text = "Gravity"
        else:
            blank()
    else:
        doc = Document()
        if not empty:
            doc.add_paragraph("Orbit")
            doc.add_paragraph()
            doc.add_table(rows=1, cols=1).cell(0, 0).text = "Gravity"
    doc.save(output)
    return output.getvalue()


def upload(client, owner, kind, data, mime=None):
    return client.post(base + "/upload", content=data, params=owner["params"],
                       headers={**owner["headers"], "X-Filename": "Class." + kind.upper(),
                                "Content-Type": mime or office.MIME[kind]})


@pytest.mark.parametrize("kind,key", [("pptx", "slide"), ("docx", "paragraph")])
def test_sources(client, owner, tmp_path, kind, key):
    data = fixture(kind)
    response = upload(client, owner, kind, data)
    assert response.status_code == 201, response.text
    doc = response.json()
    assert doc["format"] == kind and doc["status"] == "READY"
    assert [(s[key], s["text"]) for s in doc["segments"]] == [(1, "Orbit"), (3, "Gravity")]
    assert len({UUID(s["id"]) for s in doc["segments"]}) == 2
    path = base + "/" + doc["id"]
    assert client.get(path, **owner).json() == doc
    assert client.get(path, **workspace(client)).status_code == 404
    stored = tmp_path / (doc["id"] + "." + kind)
    assert stored.read_bytes() == data
    assert client.delete(path, **owner).status_code == 200
    assert not stored.exists()


@pytest.mark.parametrize("kind,other", [("pptx", "docx"), ("docx", "pptx")])
def test_rejection(client, owner, tmp_path, monkeypatch, kind, other):
    data = fixture(kind)
    assert upload(client, owner, kind, data, office.MIME[other]).status_code == 415
    assert upload(client, owner, kind, b"%PDF-fake").status_code == 415
    for bad, reason in [(fixture(other), "broken_"+kind), (data[:200], "broken_"+kind),
                        (fixture(kind, True), "empty_"+kind)]:
        response = upload(client, owner, kind, bad)
        assert response.status_code == 422 and response.json()["error"]["code"] == reason
    monkeypatch.setattr(lectures, "MAX_CHARS", 6)
    assert upload(client, owner, kind, data).json()["error"]["code"] == "lecture_too_long"
    monkeypatch.setattr(office, "MAX_EXPANDED", 100)
    assert office.extract(data, kind, 300, 300000) == ([], "lecture_too_long")
    assert not list(tmp_path.iterdir())


def test_mixed_quiz_sources(client, owner, migrated):
    docs = [upload(client, owner, kind, fixture(kind)).json() for kind in ("docx", "pptx")]
    ids = [doc["id"] for doc in docs]
    selection = client.put(base + "/selection", json={"document_ids": ids}, **owner)
    assert selection.status_code == 200
    config = dict(title="Gravity", count=2, marks=4, minutes=10, difficulty="Easy",
                  mcq=50, theory=50, document_ids=ids)
    quiz = client.post("/api/v1/quizzes", json=config, **owner)
    assert quiz.status_code == 201
    with migrated.connect() as conn:
        rows = conn.execute(text("SELECT document_id, snapshot FROM quiz_sources WHERE quiz_id=:id"),
                            {"id": quiz.json()["id"]})
        assert {str(key): value for key, value in rows} == {
            doc["id"]: doc["segments"] for doc in docs
        }
