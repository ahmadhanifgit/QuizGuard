from uuid import uuid4
import pytest

base = "/api/v1/quizzes"


def auth(client):
    w = client.post("/api/v1/teacher-workspaces").json()
    return dict(params={"workspace_id": w["id"]},
                headers={"Authorization": "Bearer " + w["management_token"]})


@pytest.fixture
def setup(client):
    a = auth(client)
    d = client.post("/api/v1/lectures/text", content="Gravity attracts masses.",
        params=a["params"], headers={**a["headers"], "Content-Type":"text/plain"}).json()
    c = dict(title="Physics", count=7, marks=10, minutes=10, difficulty="Mixed",
             mcq=30, theory=70, document_ids=[d["id"]])
    r = client.post(base, json=c, **a)
    assert r.status_code == 201
    return a, c, base+"/"+r.json()["id"]


def test_p1(client, setup):
    a,c,url = setup
    assert client.get(url, **a).json()["quotas"] == [1,1,4,1]
    assert client.get(url, **auth(client)).status_code == 404
    for k,v in dict(mcq=101,theory=-1,minutes=121,marks=6,document_ids=[],count=0).items():
        assert client.put(url,json={**c,k:v},**a).status_code == 422
    assert client.put(url,json={**c,"minutes":20},**a).json()["version"] == 2
    assert client.delete("/api/v1/lectures/"+c["document_ids"][0],**a).status_code == 409

from app import assessment as ai
from app.quizzes import quotas


def topics(task,c,sources,slots,schema):
    return {"topics":["Gravity"]*len(slots)}


def test_p2(setup,monkeypatch):
    _,c,_=setup
    c["document_ids"] = list(map(str,c["document_ids"]))
    slots=ai.plan(c,quotas(c),{"x":"mass"},topics)
    assert sum(s["marks"] for s in slots)==10
    assert sum(s["kind"]=="MCQ" for s in slots)==2
    assert sum(s["nature"]=="Theory" for s in slots)==5
    with pytest.raises(ai.Issue,match="Narrow"):
        ai.plan(c,quotas(c),{"x":"x"*32001},topics)
    monkeypatch.delenv("GEMINI_API_KEY",raising=False)
    with pytest.raises(ai.Issue,match="missing"):
        ai.plan(c,quotas(c),{"x":"mass"},ai.provider)


def fake(task,c,sources,slots,schema):
    if schema is ai.Topics:
        return topics(task,c,sources,slots,schema)
    return {"questions":[dict(s,stem=f"Gravity {s['index']}?",**(
        dict(options=list("abcd"),correct=0,answer="",rubric=[]) if s["kind"]=="MCQ" else
        dict(options=[],correct=-1,answer="Attraction",rubric=[dict(criterion="Mass",points=s["marks"])])))
        for s in slots]}


def start(client,setup):
    a,_,url=setup
    return client.post(url+"/generate",json=dict(operation_id=str(uuid4()),version=1),**a)


@pytest.mark.parametrize("bad",["duplicate","missing","correct","nature","rubric","source","options","marks"])
def test_p3(client,setup,monkeypatch,bad):
    calls=[]
    def broken(*args):
        result=fake(*args)
        if "questions" in result:
            rows=result["questions"]
            calls.append(len(rows))
            if len(calls)==1:
                if bad=="missing":
                    rows.pop()
                elif bad=="duplicate":
                    rows[1]["stem"]=rows[0]["stem"].upper()
                elif bad=="rubric":
                    rows[-1]["rubric"]=[]
                else:
                    rows[0][bad]={"correct":4,"nature":"Conceptual","options":["a"]*4,"marks":9}.get(bad,"bad")
        return result
    monkeypatch.setattr(ai,"provider",broken)
    a,_,url=setup
    body=dict(operation_id=str(uuid4()),version=1)
    for _ in range(2):
        assert len(client.post(url+"/generate",json=body,**a).json()["questions"])==7
    assert calls==[7,1]


def test_p3_failure(client,setup,monkeypatch):
    monkeypatch.setattr(ai,"provider",lambda *args: {"questions":[]} if args[-1]==ai.Batch else topics(*args))
    assert len(start(client,setup).json()["issues"])==7
    monkeypatch.setattr(ai,"provider",fake)
    assert start(client,setup).status_code==200


