# Health API

GET /health and GET /api/v1/health both return HTTP 200 with application/json
`{"status":"ok"}`. Both are public and accept no request body. They report process
liveness only. Flutter checks the versioned path at launch and on manual refresh.
The generated contract is available at /openapi.json.

## Anonymous workspace API

Both routes accept an empty body and no query parameters. Use the versioned prefix.

- POST /api/v1/teacher-workspaces is public. HTTP 201 returns id (UUID),
  created_at (timestamp) and management_token once with Cache-Control no-store.
  Each call creates a different workspace. Never automatically repeat a lost response.
- GET /api/v1/teacher-workspaces/{workspace_id} requires Authorization with
  the Bearer scheme and the management token. HTTP 200 returns only id and created_at.
  The token remains usable for access. It cannot be retrieved again.

Errors use `{"error":{"code":"workspace_denied"}}` with the relevant code below.

| HTTP | Code | Meaning |
| --- | --- | --- |
| 401 | invalid_credential | Missing or malformed bearer credential |
| 403 | workspace_denied | Unknown workspace, wrong or foreign credential |
| 413 | body_too_large | Exceeds MAX_BODY_BYTES (1024) |
| 422 | invalid_request | Unexpected input or malformed ID |
| 429 | rate_limited | Retry after 60 seconds |
| 503 | database_unavailable | Database operation failed |

Limits are per client IP, per process, in one-minute windows.
WORKSPACE_CREATIONS_PER_MINUTE defaults to 20, WORKSPACE_READS_PER_MINUTE to 120.
Health remains public and independent. Restart the API after changing backend/.env.
Never log authorization headers, creation responses or database credentials.

## M0-P3 client rules

The wire contract and migration remain unchanged. The shared Flutter client validates
the response shape and requires the restored workspace ID to match the requested ID.
Public health and creation calls carry no Authorization header. Only a teacher credential
bound to the configured origin can authorize that workspace read. Redirects are rejected.
Participant credentials are a separate type reserved for future use. No participant
endpoint is enabled. Responses over 64 KiB are rejected by this client.

Offline, timeout, rate limit and server failures support manual retry. Validation,
access denial and malformed responses surface fixed messages without echoing a response
body. Creation has no automatic retry. Health has a 4-second deadline and workspace calls
have an 8-second deadline, including reading the response.
