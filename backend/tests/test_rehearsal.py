"""Disposable end-to-end rehearsal. Default suite uses deterministic provider fixtures."""
from pathlib import Path
from uuid import uuid4

from app import assessment
from test_quiz import auth, fake
from test_grading import proposal
from test_rooms import join, rooms
from test_attempts import url as attempt

result = "/api/v1/participant/result"
teacher_api = "/api/v1/teacher"


def create_exam(client, teacher):
    lecture = (Path(__file__).resolve().parents[2]/"docs"/"demo-lecture.txt").read_bytes()
    doc = client.post("/api/v1/lectures/text", content=lecture, params=teacher["params"],
                      headers={**teacher["headers"],"Content-Type":"text/plain"})
    assert doc.status_code == 201
    config = dict(title="Processes and threads", count=5, marks=10, minutes=20,
                  instructions="Use your own words.", difficulty="Medium", mcq=60, theory=60,
                  document_ids=[doc.json()["id"]])
    draft = client.post("/api/v1/quizzes", json=config, **teacher).json()
    root = "/api/v1/quizzes/" + draft["id"]
    generated = client.post(root+"/generate", json=dict(version=1,operation_id=str(uuid4())), **teacher)
    if generated.status_code != 200:
        raise AssertionError(generated.json().get("issues", ["Generation failed"]))
    questions = generated.json()["questions"]
    assert len(questions)==5 and sum(q["marks"] for q in questions)==10
    assert sum(q["kind"]=="MCQ" for q in questions)==3
    # Use a fixed reviewed prompt and rubric so the reference score is reproducible.
    questions[3].update(stem="Name two resources shared by threads in the same process.",
        answer="Code and heap memory.", topic="Thread resources",
        rubric=[dict(criterion="Names one shared resource",points=1),
                dict(criterion="Names a second distinct shared resource",points=1)])
    edited = client.put(root+"/questions",json=dict(version=2,questions=questions,confirm=True),**teacher)
    assert edited.status_code==200
    frozen = client.post(root+"/finalize",json=dict(version=3),**teacher).json()
    assert frozen["status"]=="FINALIZED"
    return frozen


def exercise(client, caplog):
    caplog.set_level("INFO")
    teacher = auth(client)
    frozen = create_exam(client, teacher)
    body = dict(assessment_id=frozen["assessment_id"], participant_limit=2, integrity_mode="Strict",
                shuffle_questions=True, shuffle_options=True, allow_late_join=True)
    data = client.post(rooms,json=body,**teacher).json()
    path = rooms+"/"+data["room_id"]
    report = teacher_api+"/rooms/"+data["room_id"]
    users = [dict(headers={"Authorization":"Bearer "+join(client,data["code"],roll).json()["participant_token"]})
             for roll in ("01","02")]
    for user in users:
        assert client.get("/api/v1/participant/room-state",**user).json()["state"]=="WAITING"
    started=client.post(path+"/start",**teacher).json()
    assert len(started["roster"])==2
    keys=dict(zip(frozen["question_ids"],frozen["questions"]))
    ids=[]
    for i,user in enumerate(users):
        paper=client.post(attempt,**user).json()
        assert paper["deadline_at"]==started["deadline_at"]
        assert not paper["answers"]
        ids.append(paper["attempt_id"])
        for q in paper["questions"]:
            assert not {"correct","answer","rubric","source"} & q.keys()
            key=keys[q["id"]]
            if q["options"]:
                label=key["options"][(key["correct"]+i)%4]
                value=dict(option_id=next(o["id"] for o in q["options"] if o["label"]==label))
            else:
                value=dict(answer_text="Code and heap." if i==0 and key["index"]==3 else "")
            saved=client.put(attempt+"/answers/"+q["id"],json=dict(revision=0,**value),**user)
            assert saved.json()["revision"]==1
        restored=client.post(attempt,**user).json()
        assert len(restored["answers"])==5 and restored["questions"]==paper["questions"]
    assert client.post(attempt+"/submit",**users[0]).json()["submit_reason"]=="MANUAL"
    incident=dict(kind="BACKGROUND",event_id=str(uuid4()),attempt_id=ids[1])
    assert client.post(attempt+"/violations",json=incident,**users[1]).json()["submit_reason"]=="SECURITY_POLICY"
    assert client.post(path+"/end",**teacher).json()["state"]=="CLOSED"
    assert client.post(report+"/policy",json=dict(version=0,policy="Normal",confirm=True),**teacher).status_code==200
    for i,aid in enumerate(ids):
        a=teacher_api+"/attempts/"+aid
        status=client.post(a+"/ai-grade",json=dict(operation_id=str(uuid4()),policy_version=1),**teacher)
        assert status.json()["status"]=="REVIEW"
        view=client.get(a,**teacher).json()
        assert sum(g["marks"] for g in view["items"] if g["method"]=="MCQ")==[6,0][i]
        version=view["version"]
        if not i:
            suggestion=next(g for g in view["items"] if g["method"]=="AI")
            assert suggestion["marks"]==2
            # Exercise the override by supplying teacher feedback on the full-credit response.
            version=client.patch(a+"/grades/"+suggestion["question_id"],
                json=dict(version=version,marks=2,feedback="Both examples are correct."),**teacher).json()["version"]
            assert client.get(a,**teacher).json()["items"][3]["method"]=="MANUAL"
        assert client.patch(a+"/review",json=dict(version=version,approve=True,feedback=f"Comment {i}"),
                            **teacher).status_code==200
        assert client.get(result,**users[i]).json()=={"status":"PENDING"}
    assert client.post(report+"/publish",json=dict(attempts=ids,confirm=True),**teacher).json()["published"]==2
    for i,user in enumerate(users):
        released=client.get(result,**user).json()
        assert released["total"]==[8,0][i] and released["feedback"]==f"Comment {i}"
        assert all(set(g)=={"stem","marks","maximum","feedback"} for g in released["items"])
    stats=client.get(report+"/results",**teacher).json()["stats"]
    assert stats["average"]==4 and stats["flagged"]==1 and stats["approved"]==2
    for secret in [teacher["headers"]["Authorization"].split()[1], data["code"],
                   *(u["headers"]["Authorization"].split()[1] for u in users),
                   "Code and heap memory.", "Names a second distinct shared resource"]:
        assert secret not in caplog.text
    print("5 questions, 2 submissions, manual and Strict, published 8/10 and 0/10, mean 4/10")


def test_rehearsal(client, monkeypatch, caplog):
    def provider(*args, **kwargs):
        if kwargs.get("grading"):
            payload = dict(args[1], student_answer="yes")
            return proposal(args[0],payload,*args[2:],**kwargs)
        return fake(*args)
    monkeypatch.setattr(assessment,"provider",provider)
    exercise(client,caplog)
