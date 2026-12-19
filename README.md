# QuizGuard AI

Local university demo, M0-P3. Teacher Mode opens an anonymous workspace. Student Mode remains a placeholder. Use synthetic data only.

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



