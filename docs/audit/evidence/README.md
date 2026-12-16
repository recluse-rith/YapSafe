# Audit evidence index

**Audited commit:** `90f65547caa9b9b596c92f17ed74a60028f951cb` (+ uncommitted R-01…R-04 remediation)
**Audit date:** 2026-12-15 (UTC) · **Post-remediation verification:** 2026-12-16 (UTC)

## Baseline evidence (2026-12-15, pre-remediation)

| File | What it shows |
|---|---|
| `environment_and_provenance.md` | Commit, branch, toolchain, OS, SHA-256 of baseline audited source files, test inventory |
| `COMMANDS.md` | Exact commands and exit codes to reproduce baseline and post-remediation results |
| `results_summary.csv` | Machine-readable summary of baseline and post-remediation suite and matrix results |
| `prep_flutter_pub_get.log` | `flutter pub get` |
| `flutter_analyze.log` | `flutter analyze` → No issues found (exit 0) |
| `flutter_test.log` | **First** full `flutter test` run; one 30 s timeout (exit 1), not reproducible (F-11) |
| `flutter_full_suite.log` | Final baseline full `flutter test` → 49/49 passed (exit 0) |
| `go_full_suite.log` | `go vet`, `go test`, `go test -race` (all exit 0) |
| `go_audit_tests_full_verbose.log` | Verbose baseline Go crypto + server audit tests → 28 PASS, 0 FAIL; confirmed TOFU, attack-mode, lock-stall |
| `go_crypto_audit_tests.log` | Go crypto audit tests (AAD, keys, replay, nonce, binding, disposal, seed, mode) |
| `go_server_audit_tests.log` | Baseline relay audit tests (name binding, first-contact TOFU, attack switch, lock stall) |
| `dart_crypto_audit_tests.log` | Baseline Dart crypto: HKDF/ASCII AAD parity, pre-fix UTF-16 AAD divergence, keys, tamper, replay, cross-session, nonce |
| `dart_protocol_audit_tests.log` | Baseline real `RelayController` vs fake relay: forged/expired/duplicate `connreq`, forged `connaccept`, approval gate, malformed input, pre-fix `0644` seed file mode |
| `dart_network_interop_tests.log` | Recording-proxy wire observation (SEC-10) and shipped Go CLI interop probe (SEC-09) |

## Post-remediation evidence (2026-12-16, R-01…R-04 applied)

| File | What it shows |
|---|---|
| `remediation_go_tests.log` | `go vet ./... && go test -race -count=1 -v ./...` → **29/29 passed** (`crypto` + `cmd/server`, race clean; verifies F-02 rejection by default, `-allow-demo-attacks` preservation, F-03 non-blocking broadcast) |
| `remediation_go_demo.log` | `go run ./cmd/demo` → normal Alice↔Bob E2EE chat + 7/7 attacks blocked |
| `remediation_flutter_analyze.log` | `flutter analyze` → No issues found (exit 0) |
| `remediation_flutter_full_suite.log` | `flutter test` → **49/49 passed** (exit 0; verifies F-01 `0600`/`0700` seed store, F-04 UTF-8 byte-length AAD parity, Security Lab, integration chat/termination, SEC-09/SEC-10) |

## How to reproduce

Follow `COMMANDS.md`. The audit test files are additive:

- `relay_go/crypto/audit_security_test.go`
- `relay_go/cmd/server/audit_relay_test.go`
- `test/audit_crypto_test.dart`
- `test/audit_protocol_test.dart`
- `test/audit_network_interop_test.dart`

## Sanitization statement

Evidence logs contain no private keys, seeds, shared secrets or session keys. Only
public fingerprints, public keys, nonces, ciphertext, counters and pass/fail
messages are present. The wire-observation test reports aggregate presence/absence
facts rather than dumping traffic. Initial baseline runs had no application source
modified; post-remediation runs (`remediation_*`) were executed after applying
R-01…R-04 to the working tree.
