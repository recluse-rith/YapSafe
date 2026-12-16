# YapSafe — Findings

**Audited commit:** `90f65547caa9b9b596c92f17ed74a60028f951cb` (branch `test`)
**Severity scale:** Critical / High / Medium / Low / Informational. Confirmed vs. Suspected is stated per item.

**Summary (post-remediation 2026-12-16):** Critical **0**, High **0**, Medium **0**, Open Low **0** (**4 Remediated**: F-01…F-04), Informational **7** (F-05…F-11). No confirmed Critical or High finding under the project's threat model.

> **Remediation status (2026-12-16):** F-01, F-02, F-03 and F-04 are **fixed in
> the working tree** (uncommitted, pending review). F-05's documentation ambiguity
> is fixed. Evidence: `evidence/remediation_*` logs; matrix in
> `SECURITY_VERIFICATION.md` updated from actual runs. No other finding changed.

> No application source was modified *during the original audit*. The fixes listed
> above were applied afterwards and are recorded per finding.

---

## F-01 — Flutter identity seed file is created with `0644` permissions

- **Severity:** Low
- **Status:** **Remediated (2026-12-16)** — was Confirmed
- **Location:** `lib/relay/relay_controller.dart:117-122` (`saveIdentityToStore`)
- **Also:** `loadIdentities` at `:106-115`; no `FileMode`/`chmod` anywhere in `lib/`.

**Description.** The Flutter client stores all identity Ed25519 seeds in `identities.json` under the app-support directory using `File.writeAsString`. Dart creates the file with the process umask default (typically `0644`, i.e. group- and world-readable). The Go CLI correctly uses `0o600` (`relay_go/crypto/identity.go:44`).

**Impact.** On a multi-user desktop, another local user (or any process running as another account) may be able to read the private identity seeds and impersonate the user / decrypt future sessions. It does not affect network-level confidentiality. The app-support directory is usually per-user, which limits practical exposure, but the file itself is over-permissive.

**Evidence.** `dart_protocol_audit_tests.log` → `SEC-06 STORAGE EVIDENCE: identities.json mode = 0644`. Source grep for `chmod|FileMode|mode:` returns nothing.

**Reproduction.**
```bash
cd /Users/rith/YapSafe
flutter test test/audit_protocol_test.dart --plain-name "Flutter seed file"
```

**Recommendation.** Create the directory `0700` and the file `0600` (e.g. open with a restricted mode, or `chmod` after writing); consider OS keychain/secret storage. Add a regression test asserting `0600`.

**Remediation.** `_dataDir()` now applies `chmod 700` to the store directory and
`saveIdentityToStore` applies `chmod 600` after writing (best-effort, no-op on
Windows). The audit test now asserts owner-only bits and passes:
`SEC-06 STORAGE EVIDENCE: identities.json mode = 0600, dir mode = 0700`
(`evidence/remediation_flutter_full_suite.log`).

---

## F-02 — Any authenticated user can toggle a global relay attack mode

- **Severity:** Low (demo functionality with availability/abuse impact)
- **Status:** **Remediated (2026-12-16)** — was Confirmed
- **Location:** `relay_go/cmd/server/main.go:155-168` (`setattack`), `204-225` (`forward` attack modes)

**Description.** The relay accepts a `setattack` envelope from any logged-in user and changes a process-global `attackMode` (`tamper`, `replay`, `mitm`) that then applies to **all** forwarded traffic. The Flutter Security Lab no longer uses this path (it runs locally), but the server still exposes it in normal operation.

**Impact.** A malicious or curious authenticated user can tamper with, duplicate or MITM other users' live sessions, or simply degrade availability. This is within the "untrusted relay" threat model (a relay can already do this), but the capability is unexpectedly delegated to any *client* rather than being confined to a deliberate demo mode.

**Evidence.** `go_audit_tests_full_verbose.log` → `TestAuditAnyLoggedInUserCanEnableAttackMode`: `CONFIRMED: any authenticated user toggled the global relay attack mode`, relay log `attack mode set to "tamper" by eve`.

**Recommendation.** Gate `setattack` behind an explicit server flag (e.g. `-allow-demo-attacks`) or remove it from the normal build; keep the `-attack` startup flag for controlled demonstrations only.

**Remediation.** `setattack` now returns an error unless the relay is started with
`-allow-demo-attacks` (default off). The `-attack` startup flag and the Flutter
Security Lab are unchanged. Tests: `TestAuditAnyLoggedInUserCanEnableAttackMode`
(default mode rejects) and `TestAuditDemoAttacksWorkWhenExplicitlyEnabled` (demo
still works) — `evidence/remediation_go_tests.log`.

