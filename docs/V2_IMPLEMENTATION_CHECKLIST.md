# YapSafe V2 — Implementation Checklist & Architecture Plan

**Base audited checkpoint:** `v1.0-audited` (`c46b8617470ec364e79e196b1cf8c9c06dc6277a`, branch `test`)
**Development branch:** `feature/yapsafe-v2`
**Date:** 2026-12-17
**Scope:** Academic cryptography final project (Flutter/Dart desktop client + Go TCP relay). Group chats, voice calls, cloud storage, full Double Ratchet, and full Go–Flutter CLI interoperability remain out of scope.

> **Status legend:** `Pending` · `In Progress` · `Implemented` · `Verified` · `Blocked`
> Features are never marked `Verified` solely because code exists; `Verified` requires passing automated/protocol tests and observed behavior after final edits.

---

## Baseline & Transport Findings from Codebase Inspection

1. **Crypto & Protocol (`lib/crypto/ys_crypto.dart`, `lib/relay/relay_controller.dart`):**
   - Identity: Ed25519 (`identities.json` mode `0600` in `yapsafe/` mode `0700`).
   - Handshake: Signed X25519 (`hello` / `reply`) + `connreq` / `connaccept` / `connreject` + `sessionend`.
   - Session: HKDF-SHA256 (`okm[0:32]` = `keyAB`, `okm[32:64]` = `keyBA`), `sessionId` derived via separate HKDF label `YapSafe session id`, AES-256-GCM with 12-byte random nonces and AAD `be16(len(from))||from||be16(len(to))||to||be64(seq)`.
   - Existing `RelayController` already emits structured `CryptoEvent`s and tracks `verifiedPeers`, `pendingKeyReplacement`, `authFailures`, `replayRejected`, `messagesEncrypted`, `messagesDecrypted`.
2. **Transport Framing Limit (`relay_go/cmd/server/main.go`):**
   - Line-delimited NDJSON over TCP with `bufio.Scanner` max buffer **1 MB (`1024 * 1024` bytes)**.
   - A 5 MB file encoded in base64 (~6.7 MB) in one JSON line would exceed the 1 MB relay frame limit. Therefore **Phase 6 must use bounded authenticated chunks** (e.g., 256 KB plaintext chunks) carried inside `YSession` AEAD encryption.
3. **UI Structure (`lib/main.dart`):**
   - Currently 3 sidebar sections (`Secure Chat`, `Security Lab`, `Settings`) with `MainShell`, `ChatView`, `LabView`, `SettingsView`, `HandshakeFeed`, `MessageInspectorDialog`.
   - `lib/crypto/lab.dart` and `test/lab_test.dart` are already isolated from `RelayController`.
4. **Scripts (`scripts/`):**
   - Existing scripts: `_launch.sh`, `run_alice.sh`, `run_bob.sh`, `run_both.sh`, `run_relay.sh`, `run_linux.sh`, `run_windows.ps1`. Need to preserve them while adding `setup.sh`, `run-relay.sh`, `run-alice.sh`, `run-bob.sh`.

---

## Phase 0 — Mandatory Backup

- **Implementation requirements:** Preserve complete audited & remediated V1 state (history + working tree + audit docs/evidence) outside repo under `~/Downloads/YapSafe_Backups/` with `0700`/`0600` permissions, SHA-256 checksums, recoverability check, local Git checkpoint commit (no secrets), tag `v1.0-audited`, and branch `feature/yapsafe-v2` (no remote push).
- **Relevant source files:** Git repository, `~/Downloads/YapSafe_Backups/`.
- **Protocol changes:** None.
- **Security implications:** Prevents loss of audited V1 baseline; private backup permissions protect local artifacts.
- **Acceptance criteria:** Archive + bundle + patch created, SHA-256 verified, test-extracted cleanly, `v1.0-audited` tag created, `feature/yapsafe-v2` checked out, zero secrets staged.
- **Required tests:** Checksum verification (`shasum -a 256 -c`), `tar -tzf`, temp extraction test, `git diff --cached` secret scan.
- **Dependencies:** None.
- **Implementation status:** **Verified** (`YapSafe_v1_audited_20261216_145725.tar.gz`, checkpoint `c46b861`, tag `v1.0-audited`, branch `feature/yapsafe-v2`).

---

## Phase 1 — Implementation Planning

