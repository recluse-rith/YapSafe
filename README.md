# YapSafe — Interactive Secure Messaging

YapSafe is an end-to-end encrypted desktop messenger **built to be inspected**.
Two people talk through an untrusted relay while the app shows the real
cryptographic operations as they happen: signed connection approval, the signed
X25519 handshake, HKDF key derivation, AES-256-GCM message encryption, and the
rejection of tampered or replayed packets.

It is an **educational prototype**, not a production messenger and not
Signal-equivalent. Every "secure" indicator in the UI is derived from real
runtime events — never hardcoded.

> Flutter desktop client (macOS / Windows / Linux), a Go TCP relay and a Go CLI
> reference client. The Flutter and Go clients share the same base wire protocol;
> the approval/termination control messages (`connreq`, `connaccept`,
> `connreject`, `sessionend`) are currently Flutter-only, so the shipped Go CLI
> cannot complete an end-to-end session with the Flutter app
> (see `docs/INTEROPERABILITY.md`).

## V2 quick start (macOS tested; Linux/Windows not verified here)

```bash
./scripts/setup.sh            # checks Go/Flutter, fetches deps, builds relay + app
./scripts/run-relay.sh        # terminal 1: Go relay on this machine
./scripts/run-alice.sh        # terminal 2: Alice
./scripts/run-bob.sh          # terminal 3: Bob
```

The local identities are stored under the app support directory with owner-only
permissions and are never committed. Kali is an optional external observer for
authorized lab testing only, never part of normal application infrastructure;
see `docs/EXTERNAL_SECURITY_TESTING.md`. Linux and Windows scripts exist but are
not verified in this environment.

## What you see in the app

V2 has two main sections:

1. **Chats** — the whole conversation experience: relay connection, contacts and
   unread badges, automatically authenticated encrypted sessions, optional TOFU
   fingerprint verification, encrypted file sharing,
   click-to-reveal disappearing messages, session rekeying, inline message
   inspection and bilateral session termination.
2. **Security Center** — real protocol/security telemetry and timeline, identity
   and trusted-contact status, and appearance/accessibility settings. The timeline
   distinguishes an encrypted session from independently verified identity.

The standalone Lab UI was removed from normal navigation; its code and tests remain
(`lib/crypto/lab.dart`, `test/lab_test.dart`) for local experimentation.

There are no quizzes or course screens.

## Core concepts

### Relay connectivity is not a peer session

Both clients connect to the relay independently. A relay connection gives you
presence and a key directory — nothing else. A secure session starts only when
someone requests a conversation and the other side approves it.

- **Alice** connects, enters Bob's ID and taps **Request secure session**.
- Presence is real: the relay reports who is online, so Alice sees `Active` /
  `Unavailable` next to the name. Requesting an unavailable peer simply shows a
  yellow "waiting to come online" state and resumes automatically when they
  connect — no error popup, and either side can initiate. If Bob disconnects
  mid-session, Alice is warned and sending is blocked until he reconnects.
- **Bob** does not select Alice or press connect. While connected to the relay he
  automatically receives a popup with Alice's identity, fingerprint, signature
  result and trust status.
- Bob accepts or rejects. Rejecting does **not** disconnect either user from the
  relay.

### Approval is not verification

Approving a connection authorizes *one session*. It does not mark the identity as
verified. Fingerprint verification is a separate, explicit action; the popup and
chat surface say so.

If the relay later returns a **different public key** for a pinned contact,
YapSafe refuses to use it silently: the pending handshake is aborted, a warning
is shown, and the new key is only accepted after the user explicitly verifies the
new fingerprint out of band. A live, already-authenticated session is not broken
by a directory change (its keys came from the authenticated handshake).

### Progressive handshake visualization

The chat area shows a CLI-inspired `connection.log` built from the **actual
recorded protocol events**:

```
[✓] Connected to relay
[✓] Ed25519 identity authenticated with relay
[✓] Peer public key retrieved
[✓] Signed connection request transmitted
[·] Waiting for bob's approval…
[✓] Connection approved
[✓] Ephemeral X25519 key pair generated
...
[✓] SECURE SESSION ESTABLISHED
```

Events are recorded immediately (the protocol is never artificially slowed) but
are revealed progressively at **Slow / Normal / Fast** (3 s / 2 s / 0.7 s) or
**Skip**. Real waiting states (fetching a key, waiting for approval) are shown as
they happen; a failed step stops the successful progression and is displayed as
an error. Public values (fingerprints, keys, signatures, request ids, session id)
are shown; private keys, the shared secret and session keys are always masked.

