# QuizGuard local demo

This is a private university prototype. Use synthetic notes, names, rolls and responses. The local Android app, API and PostgreSQL database are the tested components. This workflow needs no public listener or cloud database.

## Prepare the host

Use Windows PowerShell, Docker Desktop with Linux containers, Python 3.15, Flutter 3.50 with Dart 3.14, JDK 21, an Android SDK and two Android devices or emulators. Start at the project root. Follow the README's first-time environment steps if the virtual environment or backend/.env is missing. Keep the existing password when reusing a PostgreSQL volume. Supply GEMINI_API_KEY only in backend/.env for live generation and AI grading. GEMINI_MODEL is optional. Never include provider secrets in Flutter, logs or screenshots.

```powershell
docker compose --env-file backend/.env up -d --wait db
Set-Location backend
$env:QUIZGUARD_DB = 'local'
../.venv/Scripts/python -m alembic upgrade head
../.venv/Scripts/python -m alembic current
../.venv/Scripts/python -m uvicorn app.main:app --host 127.0.0.1 --port 8012 --no-access-log --no-proxy-headers
```

Expect 0014_late_join. In a second terminal at the project root, verify health and build the local client.

```powershell
Invoke-RestMethod http://127.0.0.1:8012/api/v1/health
Set-Location apps/flutter_app
flutter pub get
flutter build apk --debug --dart-define=API_BASE_URL=http://127.0.0.1:8012
adb devices
```

Repeat for each device, replacing the example serial with the exact identifier from adb devices. Use a separate teacher workspace on another device or switch roles on a dedicated demo device before the timed attempt. For a three-screen rehearsal use one teacher and two students.

```powershell
$device = 'emulator-5554'
adb -s $device reverse tcp:8012 tcp:8012
adb -s $device install -r build/app/outputs/flutter-apk/app-debug.apk
```

Open QuizGuard and verify **Server connected**. Reapply the reverse mapping after reboot or USB reconnection. Keep the same API origin and teacher installation to reopen the workspace. The earlier temporary browser preview is separate.

## Demonstrate the workflow

1. In Teacher Mode, paste [the operating systems lecture](demo-lecture.txt), select it in the library and create a quiz. Use five questions, ten marks, 60% MCQ, 60% theory, Medium and 20 minutes. Check all three keys, both written answers and rubric totals against the notes. Edit one question, save and finalize.
2. Set two seats, Strict mode, shuffling and late joining. Leave the optional disconnect cutoff off. Create the room. Explain that moving the app to the background can submit immediately, including on screen lock. The teacher can return via **Grading & results → group icon**.
3. Join with two distinct synthetic rolls. To demonstrate removal, release one registration before start, check its token no longer works, then rejoin. Start once. For a late-entry variant leave one seat vacant until after start. Compare deadlines, not device clocks. The code remains visible to the teacher for late entry.
4. Start both attempts. Select different answers and wait for Saved. Submit the first manually. On the second, use Home and resume. Check the second receipt and teacher incident detail. Disconnection alone does not count as a background event.
5. End the room. In **Grading & results** choose a policy, confirm it, select both submissions and grade. Stay on the page. Review each answer, edit one proposal, and verify the total. If the provider fails, retry pending work or assign manual marks. Mark each submission reviewed and approve the batch. Verify **My result** still says pending.
6. Publish one result and verify the other remains pending. Publish the remainder. Compare both students' totals and comments to the roster, inspect the approved-only analytics and save the CSV to a private location. Scores are distinct from integrity signals.
7. For a timeout rehearsal use a separate one-minute room. Save an answer then force-close the student app. With the default connection setting, the roster shows disconnected after 30 seconds. Wait until the shared deadline plus a sweep interval (five seconds). Resume using the original device and credentials and verify TIME_EXPIRED. Strict mode can submit first if the OS reports a background transition, so use Relaxed for this scenario.

## Repeatable checks and safe reset

From backend, run the following on a local disposable PostgreSQL test host. The suite creates and drops its own uniquely named test database. Use only the explicit live command when provider quota is available. It sends synthetic lecture content and a sample answer.

```powershell
../.venv/Scripts/python -m pytest -q --tb=short
../.venv/Scripts/python -m pytest -q -s tests/live_rehearsal.py --tb=short
```

From apps/flutter_app run `flutter analyze --no-pub` and `flutter test --no-pub -r expanded`. The automated rehearsal fixes one reviewed rubric to make the reference scores reproducible. The two submitted totals are 8 and 0 out of 10. The approved mean is 4.

For manual repetition, close the old room and create a new one. Do not erase workspace credentials, private_storage or shared volumes. Stop the API with Ctrl+C and stop the local database with `docker compose --env-file backend/.env stop db` from the root. For fully disposable manual runs use a separate checkout and a new Compose project name with its own volume, after stopping the original local database. Check the project and volume before retiring any demo data. Forgetting a workspace only removes device access.

## Reliability and remaining work

### Rehearsal matrix, 26 December 2026

| Environment | Provider | Check | Observed |
| --- | --- | --- | --- |
| Windows, local PostgreSQL 17, FastAPI | Fixture | Fresh migrations, 3 MCQs and 2 written questions, answer isolation, autosave, teacher review and publication | 8/10 and 0/10. Mean 4/10. |
| Same disposable API workflow | Live Gemini | Generated from the sample, corrected a rubric, graded a written answer, manually confirmed the score with revised feedback, approved and published | Same results. All assertions passed, including checks against captured logs. |
| Two independent Android 11 emulator sessions, JurisMindEval30, local debug APK | Live Gemini with scripted teacher API and Android student screens | Both joined before start and displayed the same deadline. One answered one MCQ and one written question and submitted manually. The other saved one incorrect answer, switched to Home and triggered Strict submission. | Pending before release, then 4/10 and 0/10 with separate comments. Teacher mean 2/10 and one incident. Different answers explain the different totals. |
| FastAPI and disposable PostgreSQL | Fixture | Disconnect and reconnect, timeout without a client call, optional grace policy, last-seat race, removal, late join and submission races | Passed in the regression suite. |

Running two emulators alongside Gradle caused slow startup and temporary
Android System UI stalls. Finish building first. On a constrained host,
stagger emulator boots. The rehearsal paused one emulator at a time for
part of the walkthrough. Both used separate participant tokens and the
same server clock. No real handset, cloud deployment or load test was used.

The app uses anonymous local bearer credentials. There is no account recovery for anonymous teachers. Protect the device, database, logs and CSV exports. API logging should stay free of bodies and credentials. An unsaved draft can disappear on process exit. Keep the batch page open and reselect pending submissions after interruption. AI output requires teacher review. Signal delivery and capture restrictions vary by platform, and a background event is not proof of cheating.

Before deployment, verify real handset screen capture and clipboard behavior, the system CSV picker, backups and restoration, deletion/retention rules, access controls, HTTPS, provider spending limits and recovery. Rehearse separately against any intended cloud environment. Nothing in this runbook publishes the prototype.
