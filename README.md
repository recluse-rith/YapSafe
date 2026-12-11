# YapSafe V2 — Interactive Educational E2E Cryptography Platform

YapSafe is an end-to-end encrypted desktop messenger **built to be inspected**. Two
users talk through an untrusted relay while the app *shows* the real cryptographic
operations: the connection approval, the signed X25519 handshake, HKDF key
derivation, AES-256-GCM message encryption, and replay/tamper rejection.

It is an **educational prototype**, not a production messenger and not
Signal-equivalent. Every "secure" indicator in the UI is derived from actual
runtime events — never hardcoded.

> A Flutter desktop client (macOS / Windows / Linux) plus a Go relay and Go CLI
> reference client. The Flutter and Go clients speak the same wire protocol and
> are proven to interoperate by tests.

## Educational objectives

- Understand how an authenticated, forward-secret session is established.
- See the difference between **encoding** (base64/hex) and **encryption**.
- Observe ciphertext on the wire with Wireshark and confirm plaintext never leaves
  the endpoint.
- Learn why signatures + trusted fingerprints defeat impersonation and MITM.
- Run controlled attacks (tamper, replay, MITM) and watch the real client reject them.

## Branding / logo

The application expects the supplied logo at
`assets/branding/yapsafe_logo.jpg` (registered in `pubspec.yaml`, bundled locally,
no internet needed). **That file was not present in the repository at build time**, so
the app renders a clean wordmark/lock fallback instead of substituting an unrelated
image. Drop the real file at that path and it is used automatically (startup, sidebar,
settings, About) — no code change required. See `assets/branding/README.txt`.

## Features

Premium six-section desktop experience (left navigation, persistent status):

1. **Secure Chat** — contact list, trusted/online indicators, encrypted conversation,
   composer locked until a real secure session exists, and an "Inspect Encryption" flow.
2. **Connection Explorer** — event-driven visualization of the real session setup with
   **live mode + step-by-step playback** (play/pause/prev/next/restart/speed).
3. **Message Inspector** — clickable encryption/decryption pipeline (plaintext → UTF-8 →
   seq/nonce → AAD → AES-256-GCM → ciphertext+tag → transmit → auth/replay → decrypt),
   with Base64/Hex toggle and Sender/Relay/Receiver perspectives.
4. **Security Lab** — run tamper/replay/MITM against the local relay and observe real
   rejections; PASS/FAIL assessment from actual events.
5. **Network Observatory** — application-layer packet inspector (search, pause, clear,
   copy) plus a dynamic Wireshark helper (`tcp.port == <configured port>`).
6. **Settings** — identity/public key (QR), contact management, relay address,
   dark/light theme, reduce-motion, About.

Plus: dark and light themes, a branded startup screen, and per-screen security
indicators driven by real runtime events/counters.

## Supported platforms

- **macOS desktop** — verified in this repository (built + tested here).
- **Windows / Linux desktop** — platform folders are included; builds must be run on
  those OSes / CI and are marked *unverified* here (no toolchain in this environment).
- **Not Flutter web** (the client uses raw TCP sockets via `dart:io`).

## Architecture

