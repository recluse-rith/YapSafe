# YapSafe — Independent Security Audit Report

**Project:** YapSafe — interactive end-to-end encrypted desktop messenger (Flutter/Dart client, Go relay, Go CLI reference client)
**Audit type:** Independent academic security audit (black-box + white-box source review)
**Repository:** `/Users/rith/YapSafe` (`https://github.com/recluse-rith/YapSafe`)
**Branch:** `test`
**Audited commit:** `90f65547caa9b9b596c92f17ed74a60028f951cb` (+ uncommitted R-01…R-04 remediation)
**Commit subject:** `fix(session): either side can request; offline requests resume when peer connects`
**Audit date:** 2026-12-15 (UTC) · **Post-remediation verification:** 2026-12-16 (UTC)
**Auditor stance:** All prior claims treated as unverified until supported by reproducible evidence. Initial audit tests were strictly additive (`application source unmodified`). Following approval, remediation items R-01…R-04 were applied to the working tree and re-verified.

> This is an academic prototype, not a production secure-messaging platform. The audit scope and findings are calibrated to that scope.

---

## 1. Executive summary

YapSafe implements a coherent, correctly-composed end-to-end encryption design:

- Long-term **Ed25519** identity keys authenticate a **signed X25519** handshake.
- Both endpoints derive **two direction-separated AES-256-GCM keys** via **HKDF-SHA256**.
- Messages are authenticated with the sender, recipient and sequence number bound in **AAD**; replays are rejected with a monotonic sequence check.
- Connection establishment requires an **explicitly signed, expiring, non-duplicable approval** (`connreq`/`connaccept`), separate from fingerprint verification.
- Sessions can be **bilaterally terminated** with a signed, session-id-bound notice.

I ran the existing suites and then added independent tests that exercise the **real receiving endpoints**, the **real Go relay**, and an **observing TCP proxy**. Following remediation of R-01…R-04 in the working tree, **49/49 Flutter tests** and **29/29 Go tests** pass (Go race detector clean), `flutter analyze` reports no issues, and the Go educational attack demo (`cmd/demo`) runs cleanly.

**No Critical or High severity findings were confirmed.** The essential confidentiality, integrity, authentication, replay, approval and termination controls are verified. All **four Low** findings from the baseline audit (**F-01…F-04**) are **remediated and verified in the working tree**, leaving **0 open Low** findings and **7 Informational** items/limitations (**F-05…F-11**):

1. ~~**Low – non-ASCII identity interop bug (F-04):**~~ **Remediated (R-01):** Dart's AAD length prefix now uses UTF-8 bytes (`utf8.encode(field).length`), matching Go (`aad("é","bob",0)` → `0002c3a9…`).
2. ~~**Low – Flutter private-key file permissions (F-01):**~~ **Remediated (R-02):** `identities.json` and its parent `yapsafe/` directory are restricted to `0600`/`0700` on POSIX systems.
3. ~~**Low – relay demo attack switch reachable by any logged-in user (F-02):**~~ **Remediated (R-03):** `setattack` now requires `-allow-demo-attacks` (off by default); `-attack` startup flag and the local Flutter Security Lab still work for demos.
4. ~~**Low – relay lock held across blocking I/O (F-03):**~~ **Remediated (R-03):** `setattack` snapshots targets under the global mutex before broadcasting, and login sends `presence` before peer notifications.

**Pass rates (reported separately):**
- **Automated test suite pass rate:** **78 / 78 (100.0%)** (**49 / 49** Flutter + **29 / 29** Go with `-race`). Note that **2 of these 78 passing tests** confirm known limitations rather than proving a security control holds (`TestAuditFirstContactTOFUAllowsNameSquatting` for F-06; `SEC-09: shipped Go CLI cannot complete the Flutter approval handshake` for F-05).
- **Security verification matrix pass rate:** **43 / 46 = 93.5%** of security-control assertions pass (`43 Pass`, `3 Partial`, `0 Fail`), excluding `SEC03-T8` (which confirms the TOFU limitation). Across all **47** matrix rows, **43 / 47 = 91.5%** verify security guarantees (`1 Limitation`: `SEC03-T8`; `3 Partial`: `SEC06-T3`, `SEC06-T4`, `SEC09-T4`).

**Verdict:** **Academically ready for submission** (once working-tree changes are reviewed and committed). All essential cryptographic and protocol claims are supported by reproducible evidence, all four baseline Low findings are fixed, and remaining limitations (Go CLI approval gap, first-contact TOFU, no memory zeroization) are explicitly and accurately documented without overclaiming full Go↔Flutter symmetry.

