# Go–Dart Interoperability

The Flutter (Dart) client and the Go CLI client implement the same wire protocol.

## Shared wire details

| Item | Format / value |
|---|---|
| Framing | NDJSON (one JSON object per line) over TCP |
| Byte fields | base64 (Go `[]byte` JSON encoding; Dart `base64`) |
| Ed25519 signing input | raw concatenated bytes (Go signs message; Dart `Ed25519.sign`) |
| X25519 | RFC 7748, 32-byte keys |
| HKDF-SHA256 | manual HMAC construction, identical output in both |
| Directional keys | `okm[0:32]=A→B`, `okm[32:64]=B→A` |
| AES-GCM | 12-byte nonce, ciphertext `||` 16-byte tag |
| AAD | `be16(len from)||from||be16(len to)||to||be64(seq)` |
| Labels | `YapSafe-v1|login|init|resp|connreq|connaccept` |

## Verified

- **Dart ↔ Go** (manual, this environment): a Dart "alice" performed the handshake
  with the Go "bob" through the Go relay; Go decrypted a Dart-sent message
  (`"hi from dart alice"`). This confirms the crypto and framing match.
- **Dart ↔ Dart through the Go relay** (automated): `test/integration_test.dart`.

## How to reproduce Dart↔Go

1. Start the relay: `cd relay_go && go run ./cmd/server -addr :7001`.
2. Go side: `go run ./cmd/client init bob`, add the Dart public key to
   `bob-contacts.json`, then `go run ./cmd/client chat -id bob -peer alice`.
3. Flutter side: connect as `alice` to `localhost:7001`, fetch/verify `bob`, approve,
   and chat. (Note: the Flutter client's approval step is an addition on top of the
   base handshake — the Go CLI reference client does not send `connreq`.)

## Status

Wire formats are shared and demonstrated. A fully automated four-way matrix
(Go↔Go, Dart↔Dart, Go↔Dart, Dart↔Go) is a documented next step; the approval
extension must be added to the Go CLI client to make the cross-client approval path
fully symmetric.
