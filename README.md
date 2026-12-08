# YapSafe · Flutter (transparent E2E messenger)

A Flutter desktop client for the YapSafe end-to-end encrypted messenger, built to
*show* its cryptography instead of hiding it. Same wire protocol and crypto as the
Go implementation (X25519, Ed25519, HKDF-SHA256, AES-256-GCM, sequence-number
replay protection) — a Flutter client interoperates with the Go relay and even the
Go CLI client.

This is an **educational cryptographic prototype**, not a production messenger.

## What makes it different

1. **Crypto Inspector** — tap any message bubble to see its `seq`, 12-byte nonce,
   16-byte GCM auth tag, the AAD (from/to/seq), the direction key (`key A→B` /
   `key B→A`) and the "signature verified against fingerprint" badge.
2. **Attack Lab** — flip the relay into `tamper`, `replay` or `mitm` mode live and
   watch messages get rejected in the chat, in real time.
3. **What the server sees** — a live panel of the raw JSON envelopes on the wire
   (base64 ciphertext only, never your text).
4. **Handshake visualization** — a step-by-step, timestamped timeline of the
   X25519 exchange → Ed25519 signature checks → HKDF key derivation → key
   confirmation.
5. **Forward-secrecy demo** — "Destroy session keys" drops the ephemeral keys;
   previously captured ciphertext can no longer be decrypted.
6. **Key-first identity** — "you are your key"; no phone number or account. Each
   identity has a fingerprint and a QR code for in-person trust.

## Requirements (macOS, Windows, Linux)

- **Flutter 3.22+** (Material 3; tested on 3.44 / Dart 3.12).
- **Go 1.20+** to run the bundled relay (Go 1.21+ recommended).
- A **desktop** target. This client uses raw TCP sockets (`dart:io`), so run it on
  **macOS / Windows / Linux desktop — NOT Flutter web**.

Per-OS toolchain prerequisites (run `flutter doctor` and fix anything red):

| OS | Extra tools needed to build the desktop app |
|---|---|
| **macOS** | Xcode + Command Line Tools. Network entitlement is already configured. |
| **Windows** | Visual Studio 2022 with the **Desktop development with C++** workload. |
| **Linux** | `clang cmake ninja-build pkg-config libgtk-3-dev` (e.g. `sudo apt install ...`). |

Install Flutter: <https://docs.flutter.dev/get-started/install>. Then
`flutter devices` should list `macos`, `windows` or `linux`.

> **macOS note:** the app is sandboxed. It needs
> `com.apple.security.network.client` in `macos/Runner/DebugProfile.entitlements`
> and `Release.entitlements` (already set in this project). Without it, connecting
> fails with `SocketException ... Operation not permitted, errno = 1`. Entitlements
> are compiled in, so **rebuild** after changing them (hot reload won't apply them).

## Run it

### 1. Start the relay (Terminal 1)

```
cd relay_go
go run ./cmd/server -addr :7001
```

The relay prints `relay listening on :7001`. The bundled relay is patched to accept a
live `setattack` control message (that powers the in-app Attack Lab). Default port is
**7001** because macOS AirPlay owns 7000. If 7001 is busy you'll see
`bind: address already in use` — see Troubleshooting.

### 2. Run the app (Terminal 2)

```
cd yapsafe_app
flutter pub get
flutter run -d macos      # macOS
# flutter run -d windows  # Windows
# flutter run -d linux    # Linux
```

### 3. Two users on one machine (Alice + Bob)

Each app instance picks its own identity from the start screen (a profile picker),
so you can run Alice and Bob side by side — open a **second window** with the same
`flutter run -d <your-os>` in another terminal (each prompts for which profile).

macOS shortcut to launch a second copy of the built app:
`open -n build/macos/Build/Products/Debug/yapsafe_app.app`

Then, in **each** window:

1. Set **Relay host:port** = `localhost:7001`, **Peer ID** = the other user, and press
   **Connect** in both windows.
2. The app **auto-fetches** the peer's public key from the relay (no copy/paste
   needed) and shows a yellow **"Verify … before chatting"** banner with the peer's
   **fingerprint**. Compare it with the other person's screen (in person or over a
   trusted channel). If it matches, tap **"I verified — trust this key"** on **both**
   sides. This one-time step is required before the handshake will run.
3. Once both have verified, the handshake runs automatically (the alphabetically-first
   ID, e.g. `alice`, initiates). When you see "secure session", start typing.