---

## 2. Scope and methodology

### 2.1 Components inspected

| Component | Path |
|---|---|
| Go crypto (handshake, session, identity) | `relay_go/crypto/` |
| Go relay server | `relay_go/cmd/server/main.go` |
| Go CLI client | `relay_go/cmd/client/main.go` |
| Go demo/attack harness | `relay_go/cmd/demo/main.go` |
| Dart crypto (sessions, handshake, lab) | `lib/crypto/ys_crypto.dart`, `lib/crypto/lab.dart` |
| Flutter relay controller (login, approval, session lifecycle) | `lib/relay/relay_controller.dart` |
| Flutter UI | `lib/main.dart`, `lib/ui/` |
| Tests | `test/`, `relay_go/crypto/crypto_test.go` |
| CI | `.github/workflows/ci.yml` |
| Docs | `README.md`, `docs/PROTOCOL.md`, `docs/THREAT_MODEL.md`, `docs/SECURITY_TESTS.md`, `docs/INTEROPERABILITY.md`, `docs/IMPLEMENTATION_CHANGES.md`, `docs/ARCHITECTURE.md`, `docs/CRYPTOGRAPHY_GUIDE.md`, `relay_go/PROTOCOL.md`, `relay_go/README.md` |

### 2.2 Method

1. **Baseline:** recorded commit, branch, toolchain and OS (see `evidence/environment_and_provenance.md`); hashed all audited source files.
2. **Existing suites:** ran `go vet`, `go test`, `go test -race`, `flutter analyze`, `flutter test` (full output + exit codes in `evidence/`).
3. **Assertion review:** read each existing test and classified what it actually proves vs. what the docs claim.
4. **Independent tests (additive, no source changes):**
   - `relay_go/crypto/audit_security_test.go` — AAD/parity, directional keys, cross-session replay, nonce uniqueness, metadata binding, ephemeral-key clearing, wire-JSON secret check, `0600` file mode.
   - `relay_go/cmd/server/audit_relay_test.go` — relay login name binding, first-contact TOFU, name-mismatch rejection, global attack-mode switch, lock-across-I/O stall.
   - `test/audit_crypto_test.dart` — Dart↔Go HKDF and AAD parity, tamper/replay/cross-session, key separation, nonce uniqueness, login-name binding.
   - `test/audit_protocol_test.dart` — real `RelayController` endpoint vs. a controlled fake relay: forged/expired/duplicate `connreq`, forged `connaccept`, no-handshake-without-approval, malformed-input robustness, seed-file mode.
   - `test/audit_network_interop_test.dart` — real Go relay + **recording TCP proxy** for wire observation (SEC-10); real **shipped Go CLI** probe for interop (SEC-09).
5. **Evidence capture:** sanitized logs only; no private keys, seeds, shared secrets or session keys were published. Wire captures were grepped for the canary, seed and key material and the logs contain public fingerprints/ciphertext only.

### 2.3 Positive / negative controls

Every rejection test is paired with a positive control (a genuine message/session must still work) so that "rejection" cannot be produced by a broken system. Examples: genuine decrypt before tamper; repeated plaintext accepted while a duplicated packet is rejected; a correctly signed request is accepted while a forged/expired/duplicate one is rejected; a live session decrypts the captured packet while a new session cannot.

---

## 3. Verified security properties

