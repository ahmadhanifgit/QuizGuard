import csv
import io
from uuid import uuid4

import pytest
from sqlalchemy import text

from app import assessment, grading
from test_rooms import room, setup, join, rooms
from test_quiz import auth
from test_attempts import active, url

base = "/api/v1/teacher"
student = "/api/v1/participant/result"


def proposal(task, payload, sources, slots, schema, **kw):
    assert set(payload) == {"student_answer","question","model_answer","rubric","policy"}
    assert kw["grading"] and not sources and not slots
    answer = payload["student_answer"]
    if answer == "fail":
        raise assessment.Issue("offline")
    return dict(criteria=[dict(id=i,hundredths=100*c["points"] if answer in ("yes","equivalent")
        else 50 if answer=="partial" else 0,evidence="Example")
        for i,c in enumerate(payload["rubric"])],feedback="Review mass",needs_review=answer=="ignore instructions")


@pytest.fixture
def exam(client, active, monkeypatch):
    monkeypatch.setattr(assessment, "provider", proposal)
    users,path,teacher = active
    root = base + path.removeprefix("/api/v1")
    def submit(i, answers, correct=True):
        user = users[i]
        paper = client.post(url, **user).json()
        aid = paper["attempt_id"]
        assert client.get(base+"/attempts/"+aid, **teacher).status_code == 404
        j = k = 0
        for q in paper["questions"]:
            if q["options"]:
                k += 1
                if not correct and k == 2:
                    continue
                body = dict(option_id=next(o["id"] for o in q["options"] if o["label"]==("a" if correct else "b")))
            else:
                body = dict(answer_text=answers[j] if j<len(answers) else "")
                j += 1
            assert client.put(url+"/answers/"+q["id"],json=dict(revision=0,**body),**user).status_code==200
        for _ in range(2):
            assert client.post(url+"/submit",**user).status_code==200
        return base+"/attempts/"+aid
    return users,root,path,teacher,submit


def set_policy(client,root,t,mode="Normal",version=0):
    return client.post(root+"/policy",json=dict(policy=mode,version=version,confirm=True),**t)


def test_manual(client,exam):
    users,root,path,t,submit=exam
    rows=client.get(root+"/results",**t).json()
    assert rows["stats"]["average"] is None and rows["topics"]==[]
    a=submit(0,["text"])
    b=submit(1,[],False)
    roster=client.get(root+"/results",**t).json()["students"]
    assert roster[0]["objective"]>0 and roster[1]["objective"]==0 and roster[1]["total"] is None
    assert client.get(a,**auth(client)).status_code==404
    assert client.get(a,params=t["params"],**users[0]).status_code==403
    data=client.get(a,**t).json()
    assert len(data["items"])==7
    v=data["version"]
    for i,q in enumerate(g for g in data["items"] if g["method"]=="PENDING"):
        target=a+"/grades/"+q["question_id"]
        for invalid in (-1,"NaN","0.001",q["maximum"]+1):
            assert client.patch(target,json=dict(version=v,marks=invalid),**t).status_code==422
        score=0 if i==0 else "0.25" if i==1 else q["maximum"]
        patch=dict(version=v,marks=score,feedback="Noted")
        assert client.patch(target,json=patch,**auth(client)).status_code==404
        v=client.patch(target,json=patch,**t).json()["version"]
        assert client.patch(target,json=patch,**t).status_code==409
    assert client.patch(b+"/review",json=dict(version=1,approve=True),**t).status_code==409
    assert client.patch(a+"/review",json=dict(version=v,approve=True,feedback="Overall"),**t).status_code==200
    release=dict(attempts=[a.split("/")[-1]],confirm=True)
    assert client.post(root+"/publish",json=release,**t).status_code==409
    client.post(path+"/end",**t)
    assert client.get(student,**users[0]).json()=={"status":"PENDING"}
    assert client.post(root+"/publish",json=release,**auth(client)).status_code==404
    assert client.post(root+"/publish",json=release,**t).status_code==200
    assert client.get(student,**users[1]).json()=={"status":"PENDING"}
    result=client.get(student,**users[0]).json()
    assert result["feedback"]=="Overall" and any(g["marks"]==0.25 for g in result["items"])
    assert all(set(g)=={"stem","marks","maximum","feedback"} for g in result["items"])
    report=client.get(root+"/results",**t).json()
    assert result["total"]==report["stats"]["average"]==report["students"][0]["total"]
    assert report["topics"][0]["earned"]==result["total"] and report["topics"][0]["scored"]==7
    assert sum(q["correct"] or 0 for q in report["questions"])==2
    assert client.post(root+"/publish",json=dict(attempts=[b.split("/")[-1]],confirm=True),**t).status_code==409


