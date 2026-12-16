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

- **Dart ↔ Go base handshake** (manual, this environment): a Dart "alice" performed the
  base handshake with the Go "bob" through the Go relay; Go decrypted a Dart-sent
  message (`"hi from dart alice"`). This confirms the crypto primitives and framing
  match. It does **not** include the approval exchange (see limitation below).
- **Dart ↔ Dart through the Go relay** (automated): `test/integration_test.dart`.

## Historical base-handshake reproduction (without approval)

1. Start the relay: `cd relay_go && go run ./cmd/server -addr :7001`.
2. Go side: `go run ./cmd/client init bob`, add the Dart public key to
   `bob-contacts.json`, then `go run ./cmd/client chat -id bob -peer alice`.
3. Note: with the current Flutter client (which enforces `connreq`/`connaccept`
   approval before accepting `hello`), this cross-client flow **cannot** complete
   end-to-end; see the limitation below.

## Known limitation (important)

The Go CLI implements only the **base signed-X25519 handshake and messages**. It
does **not** handle the Flutter approval/termination control messages, so the
shipped binaries **cannot complete a session with each other**:

- missing inbound handling: `connreq`, `connaccept`, `connreject`, `sessionend`;
- consequently the Flutter client stays in `awaitingApproval` when Flutter
  initiates (`connreq` is ignored by the CLI), and rejects the CLI's unapproved
  `hello` (`HANDSHAKE_REJECTED`) when the Go CLI initiates (`id < peer`).

The manual Dart↔Go run above bypassed the approval step; it is evidence of wire and
crypto parity only, not of end-to-end client interoperability.

## Status

Wire formats (HKDF, AAD, AES-GCM, framing) are shared and demonstrated. A fully
automated four-way matrix (Go↔Go, Dart↔Dart, Go↔Dart, Dart↔Go) requires
implementing `connreq`/`connaccept`/`connreject`/`sessionend` in the Go CLI; until
then Dart↔Go end-to-end sessions are **not** supported and this document must not be
read as claiming otherwise. Automated Dart↔Go tests cover primitive parity and
document the approval gap (`test/audit_network_interop_test.dart`).