| Property | Status | Evidence |
|---|---|---|
| SEC-01 Confidentiality | **Verified** | Go/Dart encrypt/decrypt, ciphertext hides plaintext, no plaintext on observed TCP stream, relay log has no plaintext, no seed/session keys on wire |
| SEC-02 Integrity | **Verified** | GCM tag rejects tampered ciphertext/nonce; AAD rejects mutated from/to/seq; both languages; endpoint wiring inspected |
| SEC-03 Identity authentication | **Verified (post-verification; TOFU on first contact)** | Bad Ed25519 signatures, unknown peers, MITM eph swap, forged `connreq`/`connaccept` all rejected; pinned keys never silently replaced; first contact is TOFU (`SEC03-T8` confirms limitation F-06) |
| SEC-04 Replay protection | **Verified** | Same-session replay → `ErrReplay`; cross-session replay → decrypt failure (fresh keys); repeated plaintext accepted; stale termination ignored |
| SEC-05 Key agreement | **Verified** | Both endpoints derive identical directional keys that differ per direction; fresh keys and session id per session; HKDF matches RFC 5869 in Go and Dart |
| SEC-06 Forward secrecy | **Partial (architectural)** | Ephemeral X25519 + identity-only signing supports FS; Go clears the initiator ephemeral private key; memory zeroization not implemented and not demonstrated |
| SEC-07 Connection authorization | **Verified** | Signed, expiring, duplicate-tracked requests; forged approvals rejected; no handshake without approval; rejection prevents session |
| SEC-08 Session termination | **Verified** | Bilateral authenticated termination; terminated sessions reject packets; reconnect yields a fresh session |
| SEC-09 Go–Flutter interoperability | **Partial (primitive parity verified; CLI approval gap remains)** | HKDF and **both ASCII & non-ASCII AAD** parity verified (F-04 fixed); full authenticated session **cannot** form because the shipped Go CLI does not implement `connreq`/`connaccept`/`connreject`/`sessionend` (F-05, documented) |
| SEC-10 Network observation | **Verified (supporting)** | Recording proxy: 0 plaintext canary occurrences, ciphertext and eph_pub present, no seed/session-key field names, relay log clean |

Detailed per-test evidence and source locations are in **`docs/audit/SECURITY_VERIFICATION.md`**.

---

## 4. Failed or partially verified properties

| Property | Why not fully verified | Impact |
|---|---|---|
| SEC-06 forward secrecy | Architectural support is evident and Go clears the initiator ephemeral key, but there is no memory zeroization; Dart retains `keyAB`/`keyBA` and the `destroyed` flag is never set. Memory-erasure behaviour cannot be demonstrated in this environment. | Compromise of a live/unlocked process could still expose keys. Does not contradict the "identity-key compromise ≠ past sessions" claim. |
| SEC-09 interop | Shipped Go CLI has no `connreq`/`connaccept`/`connreject`/`sessionend`; Flutter requires approval, so Go↔Flutter sessions do not complete (empirically confirmed). *(Non-ASCII AAD divergence F-04 has been fixed.)* | Interop is limited to shared primitives (HKDF, ASCII & non-ASCII AAD, AES-GCM) and wire framing; not a confidentiality failure. |

---

## 5. Test pass rate vs. security verification pass rate

### 5.1 Automated test suite pass rate (post-remediation)

| Suite | Command | Result |
|---|---|---|
| Go vet | `go vet ./...` | clean (exit 0) |
| Go tests + race | `go test -race -count=1 ./...` | **29/29 passed** (`cmd/server` + `crypto`, exit 0) |
| Go demo harness | `go run ./cmd/demo` | Alice↔Bob chat works; 7/7 attacks blocked (exit 0) |
| Flutter analyzer | `flutter analyze` | **No issues found** (exit 0) |
| Flutter tests | `flutter test` | **49/49 passed** (exit 0; 3 consecutive remediation runs + post-inspection run) |

Automated test inventory: **29 Go tests** (14 original Go crypto + 9 audit crypto + 6 audit server) and **49 Flutter tests** (29 original + 11 audit crypto + 7 audit protocol + 2 audit network/interop) = **78 / 78 (100.0%)**.

**Important distinction:** **2 of the 78 passing automated tests** merely confirm known limitations rather than proving a security defense succeeds:
1. `TestAuditFirstContactTOFUAllowsNameSquatting` (`relay_go/cmd/server/audit_relay_test.go`) — passes by confirming F-06 (TOFU allows first-contact name squatting).
2. `SEC-09: shipped Go CLI cannot complete the Flutter approval handshake` (`test/audit_network_interop_test.dart`) — passes by confirming F-05 (`alice.secure == false` because Go CLI lacks approval messages).

### 5.2 Security verification matrix pass rate

- **Security-control assertions only (`46` rows, excluding `SEC03-T8` limitation confirmation):** **43 / 46 = 93.5%** (`43 Pass`, `3 Partial`: `SEC06-T3`, `SEC06-T4`, `SEC09-T4`; `0 Fail`).
- **All `47` matrix rows (including `SEC03-T8`):** **43 / 47 = 91.5%** verified security guarantees (`43 Pass`, `3 Partial`, `1 Limitation` confirmed: `SEC03-T8`, `0 Fail`). *(Pre-remediation, `SEC09-T3` failed; post-remediation `SEC09-T3` passes. Counting `SEC03-T8` as `Pass` yielded `44/47 = 93.6%` in an intermediate draft, which is avoided here to keep limitation confirmations distinct from verified controls.)*

