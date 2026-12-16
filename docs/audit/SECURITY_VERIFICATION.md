# YapSafe — Security Verification Matrix

**Audited commit:** `90f65547caa9b9b596c92f17ed74a60028f951cb` (branch `test`)
**Matrix date:** 2026-12-15 · **Remediation re-run:** 2026-12-16 (uncommitted working tree)
**Legend:** `Pass` = security property demonstrated with positive + negative evidence · `Partial` = partly verified / architectural only / blocked by documented gap · `Limitation` = test/review confirms a known, documented limitation rather than a passing security guarantee · `Fail` = verified failure · `Blocked` = could not execute · `Not Tested` = excluded from pass-rate denominator.

**Security verification pass rate:** **43 / 46 = 93.5%** of security-control assertions pass (`43 Pass`, `3 Partial`, `0 Fail`), excluding `SEC03-T8` (which confirms the TOFU limitation rather than verifying a security guarantee). Across all **47** matrix rows, **43 / 47 = 91.5%** verify security guarantees (`1 Limitation` confirmed: `SEC03-T8`; `3 Partial`: `SEC06-T3`, `SEC06-T4`, `SEC09-T4`). *(Note: counting `SEC03-T8`'s documentation check as `Pass` yielded `44 / 47 = 93.6%` in the earlier draft, which conflated limitation confirmation with security-control verification.)*

**Automated test suite pass rate (separate metric):** **78 / 78 = 100.0%** (**49 / 49** Flutter + **29 / 29** Go with `-race`). Note that **2 of the 78 passing automated tests** merely confirm known limitations rather than proving a security control holds (`TestAuditFirstContactTOFUAllowsNameSquatting` → `SEC03-T8` / F-06; `SEC-09: shipped Go CLI cannot complete the Flutter approval handshake` → `SEC09-T4` / F-05).

Evidence files live in `docs/audit/evidence/`. "Full suite" = `flutter_full_suite.log`; "Go audit" = `go_audit_tests_full_verbose.log`; "Dart crypto" = `dart_crypto_audit_tests.log`; "Dart protocol" = `dart_protocol_audit_tests.log`; "Dart net" = `dart_network_interop_tests.log`; post-remediation logs are prefixed `remediation_`.

---

## SEC-01 — Message confidentiality

| Test ID | Property | Source-code location | Methodology | Expected | Actual | Evidence | Status | Limitations |
|---|---|---|---|---|---|---|---|---|
| SEC01-T1 | Sender encrypts, receiver decrypts (Go) | `relay_go/crypto/session.go:63-94` | `TestHandshakeAndMessagesBothWays` | Both directions round-trip | Pass | Go audit | Pass | — |
| SEC01-T2 | Sender encrypts, receiver decrypts (Dart E2E) | `lib/crypto/ys_crypto.dart:341-382`; `lib/relay/relay_controller.dart:1274-1409` | `integration_test.dart` automatic request + bidirectional chat | Both directions round-trip | Pass | Full suite | Pass | Dart↔Dart via real relay |
| SEC01-T3 | Plaintext not in ciphertext / wire JSON | `session.go:72`; `ys_crypto.dart:352` | `TestCiphertextHidesPlaintext`, `TestAuditWireJSONHidesSecrets`, `audit_crypto_test.dart` | No plaintext substring | Pass | Go audit, Dart crypto | Pass | Probabilistic on random ciphertext |
| SEC01-T4 | No plaintext on observed TCP stream | whole wire path | Recording proxy between two clients and real relay; grep canary | 0 occurrences of `CANARY-PLAINTEXT-9f3a1c…` | 0 occurrences; `"ciphertext"`/`"eph_pub"` present | Dart net | Pass | Supporting evidence, not absolute proof |
| SEC01-T5 | Relay does not log plaintext | `relay_go/cmd/server/main.go:170-171` | Inspect relay stdout captured during proxy test | Canary absent from relay log | Absent | Dart net | Pass | Relay does log ciphertext + metadata (F-09) |
| SEC01-T6 | No private seed / session keys on wire | `identity.go:39-123`; `ys_crypto.dart:106` | Grep wire stream for seed b64 and field names `seed`/`shared_secret`/`keyAB`/`keyBA` | All absent | All absent | Dart net | Pass | Only `eph_pub`, signatures, nonces, ciphertext observed |

## SEC-02 — Message integrity

| Test ID | Property | Source-code location | Methodology | Expected | Actual | Evidence | Status | Limitations |
|---|---|---|---|---|---|---|---|---|
| SEC02-T1 | Tampered ciphertext rejected (Go) | `session.go:88-91` | `TestTamperedCiphertextRejected` | `ErrDecrypt` | `ErrDecrypt` | Go audit | Pass | — |
| SEC02-T2 | Tampered ciphertext/nonce rejected (Dart) | `ys_crypto.dart:370-381` | `audit_crypto_test.dart` | `SessionException` | throws | Dart crypto | Pass | — |
| SEC02-T3 | AAD from/to/seq mutation rejected (Go) | `session.go:79-102` | `TestTamperedHeaderRejected`, `TestAuditMetadataBinding` | `ErrWrongRecipient` / `ErrDecrypt` | matched | Go audit | Pass | — |
| SEC02-T4 | AAD mutation rejected (Dart) | `ys_crypto.dart:326-339,356-382` | `audit_crypto_test.dart` | throws | throws | Dart crypto | Pass | — |
| SEC02-T5 | Security Lab tamper experiment | `lib/crypto/lab.dart:60-113` | `lab_test.dart` | Authentic decrypts, tampered rejected | matched | Full suite | Pass | Lab is isolated, real crypto |
| SEC02-T6 | Endpoint rejects failed decrypt | `relay_controller.dart:1315-1334` | Source inspection + integration reject paths (`packets from a terminated session`, `no session`) | Emits `AUTHENTICATION_FAILED`/`REPLAY_REJECTED`, no chat message | matched | Full suite | Pass | Wiring inspected; AEAD rejection proven in Dart crypto tests |

## SEC-03 — Identity authentication

| Test ID | Property | Source-code location | Methodology | Expected | Actual | Evidence | Status | Limitations |
|---|---|---|---|---|---|---|---|---|
| SEC03-T1 | Invalid initiator signature rejected (Go) | `handshake.go:59-61` | `TestImpersonationRejected` | `ErrBadSignature` | matched | Go audit | Pass | — |
| SEC03-T2 | Invalid signature rejected (Dart) | `ys_crypto.dart:220-224` | `lab_test.dart`, `audit_crypto_test.dart` | `HandshakeException`/false | matched | Full suite, Dart crypto | Pass | — |
| SEC03-T3 | Unknown/untrusted peer rejected | `handshake.go:55-58` | `TestUnknownPeerRejected` | `ErrUnknownPeer` | matched | Go audit | Pass | Contacts are out-of-band in Go CLI |
| SEC03-T4 | MITM ephemeral-key swap rejected | `handshake.go:94-96`; `ys_crypto.dart:183-187` | `TestMITMSwappedEphemeralKeyRejected`, lab | `ErrBadSignature` | matched | Go audit, Full suite | Pass | Signature covers `eph_pub` |
| SEC03-T5 | Forged `connreq` rejected at endpoint | `relay_controller.dart:1004-1024` | Fake relay sends 64×0x07 signature | `SIGNATURE_REJECTED`, no request | matched | Dart protocol | Pass | — |
| SEC03-T6 | Forged `connaccept` rejected | `relay_controller.dart:1124-1137` | Fake relay sends bad signature for real request id | `SIGNATURE_REJECTED`, not approved | matched | Dart protocol | Pass | — |
| SEC03-T7 | Pinned identity never silently replaced | `relay_controller.dart:612-678,686-719` | Integration key-substitution test | Old key kept, replacement pending, request blocked | matched | Full suite | Pass | Requires explicit fingerprint verify |
| SEC03-T8 | First-contact TOFU documented (limitation confirmation) | `docs/THREAT_MODEL.md`; `relay_controller.dart:659-671` | `TestAuditFirstContactTOFUAllowsNameSquatting` demonstrates name squatting; docs state TOFU risk | Limitation exists and is documented | Confirmed limitation + documented | Go audit, docs | Limitation | Confirms known TOFU limitation (F-06), not a first-contact authentication guarantee |

## SEC-04 — Replay protection

| Test ID | Property | Source-code location | Methodology | Expected | Actual | Evidence | Status | Limitations |
|---|---|---|---|---|---|---|---|---|
| SEC04-T1 | Same-session replay rejected | `session.go:82-84`; `ys_crypto.dart:361-363` | `TestReplayRejected`, `audit_crypto_test.dart` | `ErrReplay`/`SessionException` | matched | Go audit, Dart crypto | Pass | Strictly monotonic; out-of-order rejected too |
| SEC04-T2 | Cross-session replay rejected | `handshake.go:109-112`; `session.go:35-52` | `TestAuditCrossSessionReplayRejected`, `audit_crypto_test.dart` | `ErrDecrypt` (fresh keys) | matched | Go audit, Dart crypto | Pass | Depends on fresh ephemeral keys |
| SEC04-T3 | Repeated plaintext accepted (positive control) | `session.go:63-73` | `audit_crypto_test.dart`, integration | New packet/seq accepted | matched | Dart crypto, Full suite | Pass | Proves replay logic is not "reject everything" |
| SEC04-T4 | Stale termination replay ignored | `relay_controller.dart:815-851` | Integration stale-termination test | `STALE_TERMINATION_IGNORED`, session 2 alive | matched | Full suite | Pass | Session-id bound |

## SEC-05 — Key agreement

| Test ID | Property | Source-code location | Methodology | Expected | Actual | Evidence | Status | Limitations |
|---|---|---|---|---|---|---|---|---|
| SEC05-T1 | Matching directional keys both sides | `handshake.go:35-53,109-112`; `ys_crypto.dart:307-321` | `audit_crypto_test.dart` asserts `alice.keyAB == bob.keyAB` etc. | Equal matched pairs | Equal | Dart crypto | Pass | — |
| SEC05-T2 | Directional keys distinct | `deriveKeys` / `YSession.create` | `TestAuditDirectionalKeysDiffer`, `audit_crypto_test.dart` | `kAB != kBA` | distinct | Go audit, Dart crypto | Pass | — |
| SEC05-T3 | Fresh keys/session id per session | ephemeral X25519 | `reconnection uses fresh keys`; `audit_crypto_test.dart` | Different keys + SID | matched | Full suite, Dart crypto | Pass | — |
| SEC05-T4 | HKDF matches RFC 5869 (Go + Dart) | `handshake.go:114-129`; `ys_crypto.dart:57-68` | `TestHKDFMatchesRFC5869`, Dart RFC vector | Known vector | matched | Go audit, Dart crypto | Pass | Manual composition verified |

## SEC-06 — Forward secrecy

| Test ID | Property | Source-code location | Methodology | Expected | Actual | Evidence | Status | Limitations |
|---|---|---|---|---|---|---|---|---|
| SEC06-T1 | Ephemeral X25519; identity only signs | `handshake.go:40-107`; `ys_crypto.dart:164-245` | Inspect key use; fresh-key tests | Session keys from ephemeral ECDH | Confirmed | Go audit, Dart crypto | Pass | — |
| SEC06-T2 | Ephemeral private key cleared after Finish (Go) | `handshake.go:101-102` | `TestAuditEphemeralKeyClearedAfterFinish` | `ephPriv == nil`, second Finish fails | matched | Go audit | Pass | Dart has no equivalent explicit disposal |
| SEC06-T3 | Identity compromise ≠ past session keys | session derivation has no identity key input | Architectural review + fresh-key tests | Past session keys not derivable from identity key | Architecturally holds | Go audit, source | Partial | Cannot be experimentally demonstrated without memory forensics |
| SEC06-T4 | Secure key disposal / zeroization | `ys_crypto.dart:300,342,357` | Source review | Keys erased from memory | Not implemented; `destroyed` never set | Source | Partial | Documented limitation (F-07) |

## SEC-07 — Connection authorization

| Test ID | Property | Source-code location | Methodology | Expected | Actual | Evidence | Status | Limitations |
|---|---|---|---|---|---|---|---|---|
| SEC07-T1 | No handshake without approval | `relay_controller.dart:1150-1151,1186-1195` | `audit_protocol_test.dart` sends valid `hello` unapproved | `HANDSHAKE_REJECTED`, no session | matched | Dart protocol | Pass | — |
| SEC07-T2 | Expired request rejected | `relay_controller.dart:1013,1025-1030` | Fake relay sends signed but 10-min-old request | `CONNECTION_EXPIRED` | matched | Dart protocol | Pass | ±120 s window |
| SEC07-T3 | Duplicate request rejected | `relay_controller.dart:1014,1031-1034` | Replay accepted request id after accept | `connreject` "duplicate request" | matched | Dart protocol | Pass | Set resets on reconnect (observation) |
| SEC07-T4 | Forged approval rejected | `relay_controller.dart:1112-1137` | Fake relay sends bad `connaccept` sig for real id | `SIGNATURE_REJECTED`, not approved | matched | Dart protocol | Pass | — |
| SEC07-T5 | Invalid/forged relay login rejected | `server/main.go:90-118`; `identity.go:108-123` | `audit_relay_test.go`: second key for name; name mismatch | `error`, no login | matched | Go audit | Pass | First use is TOFU (F-06) |
| SEC07-T6 | Rejection prevents session | `relay_controller.dart:1099-1110,561-573` | Integration reject test | Neither side secure; relay stays connected | matched | Full suite | Pass | — |

## SEC-08 — Session termination

| Test ID | Property | Source-code location | Methodology | Expected | Actual | Evidence | Status | Limitations |
|---|---|---|---|---|---|---|---|---|
| SEC08-T1 | Bilateral authenticated termination | `relay_controller.dart:788-812,815-851,853-874` | Integration Alice- and Bob-initiated termination | Both sides end; keys dropped | matched | Full suite | Pass | Relay may drop notice (documented) |
| SEC08-T2 | Terminated session rejects packets | `relay_controller.dart:1279-1282,853-874` | Integration "packets from a terminated session" | No decrypt, no chat | matched | Full suite | Pass | — |
| SEC08-T3 | Reconnect uses fresh session/keys | ephemeral X25519 | Integration "reconnection uses fresh keys" | New SID, new keys | matched | Full suite | Pass | Approval required again |

## SEC-09 — Go–Flutter interoperability

| Test ID | Property | Source-code location | Methodology | Expected | Actual | Evidence | Status | Limitations |
|---|---|---|---|---|---|---|---|---|
| SEC09-T1 | HKDF parity Go/Dart | both HKDF implementations | Same RFC 5869 vector in both suites | Identical hex | Identical | Go audit, Dart crypto | Pass | — |
| SEC09-T2 | AAD parity (ASCII) | `session.go:96-102`; `ys_crypto.dart:326-339` | Exact hex `0005616c696365…0001` in both | Identical bytes | Identical | Go audit, Dart crypto | Pass | — |
| SEC09-T3 | AAD parity (non-ASCII) | `ys_crypto.dart:326-339` | Compare `aad("é","bob",0)` to Go bytes | Identical | **Identical `0002c3a9…`** (was `0001c3a9…`) | Remediation Flutter full suite / Go audit | Pass | F-04 fixed: length prefix is now UTF-8 byte length |
| SEC09-T4 | Go CLI ↔ Flutter authenticated session | `relay_go/cmd/client/main.go` (no `connreq`) | Run shipped CLI + Flutter controller on real relay for 5 s | Session forms and messages flow | No session; Flutter stuck `awaitingApproval` | Dart net | Partial | Go CLI lacks approval/termination (F-05) |

## SEC-10 — Network traffic observation

| Test ID | Property | Source-code location | Methodology | Expected | Actual | Evidence | Status | Limitations |
|---|---|---|---|---|---|---|---|---|
| SEC10-T1 | No plaintext/seed/session key on wire | whole wire path | Recording TCP proxy, 3912 bytes observed, canary + seed grep | Absent | Absent; ciphertext + eph_pub present | Dart net | Pass | Supporting evidence only |
| SEC10-T2 | Relay log has no plaintext | `server/main.go:170-171` | Inspect captured relay stdout | Canary absent | Absent | Dart net | Pass | Ciphertext/metadata logged (F-09) |

---

## Matrix roll-up

| Status | Count |
|---|---|
| Pass (verified security controls) | 43 |
| Partial (architectural / documented gap) | 3 (`SEC06-T3`, `SEC06-T4`, `SEC09-T4`) |
| Limitation (confirms known limitation, not a control pass) | 1 (`SEC03-T8` — first-contact TOFU name squatting) |
| Fail | 0 |
| Blocked | 0 |
| Not Tested (excluded) | 0 |
| **Total matrix rows** | **47** |
| **Security-control verification pass rate** | **43 / 46 = 93.5%** *(excluding `SEC03-T8` limitation row)* |
| **Security guarantees verified across all 47 rows** | **43 / 47 = 91.5%** |
| **Automated test suite pass rate (separate metric)** | **78 / 78 = 100.0%** *(49/49 Flutter + 29/29 Go; includes 2 limitation-confirmation tests)* |

### Mapping to acceptance criteria

- Essential cryptographic/protocol controls (SEC-01, -02, -03 post-verification/pinning, -04, -05, -07, -08): **all Pass**.
- No confirmed Critical/High finding; all 4 Low findings (F-01…F-04) remediated.
- Normal encrypted communication and educational attack demos reliable (Flutter full suite 49/49, Go 29/29 race clean, Go demo harness `cmd/demo` clean).
- Remaining limitations explicitly documented (`LIMITATIONS.md`, `FINDINGS.md`).
- The shortfall from 100% security verification is attributable to forward-secrecy *disposal* (`SEC06-T3`/`SEC06-T4`, architectural only), Go–Flutter approval interop (`SEC09-T4`, F-05), and first-contact TOFU (`SEC03-T8`, F-06) — not to a confidentiality or authentication implementation defect.

---

## Remediation addendum (2026-12-16)

Applied to the working tree after the original matrix; not yet committed. Re-ran
the full suites and demo harness from this tree (`evidence/remediation_*`).

| Check | Command | Result |
|---|---|---|
| Go vet + tests + race | `go vet ./... && go test -race -count=1 ./...` | clean, 29/29 pass (`remediation_go_tests.log`) |
| Go educational demo | `go run ./cmd/demo` | Alice↔Bob chat works; all 7 attacks blocked (`remediation_go_demo.log`) |
| Flutter analyze | `flutter analyze` | No issues found (`remediation_flutter_analyze.log`) |
| Flutter full suite | `flutter test` | 49/49 pass, run 3× consecutively + post-inspection re-run (`remediation_flutter_full_suite.log`) |
| F-01 seed store mode | `SEC-06 storage` test | file `0600`, dir `0700` → owner-only |
| F-02 demo switch off by default | `TestAuditAnyLoggedInUserCanEnableAttackMode` | `setattack` rejected; `attackMode` unchanged |
| F-02 demo still available | `TestAuditDemoAttacksWorkWhenExplicitlyEnabled` | `attackstatus` broadcast, mode `tamper` |
| F-03 no global-lock stall | `TestAuditBlockedBroadcastDoesNotStallGlobalLock` | victim login completes while attacker write blocked |
| F-04 non-ASCII AAD | `SEC-09 parity: AAD uses UTF-8 byte length` | Dart == Go (`0002c3a9…`); ASCII vector unchanged |
| F-05 interop wording | docs review | limitation stated in README + `docs/INTEROPERABILITY.md`; no code change |

SEC06-T3/SEC06-T4 (forward-secrecy memory zeroization) and SEC09-T4 (Go CLI approval gap) remain **Partial**, and SEC03-T8 (first-contact TOFU) remains **Limitation**, by design (see `REMEDIATION_PLAN.md`). The demo attack switch and lock behaviour are not part of the 47-row matrix; they are covered by the Go audit tests and recorded above.
