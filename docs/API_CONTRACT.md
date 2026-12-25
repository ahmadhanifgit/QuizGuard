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

- POST /lectures/upload requires X-Filename (percent-encoded basename, up
  to 200 decoded characters) and matching Content-Type. Supported pairs
  are .pdf with application/pdf, .pptx with
  application/vnd.openxmlformats-officedocument.presentationml.presentation
  and .docx with application/vnd.openxmlformats-officedocument.wordprocessingml.document.
- POST /lectures/text accepts text/plain UTF-8. Leading and trailing whitespace
  is trimmed. size_bytes counts the original bytes.
- GET /lectures returns 200 and an array of summaries, newest first.
- GET /lectures/{document_id} returns 200 and a detail, or 404 for missing
  or other-workspace documents. Incorrect workspace credentials give 401/403.

Summaries contain id, filename, format (text, pdf, pptx or docx), size_bytes, created_at,
status (READY or FAILED) and nullable error code. Details add ordered segments
with id, page (one-based for PDF, otherwise null) and text. PPTX adds slide
and DOCX adds paragraph, both one-based. Empty units retain their position
in the numbering but are omitted from the response.
POST success returns 201 and a READY detail. Processing is synchronous.
The client displays processing during submission. No polling or automatic retries.

Errors follow the workspace envelope. 415 unsupported_lecture means an invalid
name or MIME mismatch. For Office files, 415 pptx_required or docx_required
rejects invalid signatures. Invalid packages and missing readable text give
422 broken_pptx, broken_docx, empty_pptx or empty_docx. Oversized extracted
content gives 422 lecture_too_long. Parsing failures retain FAILED metadata
without the file or partial segments. Zero-byte uploads leave no record.
Other errors include 413 body_too_large, 415 pdf_required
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
  and questions. Teacher details include question_ids in question order,
  source_names by document ID, topics with document_id and source_ids,
  and selected_topic_ids (null for unfiltered generation).
  Quotas order is MCQ theory, MCQ conceptual, subjective
  theory, subjective conceptual.
- POST /{id}/generate accepts version and operation_id (UUID). Reuse that
  ID after a transport interruption. A completed replay returns current
  draft data. A failed operation replays its issues. Use a fresh ID after
  fixing a failure. Three starts per minute per workspace, five-minute
  stale operation expiry on the next request.
- Generation also accepts optional topic_ids (distinct UUIDs from the draft
  documents). Omission uses saved lecture choices if topics exist. Empty,
  unknown or impossible selections return 422 issues before provider use.
- POST /{id}/questions/{question_id}/regenerate takes version and operation_id.
  The same operation limits apply. Use the question UUID from the current
  detail. Success returns the updated draft with a new target question ID.
  Other questions retain their IDs. Invalid output leaves the draft unchanged.
  Reusing the operation for another target or version returns 409.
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

## Rooms (M3-P1)

- POST /api/v1/rooms?workspace_id={uuid} with teacher Bearer and JSON
  `{"assessment_id":"<uuid>"}` returns 201 with code, room_id, state,
  title, minutes, participant_limit and expires_at. Only finalized assessments
  owned by the workspace qualify. Other assessments return 404.
- POST /api/v1/rooms/join accepts public JSON
  `{"code":"ABC23456","name":"Sample Student","roll":"R12"}`.
  Returns 201 with the same metadata excluding code, plus participant_id
  and a one-time participant_token. Store securely. No quiz content or roster.
- Errors use error.code. Invalid input returns 422, unavailable codes 404
  room_unavailable, duplicate or full 409 duplicate_roll or room_full,
  and excessive join attempts 429 rate_limited.

## M3-P3 room settings and monitoring

POST /api/v1/rooms accepts participant_limit (integer 1–200, default 40),
allow_late_join (boolean, default false), shuffle_questions, shuffle_options,
integrity_mode and grace_seconds. Settings are fixed on creation. Room
snapshots include the settings. An active late join returns start_at,
deadline_at, server_time, instructions and marks. The room cutoff remains
unchanged. Duplicate registrations and the seat cap still apply. The teacher
can remove a registration with POST /rooms/{id}/remove/{participant_id}
under /api/v1 only while waiting. Its token becomes invalid.

Teacher roster entries separate attempt_status (NOT_STARTED, IN_PROGRESS,
SUBMITTED) from connection status. Last contact and incidents are visible
to the teacher. The monitor omits answer content and grading keys.

## M3-P2 lobby

Under /api/v1, teacher Bearer and workspace_id query are required for
GET /rooms/{room_id}/teacher-state and POST /rooms/{room_id}/start or /end.
No body required. Responses include room metadata, code and roster entries
(participant_id, name, roll, joined_at, last_seen_at, status). Starting an active
room and ending a closed room preserve timestamps. Restarting a closed room
or ending a waiting room returns 409 room_transition.

GET /participant/room-state uses the participant Bearer alone. The token
selects the room. No code, roster or questions. Only ACTIVE includes marks
and instructions. All snapshots contain server_time, state, start_at,
deadline_at and closed_at (nullable lifecycle times, ISO 8601).

