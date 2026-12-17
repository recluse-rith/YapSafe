# YapSafe — Remediation Plan

**Audited commit:** `90f65547caa9b9b596c92f17ed74a60028f951cb`
**Status (2026-12-16):** R-01, R-02, R-03 and R-04 **implemented in the working
tree** (uncommitted, pending review). R-05…R-09 deliberately deferred. Evidence:
`docs/audit/evidence/remediation_*`.

> Guiding constraint: preserve existing functionality and architecture. Do **not** modify tests merely to obtain passing results. Each fix should add a regression test that fails before the change and passes after.

---

## Priority 0 — Essential before submission (Low severity, low effort)

### R-01 — Fix non-ASCII AAD length prefix (F-04 / SEC09-T3)

- **Files:** `lib/crypto/ys_crypto.dart` (`YSession.aad`, ~lines 326-339)
- **Change:** replace `from.codeUnits.length` / `to.codeUnits.length` with the UTF-8 byte length, e.g.:
  ```dart
  final fromBytes = utf8.encode(from);
  final toBytes = utf8.encode(to);
  final lenF = fromBytes.length;
  final lenT = toBytes.length;
  b.add([(lenF >> 8) & 0xff, lenF & 0xff]);
  b.add(fromBytes);
  ...
  ```
- **Why:** matches Go's `len()` byte semantics and removes the internal inconsistency.
- **Regression test:** existing `test/audit_crypto_test.dart` non-ASCII case should be flipped to assert **equality** with `0002c3a9…`; add a cross-language vector (ASCII unchanged: `0005616c696365…`).
- **Risk:** low; ASCII behaviour is byte-identical, so existing sessions/tests are unaffected.
- **Verification:** `flutter test test/audit_crypto_test.dart`; `go test ./crypto`.
- **DONE (2026-12-16):** `YSession.aad` now prefixes `utf8.encode(field).length`.
  ASCII vector unchanged; non-ASCII vector now equals Go (`0002c3a9…`). Audit test
  flipped to assert equality. `flutter test test/audit_crypto_test.dart` → pass.

### R-02 — Restrict Flutter identity store permissions (F-01)

- **Files:** `lib/relay/relay_controller.dart` (`saveIdentityToStore`, ~lines 117-122)
- **Change:** create the data dir `0700` and write `identities.json` with `0600` (open with a restricted mode, or `chmod`/`File.setLastModified`-independent mode call; on desktop use the OS-appropriate API).
- **Regression test:** the existing `SEC-06 storage` probe should assert `mode & 0x077 == 0` (i.e. no group/other bits).
- **Risk:** low; only file permissions change.
- **Verification:** rerun `test/audit_protocol_test.dart`.
- **DONE (2026-12-16):** `_dataDir()` applies `chmod 700`; `saveIdentityToStore`
  applies `chmod 600` (best-effort, no-op on Windows). Test asserts no
  group/other bits on file and directory → `0600` / `0700`.

### R-03 — Confine/remove the relay demo attack switch (F-02) and fix the lock (F-03)

- **Files:** `relay_go/cmd/server/main.go`
- **Change (a):** require an explicit flag (e.g. `-allow-demo-attacks`) before honoring `setattack`; return an error otherwise. Keep the startup `-attack` flag for demonstrations.
- **Change (b):** in the `setattack` branch, collect targets under `mu`, `mu.Unlock()`, then send the `attackstatus` broadcast (mirroring the login path at lines 119-131). Same for any other broadcast.
- **Regression tests:** extend `relay_go/cmd/server/audit_relay_test.go`:
  - `TestAuditAnyLoggedInUserCanEnableAttackMode` should change expectation to *rejected* when the demo flag is off.
  - `TestAuditBlockedBroadcastStallsGlobalLock` should assert the victim is **not** stalled after the fix (i.e. its login completes).
- **Risk:** medium-low; touches concurrency and a demo feature. Add `-race` runs.
- **Verification:** `go vet ./... && go test -race ./...`.
- **DONE (2026-12-16):** added `-allow-demo-attacks` (default off, rejects
  `setattack`); moved the broadcast outside `mu`; reordered login so `presence`
  goes to the new client before notifying peers. Tests: default-mode rejection,
  demo-enabled path, and victim-login-not-stalled all pass under `-race`.

