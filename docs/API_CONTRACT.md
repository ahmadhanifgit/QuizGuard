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

## M1-P1 lecture ingestion

All paths below use /api/v1 and require workspace_id (UUID query parameter)
and the workspace management Bearer header. No credentials in URLs.
POST bodies are raw bytes. Authentication precedes streamed body collection.

- POST /lectures/upload accepts application/pdf and X-Filename (percent-encoded
  basename ending in .pdf, up to 200 decoded characters).
- POST /lectures/text accepts text/plain UTF-8. Leading and trailing whitespace
  is trimmed. size_bytes counts the original bytes.
- GET /lectures returns 200 and an array of summaries, newest first.
- GET /lectures/{document_id} returns 200 and a detail, or 404 for missing
  or other-workspace documents. Incorrect workspace credentials give 401/403.

Summaries contain id, filename, format (text or pdf), size_bytes, created_at,
status (READY or FAILED) and nullable error code. Details add ordered segments
with id, page (one-based or null for notes), text. Blank pages are omitted.
POST success returns 201 and a READY detail. Processing is synchronous.
The client displays processing during submission. No polling or automatic retries.

Errors follow the workspace envelope. 413 body_too_large, 415 pdf_required
or text_required, 422 empty_pdf or invalid_text reject input before persistence.
422 broken_pdf, encrypted_pdf, no_selectable_text and PDF lecture_too_long
leave FAILED metadata with no file or segments. Export an unlocked, searchable PDF,
split long documents, or paste notes. Overlong pasted text gives 422 lecture_too_long
without a record. Storage and database failures return 503.

## M1-P2 material library

Same /api/v1 prefix, workspace_id query and teacher Bearer credential as
ingestion. Existing list and detail responses remain unchanged.

- GET /lectures/library returns 200 with items (summaries plus selectable),
  limit and document_ids in saved selection order. Items sort newest first,
  breaking ties by UUID. GET /lectures/{document_id} supplies the original
  ordered segment IDs, page numbers and text for each preview.
- PUT /lectures/selection takes JSON {"document_ids":["<uuid>","<uuid>"]}.
  HTTP 200 echoes the saved UUIDs. One workspace has one current selection.
  The entire ordered set replaces the previous selection atomically.
  Empty, duplicate, over-limit, failed or blank inputs return 422 invalid_request.
  Missing or foreign IDs return 404 not_found. Validation leaves prior choices intact.
- DELETE /lectures/selection explicitly clears the saved input (200, empty
  document_ids). An empty set cannot be submitted as quiz sources.
- DELETE /lectures/{document_id} removes an unused READY or FAILED document.
  404 for missing or foreign IDs, 409 lecture_in_use for a protected document.
  200 returns removed=true and cleanup_pending=false. If private file removal
  fails after commit, cleanup_pending=true means an operator needs to remove
  the orphaned UUID.pdf from backend/private_storage after verifying no row exists.
  Never retry the deletion to clean a file.

## Teacher quizzes under /api/v1/quizzes

All routes require workspace_id query and teacher Bearer token. Responses
are private (no-store). Foreign IDs return 404. Invalid input returns 422,
stale or locked edits 409 and rate limits 429. Validation and provider
issues can include a top-level issues array of safe messages.

- GET collection returns items with id, title and status. POST creates (201).
  GET /{id} reads and PUT /{id} replaces settings on an empty draft.
  Body fields are title, instructions, custom, count (1-30), marks
  (count to 3000), minutes (1-120), difficulty (Easy/Medium/Hard/Mixed),
  mcq and theory (integer percentages), document_ids (ordered UUIDs).
  Response includes id, config, status, version, assessment_id, quotas
  and questions. Quotas order is MCQ theory, MCQ conceptual, subjective
  theory, subjective conceptual.
- POST /{id}/generate accepts version and operation_id (UUID). Reuse that
  ID after a transport interruption. A completed replay returns current
  draft data. A failed operation replays its issues. Use a fresh ID after
  fixing a failure. Three starts per minute per workspace, five-minute
  stale operation expiry on the next request.
- PUT /{id}/questions accepts version and the complete questions array
  (1-30). Each entry has index (zero based), kind (MCQ or Subjective),
  nature (Theory or Conceptual), difficulty (single level), source
  (document UUID string), topic, stem, marks, options, correct, answer
  and rubric. MCQ requires four choices and correct 0-3 with empty answer
  and rubric. Subjective requires options [], correct -1, model answer
  and rubric entries with criterion and points. Array order sets index.
  A 200 containing confirm_config alone means no write. Show settings
  and resubmit the same revision with confirm true after approval.
- POST /{id}/finalize takes version and returns the frozen record with
  assessment_id. Identical repeats return the same record. The internal
  student_view projection omits teacher fields. No student route yet.