- **Implementation requirements:** Inspect architecture, UI, protocol, crypto, tests, scripts, and audit docs; produce this checklist.
- **Relevant source files:** `docs/V2_IMPLEMENTATION_CHECKLIST.md`.
- **Protocol changes:** Planning only.
- **Security implications:** Identifies the 1 MB relay frame limit and protocol transcript binding requirements before writing code.
- **Acceptance criteria:** All V2 phases mapped to concrete files, protocol messages, security checks, and tests.
- **Required tests:** Document review against requirements.
- **Dependencies:** Phase 0.
- **Implementation status:** **Verified** (this document created after full codebase inspection).

---

## Phase 2 — Navigation and UI Redesign

- **Implementation requirements:**
  - Remove standalone `Security Lab` tab from normal navigation (`_Sidebar` / `MainShell` in `lib/main.dart`).
  - Preserve `lib/crypto/lab.dart` and `test/lab_test.dart` untouched.
  - Reduce main navigation to **two sections**: **Chats** and **Security Center**.
  - Integrate identity/contacts/relay/theme controls smoothly (accessible within Security Center / conversation settings without adding a third top-level tab).
  - Preserve YapSafe branding (`lib/ui/branding.dart`, `lib/ui/theme.dart`) and responsive desktop breakpoints (`800×600` through `1920×1080`).
  - **Chats** includes: contact sidebar, conversation interface, connection requests, identity verification, message composer, attachment button (wired in Phase 6), disappearing-message toggle (wired in Phase 7), unread notifications/badges (wired in Phase 8), and session security controls (including Renew Session Keys in Phase 5).
  - **Security Center** displays real `RelayController` state/events only (connection status, peer verification status, algorithms, session age, session ID, encrypted/decrypted counts, auth failures, replay rejections, key-change warnings, session renewal events, and live `CryptoEvent` timeline). Never expose private seeds, shared secrets, or raw session keys.
- **Relevant source files:** `lib/main.dart`, `lib/ui/theme.dart`, `lib/ui/branding.dart`, `lib/relay/relay_controller.dart`, `test/ui_test.dart`, `test/responsive_test.dart`.
- **Protocol changes:** None (UI & controller event surfacing only).
- **Security implications:** Ensures users see real cryptographic status and never simulated lab metrics or secret key material.
- **Acceptance criteria:** Only 2 main nav tabs (`Chats`, `Security Center`); zero Lab tab in normal UI; `lab_test.dart` still passes; no layout overflows across 5 desktop sizes; zero secrets displayed.
- **Required tests:** Updated `test/ui_test.dart`, `test/responsive_test.dart`, preserved `test/lab_test.dart`.
- **Dependencies:** Phase 1.
- **Implementation status:** **Verified** (`flutter analyze` clean; `flutter test` 61/61 passing including updated two-section `ui_test.dart`, `responsive_test.dart` across 5 desktop sizes, and V2 UI regression tests).

---

## Phase 3 — Automatic Cryptographic Session Activation

- **Implementation requirements:**
  - After `connreq`/`connaccept` and signed X25519 `hello`/`reply`, verify the Ed25519 handshake signatures and derive directional AES-256-GCM keys plus the public session id with domain-separated HKDF-SHA256.
  - The initiator sends an encrypted empty key-confirmation message; the responder verifies it under the new keys. Both endpoints then enable messaging automatically.
  - Remove mandatory human-assisted SAS comparison, `sas_confirm`/`sas_reject` messages, pending-verification state, timeout, and related UI.
  - Preserve persistent contact fingerprints and optional out-of-band fingerprint verification. Unexpected identity-key changes remain blocked until explicitly acknowledged.
  - Security Center timeline must distinguish encrypted session establishment from independently verified peer identity.
- **Relevant source files:** `lib/crypto/ys_crypto.dart`, `lib/relay/relay_controller.dart`, `lib/main.dart`, `docs/PROTOCOL.md`, `test/audit_crypto_test.dart`, `test/audit_protocol_test.dart`, `test/integration_test.dart`.
- **Protocol changes:** `sas_confirm` and `sas_reject` are removed. Activation uses the existing signed `reply` and an encrypted key-confirmation `msg`.
- **Security implications:** Prevents messaging before approval, signature verification, key derivation and key confirmation. TOFU protects first contact but is not proof of real-world identity; independent fingerprint verification remains optional.
- **Acceptance criteria:** Messaging stays blocked before approval and cryptographic checks; both sides become secure automatically after a valid handshake and key confirmation; forged handshake signatures are rejected; rekey works without SAS; identity changes stay blocked until explicit acknowledgment.
- **Required tests:** Automatic activation before/after cryptographic checks, invalid handshake signature rejection, rekey without SAS, and no SAS wire messages.
- **Dependencies:** Phase 2.
- **Implementation status:** **Verified** (automatic activation, no SAS UI/protocol, invalid-signature rejection, automatic rekey; `test/integration_test.dart`, `test/audit_crypto_test.dart`, `test/audit_v2_network_test.dart` passing).

