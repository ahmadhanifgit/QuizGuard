"""Local synthetic demo. Leaves one workspace and its documents in the demo database."""
import subprocess
import sys
import time
from contextlib import contextmanager

import httpx
import pymupdf


@contextmanager
def server():
    with subprocess.Popen([sys.executable, "-m", "uvicorn", "app.main:app",
                           "--host", "127.0.0.1", "--port", "18092", "--no-access-log"]) as proc:
        try:
            with httpx.Client(base_url="http://127.0.0.1:18092/api/v1/", trust_env=False) as client:
                for _ in range(100):
                    if proc.poll() is not None:
                        raise RuntimeError("Could not start demo server")
                    try:
                        client.get("health").raise_for_status()
                        break
                    except (httpx.ConnectError, httpx.ReadError):
                        time.sleep(.2)
                yield client
        finally:
            proc.terminate()


if __name__ == "__main__":
    with pymupdf.open() as pdf:
        for label in ["Orbit", "Gravity"]:
            pdf.new_page().insert_text((40, 40), label)
        data = pdf.tobytes()
    with server() as client:
        workspace = client.post("teacher-workspaces").raise_for_status().json()
        params = {"workspace_id": workspace["id"]}
        auth = {"Authorization": "Bearer " + workspace["management_token"]}
        headers = {**auth, "Content-Type": "application/pdf", "X-Filename": "course.pdf"}
        doc = client.post("lectures/upload", headers=headers, params=params,
                          content=data).raise_for_status().json()
        notes = client.post("lectures/text", params=params, content="Momentum",
                            headers={**auth, "Content-Type": "text/plain"}).raise_for_status().json()
        bad = client.post("lectures/upload", headers=headers, params=params, content=b"%PDF-broken")
        assert bad.status_code == 422
        print(bad.status_code, bad.json())
    with server() as client:
        for item in [doc, notes]:
            saved = client.get("lectures/" + item["id"], params=params, headers=auth).json()
            assert saved == item
            for part in saved["segments"]:
                print("After restart", saved["filename"], part["page"], part["text"])

        def library_request(method, suffix, **kwargs):
            return client.request(method, "lectures/" + suffix, headers=auth,
                                  params=params, **kwargs)

        draft = client.post("lectures/upload", params=params, content=data,
                            headers={**headers, "X-Filename": "unused.pdf"}).raise_for_status().json()
        ids = [doc["id"], notes["id"]]
        snapshot = library_request("GET", "library").raise_for_status().json()
        failed = next(item for item in snapshot["items"] if item["status"] == "FAILED")
        assert not failed["selectable"]
        assert library_request("PUT", "selection",
                               json={"document_ids": [failed["id"]]}).status_code == 422
        library_request("PUT", "selection", json={"document_ids": ids}).raise_for_status()
        saved = library_request("GET", "library").raise_for_status().json()
        assert saved["document_ids"] == ids
        for item in (doc, notes):
            opened = library_request("GET", item["id"]).raise_for_status().json()
            assert opened["segments"] == item["segments"]
            print("Selected", item["filename"], [s["text"] for s in opened["segments"]])
        assert library_request("DELETE", ids[0]).status_code == 409
        assert library_request("DELETE", draft["id"]).json()["cleanup_pending"] is False
        assert library_request("GET", draft["id"]).status_code == 404
        print("Failed input rejected, selected PDF protected, unused draft removed.")
