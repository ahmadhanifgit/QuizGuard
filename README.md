# QuizGuard AI

Private university demo. Teacher Mode opens an anonymous workspace. Student Mode supports timed attempts. Use synthetic data only. See the [M8 demo runbook](docs/DEMO_RUNBOOK.md) for the two-student rehearsal, setup, verification and reset.

### Try a timed quiz

Apply Alembic migrations through `0014_late_join` before starting the API.
Finalize an assessment, choose whether to shuffle questions or MCQ options,
then choose the participant limit (1–200, default 40) and late entry setting.
Join from Student Mode before the teacher presses Start unless late entry is
enabled. Late arrivals share the original deadline. To return to a waiting or
active room use the group icon under **Grading & results**.
Read the instructions and choose **Start or resume quiz**. Answer, flag a
question, jump between questions and wait for **Saved**. Reopen Student Mode
on the same device, enter the same code and identity (same account in cloud
mode), then select **Resume on this device**. Only server-saved changes
survive an app restart. Use a private device, as local demo identities are
self-reported. Submit and confirm to see the receipt. Teacher end and
deadline expiry also submit active attempts. The receipt links to **My result**.

### Grade and publish

1. Open **Teacher Mode → Grading & results** and select a room. Submitted
   attempts receive MCQ marks automatically. A dash means a score is pending.
2. Open **Review grades** to compare answers with the frozen model and rubric.
   Save each written mark (up to two decimals) and any feedback.
3. For AI assistance, select a room policy and confirm its rubric interpretation.
   Select up to ten incomplete submissions and choose **Grade selected**.
   Use synthetic answers only. Each pass processes blanks and up to four
   nonblank answers per student. The queue automatically continues for up to
   eight passes per student. Keep the results page open until it finishes.
   Failed items stay pending. Review evidence and flags, then accept through
   approval, override with a manual mark or reject a suggestion.
4. Save overall feedback. Approve a completed submission individually or mark
   it reviewed and approve reviewed submissions together. Approval locks grades.
5. End the room. Confirm **Publish result** or **Publish all approved**.
   From Student Mode, reopen the room with the saved session and use **My result**.
   Refresh to see the published score and feedback. Keys are never released.
6. Class statistics and the topic chart use approved scores, including published
   results. Export private CSV includes the entire roster, even when filtered.
   Save it only to a location authorized for student records.

The API uses the existing server-only Gemini configuration. The optional
`python -m pytest -q -s tests/live_grading.py` check from backend sends one
synthetic physics response and rubric to the configured model.

## Start FastAPI

PowerShell from D:\QuizGuard with Python 3.15.2 installed

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r backend\requirements.txt
# First setup only. This refuses to overwrite an existing backend/.env.
.\.venv\Scripts\python.exe backend/init_env.py
# Docker Desktop must be running with Linux containers.
docker compose --env-file backend/.env up -d --wait db
Set-Location backend
..\.venv\Scripts\alembic.exe upgrade head
..\.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8012 --no-access-log --no-proxy-headers
```

On subsequent starts skip venv and environment creation. Keep backend/.env private
and preserve it with the database volume. It contains a generated local password.
The root .env is only for public Flutter settings. Never pass backend/.env to Flutter.
The database listens on loopback port 55432. To stop it without deleting its data,
run `docker compose --env-file backend/.env stop db` from the project root.

Open [health](http://127.0.0.1:8012/health) or [OpenAPI docs](http://127.0.0.1:8012/docs).
See [API contract](docs/API_CONTRACT.md).

## Start Flutter

Use Flutter 3.50.3 with Dart 3.14.3, Android SDK and JDK 21.
In a second PowerShell window from D:\QuizGuard run

```powershell
Set-Location apps\flutter_app
flutter pub get
flutter emulators
flutter emulators --launch JurisMindEval30
flutter devices
flutter run -d emulator-5554 --dart-define=API_BASE_URL=http://10.0.2.2:8012
```

If Windows reports a plugin symlink error after resolving packages, run
`powershell -NoProfile -ExecutionPolicy Bypass -File .\windows_plugins.ps1`
from apps/flutter_app and repeat `flutter pub get`. The helper creates local
directory junctions to the resolved plugin cache in the ignored Windows build tree.

Skip launch for a running emulator. Substitute IDs from the listings.
The Android emulator uses 10.0.2.2 to reach the host loopback.
Windows desktop requires Visual Studio C++ desktop tools. Use
`flutter run -d windows --dart-define=API_BASE_URL=http://127.0.0.1:8012`.
The platform defaults use the same hosts on port 8000. Keep the explicit port 8012 override for this setup. To override, provide a server origin without a path.
Alternatively copy .env.example to .env in the repository root and use
`flutter run -d emulator-5554 --dart-define-from-file=../../.env`.
Use only public client settings in that file. Dart defines are compiled into the app.
Restart after changing configuration.

### Physical Android phone

Connect the PC and phone to the same trusted private Wi-Fi. Find the PC Wi-Fi IPv4
address with ipconfig. Replace 192.168.1.20 in both commands. Stop the loopback
server first. From backend run

