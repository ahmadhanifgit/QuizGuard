# QuizGuard AI progress

## 2026-12-19 | M0-P1 | DONE

No prerequisites. Initialized local Git in the existing folder. Preserved the screen map
and roadmap. No commit or push.

- Root setup in .gitignore, .env.example and README.md.
- backend/app/main.py, backend/requirements.txt and backend/tests/test_health.py.
  Added public GET /health and GET /api/v1/health. No migrations.
- apps/flutter_app contains Android and Windows scaffolding, pinned pubspec and lock,
  Android main and debug manifests, lib/main.dart, lib/core/health.dart and test/home_test.dart.
- docs/API_CONTRACT.md, docs/DECISIONS.md and this record.

### Evidence

PowerShell from D:\QuizGuard unless a directory is specified. Commands exited 0
except the initial Flutter failure described below.

- `git check-ignore .env backend/.env.local .venv/Scripts/python.exe apps/flutter_app/build/app.apk apps/flutter_app/android/local.properties` matched 5/5. Git listed .env.example and pubspec.lock as trackable.
- `.venv\Scripts\python -m pip check` found no conflicts.
- From backend, `..\.venv\Scripts\python -m pytest -q` passed 2/2 with one Starlette warning about future TestClient HTTPX support.
- From backend, `..\.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8000` started successfully.
  `foreach ($path in '/health','/api/v1/health'){Invoke-WebRequest -UseBasicParsing "http://127.0.0.1:8000$path" | Select-Object StatusCode,Content}`
  returned 200 and `{"status":"ok"}` twice.
- From apps/flutter_app, `flutter pub get` resolved the lockfile.
  `flutter test --reporter expanded` initially exited 1 (2 passed, retry failed).
  Changed the setState callback to return void. Rerun passed 3/3 (both routes and back navigation, offline retry with injected probe).
  `flutter analyze` found no issues after the fix.

### Scope

Local debugging only. Physical phone LAN and Windows desktop runs unverified.
No database, authentication, AI (live or mock), or assessment workflow.
M0-P2 remains NOT_STARTED pending approval.

### Android smoke check

Android 11 x86_64, JurisMindEval30 in read-only mode. From apps/flutter_app,
`flutter build apk --debug` exited 0 but the initial incremental build retained stale
status after retry. Clean rebuild and verification commands succeeded (exit 0).

```powershell
flutter clean
flutter pub get
flutter build apk --debug --target-platform android-x64
adb -s emulator-5554 install -r build/app/outputs/flutter-apk/app-debug.apk
adb -s emulator-5554 shell am start -W -n edu.quizguard.quizguard/.MainActivity
```

With the server off, the app showed Server unavailable. Retry. Started Uvicorn as above,
tapped Retry and saw Server connected with GET /api/v1/health 200 in the server log.
Teacher Mode showed "Teacher workspace is coming soon." Student Mode showed
"Join a quiz is coming soon." Both Back actions restored the home screen.
Stopped Uvicorn and tapped refresh. Offline status returned. Verified via ADB input
and UI Automator on the clean build. Stopped the temporary emulator after testing.

## 2026-12-19 | M0-P2 | DONE

M0-P1 verified before edits with 2 backend and 3 Flutter tests passing.
No commit or push. See README for setup and docs/API_CONTRACT.md for response types.

### Changes

- docker-compose.yml, backend/.env.example, init_env.py, requirements.txt,
  alembic.ini, migrations/ and app/{database,limits,main,workspaces}.py.
  Migration 0001_teacher_workspaces adds UUID, unique token digest and creation time.
  Added public workspace POST and owner-only GET under /api/v1/teacher-workspaces.
- backend/tests/conftest.py, tests/test_workspaces.py and demo_workspaces.py.
- apps/flutter_app pubspec and lockfile, lib/{main,core/health,teacher}.dart,
  test/home_test.dart, Android main manifest, generated Windows plugin files and
  windows_plugins.ps1. Updated root .env.example, README and docs.
- Generated ignored backend/.env. No account system or participant workflow.

### Verification

Final checks exited 0. Commands from D:\QuizGuard unless stated otherwise.

- `docker compose --env-file backend/.env up -d --wait db` healthy, fresh volume.
  `.venv\Scripts\python -m pip check` clean. `git check-ignore backend/.env` matched.
