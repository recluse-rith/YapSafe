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
> reference client. The Flutter and Go clients share the same wire protocol.

## What you see in the app

Exactly three sections:

1. **Secure Chat** — the whole conversation experience: relay connection, starting
   a session, receiving incoming requests automatically, the progressive
   cryptographic handshake, messaging, inline message inspection and bilateral
   session termination.
2. **Security Lab** — three self-contained experiments that run the real
   cryptography locally (tampering, replay, identity substitution), plus a compact
   Wireshark helper.
3. **Settings** — identity and public key (QR), trusted contacts, relay address,
   theme, reduce-motion, About.

There are no quizzes or course screens.

## Core concepts

### Relay connectivity is not a peer session

Both clients connect to the relay independently. A relay connection gives you
presence and a key directory — nothing else. A secure session starts only when
someone requests a conversation and the other side approves it.

- **Alice** connects, enters Bob's ID and taps **Request secure session**.
- Presence is real: the relay reports who is online, so Alice sees `Active` /
  `Unavailable` and cannot request an offline peer. If Bob disconnects mid-session,
  Alice is warned and sending is blocked until he reconnects.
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

### Security Lab

Each experiment is self-contained and runs the real protocol code in an isolated
in-process session — no global attack mode, no live conversation affected.

- **Message tampering** — an authentic packet decrypts; flipping one ciphertext
  bit makes GCM authentication fail. Actual packet data is displayed.
- **Replay** — repeated *plaintext* is accepted (new nonce, new sequence number);
  re-delivering the **exact same encrypted packet** is rejected because its
  sequence number was already seen.
- **Identity substitution / MITM** — a substituted ephemeral key breaks the
  Ed25519 signature; a different identity key claiming the same name fails the
  pinned-fingerprint check. The first-contact TOFU limitation is stated explicitly.

### Wireshark

`Security Lab → Wireshark observation` shows the current relay address/port, the
recommended capture interface (`lo0` on macOS), a copyable display filter
(`tcp.port == <configured port>`) and a capture command. Wireshark remains the
independent observation tool — YapSafe does not reimplement packet analysis.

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

## Building and running

Prerequisites: Flutter 3.22+ (verified on 3.44.5 / Dart 3.12.2) and Go 1.20+
(verified on 1.27.3).

```bash
cd /Users/rith/YapSafe
flutter pub get
flutter build macos --debug
```

### First-time profiles

Launch the app once and create both identities (`alice`, then *Settings →
Switch identity* → create `bob`). After that, both profiles are persisted on this
machine and the scripts select them automatically via `YAPSAFE_PROFILE`.

### Three-terminal workflow

Terminal 1 — relay:

```bash
cd /Users/rith/YapSafe
bash scripts/run_relay.sh
```

Terminal 2 — Alice:

```bash
cd /Users/rith/YapSafe
bash scripts/run_alice.sh
```

Terminal 3 — Bob:

```bash
cd /Users/rith/YapSafe
bash scripts/run_bob.sh
```

`bash scripts/run_both.sh` launches both at once. On other OSes use
`flutter run -d windows|linux` and set `YAPSAFE_PROFILE=alice|bob`.

### Establish a conversation

1. Alice and Bob each connect to `localhost:7001` (Secure Chat → **Connect to
   relay**). Bob does not select a peer.
2. Alice types Bob's ID and taps **Request secure session**.
3. Alice compares Bob's fingerprint and taps **I verified — trust key** (first
   contact).
4. Bob automatically receives the popup; he reviews the fingerprint, verification
   status and signature result, then accepts or rejects.
5. Both clients show the progressive handshake; messaging unlocks when the
   authenticated session is established and the visualization is complete.
6. Either side can press **End session**. Both return to "connected to relay,
   no session".

## Automated tests

```bash
cd /Users/rith/YapSafe
flutter analyze
flutter test
flutter build macos --debug

cd relay_go
go vet ./...
go test ./...
go test -race ./...
```

Actual results for this revision are recorded in
[docs/SECURITY_TESTS.md](docs/SECURITY_TESTS.md). The suites cover:

- exactly three navigation sections,
- relay-only connection and automatic incoming requests without peer preselection,
- presence (active/unavailable), offline request refusal and blocked sends,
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
  main.dart                    # three-section UI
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
