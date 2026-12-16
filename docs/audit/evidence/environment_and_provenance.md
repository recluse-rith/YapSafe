# YapSafe audit — environment & provenance

## Audit timestamp (UTC)
Tue Dec 15 13:12:16 UTC 2026

## Repository
Root: /Users/rith/YapSafe
Branch: test
Audited commit: 90f65547caa9b9b596c92f17ed74a60028f951cb
Commit subject: fix(session): either side can request; offline requests resume when peer connects
Commit date: 2026-12-11 23:00:23 +0700

## Working tree at audit time
?? docs/audit/
?? relay_go/cmd/server/audit_relay_test.go
?? relay_go/crypto/audit_security_test.go
?? test/audit_crypto_test.dart
?? test/audit_network_interop_test.dart
?? test/audit_protocol_test.dart
(Audit test files + docs/audit are untracked additions; application source is unmodified.)

## Toolchain
go version go1.27.3 darwin/arm64
Flutter 3.44.5 Dart 3.12.2 engine 83675ed27633
Dart SDK version: 3.12.2 (stable) (Tue Jun 9 01:11:39 2026 -0700) on "macos_arm64"

## OS
ProductName:		macOS
ProductVersion:		26.6.2
BuildVersion:		25G83
arm64

## SHA-256 of audited source files
971282dbcd51f524be8877e91b3130e8b7eafc7eca8a9bf0ba3335066dda1dca  relay_go/crypto/handshake.go
10731b0f99a55814ba2abad8bad8b8b280ae8238e6f93f5b2c6bfab3cca83cbe  relay_go/crypto/session.go
99b5a42c8bfc53771af01e789f8ac9ab1420aefd4a8a491dfbbb0cb92ca59ca9  relay_go/crypto/identity.go
b93a01ae49ca3222f41fa9951b0f6f56e0da2fda0e6423dc57ceea344beaad2f  relay_go/cmd/server/main.go
31820c8bed55f50f3d12fd3a16c81b9af0d5211065dd8d23d4f8e110a08330f2  relay_go/cmd/client/main.go
34e4326d4acbe9091db255315c62c69848b9c421105dc45e92e17b86a0bfe764  relay_go/cmd/demo/main.go
af83d649027640be75a3d519f75200805ddb2bf9cef5c47469c9f8e56eab0822  lib/crypto/ys_crypto.dart
bc63990be121f1e5de1c0641a7d8b2944c26a727aab5f1698b06a714ddba5c9c  lib/crypto/lab.dart
c8894e84ee836f6955f7e63c606bc8c28f13874828787ac4e07b1e97a669235d  lib/relay/relay_controller.dart
b3a0dacccab6b54112e84e8ec93e9413a9c1c97f5f8ce42a069fdbda77c86e61  lib/main.dart

## Test file inventory
relay_go/cmd/server/audit_relay_test.go
relay_go/crypto/audit_security_test.go
relay_go/crypto/crypto_test.go

test:
audit_crypto_test.dart
audit_network_interop_test.dart
audit_protocol_test.dart
integration_test.dart
lab_test.dart
responsive_test.dart
test_data.dart
ui_test.dart
widget_test.dart

## Test counts
Go crypto tests: 14 original + 9 audit
Go server tests: 5 audit
Flutter tests: 29 original + 20 audit (11 crypto + 7 protocol + 2 network/interop)
