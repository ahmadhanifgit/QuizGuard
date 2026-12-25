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

The backend uses one Gemini structured output adapter and injected test
fixtures. Limit input lecture text to 32000 UTF-8 bytes, output to 12000
completion tokens per call and HTTP inactivity to 30 seconds. One planning
call and up to three question calls. Persist operation metadata before
network I/O. Reject stale results after a concurrent save. Structural
validation cannot certify grounding or correctness. Teacher review is
required. No live provider call made.

## M3-P1 room defaults

Eight random characters without ambiguous 0/O and 1/I, unique in PostgreSQL.
Waiting invitations expire after 24 hours. Allow 120 joins or guesses per IP
per fixed minute per process to accommodate a classroom sharing one address.
Serialize joins under the room row lock. Compare rolls after NFKC, case folding
and whitespace removal. Keep only token digests on the server. Store participant
credentials separately by origin, room and participant in Flutter secure storage.

## M3-P2 lobby

PostgreSQL row locks serialize transitions with admissions. Use database
time after lock acquisition. The first state request after the deadline
persists closure at the deadline. Waiting expiry works the same way.
Poll three seconds after each completed request. A participant poll updates
last_seen_at. More than 15 seconds of silence means DISCONNECTED until the
next successful poll. This indicates missing polls only and carries no penalty.
Keep JOINED until real attempt records exist. M4 must check the deadline on
attempt operations even when nobody polls.

## M1-P3 Office sources

Keep segment UUIDs and nullable page unchanged. Add a one-based slide or
paragraph only for the corresponding format. Count Word body paragraphs in
XML order, including table cells. Skip blank text after numbering. Preserve
segments in existing quiz snapshots. To bound archive processing independently
of upload size, cap expanded packages at 50 MiB and 3,000 entries. Limit Word
to 5,000 paragraphs and reuse the PDF page limit for slides.

## M1-P4 topic analysis

Analyze immutable documents individually. Limit the sum of text and segment
IDs to 32,000 UTF-8 bytes and analysis POSTs to six per IP per fixed minute
per process. Require 1-20 unique titles with 1-8 distinct valid references
each. Retry malformed responses once. Never retry quota or transport failures
automatically. Release the database lock during inference and recheck before
writing. Concurrent first requests may both use quota but only the first
stored result wins. Cache results until lecture deletion. Include all topics
initially. Teacher selections persist separately from quiz snapshots.

## M2-P5 generation controls

Persist selected topic IDs on successful generation. Cycle through selected
topics to cover each at least once. Restrict input to the union of their
cited segments. Validate the exact topic, document and slot metadata.
Semantic relevance and near-duplicate wording still need teacher review.
Filtered replacement uses the original saved topic and document. Regenerate
writes a single question with its options or rubric after rechecking version
and draft status. Full manual revision remains a separate bulk operation.
Use 45 seconds per replacement request after a live 30-second timeout.


### M4 timed attempts

Room row locks serialize creation, saves, teacher end and finalization.
The database clock controls eligibility. Startup and five-second sweeps use
SKIP LOCKED so multiple API workers can reconcile expired rooms. The
attempt ID doubles as the receipt ID. A safe snapshot freezes display order
at first start. Stable option UUIDs allow scoring independently of position.
New device session keys use server origin, identity and code. Legacy tokens
stored by room and participant UUID lack a code mapping. Unsynced edits
remain in memory only. Broader room controls belong to M3-P3.


### M5 incident and connection policy

A hidden or paused transition qualifies once per return to resumed.
Inactive alone can mean a temporary overlay. Event IDs persist in secure
device storage and retry on foreground return or while the app remains
open. Storage failure falls back to memory. An immediate kill can prevent
logging. Timestamps reflect server receipt, including delayed delivery.
Room locking serializes threshold decisions and submission. Last contact
comes from the attempt, not the underlying lobby, after an attempt starts.
The optional cutoff runs before refreshing last contact, on teacher reads
and on startup and periodic sweeps. The earlier cutoff wins with the normal
deadline winning ties. Neither loss of contact nor a background event
directly changes marks. The teacher reviews signals separately.


### M6 and M7

PostgreSQL initializes grades in the submission transaction and backfills
existing submitted attempts. The stable option ID determines MCQ correctness.
Totals are derived from numeric marks. A missing written mark leaves the
written subtotal and total incomplete. Result versions serialize manual edits,
review and approval. The API releases room locks during Gemini calls and checks
policy, approval and item timestamp before saving a proposal. Prompts exclude
roster identifiers and other answers. Evidence stays teacher-only. Blank
answers receive zero in the AI workflow without a model call.

Batch execution is sequential in the open teacher view. Server operations and
saved grades survive a client restart. Reopen and reselect unfinished work
if navigation interrupts the queue. Approved results, including published
ones, feed class statistics. Topic percentages use total earned divided by
possible points across approved responses. Integrity incidents never change
scores. No pass/fail threshold, optional answer key release or AI-generated
class recommendations are enabled.

### M3-P3 and M8

Set capacity and entry rules once at creation. Default rooms keep 40 seats
and close entry at start. The demo allows 1 through 200 seats, a validation
bound rather than a load-test claim. Active rooms require explicit late
entry and the original deadline. Admission checks the database clock again
at insertion. Removing a waiting registration invalidates the bearer and
frees its seat. Recheck membership under the room lock to cover a concurrent
removal. Connection and attempt states are independent in the roster.

Use a private loopback server with Android reverse forwarding for rehearsals.
Keep live Gemini tests outside default discovery. Each rehearsal uses a
fresh migrated database and synthetic data. Keep published results scoped to
the student bearer. The local runbook does not require public deployment.