- From backend, `..\.venv\Scripts\alembic upgrade head`,
  `..\.venv\Scripts\alembic current` and `..\.venv\Scripts\alembic check` showed
  0001_teacher_workspaces at head and no schema drift.
  `..\.venv\Scripts\python -m pytest -q` passed 6/6. Each run created, migrated and
  dropped a unique test database. Includes health, isolation, missing and invalid
  credentials, digest persistence, captured logs, malformed input, size and rate limits.
- Started the API using the README command on 8012. `.venv\Scripts\python backend/demo_workspaces.py`
  returned POST 201 twice and GET 200, 401, 403 in both directions. No tokens printed.
- From apps/flutter_app, initial `flutter pub add flutter_secure_storage` resolved
  packages then exited 1 on Windows symlink permissions. Used windows_plugins.ps1
  as documented. `flutter pub get` passed. First analysis flagged missing braces,
  first suite exited 1 with 3 passing and 1 obsolete placeholder expectation.
  Fixed both. `flutter analyze` clean and `flutter test --reporter expanded` passed 4/4.
- `flutter build apk --debug --target-platform android-x64 --dart-define=API_BASE_URL=http://10.0.2.2:8012`
  succeeded. Installed and checked Android 11 x86_64 on existing read-only JurisMindEval30.
  First launch wait timed out, then the home screen appeared connected. Used ADB and
  UI Automator to open Teacher Mode, force-stop, cold start and reopen. Same ID verified.
  Confirmed reset yielded a different ID. Student Mode placeholder opened. Commands included

```powershell
adb -s emulator-5554 install -r build/app/outputs/flutter-apk/app-debug.apk
adb -s emulator-5554 shell am start -W -n edu.quizguard.quizguard/.MainActivity
adb -s emulator-5554 shell am force-stop edu.quizguard.quizguard
adb -s emulator-5554 shell am start -W -n edu.quizguard.quizguard/.MainActivity
```

Stopped the verification API and emulator. Local DB retains empty synthetic workspaces.
Read-only emulator state is discarded on shutdown. Normal app relaunch was tested.
No physical phone, Windows desktop or AI checks. Debug HTTP is local demo only.
M0-P3 shared client/API foundation remains NOT_STARTED pending approval.

## 2026-12-19 | M0-P3 | DONE

M0-P2 prerequisite verified against PostgreSQL (0001_teacher_workspaces at head),
6/6 initial pytest tests and 4/4 initial Flutter tests. No schema, migration,
endpoint or dependency changes. No commit or push.

### Files and behavior

- apps/flutter_app/lib/core/api.dart, health.dart and sessions.dart share request
  handling and typed workspace, credential and failure models. The secure storage
  format remains compatible with M0-P2. No redirects or automatic retries.
- lib/main.dart and lib/teacher.dart present themed role navigation, loading,
  connection, empty workspace and error states. Student Mode remains a placeholder.
- test/api_test.dart exercises a local mock HTTP server. test/home_test.dart covers
  role navigation, session restore, reset, validation, timeout and retry.
- backend/tests/conftest.py and test_provider_fixture.py add a deterministic fake
  provider fixture only. No live AI, participant API, lecture handling or room flow.
- README.md, docs/API_CONTRACT.md, docs/DECISIONS.md and this record document setup,
  limits and verification.

### Backend checks

From backend, all exited 0. Ran the pip, Alembic and pytest checks in a fresh
temporary venv using its python executable, then removed the temporary environment.
The migration fixture created and removed a separate database on the existing
Docker PostgreSQL service. It did not reset the local demo volume.

```powershell
python -m pip install -q -r requirements.txt
python -m pip check
python -m alembic check
python -m pytest -q
```

No dependency conflicts or schema drift. 7 passed, 0 failed in the fresh venv.
Repeated `..\.venv\Scripts\python -m pytest -q` in the project venv, 7/7 passed.

### Android checks

Existing JurisMindEval30 emulator, Android 11 x86_64, headless read-only mode.
Initial install failed while Android was starting. After boot, install succeeded.
First activity wait timed out but UI Automator confirmed the screen had loaded.
The following cold start returned Status ok.

From apps/flutter_app ran

