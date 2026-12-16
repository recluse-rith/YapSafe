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
- **Go CLI client** implements only the base handshake: it has no
  `connreq`/`connaccept`/`connreject`/`sessionend` handling, so it cannot complete
  a Flutter approval session. Only primitive/wire parity (HKDF, AAD, AES-GCM) and
  a manual base-handshake exchange are demonstrated.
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
- Go CLI end-to-end interop (base handshake only; approval/termination
  control messages are not implemented in the CLI).
- Visual inspection was limited to build/run in this headless environment; no
  screenshots captured here.

## Phase 3 — Responsive layout + multi-instance

### Responsive fixes (audited all screens)
- Root cause of runtime overflows: fixed-width multi-column `Row`s and a
  non-shrinkable title in the Message Inspector list header.
- Added `LayoutBuilder` breakpoints:
  - Sidebar collapses to an **icon-only rail** below 1100px window width.
  - Chat: side panels become **bottom-sheet overlays** on narrow widths (no fixed
    270/300px columns competing for space); the header is split into two rows and
    the relay field is `Expanded`.
  - Connection Explorer: three columns become **stacked** (details panel moves below)
    below 1100px; playback controls scroll horizontally.
  - Message Inspector: side list becomes a **dropdown selector** below 900px.
  - Network Observatory: Wireshark panel becomes a **modal sheet** below 1000px; the
    header wraps into two rows.
- Long cryptographic values (keys, nonces, ciphertext, signatures, packet JSON) render
  inside horizontally scrolling containers, not overflow.
- Dialogs (connection request, identity gate) are scrollable and width-bounded.
- No clipping used to hide overflow.

### Multi-instance support
- `YAPSAFE_PROFILE` env var selects a saved identity at startup (explicit profile
  selection). Added `scripts/run_alice.sh`, `run_bob.sh`, `run_both.sh`,
  `run_relay.sh`.
- Profiles are isolated: per-profile contacts (`contacts_<id>.json`) and verified
  fingerprints (`verified_<id>.json`); identities are keyed in a shared store but each
  profile has its own key. Running two instances does not share private keys.

### Pre-chat transcript
- Added a real, non-generic "Connection transcript · public data" panel showing the
  actual per-session public credentials (peer public key, fingerprint, request id,
  signatures, ephemeral public key) and masked secrets (`shared secret: *****`,
  `key A→B/B→A: *****`). Not shown once the secure chat is under way.

### Verified
- `flutter analyze`: 0 errors / 0 warnings.
- `flutter test`: **9/9 PASS** (widget + 3 integration + 5 responsive at
  800×600/1024×768/1280×800/1440×900/1920×1080).
- `flutter build macos --debug`: PASS.
- **Runtime multi-instance**: launched `alice` and `bob` simultaneously via the
  scripts against a live relay; both ran concurrently with **no RenderFlex/exception
  logs**. (GUI click-through of the full chat flow is covered by the controller
  integration tests; automated visual screenshot capture is not available headless.)

### Logo
- `assets/branding/yapsafe_logo.jpg` still not present on disk; the supplied image was
  only provided inline in chat and cannot be written to disk by the tool. The app
  keeps the graceful wordmark fallback; dropping the file in enables it everywhere.

## V3 redesign (this revision)

Continues the unfinished V2 UI redesign. The product now has exactly three
sections: **Secure Chat**, **Security Lab**, **Settings**.

### Behaviour changes

1. **Relay connectivity separated from peer sessions.** `connect()` no longer
   requires a peer. `requestSession(peer)` starts a conversation later; incoming
   signed requests are adopted automatically (`_pendingIncoming` handles requests
   whose key still has to be fetched).
2. **Progressive handshake feed** in Secure Chat, built from the real recorded
   `CryptoEvent`s. Slow/Normal/Fast/Skip controls; the protocol is never delayed.
   Messaging unlocks only after the authenticated session exists *and* the feed is
   complete or skipped. Real waiting states and failures are shown as they happen.
3. **Bilateral session termination** with `sessionend`, an authenticated notice
   bound to the public session id. Both sides disable messaging, discard keys and
   stay connected to the relay.