The composer only becomes available after the real authenticated session exists
**and** the visualization has completed or been skipped.

### Bilateral termination

Either participant can press **End session**. The local session is invalidated
immediately, then an **authenticated, session-bound termination notice** is sent:

- signature = Ed25519 over `label || session_id || from || to`
  (length-prefixed fields),
- `session_id` = a public identifier derived independently from the X25519 shared
  secret with a dedicated HKDF label (it exposes no key bytes),
- the remote endpoint verifies the signature, matches the session id to its
  current session, and invalidates it.

An old termination notice cannot end a newer session (different session id), and
duplicate deliveries are ignored. Both users stay connected to the relay and need
a fresh approval + fresh ephemeral keys for another conversation.

Limitation: a malicious relay can drop the termination notice. The local side
still stops immediately, and relay disconnection also invalidates the session, but
remote termination cannot be *guaranteed* against a relay that silently drops
packets. This is documented rather than hidden.

### Inline message inspection

Clicking any message bubble opens a compact inspector inside Secure Chat: plaintext
at the local endpoint, UTF-8 length, sequence number, nonce, AAD, AES-256-GCM
ciphertext, 16-byte authentication tag, the authentication/replay result and
Sender / Relay / Receiver perspectives. Base64 or hex can be selected. Session
keys are never shown.

### Security Lab engine (library and tests)

The isolated lab engine remains in `lib/crypto/lab.dart` and `test/lab_test.dart`.
Each experiment is self-contained and runs the real protocol code in an isolated
in-process session — no global attack mode, no live conversation affected. There
is no standalone Security Lab section in the normal V2 UI.

- **Message tampering** — an authentic packet decrypts; flipping one ciphertext
  bit makes GCM authentication fail. Actual packet data is displayed.
- **Replay** — repeated *plaintext* is accepted (new nonce, new sequence number);
  re-delivering the **exact same encrypted packet** is rejected because its
  sequence number was already seen.
- **Identity substitution / MITM** — a substituted ephemeral key breaks the
  Ed25519 signature; a different identity key claiming the same name fails the
  pinned-fingerprint check. The first-contact TOFU limitation is stated explicitly.

### Optional packet observation

Wireshark/TShark observation is optional and external; YapSafe does not require
it for normal operation. See `docs/WIRESHARK_GUIDE.md` for capture commands and
`docs/EXTERNAL_SECURITY_TESTING.md` for how optional external lab testing is
separated from the normal localhost application.

## Cryptography

| Purpose | Algorithm |
|---|---|
| Identity / signatures | Ed25519 |
| Ephemeral key exchange | X25519 |
| Session key derivation | HKDF-SHA256 (64 bytes → two directional keys) |
| Session identifier | separate HKDF-SHA256 output (16 bytes, public) |
| Authenticated encryption | AES-256-GCM |
| Replay protection | 64-bit sequence numbers bound in the AAD |
| Signed protocol fields | length-prefixed encoding (unambiguous) |

All primitives come from established libraries (`package:cryptography`, Go
stdlib). HKDF is composed from standard HMAC-SHA256.

## Branding

The supplied YapSafe logo lives at `assets/branding/yapsafe_logo.jpg` and is
registered in `pubspec.yaml`. It is displayed on the startup screen, in the
sidebar and in Settings. If the asset is ever missing, a clean lock fallback is
used automatically rather than a substitute image. See
`assets/branding/README.txt`.

## Supported platforms

| OS | Status | Notes |
|---|---|---|
| **macOS** (Apple Silicon / Intel) | Verified here | Xcode + Command Line Tools |
| **Linux** (Ubuntu, Debian, **Kali**, **Parrot**) | Supported — build on your machine | GTK 3 + the Flutter Linux toolchain |
| **Windows 10/11** | Supported — build on your machine | Visual Studio 2022 "Desktop development with C++" |

YapSafe is a **native desktop app** that uses raw TCP sockets (`dart:io`).
Flutter **web is not supported** (browsers cannot open raw TCP sockets). The
two instances must run on the same machine (using `localhost`) or on machines that
can reach the relay over TCP.

## Prerequisites (all OSes)

- **Flutter 3.22+** (this repo is verified on 3.44.5 / Dart 3.12.2).
- **Go 1.20+** (verified on 1.27.3). `crypto/ecdh` needs Go 1.20 or newer.
- Git.

Check them:

```bash
flutter --version
go version
```

---

## Linux setup (Ubuntu, Debian, Kali, Parrot)

Kali/Parrot do **not** ship Flutter by default, and their packaged Go can be older
than 1.20 — follow the steps below instead of assuming they exist.

