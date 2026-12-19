# Decisions

## M0-P1 / 2026-12-19

Use one Flutter project with Android and Windows runners. Keep the SDK-generated
Material package and pin its resolved version. A small dart:io probe with a four-second
timeout supports both targets. Only Android debug builds opt into cleartext HTTP.
Use a compile-time API_BASE_URL containing only the origin. No secrets belong in Dart defines.

FastAPI shares one typed liveness handler across the two required paths.
Keep state in the home widget until workflows need shared state. Introduce database
and credential handling only after M0-P2 approval.

## M0-P2 / 2026-12-19

- Docker Compose pins PostgreSQL 17 Alpine by digest and uses a private loopback port.
  The local development role can create test databases. This setup is for one local API
  worker only. Production deployment would require separate least-privilege roles.
- The server issues a random 32-byte capability and persists its SHA-256 digest.
  Ownership is checked using the requested UUID and a constant-time digest comparison.
  This establishes possession only. There is no identity verification.
- Flutter secure storage keys are scoped by API origin. Redirects are disabled.
  A failed restore retains the saved credential. Confirmed reset forgets local access,
  then requests a fresh workspace. It does not delete server data or revoke existing
  copies of the credential. A lost creation response may leave an inaccessible row.
- The local runbook uses port 8012 because 8000 was occupied during verification.
  Keep the original default for existing clients. Switching origins selects a separate session.
- Windows plugin junctions avoid requiring a machine-wide Developer Mode change.

## M0-P3 / 2026-12-19

Use the Dart SDK HTTP client and a closed set of endpoint choices. Derive paths from
validated IDs, check role and origin before sending, and disable redirects. Preserve
the existing secure storage key format. Participant support stops at the credential
type and authorization policy until joining exists. Use a test-only deterministic
pytest fixture to keep this phase independent of a real provider and output schema.

## M1-P1

Use raw PDF and UTF-8 request bodies to bound incoming bytes without multipart
spooling. Never derive storage paths from user filenames. Store ordered segments
and UUIDs in PostgreSQL JSON. Only completed extraction states are persisted.
Keep the five-document limit per quiz, with enforcement at future selection.
Only Gemini may be used for live AI with a server-side GEMINI_API_KEY.
Lecture ingestion requires no provider, key or model.

## M1-P2

The library saves one ordered selection per workspace. Last successful
replacement wins. The workspace row serializes writes. Immutable lecture JSON
retains original page numbers and segment UUIDs. A restrictive document foreign
key protects saved selections even when the API is bypassed. Remove file bytes
only after a successful database commit. A crash between commit and unlink
can leave a private orphan.

M2-P1 integration gate: validate_sources must run inside quiz create/update
transactions with the authenticated workspace. Persist separate QuizSources
references to the original documents with ON DELETE RESTRICT, keeping source
order and stable segment IDs independent of later library changes. Verify on
PostgreSQL that after clearing the workspace selection both active and finalized
quiz references still block removal (409), preserve files and segment IDs, and
survive concurrent deletion attempts. No quiz tables exist in M1-P2.

## M2 implementation decisions (2026-12-19)

Store immutable segment snapshots in quiz_sources with restrictive source
FKs. Preserve order in config.document_ids. PostgreSQL serializes writes
by quiz row. Question JSON and normalized options/rubrics are replaced in
one transaction. Position identifies options within a frozen question.
Draft question IDs may change until finalization.

Round each marginal count half up. Round MCQ count times theory count
divided by total half up for their intersection. Subtract from each margin
and fill the last cell by subtraction. Divide marks evenly and give the
first remainder slots one extra. Rotate selected sources and mixed levels
in order. If there are fewer questions than sources some will not be used.
Manual changes preserve percentages when rounding still matches. Otherwise
use the nearest whole percentage and request confirmation. The joint
matrix guides generation, while manual edits enforce the two margins.

The backend uses one OpenAI structured output adapter and injected test
fixtures. Limit input lecture text to 32000 UTF-8 bytes, output to 12000
completion tokens per call and HTTP inactivity to 30 seconds. One planning
call and up to three question calls. Persist operation metadata before
network I/O. Reject stale results after a concurrent save. Structural
validation cannot certify grounding or correctness. Teacher review is
required. No live provider call made.