```powershell
..\.venv\Scripts\python.exe -m uvicorn app.main:app --host 192.168.1.20 --port 8012 --no-access-log --no-proxy-headers
```

The debug LAN option sends bearer credentials over unencrypted HTTP. Use only disposable synthetic workspaces on an isolated trusted network. Prefer the emulator. Allow private network TCP 8012 from the phone only if needed. Check
http://192.168.1.20:8012/health on the phone. Enable USB debugging and
authorize the PC. From apps/flutter_app replace PHONE_ID with the flutter devices ID.

```powershell
flutter run -d PHONE_ID --dart-define=API_BASE_URL=http://192.168.1.20:8012
```

HTTP is for local debugging only. Do not expose this server publicly.

## Connection and session behavior

- The home screen checks the server on launch and on tap. A health check times
  out after 4 seconds. Workspace requests time out after 8 seconds.
- Start with FastAPI stopped to see the connection error. Start it using the
  command above, then tap Retry. Open Teacher Mode to see the empty workspace.
  To test restoration, stop FastAPI and reopen Teacher Mode. Restart the server
  and tap Retry. The same workspace ID should return.
- Retries require a tap. No request is replayed automatically. Retrying creation
  after losing a response can leave an extra inaccessible workspace. A failed
  restore preserves the saved credential. For a rate limit wait one minute.
  For an access denial check the configured API origin and database before reset.
- The secure session key is specific to the server origin, including the port.
  Use the same origin when restarting. Student Mode has no join endpoint yet.
- Tests use a local HTTP stub for Flutter and a disposable PostgreSQL database
  for FastAPI. The pytest fake_provider fixture returns a synthetic response.
  No AI account, key, network call or live provider is needed.

## Verify

For a live API demonstration, run `.\.venv\Scripts\python.exe backend/demo_workspaces.py`
from the project root. This leaves two empty synthetic workspaces in the local DB.
The pytest suite creates and removes its own uniquely named PostgreSQL database.
The local Docker role has permission to do this. Never use this setup in production.

Look for Server connected. Open Teacher Mode, note the workspace ID and relaunch the app. Reopen Teacher Mode and verify the same ID. Go back, open Student Mode and go back. Reset only on a disposable workspace. Confirming reset forgets local access and creates a new workspace. There is no recovery.
Stop FastAPI and tap the connection label to check offline status. Restart it and tap Retry.

```powershell
Set-Location D:\QuizGuard\backend
..\.venv\Scripts\python.exe -m pytest -q
Set-Location ..\apps\flutter_app
flutter analyze
flutter test --reporter expanded
flutter build apk --debug --dart-define=API_BASE_URL=http://10.0.2.2:8012
```

See [progress](docs/PROGRESS.md) and [decisions](docs/DECISIONS.md).




## Lecture ingestion (M1-P1)

With the existing local PostgreSQL service and backend environment configured,
run from backend in PowerShell

```powershell
..\.venv\Scripts\python -m pip install -r requirements.txt
..\.venv\Scripts\python -m alembic upgrade head
..\.venv\Scripts\python -m pytest -q
..\.venv\Scripts\python demo_lectures.py
..\.venv\Scripts\python -m uvicorn app.main:app --host 127.0.0.1 --port 8012
```

The demo starts two successive loopback processes on port 18092 and leaves
a synthetic workspace with two ready documents and one failed record.
Use the Flutter setup above with API_BASE_URL=http://10.0.2.2:8012.
Open Teacher Mode, Add lecture. Upload a two-page text PDF, check both
page labels, then paste notes and save. Try a corrupt PDF to see an error.
No AI credentials are needed. Future live AI calls are Gemini-only, server-side.

Keep backend/private_storage outside web roots and restrict OS access to
the server account. Back it up with PostgreSQL. See backend/.env.example for
byte, page and character limits. Flutter caps uploads at 10 MiB even if the
server allows more. The five-document setting is reserved for future quiz
selection. No OCR. Use only trusted synthetic fixtures on the private demo
network. PDF parsing runs in-process without a separate resource sandbox.

## Material library (M1-P2)

Apply migration 0003 with the same backend commands above. The updated
demo_lectures.py also selects the PDF and pasted notes, reopens both, checks
that failed input and deletion of selected material are refused, then removes
a separate unused draft. Use the default LECTURE_MAX_PER_QUIZ=5 for the demo.

In Teacher Mode open Material library. Add two lectures and a broken PDF.
Return from Add lecture to refresh. Check two ready rows, tap each title for
its preview and reopen the library to check the saved order. Failed items
show a warning and cannot be selected. Deselect an unused row before choosing
its trash icon and confirming removal. Clearing the last checkbox clears the
saved selection.

## Teacher quizzes (M2-P1 through P4)

From backend run `..\.venv\Scripts\python -m alembic upgrade head` and
restart the API. For live generation set GEMINI_API_KEY in backend/.env
and optionally GEMINI_MODEL (default gemini-3.1-flash-lite). Keep this file private.
Generation sends the saved configuration and lecture text to Gemini and
may incur charges. Only use authorized synthetic material for the demo.