4. **Inline message inspection** replaces the standalone Message Inspector screen.
5. **Self-contained Security Lab** (`lib/crypto/lab.dart`) replaces the global
   relay attack-mode workflow. Tampering, replay and identity substitution run the
   real crypto in isolated sessions; the replay experiment explicitly distinguishes
   repeated plaintext from a duplicated encrypted packet.
6. **Wireshark helper** moved into the Security Lab with a dynamic port.
7. Removed the standalone Connection Explorer and Network Observatory screens; the
   useful visuals/helpers were rebuilt inside Secure Chat and the Lab.

### Security corrections

- **Session id no longer exposes AES key bytes.** The previous unfinished change
  used `hex(keyAB[0:8])`. It is replaced by a dedicated HKDF-SHA256 output
  (`info = "YapSafe session id"`) derived from the X25519 shared secret. Both
  endpoints compute the same value; no encryption key material is published.
- **Pinned identities are never silently overwritten.** A relay key that differs
  from the pinned contact key is held in `pendingKeyReplacement`, a warning is
  shown, pending attempts are aborted, and only explicit fingerprint verification
  applies it. A live authenticated session keeps its already-derived keys.
- **Approval is not verification.** `acceptRequest()` no longer adds the peer to
  the verified set; the popup states the distinction.
- **Unambiguous signed encoding.** `connreq`, `connaccept` and `sessionend` now
  use length-prefixed fields (`LP(label) || LP(id) || ...`), removing concatenation
  ambiguity.
- **Termination binding and replay resistance.** Termination requires a live
  session with the same peer, an exact session-id match, a valid Ed25519 signature
  and is ignored when duplicated. Old notices cannot end new sessions.
- **Malformed input isolation.** A malformed protocol line or envelope is dropped
  without breaking the message-processing chain; stale callbacks after disconnect
  are ignored; concurrent requests yield `busy` rejections.

### Tests and verification

Flutter: `flutter analyze` clean, `flutter test` 29/29 passing (13 relay integration,
4 lab, 6 UI, 5 responsive, 1 boot). Go: `go vet` clean, 14/14 crypto tests pass,
race detector passes. `flutter build macos --debug` succeeds. Details and manual
verification notes are in `docs/SECURITY_TESTS.md`.

## V3.1 UI polish

- Supplied YapSafe logo added at `assets/branding/yapsafe_logo.jpg`; startup,
  sidebar and Settings use it (fallback remains).
- Removed the About YapSafe panel from Settings.
- Removed the Dark/Light theme switch; the app uses the single curated dark theme.
  Reduce-motion remains in Appearance.
- Added relay presence: the relay sends an online snapshot at login, broadcasts
  `online`/`offline`, and reports undeliverable targets. Secure Chat shows
  `Active`/`Unavailable` per contact, an "Active on relay" list, a presence line in
  the chat header, and refuses to request/send to a known-offline peer. Sending is
  blocked while the peer is unavailable.
- Startup splash now stays for at least **3 seconds** so the logo is visible.
- **No handshake replay on navigation**: sections are kept alive in an
  `IndexedStack`, so returning to Secure Chat keeps the finished connection log
  and the conversation instead of replaying the handshake.
- **Unavailable peers wait quietly**: requesting an offline peer no longer throws
  or shows a popup/snackbar. Secure Chat shows an `Unavailable` status next to the
  name and a yellow "waiting to come online" banner; the request resumes
  automatically when the peer connects.
- **Either side can initiate**: previously the alphabetically larger ID could never
  send a connection request (the ID ordering was meant only to resolve simultaneous
  requests). The explicit requester now sends `connreq` regardless of ID order, and
  an offline pending request is re-sent when the peer comes online. An unverified
  peer key shows a warning but no longer blocks delivery of an already-requested
  session.

## V3.2 Cross-platform packaging

- README now documents explicit setup/run instructions for macOS, Linux
  (Ubuntu/Debian/**Kali**/**Parrot**) and Windows, including the Flutter Linux
  toolchain, Go 1.20+ installation, profile paths, loopback capture permissions and
  Kali/Parrot troubleshooting.
- Added `scripts/run_linux.sh` (`relay|alice|bob|both`) and
  `scripts/run_windows.ps1` (`relay|alice|bob|both`) so the three-terminal workflow
  is available on Linux and Windows in addition to the macOS scripts.
- Wireshark guide now includes the Debian/Kali/Parrot `dumpcap` group setup.
