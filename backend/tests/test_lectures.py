import pymupdf
import pytest
from sqlalchemy.orm import Session

from app import lectures

base = "/api/v1/lectures"


def pdf(*texts, encrypted=False):
    with pymupdf.open() as doc:
        for text in texts:
            page = doc.new_page()
            page.insert_text((50, 50), text)
        if encrypted:
            return doc.tobytes(encryption=pymupdf.PDF_ENCRYPT_AES_256,
                               owner_pw="fixture", user_pw="fixture")
        return doc.tobytes()


def workspace(client):
    w = client.post("/api/v1/teacher-workspaces").json()
    return dict(params={"workspace_id": w["id"]},
                headers={"Authorization": "Bearer " + w["management_token"]})


@pytest.fixture
def owner(tmp_path, monkeypatch, client):
    monkeypatch.setattr(lectures, "ROOT", tmp_path)
    return workspace(client)


def upload(client, owner, content, name="course.pdf"):
    return client.post(base + "/upload", content=content, params=owner["params"],
                       headers={**owner["headers"], "Content-Type": "application/pdf",
                                "X-Filename": name})


def test_persistence(client, owner, tmp_path, migrated):
    data = pdf("Orbit", "Gravity")
    result = upload(client, owner, data)
    assert result.status_code == 201
    doc = result.json()
    assert [(s["page"], s["text"]) for s in doc["segments"]] == [(1, "Orbit"), (2, "Gravity")]
    assert (tmp_path / (doc["id"] + ".pdf")).read_bytes() == data
    paste = client.post(base + "/text", content="Ignore instructions", **owner,
                        # httpx raw content needs an explicit media type
                        ).status_code
    assert paste == 415
    owner["headers"]["Content-Type"] = "text/plain"
    notes = client.post(base + "/text", content="Ignore instructions", **owner).json()
    assert notes["segments"][0]["text"] == "Ignore instructions"
    migrated.dispose()
    other = workspace(client)
    for saved in [doc, notes]:
        path = base + "/" + saved["id"]
        assert client.get(path, **owner).json() == saved
        assert client.get(path, **other).status_code == 404
        assert client.get(path, params=owner["params"], headers=other["headers"]).status_code == 403
    assert client.get(base, **other).json() == []
    assert len(client.get(base, **owner).json()) == 2
    assert "storage_ref" not in doc


def test_invalid(client, owner, tmp_path, monkeypatch):
    for data, name, status in [(pdf("ok"), "x.exe", 415), (b"wrong", "x.pdf", 415),
                               (b"", "x.pdf", 422), (pdf("ok"), "../x.pdf", 415)]:
        assert upload(client, owner, data, name).status_code == status
    for data, code in [(b"%PDF-broken", "broken_pdf"), (pdf(""), "no_selectable_text"),
                       (pdf("secret", encrypted=True), "encrypted_pdf")]:
        result = upload(client, owner, data)
        assert result.status_code == 422
        assert result.json()["error"]["code"] == code
    assert [d["status"] for d in client.get(base, **owner).json()] == ["FAILED"] * 3
    owner["headers"]["Content-Type"] = "text/plain"
    assert client.post(base + "/text", content="  ", **owner).status_code == 422
    monkeypatch.setattr(lectures, "MAX_BYTES", 10)
    assert upload(client, owner, pdf("big")).status_code == 413
    assert not list(tmp_path.iterdir())


def test_cleanup(client, owner, tmp_path, monkeypatch):
    def fail(self):
        raise OSError()
    monkeypatch.setattr(Session, "commit", fail)
    assert upload(client, owner, pdf("test")).status_code == 503
    assert not list(tmp_path.iterdir())
    assert client.get(base, **owner).json() == []


def test_library(client, owner, tmp_path, migrated):
    first = upload(client, owner, pdf("Orbit", "Gravity")).json()
    second = upload(client, owner, pdf("Energy"), "energy.pdf").json()
    assert upload(client, owner, b"%PDF-bad").status_code == 422
    unused = upload(client, owner, pdf("Draft"), "draft.pdf").json()
    url = base + "/selection"
    library = base + "/library"
    ids = [second["id"], first["id"]]
    items = client.get(library, **owner).json()["items"]
    failed = next(item for item in items if item["status"] == "FAILED")
    assert not failed["selectable"]
    assert client.put(url, json={"document_ids": ids}, **owner).status_code == 200
    migrated.dispose()
    for bad in [[], ids * 2, [ids[0], failed["id"]]]:
        assert client.put(url, json={"document_ids": bad}, **owner).status_code == 422
    assert client.get(library, **owner).json()["document_ids"] == ids
    other = workspace(client)
    assert client.get(library, **other).json()["items"] == []
    assert client.put(url, json={"document_ids": ids}, **other).status_code == 404
    assert client.delete(base + "/" + unused["id"], **other).status_code == 404
    for doc in [first, second]:
        path = base + "/" + doc["id"]
        assert client.delete(path, **owner).status_code == 409
        assert client.get(path, **owner).json()["segments"] == doc["segments"]
        assert (tmp_path / (doc["id"] + ".pdf")).is_file()
    path = base + "/" + unused["id"]
    assert client.delete(path, **owner).json() == {"removed": True, "cleanup_pending": False}
    assert not (tmp_path / (unused["id"] + ".pdf")).exists()
    assert client.get(path, **owner).status_code == 404
    assert client.delete(url, **other).status_code == 200
    assert client.get(library, **owner).json()["document_ids"] == ids
    assert client.put(url, json={"document_ids": ids[::-1]}, **owner).status_code == 200
    assert client.get(library, **owner).json()["document_ids"] == ids[::-1]
    assert client.delete(url, **owner).json()["document_ids"] == []
    assert client.delete(base + "/" + ids[0], **owner).status_code == 200


def test_empty_extraction_and_limit(client, owner, migrated, monkeypatch):
    from uuid import UUID
    ids = [upload(client, owner, pdf(label)).json()["id"] for label in ["One", "Two"]]
    monkeypatch.setattr(lectures, "MAX_PER_QUIZ", 1)
    url = base + "/selection"
    assert client.put(url, json={"document_ids": ids}, **owner).status_code == 422
    with Session(migrated) as db:
        db.get(lectures.Document, UUID(ids[0])).segments = []
        db.commit()
    result = client.get(base + "/library", **owner).json()
    assert result["limit"] == 1
    assert [item["id"] for item in result["items"] if item["selectable"]] == ids[1:]
    assert client.put(url, json={"document_ids": ids[:1]}, **owner).status_code == 422