1. Select ready lectures in Material library and tap Quizzes in the toolbar.
2. Save a draft. Reopen existing drafts from the same screen. Save any
   configuration changes before generating. Select sources before creation.
3. Generate from saved settings or add questions manually without a key.
   If the server requests narrower material, start a draft with less text.
4. Check every answer against the lecture. MCQ choices are numbered from 1
   in the editor. For short answers supply criteria totaling the marks.
5. Save questions and approve any changed totals or mix. Save and finalize
   also saves edits before requesting permanent confirmation. Reopen the
   finalized version to see its assessment ID and create a room.

A referenced lecture cannot be deleted even after clearing the selection.
Draft removal is unavailable. Unsaved edits
are lost when leaving the screen.

## M1-P3 Word and PowerPoint lectures

From backend run `..\.venv\Scripts\python -m pip install -r requirements.txt`
and restart FastAPI. No database migration or Gemini request is required.
In Teacher Mode, choose Add lecture, then Upload PDF, PPTX or DOCX.
Try a presentation with a blank second slide and a Word file containing a
table. Check the slide and paragraph numbers in the preview, reopen both in
Material library and select them together for a quiz.

PPTX reads slide shapes, grouped text and tables. DOCX reads body paragraphs
including table cells. Blank units are skipped. Speaker notes, headers,
footers, images, OCR and embedded media are outside this phase. Export older
.ppt and .doc files to .pptx or .docx first. Office packages are processed
in-process for the private demo. Defaults are 10 MiB uploaded, 50 MiB
expanded, 3,000 archive entries, 300 slides or 5,000 Word paragraphs and
300,000 extracted characters.

## M1-P4 lecture topics

From backend run `..\.venv\Scripts\python -m alembic upgrade head` and restart
FastAPI. Set GEMINI_API_KEY in backend/.env for new analyses.

1. Open Teacher Mode → Material library and tap a ready lecture's name.
2. Tap Topics. Opening this screen reads saved topics only.
3. Choose Analyze topics to send that lecture's extracted text and source
   segment IDs to Gemini. Use synthetic material for the demo.
4. Tap a page, slide, paragraph or notes label to verify its source. Uncheck
   unwanted topics, save the selection and reopen Topics to verify it.

Selections are per lecture and supply the defaults for new quiz generation.
For an explicit live check with a synthetic three-page PDF, run
`..\.venv\Scripts\python -m pytest -q -s tests/live_topics.py --tb=short`
from backend. This uses Gemini quota and a disposable test database.

## M2-P5 topic controls and single-question regeneration

Run `..\.venv\Scripts\python -m alembic upgrade head` from backend and restart
FastAPI. Analyze the desired lectures, select them in Material library and
open Quizzes. Save or reopen an empty draft. Check the topics for this quiz
before generating. Choose at least one and no more than the question count.
If any lecture has topics, only checked topics and their cited segments
are used. Analyze all lectures you want included. Without analyzed topics,
the original whole-lecture planning flow runs.

Review difficulty, marks and the Source link for each item. Filtered topics
link to their cited segments. Other items can show the whole lecture.
Check the content yourself, especially when topics share a segment.
Save pending edits before choosing Regenerate question. Confirming replaces
one draft question and its answer on success. Check it before finalizing.
To run a synthetic live Gemini check using API quota, run
`..\.venv\Scripts\python -m pytest -q -s tests/live_regeneration.py --tb=short`.

## M3-P1 room creation and joining

From backend run `..\.venv\Scripts\python -m alembic upgrade head` and restart
FastAPI. Open Teacher Mode, Material library, Quizzes and a finalized quiz.
Choose Create room and Copy code. Keep the teacher screen open. Each creation
issues a new code. On two clients open Student Mode, enter the code, synthetic
names and distinct rolls. Verify WAITING and retry with a duplicate roll.
The teacher roster refreshes every three seconds. Choose Start quiz and
compare the deadline on both student screens. Try a third join after start
and confirm it fails. Choose End quiz and confirm both screens close.
Keep these screens open. Reopening rooms, question delivery and submission
are not implemented in M3-P2.


### Try assessment integrity controls

When creating a room choose Relaxed (record only), Standard (warn twice and
submit on event three, the default), or Strict (submit on event one).
The room policy is fixed at creation and shown before the attempt.
In Student Mode, start the quiz, navigate between questions, then press
Home and return. Check the warning and tap the student in the teacher
roster to inspect the recorded time, decision and submission reason.
A screen lock can also produce a background signal. Inactive overlays
alone do not qualify. No grade changes or cheating verdicts are inferred.

After 30 seconds without contact a participant appears disconnected.
By default a student may return on the same device until the deadline.
Optionally choose submission after 60, 120 or 300 seconds without contact.
Disclose this before starting. It applies even to crashes and network loss.

Only use synthetic data. Android requests FLAG_SECURE while the quiz is open.
Capture restrictions vary by OS and device and are unavailable on other
platforms. Answer fields limit clipboard menus and common shortcuts. Input
methods, other devices, abrupt process death and modified clients can defeat
these safeguards. The app cannot determine why a student left, verify
identity or guarantee lockdown. No camera, microphone or app history is read.
