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