### 1. System packages

```bash
sudo apt update
sudo apt install -y curl git unzip xz-utils zip libglu1-mesa \
  clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev
```

### 2. Install Flutter (stable)

```bash
cd ~
git clone https://github.com/flutter/flutter.git -b stable
export PATH="$PATH:$HOME/flutter/bin"
echo 'export PATH="$PATH:$HOME/flutter/bin"' >> ~/.bashrc   # persist for future shells
flutter config --enable-linux-desktop
flutter doctor
```

Accept the Android/Xcode warnings — only the **Linux desktop** toolchain is needed.
Then download the Linux engine artifacts once:

```bash
flutter precache --linux
```

### 3. Install Go 1.20+ (only if `go version` is older or missing)

```bash
# Option A: distro package (check the version afterwards!)
sudo apt install -y golang-go && go version

# Option B: official tarball (use arm64 instead of amd64 on ARM machines)
GO_VERSION=1.23.4
curl -LO "https://go.dev/dl/go${GO_VERSION}.linux-amd64.tar.gz"
sudo rm -rf /usr/local/go
sudo tar -C /usr/local -xzf "go${GO_VERSION}.linux-amd64.tar.gz"
export PATH="$PATH:/usr/local/go/bin"
echo 'export PATH="$PATH:/usr/local/go/bin"' >> ~/.bashrc
go version
```

### 4. Build and run

```bash
cd ~/YapSafe          # wherever you cloned the repo
flutter pub get
flutter build linux --debug
```

The binary is at `build/linux/x64/debug/bundle/yapsafe_app`
(`build/linux/arm64/debug/bundle/yapsafe_app` on ARM).

Use the three terminals (relay, Alice, Bob):

```bash
# Terminal 1 — relay
cd ~/YapSafe && bash scripts/run_relay.sh

# Terminal 2 — Alice
cd ~/YapSafe && bash scripts/run_linux.sh alice

# Terminal 3 — Bob
cd ~/YapSafe && bash scripts/run_linux.sh bob

# or both app windows at once:
cd ~/YapSafe && bash scripts/run_linux.sh both
```

The app does not need root privileges. Only packet capture (`tcpdump`/Wireshark)
does.

### Kali / Parrot troubleshooting

| Symptom | Fix |
|---|---|
| `flutter: command not found` | `export PATH="$PATH:$HOME/flutter/bin"` (and re-open the terminal) |
| `Unable to find suitable cmake` / `ninja` | install the system packages above |
| `GTK 3 development files not found` | `sudo apt install libgtk-3-dev` |
| Go build says `crypto/ecdh` not found | Go is too old — install 1.20+ (tarball above) |
| `flutter build linux` says desktop is disabled | `flutter config --enable-linux-desktop` |
| Wireshark cannot capture `lo` as a normal user | `sudo dpkg-reconfigure wireshark-common` → Yes, then `sudo usermod -aG wireshark $USER`, log out/in |
| Two windows show the same identity | launch them with `YAPSAFE_PROFILE=alice` and `YAPSAFE_PROFILE=bob` (the scripts do this) |

---

## macOS setup

```bash
xcode-select --install          # if not already installed
brew install go                 # or download Go 1.20+ from go.dev
flutter config --enable-macos-desktop
flutter doctor
```

```bash
cd ~/YapSafe
flutter pub get
flutter build macos --debug
```

```bash
# Terminal 1 — relay
cd ~/YapSafe && bash scripts/run_relay.sh

# Terminal 2 — Alice
cd ~/YapSafe && bash scripts/run_alice.sh

# Terminal 3 — Bob
cd ~/YapSafe && bash scripts/run_bob.sh

# or both at once
cd ~/YapSafe && bash scripts/run_both.sh
```

---

## Windows setup (PowerShell)

1. Install **Visual Studio 2022** with **Desktop development with C++**.
2. Install **Flutter** for Windows and add `flutter\bin` to `PATH`.
3. Install **Go 1.20+** (MSI from go.dev) and confirm `go version`.
4. Enable the desktop toolchain:

```powershell
flutter config --enable-windows-desktop
flutter doctor
```

Build:

```powershell
cd $HOME\YapSafe
flutter pub get
flutter build windows --debug
```

Run (three PowerShell terminals, or use the helper script):

