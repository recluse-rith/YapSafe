# Reproducible test commands and observed results

**Audited commit:** `90f65547caa9b9b596c92f17ed74a60028f951cb` (branch `test`, + uncommitted R-01…R-04 remediation)
**Environment:** macOS 26.6.2 / arm64, Go 1.27.3, Flutter 3.44.5, Dart 3.12.2 (see `environment_and_provenance.md`).
All commands are run from the repository root `/Users/rith/YapSafe` unless noted.

> The audit test files are additive and were **not** present at the audited commit:
> `relay_go/crypto/audit_security_test.go`, `relay_go/cmd/server/audit_relay_test.go`,
> `test/audit_crypto_test.dart`, `test/audit_protocol_test.dart`, `test/audit_network_interop_test.dart`.
> Baseline logs (`flutter_*`, `go_*`, `dart_*`) were captured before any source edits;
> post-remediation logs (`remediation_*`) were captured after R-01…R-04.

## 1. Existing suites (baseline)

```bash
cd relay_go
go vet ./...                 # exit 0
go test -count=1 ./...       # exit 0  (crypto + server)
go test -race -count=1 ./... # exit 0  (race detector clean)
cd ..
flutter pub get              # exit 0
flutter analyze              # exit 0  -> "No issues found!"
flutter test                 # exit 0  -> 49/49 passed (with audit tests)
```

Observed: `go_full_suite.log`, `flutter_analyze.log`, `flutter_full_suite.log`, `prep_flutter_pub_get.log`.

> `flutter_test.log` is the **first** full run, which produced one 30 s timeout in
> `Bob-initiated termination disables Alice messaging` (exit 1). It did not reproduce:
> 3/3 isolated runs and three subsequent full-suite runs passed. See finding F-11.

## 2. Go audit tests

```bash
cd relay_go
go test -count=1 -v ./crypto ./cmd/server   # exit 0 -> 28 tests pass
```

Observed: `go_audit_tests_full_verbose.log` (28 × `--- PASS`, 0 × `--- FAIL`).
Breaks down as 14 original + 9 audit crypto, and 5 audit server.

Individual highlights:
```bash
go test -run 'TestAuditAAD' -v ./crypto                 # AAD byte semantics
go test -run 'TestAuditCrossSessionReplay' -v ./crypto  # fresh keys
go test -run 'TestAuditFirstContactTOFU' -v ./cmd/server
go test -run 'TestAuditBlockedBroadcast' -v ./cmd/server
```

## 3. Flutter audit tests

```bash
flutter test test/audit_crypto_test.dart          # exit 0 -> 11/11
flutter test test/audit_protocol_test.dart        # exit 0 ->  7/7
flutter test test/audit_network_interop_test.dart # exit 0 ->  2/2
```

Observed: `dart_crypto_audit_tests.log`, `dart_protocol_audit_tests.log`, `dart_network_interop_tests.log`.

Useful focused runs (post-remediation test names):
```bash
flutter test test/audit_crypto_test.dart --plain-name "AAD uses UTF-8"
flutter test test/audit_protocol_test.dart --plain-name "forged connection request"
flutter test test/audit_protocol_test.dart --plain-name "Flutter seed file"
flutter test test/audit_network_interop_test.dart --plain-name "no plaintext"
flutter test test/audit_network_interop_test.dart --plain-name "Go CLI"
```

## 4. Full Flutter suite (all 49 tests, including audit)

```bash
flutter test    # exit 0 -> +49: All tests passed!
```

Observed: `flutter_full_suite.log` (baseline), `remediation_flutter_full_suite.log` (post-remediation).

## 5. Post-remediation verification (2026-12-16)

```bash
cd relay_go
go vet ./... && go test -race -count=1 -v ./...  # exit 0 -> 29/29 pass (14 crypto + 9 audit crypto + 6 audit server)
go run ./cmd/demo                                 # exit 0 -> Alice<->Bob chat + 7/7 attacks blocked
cd ..
flutter analyze                                   # exit 0 -> No issues found!
flutter test                                      # exit 0 -> 49/49 passed!
```

Observed: `remediation_go_tests.log`, `remediation_go_demo.log`, `remediation_flutter_analyze.log`, `remediation_flutter_full_suite.log`.

## 6. Sanitization

No private keys, seeds, shared secrets or session keys appear in these logs. The
wire-observation test records only aggregate facts (`bytes observed`, `canary_present=false`,
`ciphertext_present=true`, `seed_present=false`). The Go CLI probe prints only a
public fingerprint. Ciphertext/nonces in source-level tests are synthetic.
