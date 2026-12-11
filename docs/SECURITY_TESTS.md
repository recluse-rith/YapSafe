# Security Test Results

All commands were run from this repository. Results reflect actual runs.

## Commands

```bash
cd relay_go && go test ./... && go test -race ./crypto/ && go vet ./...
cd .. && flutter analyze && flutter test
```

## Latest results

| Suite | Command | Result |
|---|---|---|
| Go unit (handshake/tamper/replay/impersonation/MITM) | `go test ./...` | PASS |
| Go race detector | `go test -race ./crypto/` | PASS |
| Go vet | `go vet ./...` | clean |
| Flutter analyzer | `flutter analyze` | 0 errors |
| Flutter widget | `flutter test` | PASS |
| End-to-end integration | `flutter test test/integration_test.dart` | 3/3 PASS |

## End-to-end integration cases (`test/integration_test.dart`)

The test builds and starts the Go relay itself (no external server needed).

1. **verify → approve → handshake → bidirectional chat**
   - Both clients verify fingerprints, responder accepts the signed request,
     X25519 handshake completes, and messages flow both directions.
   - Asserts no session exists before approval (`secure == false`).
2. **rejected approval never establishes a session**
   - Responder rejects; after delivery, neither side is secure.
3. **tampered / replayed messages are rejected**
   - Relay in `tamper` → responder `authFailures > 0`.
   - Relay in `replay` → responder `replayRejected > 0`.

## Go crypto tests (existing)

Cover handshake success, signature tampering, replay, wrong keys, impersonation
and MITM against the reference implementation.

## Interoperability

Dart ↔ Go was demonstrated manually (Dart "alice" talking to Go "bob" through the
relay: handshake completed and Go decrypted a Dart-sent message). The wire format
is shared; see docs/INTEROPERABILITY.md.

## Not (yet) automated here

- Windows/Linux desktop builds (no toolchain in this environment) — marked unverified.
- Live Flutter↔Go CLI automated matrix (manual interop only in this environment).
