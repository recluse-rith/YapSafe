# YapSafe V2 — V1-to-V2 Regression Audit

**Audited V1 baseline:** tag `v1.0-audited`, commit `c46b8617470ec364e79e196b1cf8c9c06dc6277a`
**Audited tree:** `feature/yapsafe-v2` working tree (V2 changes uncommitted on top of the V1 tag)
**Date:** 2026-12-16
**Mode:** Read-only audit of application code; no application files were modified while producing this report.

## Result summary

| Classification | Count | Meaning |
|---|---:|---|
| PRESERVED | 17 | Original V1 behavior/evidence still present and working |
| INTENTIONAL CHANGE | 7 | Authorized V2 change that replaces or relocates V1 behavior |
| REGRESSION | 2 findings | Unintended V1 behavior loss or incorrect behavior introduced by V2 (R-01 within row 7; R-02 row 17) |
| PARTIAL (V1) | 0 | No original V1 feature is only partially preserved |
| UNVERIFIED | 1 | Platform-dependent V1 launch path not verifiable on this macOS host |

Total feature inventory rows: 26. The two regression findings are listed separately below; the separate V2 specification gaps are not V1 regressions.

**V1 regression verdict:** V1 core cryptography, protocol, session lifecycle, chat UX, identity-protection, lab code/tests, scripts, and audit evidence are preserved. Two unintended regressions were found in `lib/main.dart` / `lib/relay/relay_controller.dart`; both are low-to-medium severity and have concrete restoration steps (see **Regressions**). Separately, two V2-only spec gaps remain in file-sharing UI (see **V2 specification gaps**, not V1 regressions).

**Current verification run during this audit:**

| Command | Result |
|---|---|
| `flutter analyze` | No issues found |
| `flutter test` | 60/60 passed (includes all preserved V1 lab/protocol/widget/core tests plus V2 tests) |
| Go relay files diff vs `v1.0-audited` | No changes (`relay_go/**` identical to audited V1) |
| V1 audit docs/evidence diff | No changes to `docs/audit/AUDIT_REPORT.md`, `FINDINGS.md`, `LIMITATIONS.md`, `SECURITY_VERIFICATION.md`, `docs/audit/evidence/**` |

---

## Detailed classification

### A. App shell, navigation, and screens