> Reproducibility note: on the **first** baseline Flutter run the pre-existing test `Bob-initiated termination disables Alice messaging` hit a 30 s test timeout (log: `evidence/flutter_test.log`). It did not reproduce: 3/3 isolated runs, three consecutive remediation runs, and our post-inspection run all passed (**49/49**). This is recorded as an informational test-stability finding (F-11), not a product security defect.

---

## 6. Findings by severity

Full detail in `docs/audit/FINDINGS.md`.

| ID | Severity | Status | Title |
|---|---|---|---|
| F-01 | Low | **Remediated** | Flutter identity seed file created with `0644` permissions (`0600`/`0700` enforced) |
| F-02 | Low | **Remediated** | Any authenticated user can toggle a **global** relay attack mode (`setattack` now gated behind `-allow-demo-attacks`) |
| F-03 | Low | **Remediated** | Relay holds the global mutex across a blocking `attackstatus` broadcast (broadcast moved outside `mu`) |
| F-04 | Low | **Remediated** | Non-ASCII IDs: Dart AAD uses UTF-16 code-unit length, diverging from Go (now uses UTF-8 byte length) |
| F-05 | Informational | Confirmed (docs clarified) | Shipped Go CLI lacks approval/termination → Go↔Flutter authenticated sessions cannot form |
| F-06 | Informational | Confirmed | First-contact TOFU allows relay name squatting |
| F-07 | Informational | Confirmed | No secure key disposal/zeroization (`destroyed` unused; keys retained) |
| F-08 | Informational | Confirmed | Random 96-bit GCM nonces (birthday bound; prefer counter-based) |
| F-09 | Informational | Confirmed | Relay logs every envelope (ciphertext + metadata; no plaintext) |
| F-10 | Informational | Confirmed | Demo private keys removed from tree but remain in Git history |
| F-11 | Informational | Confirmed once | One transient Flutter test timeout on first baseline run (not reproducible) |

**Post-remediation summary — Confirmed Critical: 0 · High: 0 · Medium: 0 · Open Low: 0 (4 Remediated) · Informational: 7.**

Suspected/observations (not confirmed vulnerabilities): one-way key confirmation; unauthenticated `connreject`; request-id replay set reset on reconnect; public-key directory is TOFU. All are either documented or consequence-free in the stated threat model.

---

## 7. Essential fixes status (post-remediation)

All four baseline Low/documentation items (**R-01…R-04**) were implemented and verified in the working tree on 2026-12-16:

1. **R-01 / F-04 (non-ASCII AAD):** **Done.** Dart `YSession.aad` now prefixes `utf8.encode(field).length`, matching Go (`0002c3a9…`).
2. **R-02 / F-01 (key at rest):** **Done.** Flutter `identities.json` is restricted to `0600` inside a `0700` `yapsafe/` directory on POSIX platforms.
3. **R-03 / F-02 & F-03 (relay):** **Done.** `setattack` requires `-allow-demo-attacks` (off by default); `attackstatus` broadcasts after releasing `mu`, and login sends `presence` before notifying peers.
4. **R-04 / F-05 & SEC-09 (docs):** **Done.** `README.md`, `docs/INTEROPERABILITY.md`, `docs/ARCHITECTURE.md`, `docs/IMPLEMENTATION_CHANGES.md`, and `docs/PROTOCOL.md` state unambiguously that the Go CLI lacks `connreq`/`connaccept`/`connreject`/`sessionend` and cannot complete a Flutter approval session.

**Remaining essential fixes before submission:** **No mandatory code fixes remain** for a university cryptography final project. Only operational finalization remains: review the uncommitted working-tree diff and commit/push when ready, and ensure oral-defense/report statements preserve the documented scope and limitations. (Full Go↔Flutter interoperability and R-05…R-09 remain deliberately out of scope for this submission.)

---

## 8. Optional future improvements

- Counter-based / per-message ratchet nonces, or periodic key rotation, to remove the GCM birthday concern.
- Explicit key zeroization and a per-session ratchet (Double Ratchet) for post-compromise security.
- Authenticate `connreject` (or make rejection purely informational), and persist a short-lived request-id cache across reconnects.
- Encrypt the on-disk identity store (OS keychain / DPAPI / libsecret).
- Add a four-way automated interop matrix (Go↔Go, Dart↔Dart, Go↔Dart, Dart↔Go) once the CLI implements approval.
- Bound message sizes and add basic relay rate limiting (availability hygiene).
- Consider a transcript-hash binding of both identities and both ephemeral keys in a single signature (current two signatures are correct but more verbose).
- Constrain relay logging to metadata counters in normal mode.