---

## Phase 4 — Identity Change Warning

- **Implementation requirements:**
  - Persist trusted peer keys (`contacts_$myId.json`) and explicit verifications (`verified_$myId.json`) with `0600` permissions.
  - Explicitly distinguish three trust states per contact: `firstContact` (unverified TOFU), `verified` (out-of-band fingerprint verified), and `changed` (relay key != pinned key).
  - Display a prominent security warning banner/dialog when a known contact's public key changes, showing old vs. new fingerprint.
  - Block secure communication (`requestSession`, `hello`, `acceptRequest`) with that peer until the user explicitly **Verifies & Trusts New Key** or **Rejects Changed Identity** (which aborts pending connection and clears/keeps old pin safely).
  - Never silently overwrite a pinned key; record `IDENTITY_KEY_CHANGED`, `IDENTITY_CHANGE_ACCEPTED`, `IDENTITY_CHANGE_REJECTED` in Security Center.
  - Ensure normal session rekeying (Phase 5) never triggers an identity-change warning.
- **Relevant source files:** `lib/relay/relay_controller.dart`, `lib/main.dart`, `test/integration_test.dart`, `test/audit_protocol_test.dart`.
- **Protocol changes:** None (uses existing `getkey` / `key` + local trust store).
- **Security implications:** Prevents silent identity substitution by a compromised relay while clearly separating long-term Ed25519 identity keys from ephemeral X25519 session keys.
- **Acceptance criteria:** Key change blocks new sessions and triggers prominent warning; reject keeps protection active; explicit accept updates pin and logs to Security Center; normal rekeying causes zero warnings.
- **Required tests:** Integration & protocol tests for first-contact vs verified vs changed identity, reject flow, explicit accept flow, and Security Center event logging.
- **Dependencies:** Phase 3.
- **Implementation status:** **Verified** (trust states via `trustState`, pinned-key protection, explicit verify/reject, `IDENTITY_KEY_CHANGED`/`IDENTITY_CHANGE_ACCEPTED`/`IDENTITY_CHANGE_REJECTED` events; integration test passing).

---

## Phase 5 — Manual Session Rekeying

- **Implementation requirements:**
  - Add **Renew Session Keys** action inside conversation security settings.
  - Initiate authenticated rekey request (`rekey_req`) over the active session or signed control message; peer participates and performs a fresh ephemeral X25519 handshake (`hello`/`reply`) with automatic key confirmation.
  - Keep the old session active or cleanly pause until new session is established and confirmed, then atomically activate the new `YSession`, set old `YSession.destroyed = true`, add old `sessionId` to `_terminatedSessionIds`, and reject any packets from the old session.
  - Fresh `YSession` has brand-new `keyAB`/`keyBA` and `sessionId` and starts `_sendSeq = 0`, `_lastSeq = 0` under the new keys (no nonce/seq reuse under old keys).
  - Preserve long-term Ed25519 identity keys (`contacts` unchanged, no identity-change warning).
  - Record `SESSION_REKEY_STARTED` / `SESSION_REKEYED` in Security Center.
- **Relevant source files:** `lib/crypto/ys_crypto.dart` (`YSession.destroy()`), `lib/relay/relay_controller.dart`, `lib/main.dart`, `docs/PROTOCOL.md`, `test/integration_test.dart`.
- **Protocol changes:**
  - Authenticated `rekey_req` (signed with Ed25519 + bound to current `session_id` + fresh `request_id`), followed by fresh `hello`/`reply` and automatic key confirmation.
- **Security implications:** Provides manual forward-secrecy refresh without a full Double Ratchet; old session packets cannot be replayed into the new session; prevents key/nonce reuse.
- **Acceptance criteria:** Rekey produces new `sessionId` and new directional keys, old session rejects late/replayed packets, long-term identity keys untouched, Security Center logs renewal.
- **Required tests:** E2E Alice↔Bob rekey test, old-session packet rejection after rekey, forged/stale `rekey_req` rejection, verify no identity-change warning emitted.
- **Dependencies:** Phases 3 and 4.
- **Implementation status:** **Verified** (`requestRekey`, signed session-bound `rekey_req`, fresh handshake and automatic key confirmation, old key destruction/session retirement, UI Renew Session Keys, no identity warning; integration and wire-proxy tests passing).

