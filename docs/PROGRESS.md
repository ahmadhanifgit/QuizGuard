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