| # | V1 functionality | Evidence (current) | Classification | Notes / required action |
|---|---|---|---|---|
| 1 | App bootstrap, splash screen, identity creation/selection gate (`YapSafeApp`, `SplashScreen`, `IdentityGate`) | `lib/main.dart:1-220`; diff vs `git show v1.0-audited:lib/main.dart` is limited to import changes | **PRESERVED** | Original gate and branding still drive app startup. |
| 2 | Three-section navigation (`Secure Chat`, `Security Lab`, `Settings`) | `lib/main.dart:221-459` (`MainShell`, `_Sidebar`) | **INTENTIONAL CHANGE** | Authorized Phase 2 reduction to two sections: **Chats** and **Security Center**. Standalone Lab tab intentionally removed; do **not** restore it. |
| 3 | Keep section state alive when switching sections (`IndexedStack`) | `lib/main.dart:416-427` | **PRESERVED** | Two-child `IndexedStack` still preserves Chats handshake state when navigating to Security Center and back; covered by `test/ui_test.dart` no-replay test. |
| 4 | Original responsive desktop layout behavior across 5 sizes | `test/responsive_test.dart`; `lib/main.dart` sidebar/layout | **INTENTIONAL CHANGE** | Test updated from three sections to two; still checks 800×600 through 1920×1080 for overflow and passes. Layout behavior preserved under authorized nav change. |
| 5 | Chat view: connection/approval/identity-change dialogs and banners, contact sidebar, presence, empty states, session panel, composer, warnings, logout/switch, V1 handshake feed hookup | `lib/main.dart:660-1862`; `git diff v1.0-audited -- lib/main.dart` shows no V1 feature removals beyond listed intentional/regression rows | **PRESERVED** | All original dialogs, banners, contact list, session status/keys, inspector wiring and composer remain. New V2 controls added alongside them. |
| 6 | Conversation auto-scroll behavior | `lib/main.dart:696-779` (`_onScroll`, `_onChange` post-frame); V1 always jumped to bottom when `_vizDone` | **INTENTIONAL CHANGE** | Authorized Phase 8 behavior: auto-scroll only when user is at bottom; otherwise show `New Messages` divider and floating `↓ N new messages` button. Not a regression. |
| 7 | Progressive handshake animation: log line reveal timing, 3 speeds, Skip, completion state, masked secret/key rows | `lib/main.dart:1863-2160` (`HandshakeFeed`, `_speeds`, `_startTimer`, `_skip`, `_maybeComplete`); V1/V2 diff only changes `_feedFailures` | **PRESERVED** except R-01 | Timing/playback implementation unchanged. One event-classification regression introduced in `_feedFailures` (R-01 below). |
| 8 | Inline message inspector dialog (plaintext → UTF-8 → nonce/AAD/ciphertext/tag → wire → auth/replay result, hex/base64 toggle, perspectives) | `lib/main.dart:2163-2405`; diff vs V1 is only the following section header comment | **PRESERVED** | Original inspector behavior and data stages unchanged. |
| 9 | Security Lab UI: three isolated experiment cards, Run simulation, results/verdict panel, in-app Wireshark filter/interface/capture-command helper | V1 `git show v1.0-audited:lib/main.dart` lines 1986-2282 (`LabView`); removed in V2 | **INTENTIONAL CHANGE** | Authorized removal of standalone Lab tab/UI. Underlying lab engine and tests are untouched and passing. UI experiment/Wireshark helper is no longer reachable in-app; `docs/EXTERNAL_SECURITY_TESTING.md` covers external observation instead. If reachable lab UI is later required, embed it inside Security Center without restoring a standalone tab. |
| 10 | Settings functionality: identity ID/fingerprint/public key/QR, copy public key, switch identity; trusted contacts list with fingerprints; manual add-contact with validation/error snackbar; reduce-motion switch; relay host:port save; fixed dark theme | `lib/main.dart:2408-2920` (`SecurityCenterView`: Identity & Keys, Trusted Contacts, Preferences & Relay) vs V1 `SettingsView` | **PRESERVED** | All V1 setting controls moved into Security Center with equivalent behavior; now additionally reactive to controller changes via `AnimatedBuilder`. No theme selector existed in V1 code and none is required/added (README's old "theme" wording was stale). |
| 11 | Security Center telemetry (new V2 screen) never exposing seeds/shared secrets/session keys | `lib/main.dart:2408-2920`; `test/ui_test.dart` secret assertion | **INTENTIONAL CHANGE** | New V2 functionality; additive, does not replace V1 features beyond nav rename. |

### B. Cryptography and controller protocol behavior

| # | V1 functionality | Evidence (current) | Classification | Notes / required action |
|---|---|---|---|---|
| 12 | Ed25519 identity signing, X25519 ephemeral handshake, HKDF-SHA256 key/session-ID derivation, AES-256-GCM framing/AAD/nonce/tag, replay/seq checks | `lib/crypto/ys_crypto.dart:293-...`; diff vs V1 only adds `YSession.destroy()`; existing derivation/encrypt/decrypt code unchanged | **PRESERVED** | Wire compatibility for V1 session crypto retained; destruction support is additive. |
| 13 | Relay connect/login/presence, contact key fetch, connection request/approval/rejection, retry/reconnect, offline waiting/resumption, peer key-change blocking | `lib/relay/relay_controller.dart:500-1263`; integration tests unchanged in intent and still pass | **PRESERVED** | Original flow and guards remain. Session activation remains automatic after approval and the authenticated key-confirmation checks; no human SAS step is required. |
| 14 | Identity pinning: TOFU first contact, changed key never silently overwrites pin, show old/new fingerprints, block new sessions, explicit trust replacement/reject, live session unaffected by directory key change | `lib/relay/relay_controller.dart:790-910`, `:1103-1168`; integration tests cover changed key, reject, re-present warning, accept | **PRESERVED** | Security behavior preserved. Event names changed for V2 telemetry (`IDENTITY_KEY_CHANGED`, `IDENTITY_CHANGE_ACCEPTED`) intentionally; side-effect UI regression is R-01. |
| 15 | Secure session lifecycle: approval required before handshake, busy-session rejection, key confirmation, message encrypt/decrypt, inspectors, bilateral `endSession`/`handleSessionEnd`, stale termination ignore, disconnect/relay-loss teardown | `lib/relay/relay_controller.dart:921-1090`, `:1264-1902`; V1 tests still pass with automatic key confirmation | **PRESERVED** | Teardown now also destroys key material/rekey state (V2 hardening); `secure` is set automatically after cryptographic checks. `handshakeVerifiedFingerprint`, session IDs, event log and message inspectors still populated. |
| 16 | Input guards: no session without approval, peer ID != own ID, reject wrong peer, malformed/unknown messages, replay/auth failures counters | `lib/relay/relay_controller.dart` (`_handle`, `_onHello`, `_onMsg`, counters); V1 code paths retained plus automatic activation and rekey additions | **PRESERVED** | V1 counters reset on identity select is an additive fix; core guards unchanged. |
| 17 | Ordinary text send/receive and inline inspector creation | `sendText` at `lib/relay/relay_controller.dart:2072-2131`; `_handleDecrypted` at `:1903-1934` | **REGRESSION (R-02)** | Normal text path preserved, but V2 adds unescaped typed JSON inner envelopes: certain user text starting with `{` and a reserved `kind` is swallowed as a control message instead of displayed (see R-02). |
| 18 | V1 integration scenarios and protocol/crypto audit coverage | `test/integration_test.dart` original scenarios retained with automatic activation checks; `test/audit_protocol_test.dart` byte-identical; `test/audit_crypto_test.dart` and `test/audit_network_interop_test.dart` additive only | **PRESERVED** | One assertion in integration test was narrowed to ignore non-`theirs` messages (`bob.messages.where(...kind == MsgKind.theirs)`), accommodating relay key-fetch system messages; no V1 behavior removed. |
| 19 | Lab engine and V1 lab tests | `lib/crypto/lab.dart` and `test/lab_test.dart` identical to tag; 4 lab tests pass in full suite | **PRESERVED** | Explicitly untouched as required. |
| 20 | V1 UI tests: three-section nav and in-app Lab controls | V1 tests replaced in `test/ui_test.dart`; current tests assert two sections, no standalone Lab/Settings screens, Security Center telemetry/no secrets, unread UX | **INTENTIONAL CHANGE** | Direct consequence of authorized navigation/Lab-UI removal; replacement coverage is present. |
| 21 | V1 scripts: `_launch.sh`, `run_alice.sh`, `run_bob.sh`, `run_both.sh`, `run_linux.sh`, `run_relay.sh`, `run_windows.ps1` | `git diff v1.0-audited -- scripts/` shows no modification; new `setup.sh` and hyphenated scripts are additive | **PRESERVED** | Existing scripts kept; new scripts add V2 reproducibility. |
| 22 | V1 documentation/audit evidence/tests/docs instructions | Diffstat shows V1 audit reports/evidence, `ARCHITECTURE.md`, `CRYPTOGRAPHY_GUIDE.md`, `DEFENSE_GUIDE.md`, `IMPLEMENTATION_CHANGES.md`, `INTEROPERABILITY.md`, `SECURITY_TESTS.md`, `THREAT_MODEL.md`, `WIRESHARK_GUIDE.md` unchanged; `README.md`/`docs/PROTOCOL.md`/`REMEDIATION_PLAN.md` additive or updated for V2 | **PRESERVED** | V2 docs added (`V2_IMPLEMENTATION_CHECKLIST.md`, `V2_SECURITY_VERIFICATION.md`, `EXTERNAL_SECURITY_TESTING.md`); original audit evidence intact. |
| 23 | Go relay behavior and wire schema | `relay_go/**` identical to `v1.0-audited`; new rekey/file/disappearing payloads are carried inside existing relay envelope forwarding | **PRESERVED** | No relay regression; V2 integration/wire-proxy tests pass. Existing `docs/audit/V2_SECURITY_VERIFICATION.md` records `go vet` and `go test -race` clean. |
| 24 | V1 `.gitignore` protections | `.gitignore` diff only appends local secret/runtime ignore patterns | **PRESERVED** | Existing ignore rules retained. |
| 25 | V1 README app/nav description | `README.md` updated to two-section V2 description and V2 quick start | **INTENTIONAL CHANGE** | Accurate for V2; stale V1 claims about a theme selector/About were removed (actual V1 UI did not implement them). |
| 26 | V1 Linux/Windows launch paths | Scripts unchanged, but not runnable on this macOS-only verification host | **UNVERIFIED** | No code change causing risk identified; platform verification remains outside this audit environment. |

---

## Regressions (unintended, require restoration/decision)

### R-01 — Explicit identity-key acceptance is rendered as a handshake failure in the chat feed

- **Severity:** Medium (UI/semantics; can falsely show "session was not established" styling for a successful trust action).
- **V1 behavior:** `trustReplacementKey()` emitted `PEER_IDENTITY_VERIFIED` (`git show v1.0-audited:lib/relay/relay_controller.dart` lines 709-716), which `_feedLabels` rendered as a normal `[✓]` line and which was not in `_feedFailures`.
- **V2 behavior:** `trustReplacementKey()` emits `IDENTITY_CHANGE_ACCEPTED` (`lib/relay/relay_controller.dart:880-887`). In `lib/main.dart:1852-1860`, `IDENTITY_CHANGE_ACCEPTED` is included in `_feedFailures`. `HandshakeFeed._entries()` (`lib/main.dart:1965-1975`) therefore constructs a `failure: true` entry for it; `_line()` renders `[✗]` in `YS.error` (`lib/main.dart:2093-2148`), and `failed = shown.any((e) => e.failure)` displays the footer "The secure session was not established. The step above failed." (`lib/main.dart:2040-2047`).
- **Required restoration:** Remove `'IDENTITY_CHANGE_ACCEPTED'` from `_feedFailures`; add a normal label to `_feedLabels` (or otherwise render it as success when `e.event.ok != false`). Keep `'IDENTITY_KEY_CHANGED'` in `_feedFailures`.

### R-02 — Ordinary user text matching a reserved V2 inner-envelope `kind` is intercepted and lost

- **Severity:** Low (edge-case input compatibility; normal text, file and disappearing tests pass).
- **V1 behavior:** Every decrypted `clear` payload was UTF-8 decoded and added directly as a `MsgKind.theirs` message (`git show v1.0-audited:lib/relay/relay_controller.dart` lines 1362-1387).
- **V2 behavior:** `_handleDecrypted()` (`lib/relay/relay_controller.dart:1903-1934`) parses any plaintext starting with `{` as JSON; if it is an object with a string `kind` equal to `file_meta`, `file_chunk`, `disappearing_text`, or `disappearing_reveal`, it is dispatched as a V2 control/file payload and `return`s without displaying text. A user sending literal text such as `{"kind":"file_meta", ...}` (or `disappearing_text`) will not appear as a chat message and may increment `authFailures` when the schema does not match. Plain JSON with another `kind` still displays normally.
- **Required restoration:** Make V2 inner envelopes unambiguous against ordinary text, e.g. prefix encrypted application payloads with a versioned binary/text marker (or require a dedicated envelope wrapper field that cannot be confused with user text), and treat anything without the marker as ordinary V1-compatible text. Alternatively validate and fall back to displaying ordinary text when the reserved envelope shape is invalid, while retaining strict rejection for authenticated-but-malformed V2 envelopes.

---

## V2 specification gaps (not V1 regressions)

These are omissions from the V2 Phase 6 file-sharing UI requirements, not losses of V1 functionality. They were observed during this audit and are recorded for follow-up approval before code changes.

1. **Transfer progress is not surfaced in UI — `PARTIAL` (V2 Phase 6).** `RelayController.transferProgress` is maintained for sending and receiving (`lib/relay/relay_controller.dart:312`, `:1977`, `:2023`, `:2276`, `:2318`), but `lib/main.dart` never reads `transferProgress`; sender and receiver currently have no progress indicator. Required: render active transfer progress in Chats for both directions (and clear/abort states).
2. **File type/MIME missing from preview and bubble — `PARTIAL` (V2 Phase 6).** Attachment preview string at `lib/main.dart:1427-1428` shows sanitized name, size and SHA-256 but not file type/MIME; file bubble at `lib/main.dart:1608-1626` shows name, byte count and SHA-256 but not type. Required: include allowlisted type/MIME in the pre-send preview and received-file display (controller inner metadata may need a `mime`/`type` field, still encrypted).
3. **Manual destination path dialog instead of native picker — `PARTIAL` (V2 Phase 6 wording; documented limitation).** Attach uses a manual local-path dialog (`lib/main.dart:1395-1492`); save uses a manual destination-path dialog (`lib/main.dart:797-837`). `docs/audit/V2_SECURITY_VERIFICATION.md` explicitly documents this choice (no native picker dependency), so no change is required unless native picker UX is mandated.

**Theme selector note:** V1 code fixed `ThemeMode.dark` and had no theme selector (`git show v1.0-audited:lib/main.dart` lines 62-63). Per current instruction, do **not** add a theme selector; V1 behavior is preserved as-is. The old V1 README mention of "theme/About" did not match the V1 implementation.

---

## Restoration boundary

- No V1 restore is needed for 20 preserved areas; do **not** restore the standalone Security Lab tab or add a theme selector.
- R-01 and R-02 should be fixed before treating V2 as fully regression-free.
- V2 Phase 6 UI gaps 1–2 should be scheduled separately; gap 3 is an accepted, documented design choice unless the user approves native picker work.
- This report intentionally makes no application code edits pending user approval.
