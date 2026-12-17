# External Security Testing (YapSafe V2)

This guide separates the normal application topology from optional external
observation used for authorized course demonstrations. The Go relay runs on a
chosen relay host (the local machine by default); Kali is an optional external
observer/testing machine, never part of application infrastructure.

## 1. Normal topology

`Alice (Flutter) -> Go relay on chosen host (TCP 7001 by default) -> Bob (Flutter)`

Both clients connect outbound to the relay. The relay forwards opaque envelopes
and never receives identity seeds, X25519 private keys, session keys, plaintext
messages, filenames, or file contents. Demo attack controls
(`-allow-demo-attacks`, `setattack`) are **disabled by default**.

## 2. Why loopback is not visible from Kali

`127.0.0.1` traffic stays inside the Mac host's loopback interface and is not
observable from a separate Kali VM. To observe traffic externally, place the
hosts on an authorized isolated lab network (host-only or bridged lab segment)
and run the relay on the Mac's lab address, e.g. `./scripts/run-relay.sh :7001`
and point both clients at `<mac-lab-ip>:7001`. Only capture traffic you are
authorized to inspect.

## 3. Wireshark / TShark capture

On Kali, capture the lab interface with a display filter such as `tcp.port == 7001`
or TShark:

```bash
sudo tshark -i eth0 -f "tcp port 7001" -w yapsafe-v2.pcap
```

Useful inspection filters:

- `tcp.port == 7001 && tcp.len > 0`
- Follow TCP stream to inspect newline-delimited JSON envelopes.
- Search the stream for a message/file canary or filename: it must not appear.

Expected observable metadata only: envelope types (`login`, `getkey`, `key`,
`connreq`, `connaccept`, `hello`, `reply`, `msg`, `rekey_req`, `sessionend`), peer names, base64 ciphertext/signatures, public
ephemeral keys, and public fingerprints. Message contents, disappearing text,
file names, file bytes, identity seeds, and session keys must never appear.

## 4. Passive observation vs fault injection vs simulation

- **Passive observation** (Wireshark/TShark) shows confidentiality/integrity at
  the wire level. Packet capture alone does **not** prove end-to-end encryption:
  it cannot see endpoint keys or screen contents. Combine it with endpoint
  `CryptoEvent`s and automated tests.
- **Controlled fault injection** (e.g. tampering/replaying captured bytes in an
  authorized test) should be rejected by signature, AEAD, or sequence checks.
  The app's built-in demo attacks remain disabled by default and are not part of
  normal operation.
- **Educational simulation** means explaining protocol steps from real
  `CryptoEvent`s; it must never be presented as proof of cryptographic security.

## 5. Reproducible automated verification

Run the V2 wire-proxy and fault-injection suite:

```bash
flutter test test/audit_v2_network_test.dart
flutter test test/integration_test.dart
cd relay_go && go test -race -count=1 ./...
```

`test/audit_v2_network_test.dart` drives real Alice/Bob controllers through a
recording TCP proxy to the real Go relay and verifies:

- confidentiality: normal text, disappearing text, file filename and content,
  identity seed never appear on the wire;
- ciphertext integrity/replay rejection: tampered/replayed packets are rejected;
- automatic activation: signed handshake plus encrypted key confirmation enables
  messaging without a human SAS exchange, and forged handshake signatures are
  rejected before a session exists;
- session rekeying: `rekey_req` plus a fresh authenticated handshake rotates the
  session id automatically, and a captured old-session encrypted packet is
  rejected after rekey;
- encrypted file integrity: SHA-256 matches sender and receiver;
- session termination: old-session packets and stale termination notices cannot
  affect a newer session.

Limitations: disappearing messages are client-side only (screenshots, copies,
and OS memory forensics are out of scope); if the recipient disconnects before
revealing, the sender's countdown starts only when the authenticated reveal event
arrives. See `docs/audit/V2_SECURITY_VERIFICATION.md`.
