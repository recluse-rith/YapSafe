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

## Phase 2 — Premium UI (test branch)

- Rebuilt the UI into a premium six-section desktop shell with a branded startup
  screen, dark + light themes, and a persistent sidebar status area.
- Added `lib/ui/theme.dart` (design tokens) and `lib/ui/branding.dart`
  (logo widget with graceful fallback).
- **Logo asset missing:** `assets/branding/yapsafe_logo.jpg` was not present in the
  repo. The asset path is registered in `pubspec.yaml`; the app uses a neutral
  wordmark/lock fallback (not a fabricated image). Drop the real file in to enable it.
- Connection Explorer: stage list + Alice/Relay/Bob visualization + detail panel +
  **live/playback controls** (play/pause/prev/next/restart/speed) driven by real
  `CryptoEvent`s.
- Message Inspector: clickable pipeline, Base64/Hex toggle, Sender/Relay/Receiver
  perspectives; secrets never displayed.
- Security Lab: run real tamper/replay/MITM against the local relay; PASS/FAIL from
  actual rejection events.
- Network Observatory: application-layer packet inspector + dynamic Wireshark filter.
- Settings: identity/QR, contacts, relay address, theme + reduce-motion, About.
- Composer stays disabled until the real authenticated session (handshake + key
  confirmation) is established.
- Preserved the cryptographic suite and the authenticated connection-approval flow.

### Verified in Phase 2

- `flutter analyze`: 0 errors/warnings (only style infos).
- `flutter test`: widget + 3 integration tests PASS.
- `flutter build macos --debug`: PASS.
- App smoke-launched (Dart VM service up, no runtime exceptions in log).

### Still unverified / pending

- Windows/Linux builds (no toolchain here).
- Go CLI approval interop (base handshake interop demonstrated).
- Visual inspection was limited to build/run in this headless environment; no
  screenshots captured here.