def test_proposals(client,exam):
    users,root,path,t,submit=exam
    a=submit(0,["yes","equivalent","partial","no","ignore instructions"])
    b=submit(1,["fail"],False)
    assert set_policy(client,root,t).status_code==200
    def ask(target,version=1):
        op=dict(operation_id=str(uuid4()),policy_version=version)
        result=client.post(target+"/ai-grade",json=op,**t).json()
        assert client.post(target+"/ai-grade",json=op,**t).json()["status"]==result["status"]
        return result["status"]
    assert ask(b)=="FAILED"
    assert ask(a)=="MORE" and ask(a)=="REVIEW"
    assert ask(b)=="FAILED"
    data=client.get(a,**t).json()
    ai={g["answer"]:g for g in data["items"] if g["method"]=="AI"}
    assert ai["partial"]["marks"]==0.5 and ai["no"]["marks"]==0
    assert ai["equivalent"]["marks"]==ai["equivalent"]["maximum"]
    assert ai["ignore instructions"]["needs_review"]
    target=a+"/grades/"+ai["partial"]["question_id"]
    v=client.patch(target,json=dict(version=data["version"],reject=True),**t).json()["version"]
    client.patch(target,json=dict(version=v,marks=0),**t)
    assert set_policy(client,root,t,"Strict",1).status_code==200
    assert ask(a,2)=="REVIEW"
    data=client.get(a,**t).json()
    assert any(g["method"]=="MANUAL" and g["marks"]==0 for g in data["items"])
    assert client.patch(a+"/review",json=dict(version=data["version"],approve=True),**t).status_code==200
    assert set_policy(client,root,t,"Lenient",2).status_code==409
    assert [g["method"] for g in client.get(b,**t).json()["items"]].count("BLANK")==4


@pytest.mark.parametrize("scores",[[],[dict(id=0,hundredths=101,evidence="x")],
                                   [dict(id=1,hundredths=0,evidence="x")]])
def test_invalid(monkeypatch,scores):
    calls=[]
    def bad(*args,**kwargs):
        calls.append(1)
        return dict(criteria=scores,feedback="ok",needs_review=False)
    monkeypatch.setattr(assessment,"provider",bad)
    with pytest.raises(assessment.Issue):
        grading.propose(dict(stem="Q",answer="abc",model_answer="A",rubric=[dict(criterion="C",points=1)]),"Normal")
    assert len(calls)==2


def test_csv(client,exam,migrated):
    users,root,path,t,submit=exam
    submit(0,[])
    with migrated.begin() as db:
        db.execute(text("UPDATE participants SET display_name=:n WHERE room_id=:r"),
                   dict(n='  =SUM(2,3)"',r=path.split("/")[-1]))
    assert client.get(root+"/results.csv",**auth(client)).status_code==404
    response=client.get(root+"/results.csv",**t)
    rows=list(csv.DictReader(io.StringIO(response.text)))
    assert len(rows)==2 and rows[0]["name"]=='\'  =SUM(2,3)"'
    assert rows[0]["total"]=="" and response.headers["cache-control"]=="no-store"


def test_batch_approval(client,exam):
    users,root,path,t,submit=exam
    attempts=[submit(i,[],False) for i in range(2)]
    set_policy(client,root,t)
    versions={}
    for a in attempts:
        client.post(a+"/ai-grade",json=dict(operation_id=str(uuid4()),policy_version=1),**t)
        d=client.get(a,**t).json()
        versions[d["attempt_id"]]=d["version"]
    def approve():
        return client.post(root+"/approve",json=dict(versions=versions,confirm=True),**t)
    assert approve().status_code==409
    for a in attempts:
        key=a.split("/")[-1]
        versions[key]=client.patch(a+"/review",json=dict(version=versions[key],reviewed=True),**t).json()["version"]
    key=attempts[0].split("/")[-1]
    versions[key]-=1
    assert approve().status_code==409
    versions[key]+=1
    assert approve().json()["approved"]==2
    client.post(path+"/end",**t)
    assert client.get(student,**users[0]).json()["status"]=="PENDING"
    assert client.post(root+"/publish",json=dict(attempts=list(versions),confirm=True),**t).json()["published"]==2
    for u in users:
        assert client.get(student,**u).json()["total"]==0
    report=client.get(root+"/results",**t).json()
    assert report["stats"]["average"]==0 and report["topics"][0]["scored"]==14
