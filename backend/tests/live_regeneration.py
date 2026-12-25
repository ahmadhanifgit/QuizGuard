"""Explicit Gemini integration check. Uses synthetic material and a disposable database."""
from test_lectures import owner
from test_regeneration import operation, prepare, replace


def test_live_regeneration(client, owner):
    url, draft, selected = prepare(client, owner)
    first = client.post(url+"/generate", json=operation(1), **owner)
    assert first.status_code == 200, first.text
    before = first.json()
    response = client.post(replace(url,before,1), json=operation(2), **owner)
    assert response.status_code == 200, response.text
    after = response.json()
    assert after["selected_topic_ids"] == [selected]
    assert before["question_ids"][0] == after["question_ids"][0]
    assert before["questions"][0] == after["questions"][0]
    assert before["questions"][1]["stem"] != after["questions"][1]["stem"]
    assert client.get(url, **owner).json() == after
    for q in [*before["questions"], after["questions"][1]]:
        print(q["topic"], q["stem"], q["options"], q["correct"], q["answer"], q["rubric"])
        assert "photosynthesis" not in str(q).lower()
        assert q["topic"] == next(t["title"] for t in draft["topics"] if t["id"]==selected)
    for field in ("kind","marks","nature","source","difficulty","topic"):
        assert before["questions"][1][field] == after["questions"][1][field]