def test_p4(client,setup,monkeypatch):
    from app.quizzes import student_view
    monkeypatch.setattr(ai,"provider",fake)
    a,c,url=setup
    data=start(client,setup).json()
    rows=data["questions"]
    body=dict(version=2,questions=rows)
    def save():
        return client.put(url+"/questions",json=body,**a)
    rows[0].update(stem="What attracts masses?",correct=2,marks=0)
    assert save().status_code==422
    rows[0]["marks"]=3
    rows[-1]["rubric"][0]["points"]=0
    assert save().status_code==422
    rows[-1]["rubric"][0]["points"]=1
    assert save().json()["confirm_config"]["marks"]==11
    body["confirm"]=True
    assert save().json()["questions"][0]["correct"]==2
    assert save().status_code==409
    def freeze():
        return client.post(url+"/finalize",json={"version":3},**a).json()
    result=freeze()
    assert result["assessment_id"] and freeze()==result
    assert all(not {"answer","correct","rubric"} & q.keys() for q in student_view(result)["questions"])
    body["version"]=3
    assert save().status_code==start(client,setup).status_code==client.put(url,json=c,**a).status_code==409
    assert client.delete("/api/v1/lectures/"+c["document_ids"][0],**a).status_code==409



@pytest.mark.parametrize("failure",["timeout","quota"])
def test_p3_recovery(client,setup,monkeypatch,failure):
    def fail(*args,**kwargs):
        if failure=="timeout":
            raise ai.httpx.TimeoutException("private")
        return ai.httpx.Response(429)
    monkeypatch.setenv("GEMINI_API_KEY","private")
    monkeypatch.setattr(ai.httpx,"post",fail)
    response=start(client,setup)
    assert response.status_code==422 and failure in response.text and "private" not in response.text
    monkeypatch.setattr(ai,"provider",fake)
    assert start(client,setup).status_code==200


def test_p4_manual(client,setup,monkeypatch):
    a,c,url=setup
    monkeypatch.setattr(ai,"provider",fake)
    rows=start(client,setup).json()["questions"]
    rows.pop()
    response=client.put(url+"/questions",json=dict(version=2,questions=rows,confirm=True),**a)
    assert response.json()["config"]["count"]==6
    rows.append(dict(rows[0],stem="A new question?"))
    result=client.put(url+"/questions",json=dict(version=3,questions=rows,confirm=True),**a)
    assert len(result.json()["questions"])==7
    assert result.headers["Cache-Control"]=="no-store"



def test_p1_p4_pdf_protection(client,setup,monkeypatch,tmp_path):
    from concurrent.futures import ThreadPoolExecutor
    from app import lectures
    from test_lectures import pdf,upload

    monkeypatch.setattr(lectures,"ROOT",tmp_path)
    monkeypatch.setattr(ai,"provider",fake)
    a,c,_=setup
    data=pdf("Newton described gravity")
    doc=upload(client,a,data).json()
    c["document_ids"]=[doc["id"]]
    selection="/api/v1/lectures/selection"
    assert client.put(selection,json={"document_ids":c["document_ids"]},**a).status_code==200
    url=base+"/"+client.post(base,json=c,**a).json()["id"]
    assert client.delete(selection,**a).status_code==200
    source="/api/v1/lectures/"+doc["id"]
    for finalized in (False,True):
        if finalized:
            assert start(client,(a,c,url)).status_code==200
            assert client.post(url+"/finalize",json={"version":2},**a).status_code==200
        with ThreadPoolExecutor(2) as pool:
            assert list(pool.map(lambda _:client.delete(source,**a).status_code,range(2)))==[409,409]
        assert (tmp_path/(doc["id"]+".pdf")).read_bytes()==data
        assert client.get(source,**a).json()["segments"]==doc["segments"]


@pytest.mark.parametrize("reason", ["STOP", "MAX_TOKENS"])
def test_gemini_provider(monkeypatch, reason):
    monkeypatch.setenv("GEMINI_API_KEY", "test-secret")
    monkeypatch.setenv("GEMINI_MODEL", "test-model")

    def post(url, headers, timeout, json):
        assert url == "https://generativelanguage.googleapis.com/v1beta/models/test-model:generateContent"
        assert headers == {"x-goog-api-key": "test-secret"}
        assert json["generationConfig"]["responseJsonSchema"] == ai.Topics.model_json_schema()
        assert "lecture input" not in str(json["systemInstruction"])
        assert "lecture input" in str(json["contents"])
        return ai.httpx.Response(200, request=ai.httpx.Request("POST", url), json={
            "candidates": [{"finishReason": reason, "content": {
                "parts": [{"text": '{"topics":["gravity"]}'}]}}]})

    monkeypatch.setattr(ai.httpx, "post", post)
    def generate():
        return ai.provider("Plan", {}, {"x": "lecture input"}, [], ai.Topics)

    if reason == "STOP":
        assert generate() == {"topics": ["gravity"]}
    else:
        with pytest.raises(ai.Issue, match="incomplete"):
            generate()
