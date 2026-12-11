# V2 Implementation Changes

## Audit of branches

- **`rith`** — Flutter client + Go relay/CLI + Dart & Go crypto. This is the best
  baseline and was used for `test`.
- **`dara`** — a Go-only, earlier variant (port 7000; no `getkey`/`setattack`; no
  Flutter; root-level Go module). No improvements over `rith`.
- `main` — not modified.

## Security finding: committed private keys (CONFIRMED)

`relay_go/alice.key`, `bob.key`, `carol.key` contained Ed25519 private seeds and were
tracked in git. **They are treated as compromised.**

- Removed from the `test` working tree; `*.key`, `*-contacts.json` and
  `relay_go/relay-users.json` are now git-ignored.
- Git **history was not rewritten** (no shared-history rewrite without authorization),
  so the old keys remain recoverable from history — do not reuse them.
- New identities are generated at runtime (Flutter in-app; Go `client init`).

## Added in V2

1. **Structured crypto-event stream** (`CryptoEvent`) emitted from real protocol
   execution (login, key fetch, verify, approval, handshake, keys, messages,
   rejections). No secrets in events.
2. **Authenticated connection approval** — signed `connreq`/`connaccept`/`connreject`
   with request ids, ±120s expiry, duplicate/replay tracking, and signature binding.
   A saved contact no longer auto-authorizes a session. The relay cannot forge it.
3. **5-area UI** via NavigationRail: Chat, Connection Explorer, Message Inspector,
   Security Lab, Learn.
4. **Security dashboard** with real counters (encrypted/decrypted, replays rejected,
   auth failures, handshakes/requests rejected, session lifetime).
5. **Explorer / Inspector / Lab / Learn** views driven by real events.
6. **Self-contained integration tests** that build+start the Go relay and cover
   approval, rejection, tamper and replay.
7. **Docs**: ARCHITECTURE, PROTOCOL, THREAT_MODEL, SECURITY_TESTS, WIRESHARK_GUIDE,
   INTEROPERABILITY, CRYPTOGRAPHY_GUIDE, DEFENSE_GUIDE, this file.
8. **CI workflow** for Go tests/vet and Flutter analyze/test.

## Architectural decisions

- Approval built as an application-layer extension over the existing envelope router;
  the relay needs no protocol change to forward it (it already routes by `to`).
- Kept the proven crypto primitives and wire format; added domain-separated labels
  for the approval messages rather than changing the handshake.
- Events are additive and non-secret so they can power both UI and tests safely.

## Known limitations / not finished

- **Windows/Linux desktop builds are unverified** here (no toolchain); platform
  folders and instructions are included.
- **Go CLI client** does not yet implement the approval extension, so Dart↔Go
  automated interop through approval is pending (base handshake interop demonstrated).
- No double-ratchet / post-compromise security; metadata not protected.
- Security Lab reuses the relay attack modes; deeper isolated experiments (forged
  approval, cross-session replay UI) are partially covered by tests/logic but not all
  exposed as one-click UI experiments.
- The app is not audited and is not production-grade.