---

## F-03 — Relay holds the global mutex across a blocking broadcast (lock-across-I/O stall)

- **Severity:** Low (Medium if availability is in scope)
- **Status:** **Remediated (2026-12-16)** — was Confirmed
- **Location:** `relay_go/cmd/server/main.go:163-167`

```go
mu.Lock()
for _, o := range users {
    o.send(Envelope{Type: "attackstatus", Text: m}) // blocking write while holding mu
}
mu.Unlock()
```

**Description.** `setattack` holds the process-wide `mu` (also used for login, presence and forward routing) while writing to every connected socket. A client that stops reading causes the corresponding `send` to block, so `mu` is never released; all other logins and forwards stall.

**Impact.** A single authenticated client can freeze the relay for everyone (denial of service). The login path already demonstrates the correct pattern (collect targets under the lock, release it, then send), so this is an inconsistency rather than a design necessity.

**Evidence.** `go_audit_tests_full_verbose.log` → `TestAuditBlockedBroadcastStallsGlobalLock`: `CONFIRMED: victim login stalled >1.2s while setattack broadcast held the global mutex`.

**Recommendation.** Collect the target list under `mu`, unlock, then send; or give each connection its own bounded writer goroutine/queue.

**Remediation.** The `setattack` branch now snapshots the connected clients under
`mu`, releases it, then sends. The login path was also reordered to send the
`presence` reply to the new client before notifying existing peers, so a peer that
stops reading can no longer delay an unrelated login. Remaining per-connection
backpressure is inherent (a blocked write only stalls that peer's own stream).
Test: `TestAuditBlockedBroadcastDoesNotStallGlobalLock` passes
(`evidence/remediation_go_tests.log`).

---

## F-04 — Non-ASCII IDs: Dart AAD uses UTF-16 code-unit length, diverging from Go

- **Severity:** Low (interop/correctness; Medium if non-ASCII user IDs are expected)
- **Status:** **Remediated (2026-12-16)** — was Confirmed
- **Location:** `lib/crypto/ys_crypto.dart:326-339` (`aad`), specifically `from.codeUnits.length` / `to.codeUnits.length`
- **Go reference:** `relay_go/crypto/session.go:96-102` uses byte length (`len(from)`).

**Description.** The AAD is `be16(len)||field||…`. Dart uses `String.codeUnits.length` (UTF-16 code units) but then appends `utf8.encode(field)`. For non-ASCII IDs these disagree: `"é"` has `codeUnits.length == 1` but 2 UTF-8 bytes. Go prefixes the byte length. Dart↔Dart still works (both use the same function), but a Dart↔Go message with a non-ASCII ID will fail AEAD authentication.

**Impact.** Go↔Dart interoperability fails for non-ASCII identities (e.g. Khmer names). It is **not** a confidentiality or authentication failure, and the per-message `from`/`to` identity checks are unaffected. The malformed length prefix also makes the AAD encoding internally inconsistent for non-ASCII fields.

**Evidence.**
- Go: `TestAuditAADUsesUTF8ByteLength` → `0002c3a9…`
- Dart: `dart_crypto_audit_tests.log` → AAD for `"é"` starts `0001c3a9`, asserted `!=` Go bytes.

**Reproduction.**
```bash
cd /Users/rith/YapSafe/relay_go && go test -run 'TestAuditAAD' -v ./crypto
cd /Users/rith/YapSafe && flutter test test/audit_crypto_test.dart --plain-name "AAD uses UTF-16"
```

**Recommendation.** Use `utf8.encode(field).length` for the length prefix in Dart (or a single shared byte encoding helper), and add a Dart↔Go non-ASCII vector test.

**Remediation.** Dart now prefixes the UTF-8 **byte** length, matching Go. The
pinned ASCII vector is unchanged and the non-ASCII vector now matches
(`aad("é","bob",0)` → `0002c3a9…`). Test flipped to assert equality:
`SEC-09 parity: AAD uses UTF-8 byte length`
(`evidence/remediation_flutter_full_suite.log`). Go↔Dart end-to-end sessions are
still blocked by F-05, so this fix removes the primitive-level divergence but does
not by itself make the clients interoperable.

---

## F-05 — Shipped Go CLI lacks approval/termination; Go↔Flutter sessions do not complete

- **Severity:** Informational (documented interop limitation)
- **Status:** Confirmed
- **Location:** `relay_go/cmd/client/main.go` (no `connreq`/`connaccept`/`connreject`/`sessionend` handling; grep returns none). Flutter requires approval at `lib/relay/relay_controller.dart:1150-1151,1186-1195`.

**Description.** The Go CLI implements only the base signed-X25519 handshake and messages. The Flutter client requires a signed `connreq`/`connaccept` approval before any handshake is accepted or started. Consequently a Flutter client and the shipped Go CLI cannot establish an authenticated session: the CLI ignores the request (or, if it is the initiator, the Flutter client rejects its unapproved `hello`).

**Impact.** No end-to-end Go↔Flutter messaging with the shipped binaries. Primitive/wire compatibility (HKDF, ASCII AAD, AES-GCM) is correct.

**Evidence.** `dart_network_interop_tests.log` → `SEC-09 EVIDENCE: Go CLI never approved the Flutter request. Flutter awaitingApproval=true secure=false`; CLI log shows it waiting for the Flutter side to start the (base) handshake.

**Recommendation.** Implement `connreq`/`connaccept` (and `sessionend`) in the Go CLI, or document unambiguously (README/INTEROPERABILITY) that the CLI is a base-handshake reference and not a full interop peer.

**Remediation (documentation only, 2026-12-16).** `docs/INTEROPERABILITY.md`,
`README.md`, `docs/ARCHITECTURE.md` and `docs/IMPLEMENTATION_CHANGES.md` now state
plainly that the CLI implements only the base handshake, name the missing
messages, and say it cannot complete a Flutter approval session. The interop gap
itself is **not** fixed (SEC09-T4 remains Partial).

---

## F-06 — First-contact TOFU allows relay name squatting

- **Severity:** Informational (documented threat-model limitation)
- **Status:** Confirmed
- **Location:** `relay_go/cmd/server/main.go:105-118`; `relay_go/crypto/identity.go:120-123`

**Description.** `VerifyLogin` verifies a signature using the public key supplied *inside* the proof; the relay then binds the name to that key on first login (TOFU). Anyone who logs in first with a name owns it, and the real owner is rejected. Peer keys are likewise fetched from the relay on first contact and must be verified out of band.

**Impact.** First-contact impersonation / denial of name ownership. Explicitly listed in `docs/THREAT_MODEL.md` ("first-contact key substitution", "name hijack at relay").

**Evidence.** `go_audit_tests_full_verbose.log` → `TestAuditFirstContactTOFUAllowsNameSquatting`: `CONFIRMED LIMITATION: first-contact TOFU lets an earlier user hold the name`.

**Recommendation.** Keep the limitation explicit; consider an out-of-band identity exchange (QR) as the primary trust bootstrap, with the relay directory only as a convenience.

---

## F-07 — No secure key disposal / zeroization

- **Severity:** Informational (limitation; no demonstrated exploit)
- **Status:** Confirmed (source)
- **Location:** `lib/crypto/ys_crypto.dart:300` (`destroyed` field, never set to true), `:342,357` (only checked); `lib/relay/relay_controller.dart:853-874` (drops references)
- **Go:** `handshake.go:101-102` clears the initiator ephemeral private key by setting it to `nil`, but relies on GC; `Session` holds AEAD objects.

**Description.** Session keys are retained as `keyAB`/`keyBA` byte lists and `SecretKey`s; ending a session drops references but does not erase memory. The `destroyed` guard exists but is never triggered. Go clears `ephPriv` after `Finish` but does not zeroize the underlying bytes.

**Impact.** If an attacker can read process memory (compromised/unlocked host), keys may still be recoverable after "termination". This is outside the stated threat model (stolen unlocked device is explicitly excluded) but is a real forward-secrecy hygiene gap.

**Recommendation.** Implement best-effort zeroization (overwrite buffers, set `destroyed`), avoid retaining raw keys longer than needed, and document that cryptographic erasure cannot be guaranteed in managed runtimes.

---

## F-08 — Random 96-bit GCM nonces (birthday bound)

- **Severity:** Informational
- **Status:** Confirmed (design observation)
- **Location:** `relay_go/crypto/session.go:67-70`; `lib/crypto/ys_crypto.dart:345` (`_randomBytes(12)`)

**Description.** Each message uses a fresh random 12-byte nonce with a long-lived per-direction key. Random nonces are standard but the collision probability grows after ~2³² messages (NIST bound). The sequence number is in the AAD, which limits some misuse but does not make nonce reuse safe for GCM.

**Impact.** Practical risk is negligible for a two-person chat in an academic setting; theoretically relevant at very high message volumes or if the RNG is compromised.

**Evidence.** Both suites' nonce-uniqueness tests (5000 messages, no collision) — probabilistic sanity only.

**Recommendation.** Prefer a counter-based nonce (e.g. 4-byte fixed prefix + 8-byte counter) or rotate keys periodically; keep the seq/AAD binding.

---

## F-09 — Relay logs every envelope (ciphertext + metadata)

- **Severity:** Informational (privacy; within "metadata not protected")
- **Status:** Confirmed (source)
- **Location:** `relay_go/cmd/server/main.go:170-171`

**Description.** The relay logs `From`, `To`, type and the full JSON body (ciphertext, nonces, `eph_pub`, signatures, request ids). It never logs plaintext (verified with the canary), but it creates a durable metadata/ciphertext log.

**Impact.** Metadata retention and ciphertext archival; not a message-confidentiality break. Consistent with the documented "metadata privacy not covered" limitation.

**Recommendation.** Log counters/metadata only in normal mode; keep full-body logging behind a debug flag.

---

## F-10 — Demo private keys removed from tree but remain in Git history

- **Severity:** Informational
- **Status:** Confirmed
- **Location:** commit `c2d3218` (`chore(security): remove committed demo private keys; ignore identity material`) removed `relay_go/alice.key`, `bob.key`, `carol.key`, `*-contacts.json`.

**Description.** The current tree is clean (`git grep` for seeds/`PRIVATE KEY` finds none; `*.key` ignored), but the removed keys are still recoverable from history (`b6b3fd9`). History was intentionally not rewritten.

**Impact.** Only demo identities were exposed; they must be treated as compromised and never reused. `docs/IMPLEMENTATION_CHANGES.md` already states this.

**Recommendation.** Keep the warning; if the repository is shared publicly, consider rotating any identity that ever used those seeds (none should exist in real use).

---

## F-11 — One transient Flutter test timeout on first full run

- **Severity:** Informational (test stability)
- **Status:** Confirmed once, not reproducible
- **Location:** `test/integration_test.dart` → `Bob-initiated termination disables Alice messaging`

**Description.** The first full `flutter test` run (immediately after `flutter pub get`) timed out after 30 s on this test; subsequent runs passed.

**Evidence.** `evidence/flutter_test.log` (failure) vs `evidence/flutter_full_suite.log` (49/49 pass). 3/3 isolated runs and three subsequent full runs passed.

**Impact.** Reproducibility noise for graders/CI; not a product security defect.

**Recommendation.** Investigate test timing/parallelism (e.g. serialize integration tests or increase `waitFor` budgets); ensure CI uses a consistent runner.

---

## Suspected / observations (not confirmed vulnerabilities)

| ID | Observation | Assessment |
|---|---|---|
| S-01 | Key confirmation is one-way: the initiator marks the session secure after the responder's signed `reply` (plus its own empty confirmation message); the responder confirms by decrypting it. | A malicious responder can cause a failed session, not a confidentiality break. Informational. |
| S-02 | `connreject` is unauthenticated (`relay_controller.dart:574-581,1099-1110`). | A forged reject can only cause a failed/slow attempt; it cannot create a session or read messages. Already documented in `THREAT_MODEL.md`. |
| S-03 | `_seenRequestIds` is cleared on connect/disconnect (`relay_controller.dart:290-297`), so a signed `connreq` replayed within the ±120 s window after a reconnect could re-prompt the user. | Requires a user approval and a real peer signature; no session hijack. Low impact. |
| S-04 | Peer public keys are fetched from the relay on first contact (TOFU) at `relay_controller.dart:722-733,612-678`. | Documented first-contact limitation (F-06); pinned keys are never silently replaced. |

---

## Positive security observations (for balance)

- Session-id derivation uses a dedicated HKDF label and does not expose AES key bytes (`ys_crypto.dart:315-320`; `IMPLEMENTATION_CHANGES.md` documents the prior bug).
- Pinned keys are never silently overwritten; replacement requires explicit fingerprint verification (`relay_controller.dart:619-719`).
- Approval messages use unambiguous length-prefixed signed encodings (`relay_controller.dart:803-812,934-964,1067-1097`).
- Termination is bound to the current session id and duplicated/stale notices are ignored (`relay_controller.dart:815-851`).
- Malformed protocol lines are dropped without breaking the pipeline (`relay_controller.dart:445-473`); verified by the robustness test.