```
┌───────────────┐   signed+encrypted JSON over TCP   ┌───────────────┐
│  Flutter      │ ─────────────────────────────────▶ │  Go relay     │
│  client A     │                                     │ (untrusted)   │
│  (Dart crypto)│ ◀───────────────────────────────── │ routes only   │
└───────────────┘                                     └───────┬───────┘
        ▲                                                     │
        │                ┌───────────────┐                    │
        └── same protocol│  Go CLI       │◀───────────────────┘
                         │  client (ref) │
                         └───────────────┘
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and [docs/PROTOCOL.md](docs/PROTOCOL.md).

## Cryptographic algorithms

| Purpose | Algorithm |
|---|---|
| Identity / signatures | Ed25519 |
| Ephemeral key exchange | X25519 |
| Session key derivation | HKDF-SHA256 (64 bytes → 2 directional keys) |
| Authenticated encryption | AES-256-GCM |
| Replay protection | 64-bit sequence numbers bound in the AAD |

All primitives use established libraries (`dart:cryptography`, Go stdlib). No
primitive is hand-implemented (HKDF is composed from stdlib HMAC in both clients).

## Prerequisites & exact versions

- Flutter **3.22+** (developed/verified on **3.44.5 / Dart 3.12.2**).
- Go **1.20+** (verified on **1.27.3**). `crypto/ecdh` requires 1.20.
- Dart packages (see `pubspec.yaml`): `cryptography ^2.7.0`, `crypto ^3.0.3`,
  `qr_flutter ^4.1.0`, `path_provider ^2.1.4`. `pubspec.lock` is committed.
- Go modules: standard library only (no third-party deps).

### Platform toolchains

- **macOS:** Xcode + Command Line Tools. Network entitlement already configured in
  `macos/Runner/*.entitlements` (`com.apple.security.network.client`).
- **Windows:** Visual Studio 2022 with *Desktop development with C++*.
- **Linux:** `clang cmake ninja-build pkg-config libgtk-3-dev` (e.g.
  `sudo apt install ...`).

## Installation

```bash
git clone -b test https://github.com/recluse-rith/YapSafe
cd YapSafe
git checkout test
flutter pub get
```

No pre-existing identity files are required: identities are generated in-app
(Flutter) or via `client init` (Go). Never commit `*.key` files.

## Run

### 1. Relay (Terminal 1)

```bash
cd relay_go
go run ./cmd/server -addr :7001
```

Port **7001** (macOS AirPlay owns 7000). Use a fresh key-pin file with
`-users demo-users.json` if a name is already pinned to another key.

### 2. Flutter app — run two independent identities (Alice + Bob)

The app supports **explicit profile selection** via the `YAPSAFE_PROFILE`
environment variable, so two instances get independent identities without rebuilding.

**First time only:** build once and create both identities in the app (in one window:
generate `alice`, then *Settings → Switch identity* → generate `bob`). After that,
both profiles persist and the launcher scripts select them automatically.

macOS helper scripts (after `flutter build macos --debug`):

```bash
# optional convenience relay launcher (port 7001)
./scripts/run_relay.sh

# Terminal A: Alice           Terminal B: Bob
./scripts/run_alice.sh          ./scripts/run_bob.sh
# or launch both at once:
./scripts/run_both.sh
```

Prefer to launch manually? Use the same env var, or `open -n` and pick the profile:

```bash
YAPSAFE_PROFILE=alice build/macos/Build/Products/Debug/yapsafe_app.app/Contents/MacOS/yapsafe_app &
YAPSAFE_PROFILE=bob   build/macos/Build/Products/Debug/yapsafe_app.app/Contents/MacOS/yapsafe_app &
# alternative (then choose the profile in the startup picker):
open -n build/macos/Build/Products/Debug/yapsafe_app.app
```

Profiles are isolated: identities live in one keyed store but **keys are per-profile**,
and contacts/verified-fingerprints are stored in per-profile files
(`contacts_<id>.json`, `verified_<id>.json`). Both instances connect to the same relay.

On other OSes use `flutter run -d windows|linux`; set `YAPSAFE_PROFILE=alice`/`bob`
in the environment (or pick the profile at startup) for the second instance.

### 3. Establish an approved secure session

1. In each window pick/create an identity (`alice`, `bob`).
2. Both: Relay `localhost:7001`, Peer ID = the other user, tap **Connect**.
3. The app auto-fetches the peer key. Compare the **fingerprint** and tap
   **"I verified — trust this key"** on both.
4. The initiator sends an authenticated **connection request**. The responder sees a
   popup with the requester's name, verification status and fingerprint → **Accept**
   or **Reject**. (A saved contact does not auto-authorize a new session.)
5. Once accepted, the X25519 handshake runs automatically and the chat input appears
   when the session is **secure** (keys confirmed).

### Send encrypted messages

Type in the composer at the bottom once "secure session" is shown. Tap a bubble →
**Message Inspector**.

### The six sections (left navigation + persistent status)

- **Secure Chat** — pick a peer, Connect, verify fingerprint, approve, chat. Tap a
  message → **Inspect Encryption**.
- **Connection Explorer** — real protocol stages; use **Live mode** or the playback
  controls (play/pause/prev/next/restart/speed) to step through the exact events.
- **Message Inspector** — the actual encryption lifecycle with Base64/Hex and
  Sender/Relay/Receiver perspectives.
- **Security Lab** — run `tamper`, `replay`, `mitm` and watch the real client reject them.
- **Network Observatory** — application-layer packet list (search/pause/clear/copy) and
  a Wireshark helper whose filter follows the configured port.
- **Settings** — identity + QR, contacts, relay address, dark/light theme,
  reduce-motion, About.

Security indicators (verified, approved, secure, replays rejected, auth failures) are
shown inside each screen and in the sidebar — driven by real runtime events.

### Wireshark / packet capture

See [docs/WIRESHARK_GUIDE.md](docs/WIRESHARK_GUIDE.md). Quick version:
- macOS: `sudo tcpdump -i lo0 -A tcp port 7001`
- Linux: `sudo tcpdump -i lo -A tcp port 7001`
- Windows: Wireshark + Npcap, loopback adapter, filter `tcp.port == 7001`

You will see base64 ciphertext, nonces, seq numbers, public keys and signatures —
never the message text. Metadata (who/when/size) remains visible.

### Go CLI (reference client)

```bash
cd relay_go
go run ./cmd/client init alice
go run ./cmd/client init bob
# add each other's public keys (printed by init), then:
go run ./cmd/client chat -id alice -peer bob
go run ./cmd/client chat -id bob -peer alice
```

## Automated tests

```bash
# Go
cd relay_go && go test ./... && go test -race ./crypto/ && go vet ./...
# Flutter
cd .. && flutter analyze && flutter test
```

`test/integration_test.dart` builds and starts the Go relay and proves: verify →
approve → handshake → bidirectional chat; rejected approval never establishes a
session; tampered and replayed ciphertext are rejected.

`test/responsive_test.dart` pumps the full UI and every section at **800×600,
1024×768, 1280×800, 1440×900 and 1920×1080**, failing if **any** RenderFlex
overflow (or other layout exception) occurs. The layout adapts with `LayoutBuilder`
breakpoints: the sidebar collapses to an icon rail under 1100px wide, secondary
panels collapse into sheets, multi-column views stack, and long cryptographic
values scroll inside their own containers.

## Troubleshooting

- **`SocketException ... errno = 1` (macOS)** — sandbox blocked sockets; ensure
  `com.apple.security.network.client` is set in both entitlements, then rebuild.
- **`bind: address already in use`** — a relay already runs on the port. Stop it
  (`lsof -nP -iTCP:7001 -sTCP:LISTEN` → `kill <pid>`) or use another port.
- **`no key known for <peer> yet`** — the peer must Connect once so the relay learns
  their key.
- **`<name> is registered with a different key`** — the relay pinned that name to a
  different key. Keep the original identity or start the relay with `-users demo-users.json`.
- **`connection not approved`** — accept the approval popup on the responder side.
- **`peer is not a trusted contact`** — wrong Peer ID or the key isn't fetched yet;
  Disconnect, fix the Peer ID, reconnect, verify.
- **Web build fails** — expected; run a desktop target.

## Security assumptions & limitations

- Threat model: malicious/curious relay, passive network observer, active tampering.
  See [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md).
- Not covered: metadata privacy, DoS by the relay, stolen unlocked device, first-use
  key substitution by a malicious relay (mitigated by out-of-band fingerprint verify),
  lack of double-ratchet / post-compromise security, no audit.
- The demo private keys that were previously committed must be treated as compromised
  (removed from the tree; history not rewritten). See docs/IMPLEMENTATION_CHANGES.md.

## Project structure

```
lib/
  crypto/ys_crypto.dart        # Ed25519, X25519, HKDF, AES-GCM, replay
  relay/relay_controller.dart  # sockets, login, approval, handshake, events
  main.dart                    # 5-area UI: Chat/Explorer/Inspector/Lab/Learn
relay_go/
  crypto/                      # Go reference crypto + tests
  cmd/server/                  # relay (getkey/setattack support)
  cmd/client/                  # Go CLI reference client
test/                          # widget + self-contained integration tests
docs/                          # architecture, protocol, threat model, guides
```

## References

- RFC 7748 (X25519), RFC 8032 (Ed25519), RFC 5869 (HKDF), NIST SP 800-38D (GCM).
- Go `crypto/ecdh`, `crypto/ed25519`, `crypto/aes`, `crypto/cipher`.
- Dart `package:cryptography`.