4. Tap any bubble for the **Crypto Inspector**; use the top-right icons for the
   **Attack Lab**, **server view**, **handshake timeline** and **destroy keys**.

> Key exchange is **trust-on-first-use**: the first key the relay hands out for a name
> is trusted once you verify its fingerprint. A malicious relay could substitute a key
> on the very first contact, which is exactly why you must compare fingerprints before
> tapping "I verified". You can still add keys manually via the QR/identity sheet.

### Run on two machines / over the internet

Start the relay on a machine both peers can reach (a VPS with a public IP, a home
port-forward, or a tunnel) and point each client at it:

```
# relay host
go run ./cmd/server -addr :7001
# each client: set Relay host:port to <relay-ip>:7001
```

Traffic is end-to-end encrypted, so the relay only ever sees ciphertext.

## How it maps to the project

| Requirement | Where |
|---|---|
| Two users through a relay | `relay_go/cmd/server`, `lib/relay/relay_controller.dart` |
| Terminal/desktop chat UI | `lib/main.dart` |
| Pre-established trusted keys | identity sheet (QR + fingerprint), `contacts_<id>.json` |
| Encrypted text only | `lib/crypto/ys_crypto.dart` (AES-256-GCM) |
| Tamper / replay / MITM demo | Attack Lab → relay `-attack` modes |
| Wireshark proof | "What the server sees" panel (ciphertext only) |

## Files

- `lib/crypto/ys_crypto.dart` — identity, signed handshake, HKDF, AES-GCM session, replay check (byte-compatible with the Go package).
- `lib/relay/relay_controller.dart` — TCP connection, login, handshake state machine, message routing, inspector data.
- `lib/main.dart` — the UI and all six features.
- `relay_go/` — the Go relay (and reference CLI client) this app talks to.

## Persistence

Identities are stored per profile in the app support directory
(`identities.json`, `contacts_<id>.json`). Use "Switch identity" in the identity
sheet to change profile.

## Troubleshooting

- **`SocketException ... Operation not permitted, errno = 1` (macOS)** — the App Sandbox is blocking outbound sockets. Ensure `com.apple.security.network.client` is `true` in both `macos/Runner/*.entitlements`, then **rebuild** (`flutter run -d macos`); a hot reload won't apply entitlement changes.
- **`bind: address already in use` (relay)** — a relay is already running on that port. Find and stop it, then retry:
  - macOS/Linux: `lsof -nP -iTCP:7001 -sTCP:LISTEN` then `kill <pid>`
  - Windows (PowerShell): `Get-NetTCPConnection -LocalPort 7001` then `Stop-Process -Id <pid>`
  - or just use another port (`-addr :7002`) and set the app's Relay host:port to `localhost:7002`.
- **`Connection refused`** — the relay isn't running or the host:port is wrong. Start `relay_go` first.
- **`no key known for <peer> yet`** — the peer has never connected to this relay. Have them **Connect** once (logs in and registers their key), then Connect again.
- **`<name> is registered with a different key`** — the relay pinned that name to a different key than the one you're using (e.g. you regenerated the identity, or the relay's `relay-users.json` is stale). Either keep using the original identity, or start the relay with a fresh users file: `go run ./cmd/server -addr :7001 -users demo-users.json`.
- **`peer is not a trusted contact`** — you connected with a different **Peer ID** than the person contacting you, or their key isn't registered yet. Disconnect, set the Peer ID correctly, reconnect so the key can be auto-fetched, then verify the fingerprint.
- **`handshake signature is invalid`** — the stored contact key is stale. Remove/re-add the contact with the peer's current public key.
- **`<name> is registered with a different key`** — the relay pinned that name to a different key. Start the relay with a fresh users file: `go run ./cmd/server -addr :7001 -users demo-users.json`.
- **`not the person you are chatting with`** — the **Peer ID** you clicked *Connect* with doesn't match who is connecting to you. Click **Disconnect**, set Alice's Peer ID = `bob` and Bob's Peer ID = `alice`, then **Connect** again. (The field is locked while connected; you must Disconnect to change it.)
- **Both show "connected, no session" and nothing happens** — the handshake failed or the peer IDs are swapped. Disconnect both, verify Peer IDs, and ensure both have each other's public key, then reconnect. Alice initiates.
- **Attack Lab does nothing** — it needs the bundled (patched) relay running; the buttons send `setattack` to it.
- **Web build fails / no sockets** — expected; run a desktop target, not Chrome.
- **"Relay: ... is offline, message dropped"** — the other person's app isn't connected to the same relay yet. Start both clients; the handshake re-sends automatically.