---

## Phase 6 — End-to-End Encrypted File Sharing

- **Implementation requirements:**
  - Add attachment button to chat composer; select local file (using safe desktop file picker or macOS/Linux/Windows native dialog / Flutter UI hook without adding bloated or unmaintained plugins if avoidable—evaluate minimal dependency vs native platform helper and keep tests cleanly injectable).
  - Allowlist extensions/types: `.pdf`, `.png`, `.jpg`, `.jpeg`, `.txt`.
  - Enforce **5 MB max file size** (`5 * 1024 * 1024` bytes) at sender selection AND receiver reassembly boundaries.
  - Preview filename (sanitized basename only), type, and size before confirming send.
  - Display transfer progress on sender and receiver.
  - Split file into bounded chunks (e.g., 256 KB raw bytes per chunk) so every encrypted JSON envelope stays well below the Go relay's 1 MB `bufio.Scanner` frame limit; yield between chunks so normal chat messages are not blocked.
  - Encrypt **both** file chunks and sensitive file metadata (original sanitized filename, MIME/type, total size, chunk index, total chunks, SHA-256 digest) inside `YSession` AES-256-GCM (`msg` envelope carrying typed inner JSON).
  - Verify chunk ordering, completeness, exact byte count, and SHA-256 hash on the receiver before exposing the file to the user; reject corrupted/incomplete/replayed transfers.
  - Recipient explicitly chooses save destination (`Save As`) after authentication; sanitize filename (`basename`, strip `..`, `/`, `\`, control chars); **never** auto-open or execute received files; no plaintext filename/content logged.
- **Relevant source files:** `lib/relay/relay_controller.dart`, `lib/main.dart`, `lib/crypto/ys_crypto.dart`, `docs/PROTOCOL.md`, `test/integration_test.dart`, `test/audit_crypto_test.dart`.
- **Protocol changes:** Inner encrypted `YSession` payload schema (`kind: "file_meta" | "file_chunk" | "file_complete"` or unified chunked encrypted frames) bound by `YSession` AEAD (`from`, `to`, `seq`) and transfer UUID + SHA-256. No Go relay schema changes needed.
- **Security implications:** Relay sees only opaque `msg` envelopes; filename and content stay confidential; tampered/replayed chunks fail GCM or sequence checks; path traversal and oversized payloads blocked.
- **Acceptance criteria:** SHA-256 matches sender↔receiver; relay wire has no plaintext/filename; tampered chunk rejected; replayed chunk rejected; >5 MB rejected; `../../evil.txt` sanitized; session termination aborts partial transfer cleanly; normal messages work during transfer.
- **Required tests:** All 7 required acceptance tests in `test/integration_test.dart` / `test/audit_file_test.dart`.
- **Dependencies:** Phase 5.
- **Implementation status:** **Verified** (allowlist, 5 MiB limit, 256 KiB AEAD chunks, encrypted metadata/filename, SHA-256 verification, sanitization, explicit Save As, abort on termination; native macOS open/save via `file_selector`, preview filename/type/size/full SHA-256, per-transfer sender/receiver progress with cleanup on completion/abort/session end, file bubble metadata; `flutter analyze` clean, Flutter 61/61 passing including new `test/v2_ui_fix_test.dart`, debug macOS build successful; Timeline filter in Security Center is presentation-only and covered by V2 UI tests).

---

## Phase 7 — Click-to-Reveal Disappearing Messages

- **Implementation requirements:**
  - Per-message mode selector beside composer: **Permanent** (default) vs **Disappearing (10s)**.
  - Reset composer to Permanent after sending a disappearing message.
  - Sender sees disappearing indicator on sent message; starts/syncs expiry when authenticated reveal event arrives (with documented offline limitation if recipient disconnects before reveal/expiry).
  - Recipient sees concealed/blurred bubble labeled **Click to Reveal**; timer does **not** start on arrival, render, or scroll; unread preview never leaks plaintext.
  - Clicking **Click to Reveal** reveals plaintext, starts a visible **10-second** countdown, and sends an authenticated, session-bound `reveal` event (`kind: "disappearing_reveal"`, `msg_id`, `session_id`) encrypted under `YSession`.
  - Repeated clicks or replayed `reveal` events cannot restart the countdown (`revealedAt` locked once).
  - On expiry (10s), remove plaintext from both sender and receiver message state (replace with expired tombstone or remove content, clear text string from memory references), never log disappearing plaintext, and never resurrect expired messages across disconnect/restart.
  - Apply to text messages only (files remain permanent).
- **Relevant source files:** `lib/relay/relay_controller.dart`, `lib/main.dart`, `docs/PROTOCOL.md`, `docs/audit/LIMITATIONS.md` (or V2 limitations), `test/integration_test.dart`, `test/ui_test.dart`.
- **Protocol changes:** Encrypted inner `YSession` payload types `kind: "disappearing_text"` (`msg_id`, `ttl_sec: 10`, `text`) and `kind: "disappearing_reveal"` (`msg_id`, `session_id`).
- **Security implications:** Metadata and reveal notices are AEAD-authenticated and session-bound; honest documentation that client-side disappearing messages cannot prevent screenshots, copying, or OS memory forensics.
- **Acceptance criteria:** Default is permanent and resets after send; concealed before click; timer starts only on click; authenticated reveal triggers sender countdown; duplicate/replayed reveal ignored; content removed on both sides after 10s; ordinary messages unaffected.
- **Required tests:** Unit/integration/widget tests for mode reset, concealed state, click-to-reveal countdown, authenticated reveal propagation, duplicate reveal idempotency, expiry cleanup, and wrong-session reveal rejection.
- **Dependencies:** Phase 6 (shares inner encrypted payload envelope cleanly).
- **Implementation status:** **Verified** (concealed until click, authenticated session-bound reveal, locked countdown, 10 s expiry on both endpoints, permanent default/reset, UI toggle and countdown; integration tests passing).

---

## Phase 8 — Unread Messages and Notifications

- **Implementation requirements:**
  - Track unread authenticated messages per contact (`unreadCounts[peerId]`) without counting rejected/unauthenticated packets or system noise.
  - Contact sidebar shows unread badge per contact.
  - Track scroll position in conversation view: if user is at bottom, auto-scroll and mark visible messages read; if user scrolled up reading older messages, show floating button (`↓ N new messages`), insert a `New Messages` divider at the first unread message, and **do not** force-scroll.
  - Clicking the floating button or scrolling down to the unread messages clears the badge and divider appropriately.
  - Never expose disappearing-message plaintext in notification previews/snippets; marking a disappearing message read/visible clears its unread badge **without** starting its 10-second reveal timer.
- **Relevant source files:** `lib/relay/relay_controller.dart`, `lib/main.dart`, `test/ui_test.dart`, `test/integration_test.dart`.
- **Protocol changes:** None (local UI/controller state on authenticated messages).
- **Security implications:** Prevents unauthenticated spam from inflating unread counters and prevents disappearing-message plaintext leakage in previews or premature timer activation.
- **Acceptance criteria:** Badges update on authenticated incoming messages, clear on visibility/button click, floating button & divider appear when scrolled up, disappearing plaintext hidden, reveal timer untouched until click.
- **Required tests:** Widget & integration tests for unread count increment/clear, rejected packet non-increment, scrolled-up floating button + divider behavior, and disappearing-message unread separation.
- **Dependencies:** Phases 2 and 7.
- **Implementation status:** **Verified** (unread map/counters, contact badges, New Messages divider, scrolled-up floating button, no forced scroll, unread separate from reveal; integration and widget tests passing).

---

## Phase 9 — Reproducible Setup Environment

- **Implementation requirements:**
  - Preserve existing scripts (`scripts/_launch.sh`, `run_alice.sh`, `run_bob.sh`, `run_both.sh`, `run_relay.sh`, `run_linux.sh`, `run_windows.ps1`).
  - Add `./scripts/setup.sh` (checks Go >= 1.27 / documented minimum, Flutter/Dart, runs `go mod download`/`go test` sanity or build check, `flutter pub get`, builds debug binary on macOS/Linux with clear actionable error messages for missing dependencies).
  - Add `./scripts/run-relay.sh`, `./scripts/run-alice.sh`, `./scripts/run-bob.sh` matching requested command names.
  - Preserve `pubspec.lock`, `go.mod`, `go.sum`; update `README.md` / setup docs for macOS (tested), Linux & Windows (explicitly labeled untested here unless verified).
  - Confirm `.gitignore` ignores all local keys/identities/venv/secrets.
  - If optional Python external test helper is provided, isolate in optional `.venv` + `requirements.txt` (never required for normal app use).
- **Relevant source files:** `scripts/setup.sh`, `scripts/run-relay.sh`, `scripts/run-alice.sh`, `scripts/run-bob.sh`, `README.md`, `.gitignore`.
- **Protocol changes:** None.
- **Security implications:** Ensures reproducible grading without leaking local identity files or adding mandatory external tools.
- **Acceptance criteria:** `./scripts/setup.sh` runs cleanly on macOS; all launch scripts executable and documented; Windows/Linux testing status labeled honestly.
- **Required tests:** Run `./scripts/setup.sh` and dry-check launch scripts (`bash -n`).
- **Dependencies:** Phases 2–8.
- **Implementation status:** **Verified** (`scripts/setup.sh`, `run-relay.sh`, `run-alice.sh`, `run-bob.sh`; README V2 quick start; `setup.sh --no-build` and `bash -n` pass; existing scripts preserved).

---

## Phase 10 — External Security Demonstration

- **Implementation requirements:**
  - Create `docs/EXTERNAL_SECURITY_TESTING.md`.
  - Clearly separate normal architecture (`Alice → Go Relay on Mac host → Bob`) from external test setup (Alice & Bob real apps + Go relay on Mac host + Kali VM external observer using Wireshark/TShark).
  - Explain why `127.0.0.1` loopback traffic is not directly observable from a separate Kali VM and document an authorized isolated host-only/bridged lab network topology.
  - Document Wireshark/TShark capture filters and procedures, keeping `-allow-demo-attacks` disabled by default.
  - Distinguish passive observation, controlled fault injection, and educational simulation; state explicitly that packet capture alone does not prove E2EE.
  - Provide reproducible automated/scripted verification covering: confidentiality, ciphertext integrity, replay rejection, invalid signatures, automatic session activation, encrypted file integrity, and session termination using real endpoint `CryptoEvent`s.
- **Relevant source files:** `docs/EXTERNAL_SECURITY_TESTING.md`, `test/audit_v2_network_test.dart` (recording proxy verification for V2 features).
- **Protocol changes:** None.
- **Security implications:** Demonstrates real network-observable security properties cleanly without polluting production code or misrepresenting packet capture as proof of E2EE.
- **Acceptance criteria:** Clear documentation + reproducible local wire-observation/fault-injection evidence for V2 features (`file` metadata hidden, `disappearing` text hidden, rekey traffic authenticated).
- **Required tests:** Automated V2 wire-proxy & fault-injection test suite.
- **Dependencies:** Phases 3–9.
- **Implementation status:** **Verified** (`docs/EXTERNAL_SECURITY_TESTING.md`; `test/audit_v2_network_test.dart` recording-proxy confidentiality/fault-injection tests passing; limitations documented).

---

## Phase 11 — Regression Testing and Security Reverification

- **Implementation requirements:**
  - Run `go vet ./...`, `go test -race -count=1 ./...`, `go test -count=1 ./...`, `flutter analyze`, `flutter test` (all existing + new V2 unit, protocol, widget, responsive, and integration tests).
  - Add positive and negative security tests for every V2 feature (automatic session activation, identity change warning, session rekeying, encrypted file sharing, disappearing messages, unread notifications).
  - Verify zero tracked secrets (`git status`, `git diff`, secret scan).
  - Separate automated test pass rate from security-control verification pass rate (never counting limitation-confirmation tests as security passes).
  - Create a separate V2 verification report (`docs/audit/V2_SECURITY_VERIFICATION.md` and/or `docs/audit/V2_AUDIT_REPORT.md`) while preserving all V1 audit files untouched.
- **Relevant source files:** `test/*.dart`, `relay_go/**/*_test.go`, `docs/audit/V2_SECURITY_VERIFICATION.md`, `docs/audit/V2_AUDIT_REPORT.md`.
- **Protocol changes:** None.
- **Security implications:** Independent re-verification ensures V2 additions preserve all V1 security invariants and meet >= 90% security-control pass rate with 0 unresolved Critical/High findings.
- **Acceptance criteria:** 100% Go + Flutter tests pass cleanly (`-race` clean, `flutter analyze` clean), >= 90% security-control verification pass rate, zero Critical/High open findings, V1 evidence preserved, V2 verification report complete.
- **Required tests:** Full Go + Flutter suites + Go demo harness + secret scan.
- **Dependencies:** Phases 2–10.
- **Implementation status:** **Verified** (`docs/audit/V2_SECURITY_VERIFICATION.md`; Flutter 61/61, `flutter analyze` clean, debug macOS build successful, Go vet + race tests clean, 20/20 applicable V2 security assertions, no Critical/High open findings in scope; V1 evidence preserved).