## M1-P4 lecture topics

GET, POST and PUT /api/v1/lectures/{document_id}/topics require the teacher
Bearer and workspace_id query. All successes return HTTP 200 and an object
with document_id and ordered topics containing id, title, source_ids (segment
UUIDs in this document) and included. Responses are no-store.

GET returns an empty list before analysis. POST takes no body and analyzes
once or returns existing results. PUT replaces the included set using
{"included_ids": [...]} with distinct topic UUIDs from this document.
An empty list excludes all. Unknown IDs fail with 422 without changing state.
Foreign or missing documents give 404. POST can return 422 topic_input_too_long,
429 rate_limited, or an issues list for quota (429) and provider errors (502).


### M4 participant attempts

Room creation accepts optional booleans `shuffle_questions` and `shuffle_options`
(default false). Cloud student profile includes the signed-in student's id.
All routes below use a participant bearer under `/api/v1/participant/attempt`.
The token determines the participant and room. No attempt ID is accepted as
an ownership selector.

- POST creates or restores. GET and GET /questions read the same snapshot.
  Includes attempt_id, status, deadline_at, server_time, submitted_at and
  submit_reason. In progress includes questions (id, kind, stem, marks,
  options with id and label) and the caller's saved answers.
- PUT /answers/{question_id} replaces one answer with revision (initially 0),
  option_id or answer_text (5000 characters maximum), and review (default
  false). Null clears. Returns revision and saved_at. On 409 stale_revision
  read the current answer before retry. Invalid selections return 422.
- POST /submit returns the terminal receipt. Repeated submissions preserve
  attempt_id, submitted_at and submit_reason. Terminal reads omit questions
  and answers. Closed writes and unavailable attempts return 409.


### M5 integrity controls

POST /api/v1/rooms accepts integrity_mode (Relaxed, Standard by default,
or Strict) and grace_seconds (null by default, integer 60 through 3600).
Immutable room settings are returned in room and attempt snapshots.
Teacher roster entries add incidents (kind, recorded_at, decision),
submitted_at and submit_reason. Decisions are RECORDED, WARNING or SUBMITTED.
The length of incidents is the count. The roster shows DISCONNECTED after
30 seconds without contact and SUBMITTED for terminal attempts.

Participant bearer routes under /api/v1/participant/attempt

- POST /heartbeat takes no body. Send every 10 seconds while foregrounded.
- POST /violations takes attempt_id and event_id UUIDs and kind BACKGROUND.
  The token selects the attempt. A mismatched ID returns 409. Retrying
  the same event does not create an extra incident.
- Both return status, attempt_id, server_time, deadline_at, incident_count,
  integrity_mode, grace_seconds, submitted_at and submit_reason. Terminal
  attempts return the existing receipt without new incidents. No questions,
  answer data or teacher roster are included in these responses.
- SECURITY_POLICY denotes a background threshold. CONNECTION_POLICY denotes
  absence beyond the configured cutoff. Neither is a misconduct finding.


### M6 and M7 grading and results

Under /api/v1/teacher, all requests require a teacher bearer and workspace_id
query. Responses use no-store. Room and attempt IDs below are UUIDs.

- GET /rooms lists accessible rooms. GET /rooms/{rid}/results returns room
  state, policy, versions, students, stats, questions and topics. Incomplete
  totals are null. GET /rooms/{rid}/results.csv exports the entire private
  roster as quoted CSV. Leading formula markers are escaped.
- GET /attempts/{aid} returns a submitted attempt's grades and frozen review
  material. PATCH /attempts/{aid}/grades/{qid} accepts version, marks up to
  two decimals and feedback, or version and reject true for an AI proposal.
- PATCH /attempts/{aid}/review accepts version, overall feedback and optional
  reviewed or approve. Approval is final. POST /rooms/{rid}/approve takes
  versions (attempt ID to reviewed version) and confirm true. A changed or
  incomplete submission blocks the entire batch.
- POST /rooms/{rid}/policy accepts policy (Lenient, Normal or Strict), version
  and confirm true. Changes invalidate provisional AI grades and require a
  fresh grading pass. Approved AI grades lock the policy.
- POST /attempts/{aid}/ai-grade accepts operation_id UUID and policy_version.
  Replay an operation ID to check status without charging a second pass.
  RUNNING, MORE, FAILED and REVIEW describe the operation. A fresh ID retries
  pending items only. The client serializes a maximum of ten attempts per batch.
  Each pass considers up to four nonblank answers, with one malformed-output
  retry per item. The room limit is 60 operations per rolling hour.
- POST /rooms/{rid}/publish requires attempts (array of IDs) and confirm true.
  Only approved submissions in the closed room may be published.
- GET /api/v1/participant/result requires the participant bearer alone.
  Returns PENDING or PUBLISHED with marks, maximum, percentage, feedback,
  publication time and per-question scores and feedback. No peer data,
  criteria evidence, model answers or keys are included.
