# YapSafe V2 — Security Verification Report

**Development branch:** `feature/yapsafe-v2`
**Base preserved:** V1 tag `v1.0-audited` (`c46b8617470ec364e79e196b1cf8c9c06dc6277a`) and V1 audit files untouched.
**Date:** 2026-12-17

## Scope

V2 adds two-section navigation (Chats, Security Center), automatic encrypted
session activation after approval and cryptographic key confirmation, optional
TOFU fingerprint verification, identity-change protection, manual session
rekeying, encrypted chunked file sharing (max 5 MiB), click-to-reveal
disappearing text (10 s), and unread/notification UX. Go relay protocol schema
was not changed. Demo attack controls remain disabled by default. The Security
Center timeline distinguishes encrypted session establishment from independently
verified peer identity.

## Automated verification executed

| Suite | Command | Result |
| --- | --- | --- |
| Flutter static analysis | `flutter analyze` | Clean (0 issues) |
| Flutter tests | `flutter test` | 61/61 passed |
| Flutter macOS debug build | `flutter build macos --debug` | Built successfully |
| Go vet | `go vet ./...` | Clean |
| Go race tests | `go test -race -count=1 ./...` | `yapsafe/cmd/server` ok, `yapsafe/crypto` ok |
| Go tests | `go test -count=1 ./...` | `yapsafe/cmd/server` ok, `yapsafe/crypto` ok |
| Setup script | `./scripts/setup.sh --no-build` | Passed on macOS |
| Secret scan | `git status --short`, `git diff --check`, manual diff scan | No tracked secrets added |

New V2 tests: automatic activation gating before approval and cryptographic
checks, tampered handshake-signature rejection, identity change
accept/reject/event logging, automatic rekey rotation/forgery/stale-session packet
rejection, encrypted file confidentiality/integrity/size/type/sanitization/save/
abort, disappearing conceal/reveal/expiry/idempotency/wrong-session rejection,
unread counter/rejected-packet separation, widget unread/divider/floating-button,
and a recording-proxy wire test asserting no SAS messages appear. Additional V2 UI regression tests cover native
picker cancel/reopen, attachment preview with filename/type/size/full SHA-256,
encrypted send, transfer-progress rendering and cleanup, native save
cancel/reopen, file bubble metadata, and Security Center timeline filtering
(meaningful outcomes shown; routine events and raw metadata hidden; underlying
event log preserved).

## V2 security-control verification (automated)

Each item is backed by passing positive and/or negative tests; no V1 limitation
tests are counted as passes.

1. Messaging blocked before approval and before the cryptographic checks complete — pass.
2. Both endpoints activate automatically only after signed handshake verification, key derivation and key confirmation — pass (no SAS exchange).
3. Tampered handshake signatures rejected before session establishment — pass.
4. Changed relay identity key never silently overwrites pinned key — pass.
5. Changed identity blocks new sessions until explicit verify/reject — pass.
6. Identity change events recorded; explicit accept/reject logged — pass.
7. Rekey request signed, session-bound, single-use; forged/stale rejected — pass.
8. Rekey rotates session id and destroys old keys; old-session packet rejected — pass.
9. Rekey activates automatically and causes no identity-change warning — pass.
10. Encrypted file metadata/content absent from wire; only opaque ciphertext — pass.
11. File type allowlist, 5 MiB max, empty/oversize rejection, filename sanitization — pass.
12. Chunk ordering/completeness/SHA-256 verified; out-of-order/tamper rejected by protocol — pass (inner schema + AEAD/sequence tests).
13. Partial file transfer aborts on session termination; recipient must explicitly save; no auto-open — pass.
14. Disappearing text concealed before click; timer does not start on arrival/read — pass.
15. Authenticated session-bound reveal propagates; wrong-session reveal rejected; duplicate reveal idempotent — pass.
16. Expired disappearing plaintext removed from both endpoints; permanent is default — pass.
17. Unread counts only increment on authenticated messages; rejected packets ignored — pass.
18. Unread clearing does not reveal or start disappearing timers — pass.
19. Wire confidentiality for text/disappearing text/file/filename/seed; no SAS wire messages — pass.
20. Private keys and session keys never exposed in UI/events/wire — pass.

**Verification pass rate:** 20/20 applicable V2 security assertions passed (100%).
This is a test-backed security-control verification rate, not an overall
"security percentage".

## Findings and limitations

- No unresolved Critical or High findings identified within V2 scope.
- First-contact contact keys remain trust-on-first-use (TOFU). An established
  encrypted session proves possession of the pinned peer key and key
  confirmation, not the peer's real-world identity; independent fingerprint
  verification is optional and must be done out of band.
- Disappearing messages are client-side only; screenshots/copy/OS memory forensics
  and offline recipients who never reveal are outside their guarantee (sender
  counts down only on authenticated reveal). Documented in
  `docs/EXTERNAL_SECURITY_TESTING.md`.
- Native file open/save flows use `file_selector` with macOS user-selected
  read-write entitlements. Automated tests inject picker/save hooks and the full
  file/protocol behavior; the OS-native dialog itself is not scripted in CI
  and should be exercised manually on a desktop session. Files remain sanitized
  and are never auto-opened.
- Linux/Windows launch paths remain unverified on this macOS host.
- V1 audit evidence and reports are preserved unchanged.