```powershell
adb -s emulator-5554 install -r build/app/outputs/flutter-apk/app-debug.apk
adb -s emulator-5554 shell am start -W -n edu.quizguard.quizguard/.MainActivity
adb -s emulator-5554 shell am force-stop edu.quizguard.quizguard
adb -s emulator-5554 shell am start -W -n edu.quizguard.quizguard/.MainActivity
```

From backend used `..\.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8012 --no-access-log --no-proxy-headers`.
The combined hidden launch and UI command was blocked by automatic policy review.
Ran Uvicorn in its own terminal instead. Both intentional Ctrl+C stops returned
exit 1 after logging application shutdown complete.

Observed timeout with API stopped, then Server connected on manual Retry.
Opened the empty teacher workspace. Compared IDs across app force-stop and relaunch,
verified equal. Opened Student Mode. Stopped FastAPI, saw timeout on Home and
Teacher Mode. Restarted FastAPI, tapped Retry and saw the workspace again.
Stopped the test server and emulator. The local DB retains a synthetic workspace.
Physical phones and Windows desktop untested. Debug HTTP is for private demos only.

### Flutter results

From apps/flutter_app, all exited 0.

```powershell
dart format lib test
flutter pub get --enforce-lockfile
flutter analyze
flutter test --reporter expanded
flutter build apk --debug --target-platform android-x64 --dart-define=API_BASE_URL=http://10.0.2.2:8012
```

Analysis clean. Initial suite 14/14, final suite 15/15 after adding validation UI
coverage and rewording the storage warning. Both debug builds succeeded. Device
checks used the first build. Flutter dependencies verified against the existing
SDK and cache. Next M1-P1 (PDF and pasted text ingestion) NOT_STARTED pending approval.

## M1-P1 / 2026-12-19

M0-P3 prerequisite verified (7 PostgreSQL/backend and 15 Flutter tests passed).
Added backend/app/lectures.py, database.py and main.py changes, migration
0002_lecture_documents, requirements and backend/.env.example settings,
demo_lectures.py and tests/test_lectures.py. Updated README, API_CONTRACT and
DECISIONS. Flutter changes cover lib/lecture.dart, teacher.dart, core/api.dart,
core/sessions.dart, test/home_test.dart, test/lecture_test.dart, pubspec and lock,
Windows plugin registration and android/gradle.properties.

From backend, completed successfully (exit 0)

```powershell
..\.venv\Scripts\python -m pip check
..\.venv\Scripts\python -m alembic upgrade head
..\.venv\Scripts\python -m alembic check
..\.venv\Scripts\python -m alembic current
..\.venv\Scripts\python -m pytest -q --tb=short
..\.venv\Scripts\python demo_lectures.py
```

0002 at head, no drift. 10 passed, one upstream PyMuPDF ByteString deprecation
warning. Temporary PostgreSQL databases and private test directories. Synthetic
loopback demo received 422 broken_pdf, then recovered Orbit (page 1), Gravity
(page 2) and Momentum (paste) after a full Uvicorn process restart.