---

## 9. Academic submission readiness

**Ready for academic submission** (pending final git commit of the working-tree changes).

- All essential cryptographic/protocol controls (confidentiality, integrity, post-verification authentication, replay, key agreement, approval, termination) are verified with positive and negative controls (**43 / 46 = 93.5%** security-control verification pass rate; **43 / 47 = 91.5%** across all matrix rows).
- **0 Critical, 0 High, 0 Medium, 0 open Low findings** (all 4 baseline Low findings F-01…F-04 remediated and verified).
- Normal encrypted communication and educational attack demonstrations work reliably (**49/49** Flutter tests, **29/29** Go tests with `-race`, `flutter analyze` clean, `go run ./cmd/demo` clean).
- Remaining limitations (`F-05` Go CLI approval gap, `F-06` first-contact TOFU, `F-07` no memory zeroization, `F-08` random 96-bit GCM nonces, `F-09` relay envelope logging) are explicitly documented and reproducible, with no overclaimed production-grade security or full Go↔Flutter symmetry.

---

## 10. Remaining security limitations

See `docs/audit/LIMITATIONS.md` for the full list. Highlights: metadata privacy not protected; no DoS resistance; first-contact TOFU (`F-06`); Go CLI approval gap (`F-05`); no secure memory erasure (`F-07`); no post-compromise security / ratchet; single message key per direction per session (`F-08`); relay can drop termination notices; relay logs envelopes (`F-09`); no third-party audit. *(F-01…F-04 are remediated.)*

---

## 11. Questions the students should be able to answer at oral defense

1. Why are there **two** direction keys instead of one AES-GCM key, and how does each side choose send vs. recv?
2. What exactly is signed in `hello` and `reply`, and why does that prevent the relay from swapping the ephemeral X25519 key?
3. Why is the sequence number in the AAD **and** in a monotonic `lastSeq` check? What does each mechanism stop?
4. How does the system prevent a **cross-session** replay if two sessions use different keys? Where do the fresh keys come from?
5. Why is a **saved contact not sufficient** to start a session? What does the signed `connreq`/`connaccept` add, and what is it *not* (identity verification)?
6. What is trust-on-first-use, and what exactly does fingerprint verification change? Where is the first-contact MITM window?
7. How does termination avoid killing a *newer* session (session-id binding)? What can a malicious relay still do?
8. What is forward secrecy here, and which keys give it? Why does compromising the Ed25519 identity key later **not** reveal past session keys? What does the implementation **not** guarantee (zeroization)?
9. Why is HKDF composed manually, and how do you know the Go and Dart versions match? (Show the RFC 5869 vector and the ASCII AAD vector.)
10. What data does the relay actually see (addresses, timing, sizes, eph_pub, ciphertext, metadata)? What did the recording proxy prove, and what is it *not* proof of?
11. Why can the shipped Go CLI not complete a session with the Flutter client, and what would you add to fix it?
12. What is the non-ASCII AAD bug, why does it only affect Go↔Dart, and how would you fix it?
13. Which findings are Low vs. Informational, and why are none Critical/High under your threat model?

---

## Appendix A — Reproducibility

All commands, exit codes and sanitized logs are in `docs/audit/evidence/` (see `evidence/COMMANDS.md` and `evidence/README.md`). Environment and source hashes are in `evidence/environment_and_provenance.md`.

## Appendix B — Integrity of this audit

- During the initial audit (2026-12-15), no application source file was edited.
- On 2026-12-16, approved remediation items **R-01…R-04** were applied to `lib/crypto/ys_crypto.dart`, `lib/relay/relay_controller.dart`, `relay_go/cmd/server/main.go`, and project documentation (`README.md`, `docs/ARCHITECTURE.md`, `docs/IMPLEMENTATION_CHANGES.md`, `docs/INTEROPERABILITY.md`, `docs/PROTOCOL.md`), with regression tests updated in `test/audit_crypto_test.dart`, `test/audit_protocol_test.dart`, and `relay_go/cmd/server/audit_relay_test.go`.
- Evidence logs were produced by the commands recorded in `evidence/COMMANDS.md`.
- No secrets were written to evidence: only public fingerprints, public keys, nonces, ciphertext and pass/fail messages appear.