### R-04 — Make the interop limitation unambiguous (F-05 / SEC-09)

- **Files:** `README.md`, `docs/INTEROPERABILITY.md`, `docs/SECURITY_TESTS.md`, `docs/THREAT_MODEL.md`
- **Change:** state plainly that the Go CLI implements only the base handshake and **cannot** complete a Flutter approval session; list the exact messages the CLI is missing (`connreq`, `connaccept`, `connreject`, `sessionend`).
- **Why:** the current wording ("base handshake interop demonstrated") can be read as end-to-end interop.
- **Risk:** none (docs only).
- **Optional follow-up:** implement approval/termination in the CLI and add a four-way interop matrix.
- **DONE (2026-12-16):** `docs/INTEROPERABILITY.md`, `README.md`,
  `docs/ARCHITECTURE.md`, `docs/IMPLEMENTATION_CHANGES.md` now name the missing
  messages and state the CLI cannot complete an approval session.

---

## Priority 1 — Recommended hardening (Informational/Low)

| ID | Item | Change | Effort | Decision (2026-12-16) |
|---|---|---|---|---|
| R-05 | No key zeroization (F-07) | Set `destroyed = true` on teardown; overwrite key buffers where possible; document managed-runtime limits. | Medium | Deferred; no essential claim depends on zeroization, forward secrecy holds architecturally (SEC06-T3) |
| R-06 | Random GCM nonces (F-08) | Switch to a counter-based nonce (fixed prefix + counter) or add key rotation. | Medium | Deferred; theory-only at this message volume, and changing the nonce scheme is a wire-format change requiring both clients |
| R-07 | Relay logging (F-09) | Log counters/metadata only by default; full bodies behind a debug flag. | Low | Deferred; relay logs ciphertext/metadata, never plaintext or keys (SEC01-T5, SEC10-T2); metadata exposure already documented as out of scope |
| R-08 | Test flakiness (F-11) | Serialize integration tests or raise `waitFor` budgets; pin CI runner. | Low | Deferred pending recurrence; full suite passed 4 consecutive post-remediation runs; changing timing budgets could mask real race bugs |
| R-09 | Request-id cache (S-03) | Persist `_seenRequestIds` across reconnects for the validity window. | Low | Deferred; requires a real signed request plus user approval, no session hijack |

Review of R-06/R-07/R-08 against the submission criteria:

- **R-06** does not affect an essential cryptographic claim (confidentiality,
  integrity, authentication, replay, approval, termination all hold with random
  nonces; collision risk is negligible for a two-person academic chat).
- **R-07** does not expose plaintext, seeds or keys (verified with a canary in
  SEC01-T5/SEC10-T2); it is a documented metadata limitation, not an essential
  claim violation.
- **R-08** affects only test repeatability; it was not observed in 4 consecutive
  full runs after remediation, so no change was made.

---

## Priority 2 — Optional / future

- Double Ratchet / post-compromise security.
- Encrypt the at-rest identity store with the OS keychain (macOS Keychain, Windows DPAPI, libsecret).
- Authenticate `connreject` or make rejection purely informational.
- Transcript-hash binding of both identities and both ephemeral keys into one signature (simplification, not a correctness requirement).
- Relay rate limiting and message-size caps (availability hygiene).
- Automate the four-way Go↔Dart interop matrix once the CLI implements approval.

---

## Out of scope (do not implement for this academic submission)

- Production-grade PKI, certificate transparency, or third-party key verification services.
- Full metadata-privacy (sealed sender, padding, traffic shaping).
- Multi-device / group messaging.
- Replacing the relay with a decentralized transport.

---

## Suggested order of execution (after approval)

1. R-04 (docs) — zero risk, removes ambiguity.
2. R-01 + R-02 — small, testable, removes the two correctness/at-rest issues.
3. R-03 — relay hardening with race tests.
4. Re-run the full matrix; update `SECURITY_VERIFICATION.md` statuses (SEC09-T3 → Pass; add a test that the demo switch is off by default; SEC06-T4 may remain Partial).
5. Only then consider R-05…R-09.

**Do not** alter the audit tests to force a pass; change the implementation and let the assertions follow.