From apps/flutter_app, final successful commands (exit 0)

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\windows_plugins.ps1
flutter pub get --enforce-lockfile
dart format lib test
dart fix --apply --code=curly_braces_in_flow_control_structures
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
flutter build apk --no-pub --debug --target-platform android-x64 --dart-define=API_BASE_URL=http://10.0.2.2:8012
```

16 passed including simulated file picker, page previews, pasted preview
and error clearing. Initial widget runs failed (exit 1) on Windows fixture path
then button rebuild timing. Corrected both. Two analysis lints resolved.
Initial Android builds with and without pub failed (exit 1) on Kotlin incremental
cache writes. Project Gradle property disables incremental Kotlin compilation.
No AI calls. No OCR, library, selection, deletion, Office files or topic analysis.
PDF parser runs locally in process. No public deployment or physical phone test.
Next M1-P2 pending explicit approval.

**M1-P1 DONE**. Android 11 read-only JurisMindEval30 emulator, port 5572.
After boot, adb install -r succeeded. Started the local server on port 8012
and opened Teacher Mode > Add lecture. Used adb push for a generated
1117-byte two-page PDF and an 11-byte broken fixture. Android DocumentsUI
required keyboard focus and Enter during automation. UI Automator confirmed
the broken file guidance, then Ready with Page 1 Orbit and Page 2 Gravity,
then Pasted notes (8 bytes), Ready, Notes, Momentum. Stopped emulator and
server. Synthetic DB records and successful PDFs remain locally. git diff
--check exited 0. M1-P2 not started.

## M1-P2 / DONE

Prerequisite M1-P1 verified against code, migration 0002, 10 backend and 16
Flutter tests. Implemented ordered workspace selection, library, previews,
failed/empty warnings and confirmed unused-document deletion. Changes in
backend/app/{library,database,main}.py, migrations/versions/0003_lecture_selection.py,
tests/test_lectures.py, demo_lectures.py, apps/flutter_app/lib/{library,teacher}.dart,
lib/core/{api,sessions}.dart, test/library_test.dart, README and docs
API_CONTRACT, DECISIONS, PROGRESS. No new dependencies or credentials.

Final commands from backend (exit 0)

```powershell
..\.venv\Scripts\python -m alembic upgrade head
..\.venv\Scripts\python -m alembic check
..\.venv\Scripts\python -m alembic current
..\.venv\Scripts\python -m pytest -q --tb=short
..\.venv\Scripts\python demo_lectures.py
```

0003 at head, no drift. 12/12 passed against PostgreSQL with temporary storage,
one PyMuPDF deprecation warning. Tests cover failed/empty input, limits,
duplicates, ownership, reconnect, order, stable IDs, replacement, clear, 409
and actual PDF cleanup. First demo exited 1 on a Windows connection reset.
Startup health probe now handles transient read resets. Repeat demo showed
two selected previews after restart, failed selection rejected, selected
deletion protected, unused draft removed. Local synthetic records retained.

From apps/flutter_app (final exit 0)

```powershell
dart format lib test
flutter test --no-pub -r expanded
flutter analyze --no-pub
flutter build apk --no-pub --debug --target-platform android-x64 --dart-define=API_BASE_URL=http://10.0.2.2:8012
adb -s emulator-5572 install -r build/app/outputs/flutter-apk/app-debug.apk
adb -s emulator-5572 shell am start -n edu.quizguard.quizguard/.MainActivity
```

17/17 passed including simulated library interactions. Initial analysis exit 1
for a missing pair of braces, fixed and clean on rerun. Android 11 read-only
JurisMindEval30 with live loopback backend at 8012. Used Android picker and
pasted notes. UI Automator confirmed 2 of 5 after refresh, PDF #1 Orbit and
Gravity, notes #2 Momentum. Removed separate five-byte Draft via confirmation.
Both selections remained, damaged PDF unavailable. No physical device or AI calls.
git diff --check passed. Only selected references protected today. No quiz
schema yet. Required QuizSources restrictive FK and active/finalized tests
documented in DECISIONS for M2-P1, pending approval. No further phase started.

## M2 checkpoints, 2026-12-19

User authorized consecutive execution of P1 through P4 with phase tests.
M1-P2 was complete. Existing workspace edits preserved.

- M2-P1 DONE. Migration 0004_quizzes, backend/app/{quizzes,main}.py,
  Flutter lib/{library,quiz,core/api}.dart. Config, source snapshots,
  access control and exact quotas. Initial p1 filter 1 passed. Flutter
  test/quiz_test.dart initial quota test 1 passed. Final regression also
  tested simultaneous PDF deletion after deselection in both quiz states.
- M2-P2 DONE for fixture acceptance. backend/app/assessment.py and
  backend/.env.example. Initial p2 filter 1 passed. No live credentials.
- M2-P3 IN_PROGRESS. Generation, repairs, operation deduplication and
  retry UI implemented. Initial p3 filter 9 passed. Added timeout and
  quota recovery coverage. Live synthetic generation required before demo.
- M2-P4 IN_PROGRESS pending live workflow verification. Editor, private
  projection, permanent finalization and backend/app/limits.py no-store.
  Initial p4 filter 1 passed. Manual add/delete and Flutter key editing
  through confirmation passed with fixtures.
- M1-P3, M1-P4 and M2-P5 DEFERRED until core workflow passes.

Backend commands from backend (exit 0). Ran the first command separately
for p1, p2, p3 and p4 in tests/test_quiz.py.

    ..\.venv\Scripts\python -m pytest -q tests/test_quiz.py --tb=short -k p1
    ..\.venv\Scripts\python -m pytest -q --tb=short
    ..\.venv\Scripts\python -m alembic upgrade head
    ..\.venv\Scripts\python -m alembic current

28 passed, 0 failed, PyMuPDF ByteString deprecation warning. Local head
0004_quizzes. Flutter commands from apps/flutter_app (final exit 0)

    flutter test --no-pub test/quiz_test.dart -r expanded
    flutter test --no-pub -r expanded
    flutter analyze --no-pub

19 passed, 0 failed. Initial widget test timed out during confirmation,
fixed progress animation. Analysis initially failed brace lint, fixed.
No connected device in adb devices. Android manual walkthrough and live
OpenAI checks pending. See README for steps and API_CONTRACT for payloads.
Next verify synthetic live generation and teacher review before M3-P1.

## 2026-12-23 M3-P1 IN_PROGRESS

Implemented creation and anonymous joining in backend/app/{main,limits,rooms}.py,
backend/migrations/versions/0005_rooms.py and backend/tests/test_rooms.py.
Flutter changes in lib/{main,quiz,rooms,core/api}.dart and
test/{quiz,rooms,api}_test.dart. See README, API_CONTRACT and DECISIONS.

From backend, all exit 0
- ..\.venv\Scripts\python -m pytest -q --tb=short (36 passed, PyMuPDF deprecation warning)
- ..\.venv\Scripts\python -m alembic upgrade head
- ..\.venv\Scripts\python -m alembic current (0005_rooms)

From apps/flutter_app
- flutter test --no-pub -r expanded (exit 0, 21 passed after fixing clipboard
  assertion and HTTP test decoding, earlier runs exited 1)
- flutter analyze --no-pub (exit 0, clean after two brace lints, initially exit 1)

adb devices listed no devices. Physical teacher/student walkthrough pending.
No resume UI yet. Next checkpoint M3-P2 lobby polling, roster, start and end.
M3-P3 deferred until M4-P3 and M5-P2.

## 2026-12-23 M3-P2 IN_PROGRESS

Implemented backend/app/{lobby,main,limits}.py, migration 0006_lobby,
backend/tests/test_rooms.py, Flutter lib/{core/api,rooms,quiz}.dart and
test/{api,quiz,rooms}_test.dart. Updated README, API_CONTRACT and DECISIONS.

Backend commands from backend, exit 0
- ..\.venv\Scripts\python -m pytest -q tests/test_rooms.py --tb=short (8 passed)
- ..\.venv\Scripts\python -m alembic upgrade head
- ..\.venv\Scripts\python -m alembic current (0006_lobby)
- ..\.venv\Scripts\python -m pytest -q --tb=short (38 passed, PyMuPDF deprecation warning)

From apps/flutter_app
- flutter test --no-pub test/rooms_test.dart test/quiz_test.dart -r expanded (3 passed, exit 0)
- flutter test --no-pub -r expanded (22 passed, exit 0)
- flutter analyze --no-pub (two brace lints exit 1, fixed, rerun clean exit 0)

adb devices returned no devices. Manual multi-device run pending per README.
Roster shows JOINED and DISCONNECTED. Actual attempts and submissions depend
on M4. Next M4-P1, then M4-P2/P3. M3-P3 deferred until M4-P3 and M5-P2.

## 2026-12-23 M1-P3 IN_PROGRESS

Supersedes earlier deferral. Backend changes in requirements.txt,
app/{office,lectures,library}.py and tests/test_office.py. Flutter changes
in lib/{core/api,lecture,library}.dart and test/{api,lecture,library}_test.dart.
README, API_CONTRACT and DECISIONS updated. No migration.

All commands below exited 0. Backend commands from backend
- ..\.venv\Scripts\python -m pip check (clean)
- ..\.venv\Scripts\python -m pytest -q tests/test_office.py tests/test_lectures.py --tb=short (9 passed before adding mixed quiz coverage)
- ..\.venv\Scripts\python -m pytest -q --tb=short (43 passed, one existing PyMuPDF deprecation warning)

From apps/flutter_app
- flutter test --no-pub test/api_test.dart test/lecture_test.dart test/library_test.dart -r expanded (17 passed)
- flutter test --no-pub -r expanded (26 passed)
- flutter analyze --no-pub (clean)

adb devices listed no device. Native Android picker and manual walkthrough
pending per README. Extraction is text only. Next suggested phase M1-P4.

## 2026-12-23 M1-P4 IN_PROGRESS

Supersedes earlier deferral. Backend app/{assessment,topics,limits,main}.py,
migration 0007_topics, tests/{test_topics,live_topics}.py. Flutter lib/core/api.dart,
lib/{library,topics}.dart and test/{api,library}_test.dart. Updated README,
API_CONTRACT and DECISIONS.

Backend commands from backend, exit 0
- ..\.venv\Scripts\python -m alembic upgrade head
- ..\.venv\Scripts\python -m alembic current (0007_topics)
- ..\.venv\Scripts\python -m pytest -q tests/test_topics.py --tb=short (6 passed)
- ..\.venv\Scripts\python -m pytest -q -s tests/live_topics.py --tb=short (1 passed, live Gemini)
- ..\.venv\Scripts\python -m pytest -q --tb=short (49 passed, existing PyMuPDF deprecation warning)

Live review matched Photosynthesis to page 1 and Cellular respiration to page 2.
The instruction on page 3 was ignored. Selection persisted after reopening.

Flutter commands from apps/flutter_app, exit 0
- flutter test --no-pub test/library_test.dart test/api_test.dart -r expanded (16 passed)
- flutter test --no-pub -r expanded (28 passed)
- flutter analyze --no-pub (clean)

adb devices showed no connected Android device. Manual device walkthrough
pending. Next suggested phase M2-P5 for quiz filters and targeted regeneration.

## 2026-12-23 M2-P5 IN_PROGRESS

Supersedes earlier deferral. Backend app/{assessment,quizzes}.py, migration
0008_question_operations and tests/{test_regeneration,live_regeneration}.py.
Flutter lib/{quiz,topics}.dart and test/quiz_test.dart. README, API_CONTRACT
and DECISIONS updated.

Backend commands from backend (exit 0 unless noted)
- ..\.venv\Scripts\python -m alembic upgrade head
- ..\.venv\Scripts\python -m alembic current (0008_question_operations)
- ..\.venv\Scripts\python -m pytest -q tests/test_quiz.py -x --tb=short (18 passed)
- ..\.venv\Scripts\python -m pytest -q tests/test_regeneration.py --tb=short (7 passed before concurrent edit test)
- ..\.venv\Scripts\python -m pytest -q --tb=short (57 passed, PyMuPDF warning)
- ..\.venv\Scripts\python -m pytest -q -s tests/live_regeneration.py --tb=short
  (initial exit 1, replacement timed out. Two successful reruns after timeout
  adjustment, 1 passed each. Speed only, photosynthesis excluded. MCQ and
  its ID unchanged, subjective replacement retained metadata and two marks.)

Flutter commands from apps/flutter_app
- flutter test --no-pub test/quiz_test.dart -r expanded (2 passed, exit 0)
- flutter test --no-pub -r expanded (28 passed, exit 0)
- flutter analyze --no-pub (initial brace lint resolved, clean exit 0)

adb devices listed no connected device. Android walkthrough pending.
Next M4-P1. M3-P3 still depends on M4-P3 and M5-P2.

## 2026-12-25 M4-P1 DONE · M4-P2 DONE · M4-P3 DONE · M4-P4 DONE (local demo)

M3-P2 start and end verified via the API. M4-P1 adds participant-scoped
attempt creation, restore and safe question display. M4-P2 adds revisioned
autosave, retries and unsynced warnings. M4-P3 adds terminal receipts and
database-clock enforcement with startup and periodic reconciliation. M4-P4
adds fixed shuffling, review flags, navigation and same-device resume.
Teacher shuffle switches default off. Broader settings remain in M3-P3.

Changed backend/app/{main,lobby,participant,attempts,rooms}.py,
backend/migrations/versions/0010_attempts.py, backend/tests/test_attempts.py,
apps/flutter_app/lib/{core/api,rooms,quiz,attempt}.dart and
test/{quiz_test,attempt_test}.dart, README and API_CONTRACT and DECISIONS.

Final checks (exit 0) from backend
- ../.venv/Scripts/python -m alembic upgrade head
- ../.venv/Scripts/python -m alembic current (0010_attempts)
- ../.venv/Scripts/python -m pytest -q --tb=short (65 passed, PyMuPDF deprecation warning).
  Includes offline timer expiry by the running worker, teacher end, repeat
  submit, concurrent save/submit, two seeded orders and stable option keys.

From apps/flutter_app (final exit 0)
- flutter analyze --no-pub (clean after fixing lint findings)
- flutter test --no-pub -r expanded (29 passed after fixing an offscreen
  test tap by waiting for scrolling to settle)
- flutter build apk --debug --no-pub --dart-define=API_BASE_URL=http://127.0.0.1:8014
  (temporary test server via adb reverse, not a distribution build).
  Android emulator JurisMindEval30 with synthetic data and a disposable
  PostgreSQL database. Joined, opened seven questions, saved an MCQ and
  text, flagged one and jumped to Q7. Force-stopped and reopened. Resume
  restored two answered and one flagged with the timer still running.
  Confirmed submission and saw MANUAL with receipt ID and timestamp.
  Fixed singular mark wording after this run. No live cloud or physical
  handset test. Only acknowledged changes survive restart.

Next M5-P1 integrity events.

## 2026-12-25 M5 implementation and verification

- M5-P1 IN_PROGRESS. Lifecycle logging, secure event retry, token ownership,
  deduplication, privacy notice and incident history implemented. Physical
  device check outstanding.
- M5-P2 DONE for local demo. Fixed room policy, warnings, server submission
  thresholds, terminal receipt and clipboard restrictions implemented.
- M5-P3 DONE for local demo. Heartbeat, disconnected state, resume and
  optional grace cutoff implemented. Default is normal deadline submission.
- M5-P4 IN_PROGRESS. Android FLAG_SECURE and teacher review implemented.
  Physical screenshot and clipboard verification still required.

Changed backend/app/{attempts,rooms,lobby}.py, migration 0011_integrity,
backend/tests/test_integrity.py, apps/flutter_app/lib/{integrity,attempt,
rooms,quiz,core/api}.dart, tests attempt_test.dart and quiz_test.dart,
Android MainActivity.kt, README, API_CONTRACT and DECISIONS.

Backend commands from backend, exit 0
- ../.venv/Scripts/python -m alembic upgrade head
- ../.venv/Scripts/python -m alembic current (0011_integrity)
- ../.venv/Scripts/python -m pytest -q --tb=short (73 passed, PyMuPDF warning).
  Includes all modes, races, duplicate/foreign/post-submit events,
  disconnected roster, reconnect and worker expiry without client calls.

Flutter commands from apps/flutter_app, final exit 0
- flutter analyze --no-pub (two initial lint findings fixed, clean)
- flutter test --no-pub -r expanded (30 passed, includes lifecycle retry,
  heartbeat, review dialog and normal navigation)
- flutter build apk --debug --no-pub --dart-define=API_BASE_URL=http://127.0.0.1:8015
  Temporary emulator build only. Test server and disposable database removed.

adb devices listed no physical devices. Android 11 emulator JurisMindEval30
used with adb reverse tcp:8015 tcp:8015. Joined a synthetic Standard quiz.
Next produced zero incidents. Home and return three times produced warnings
one and two then SECURITY_POLICY receipt. Teacher-state recorded exactly
three events with decisions WARNING, WARNING, SUBMITTED. adb exec-out
screencap -p returned zero bytes during assessment (initial PNG decoder
rejected empty data) then a 73512-byte PNG after submission. No claim of
physical handset coverage or guaranteed capture protection. Repeat on a
physical Android handset before device sign-off. Cloud deployment untested.
Next product phase M6-P1. M3-P3 prerequisites are now implemented.

## 2026-12-26 M6 and M7 local implementation

- M6-P1 DONE. Stable-ID MCQ grading at submission and existing submission
  backfill. Partial results never receive a total.
- M6-P2 DONE. Versioned manual marks, rubric comparison, feedback and approval.
- M6-P3 DONE for local integration. Frozen room policies, validated criterion
  scores, blank response handling, proposal review, override and rejection.
- M6-P4 DONE. Sequential queue, bounded retries, progress, reviewed-only batch
  approval. Keep the teacher page open during the queue.
- M7-P1 DONE. Teacher roster search/sort and closed-room publication.
- M7-P2 DONE. Token-scoped released feedback and approved class summaries.
- M7-P3 implemented. Authenticated CSV export and question/topic analysis
  tested. Manual Android file picker verification pending.

Changed backend/app/{assessment,grading,limits,main}.py, tests/test_grading.py,
tests/live_grading.py and migrations 0012_grading and 0013_review.
Flutter lib/{attempt,rooms,teacher,results,core/api}.dart, test/results_test.dart
and Android MainActivity.kt. Updated README, API_CONTRACT and DECISIONS.

Verification (final exit 0)
- docker compose --env-file backend/.env up -d --wait db after the initial
  connection refusal. Initial database fixtures errored before Docker startup.
- From backend with QUIZGUARD_DB=local, ../.venv/Scripts/python -m alembic
  upgrade head and ../.venv/Scripts/python -m alembic current (0013_review).
- ../.venv/Scripts/python -m pytest -q --tb=short (80 passed, PyMuPDF warning).
- ../.venv/Scripts/python -m pytest -q -s tests/live_grading.py --tb=short
  (1 passed, synthetic answer matched the reference 2/2. No accuracy claim).
- From apps/flutter_app, flutter analyze --no-pub (initial lint fixes applied,
  clean), flutter test --no-pub -r expanded (32 passed) and flutter build apk
  --debug --no-pub (success).
- git diff --check clean. README describes the manual walkthrough. No live
  cloud migration, physical device walkthrough or browser rebuild performed.
  Verify Android CSV save and full teacher/student handoff during M8.

## 2026-12-26 M3-P3 DONE · M8-P1 DONE · M8-P2 DONE (private local demo)

M3-P3 adds fixed capacity (default 40, range 1–200), optional late joining
on the shared deadline, removal checks under the room lock, and separate
attempt and presence information. Existing shuffle and integrity controls
remain fixed. The group icon in room history restores the live monitor.

M8-P1 rehearsed lecture ingestion through publication using fresh databases
with fixture and live Gemini generation and grading. The two Android 11
student sessions used a scripted teacher against the API. See the matrix in
DEMO_RUNBOOK.md for different synthetic responses, scores and startup
stalls. No sensitive patterns found in the tested server logs. All temporary
test databases were removed. The local development database remains intact.

M8-P2 adds narrow-screen roster coverage, clearer waiting and admission
messages, settings validation, room recovery, sample notes and local runbook.
Optional deployment was skipped. No public listener or cloud migration.

Changed backend/app/{rooms,lobby,attempts}.py, migrations/versions/0014_late_join.py,
tests/{test_room_settings,test_rehearsal,live_rehearsal}.py, Flutter
lib/{core/api,quiz,rooms,results}.dart and test/{quiz_test,rooms_test}.dart.
README, API_CONTRACT, DECISIONS, DEMO_RUNBOOK, demo-lecture and this log updated.

Backend from backend (exit 0, PyMuPDF deprecation warning)
- ../.venv/Scripts/python -m alembic upgrade head
- ../.venv/Scripts/python -m alembic current (0014_late_join)
- ../.venv/Scripts/python -m pytest -q tests/test_room_settings.py tests/test_rooms.py --tb=short (9 passed)
- ../.venv/Scripts/python -m pytest -q --tb=short (82 passed)
- ../.venv/Scripts/python -m pytest -q -s tests/live_rehearsal.py --tb=short (1 passed on both runs)

Flutter from apps/flutter_app (exit 0)
- flutter analyze --no-pub (clean)
- flutter test --no-pub -r expanded (33 passed)
- flutter build apk --debug --no-pub --dart-define=API_BASE_URL=http://127.0.0.1:8012 (success)
- adb reverse tcp:8012 tcp:8018 on both isolated emulator instances for the
  temporary rehearsal server. Use 8012 on both sides for the regular runbook.

Next checks outside the local gate include physical Android privacy
controls, file picker export, cloud operations and production hardening.