```powershell
# Terminal 1 — relay
cd $HOME\YapSafe\relay_go
go run ./cmd/server -addr :7001

# Terminal 2 — Alice
cd $HOME\YapSafe
$env:YAPSAFE_PROFILE="alice"
.\build\windows\x64\runner\Debug\yapsafe_app.exe

# Terminal 3 — Bob
cd $HOME\YapSafe
$env:YAPSAFE_PROFILE="bob"
.\build\windows\x64\runner\Debug\yapsafe_app.exe
```

Or, from the repo root:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\run_windows.ps1 relay   # terminal 1
powershell -ExecutionPolicy Bypass -File scripts\run_windows.ps1 alice   # terminal 2
powershell -ExecutionPolicy Bypass -File scripts\run_windows.ps1 bob     # terminal 3
```

If the build succeeded in Release mode instead, use
`build\windows\x64\runner\Release\yapsafe_app.exe`.

---

## First-time profiles (one machine)

With both windows open:

1. In the first window create the identity `alice`.
2. Open **Security Center → Switch identity**, then create `bob`.
3. Launch again with `YAPSAFE_PROFILE=alice` / `=bob` (or the scripts) — each window
   then starts on its own profile.

Profiles are stored per OS:

- macOS: `~/Library/Application Support/yapsafe/`
- Linux: `~/.local/share/yapsafe/` (or `$XDG_DATA_HOME/yapsafe`)
- Windows: `%APPDATA%\yapsafe\`

Contacts and verified fingerprints are stored per profile:
`contacts_<id>.json`, `verified_<id>.json`.

## Two machines instead of one

Run the relay on one machine and enter `<relay-ip>:7001` in both apps. Make sure TCP
port 7001 is reachable (e.g. `sudo ufw allow 7001/tcp` on Ubuntu; on Kali the
firewall is usually disabled by default). On a VM, remember that `localhost` refers
to the VM itself.

## Establish a conversation

1. Alice and Bob each connect to `localhost:7001` (Secure Chat → **Connect to
   relay**). Bob does not select a peer.
2. Alice types Bob's ID and taps **Request secure session**.
3. Alice compares Bob's fingerprint and taps **I verified — trust key** (first
   contact).
4. Bob automatically receives the popup; he reviews the fingerprint, verification
   status and signature result, then accepts or rejects.
5. Both clients show the progressive handshake; messaging unlocks automatically
   after approval, signature verification, key derivation and key confirmation,
   once the visualization is complete.
6. Either side can press **End session**. Both return to "connected to relay,
   no session".

## Automated tests

```bash
cd ~/YapSafe
flutter analyze
flutter test
flutter build macos --debug      # or: flutter build linux --debug / flutter build windows --debug

cd relay_go
go vet ./...
go test ./...
go test -race ./...
```

Actual results for this revision are recorded in
[docs/SECURITY_TESTS.md](docs/SECURITY_TESTS.md). The suites cover:

- exactly three navigation sections,
- relay-only connection and automatic incoming requests without peer preselection,
- presence (active/unavailable), automatic resume when an offline peer connects,
  blocked sends while unavailable, and no handshake replay when switching tabs,
- approval and rejection, progressive handshake visualization,
- messaging unavailable before the authenticated session,
- bidirectional encrypted communication,
- Alice- and Bob-initiated termination, rejection of packets from terminated
  sessions, and stale termination notices against newer sessions,
- reconnection with fresh keys and a new session id,
- verified public-key substitution rejection,
- inline message inspection,
- repeated legitimate plaintext accepted, duplicated packets rejected,
- tampered packet rejection, lab isolation and responsive layouts.

Automated tests are distinguished from manually verified GUI interaction in
`docs/SECURITY_TESTS.md`.

## Project structure

```
lib/
  crypto/ys_crypto.dart        # Ed25519, X25519, HKDF, AES-GCM, replay, session id
  crypto/lab.dart              # isolated Security Lab experiments (real crypto)
  relay/relay_controller.dart  # sockets, login, approval, session lifecycle, events
  main.dart                    # two-section UI (Chats, Security Center)
relay_go/
  crypto/                      # Go reference crypto + tests
  cmd/server/                  # relay (login challenge, key directory, forwarding)
  cmd/client/                  # Go CLI reference client
test/                          # widget, lab and relay integration tests
docs/                          # architecture, protocol, threat model, guides
scripts/                       # relay / alice / bob launchers
```

## Security limitations

- Threat model: malicious/curious relay, passive observer, active tampering.
  See [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md).
- Not covered: metadata privacy, denial of service, a relay that drops the
  termination notice, stolen unlocked device, post-compromise security, group
  messaging, third-party audit.
- First-contact keys are trust-on-first-use; verify fingerprints out of band.
- Educational prototype — do not use for real secrets.
