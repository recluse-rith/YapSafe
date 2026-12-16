# Architecture

## Components

- **Flutter client (`lib/`)**
  - `crypto/ys_crypto.dart` — Ed25519 identity, signed X25519 handshake,
    HKDF-SHA256, AES-256-GCM session with replay check, public session id.
    Byte-compatible with the Go package.
  - `crypto/lab.dart` — isolated Security Lab experiments using the real crypto
    primitives (tamper, replay, identity substitution).
  - `relay/relay_controller.dart` — TCP socket, relay login, TOFU key fetch,
    fingerprint pinning, **connection approval**, session lifecycle, bilateral
    termination, messaging and a structured `CryptoEvent` stream.
  - `main.dart` — three-section UI (Secure Chat, Security Lab, Settings) driven
    entirely by real events/state.
- **Go relay (`relay_go/cmd/server`)** — untrusted message router, key directory
  (`getkey`) and an optional command-line demo attack flag (`setattack`). It never
  sees plaintext and forwards every addressed envelope, including `sessionend`.
- **Go CLI client (`relay_go/cmd/client`)** — reference implementation of the
  base handshake and message crypto; it does not implement the Flutter approval
  extension, so it is used for primitive/wire parity, not end-to-end interop.

## Trust boundaries

```mermaid
flowchart LR
  subgraph A[Client A trusted]
    AID[Ed25519 identity]
    AC[Session keys]
  end
  R[Relay: UNTRUSTED]
  subgraph B[Client B trusted]
    BID[Ed25519 identity]
    BC[Session keys]
  end
  A -- ciphertext + public metadata --> R -- ciphertext + public metadata --> B
  B -- ciphertext + public metadata --> R -- ciphertext + public metadata --> A
```

Only the two endpoints hold session keys. The relay sees envelope metadata and
ciphertext; signatures let endpoints detect relay tampering/substitution.

## Session lifecycle

```mermaid
stateDiagram-v2
  [*] --> RelayOnly: TCP + signed relay login
  RelayOnly --> RelayOnly: receive automatic incoming request
  RelayOnly --> KeyKnown: fetch peer key (TOFU + fingerprint)
  KeyKnown --> RequestPending: initiator sends signed connreq
  RequestPending --> Approved: recipient Accept (signed connaccept)
  RequestPending --> Rejected: recipient Reject (connreject)
  Approved --> Handshaking: X25519 hello/reply
  Handshaking --> Secure: key confirmation (empty AES-GCM msg)
  Secure --> RelayOnly: either side sends authenticated sessionend
  Secure --> RelayOnly: relay/peer disconnection
  Rejected --> RelayOnly
```

## UI separation

`RelayController` owns the protocol state machine. The UI observes it and renders:

- **Secure Chat** — relay connection, peer request, approval popup, progressive
  handshake feed, conversation, inline inspector, End Session.
- **Security Lab** — self-contained experiments plus the Wireshark helper.
- **Settings** — identity, contacts, relay address, presentation.

The progressive handshake feed replays **recorded** `CryptoEvent`s at a chosen
pace. The protocol itself is never delayed; the composer unlocks only after the
session is authenticated *and* the visualization has finished or been skipped.

## Event architecture

`RelayController._emit(type, phase, summary, data, explain, ok)` records a
`CryptoEvent` at the exact point a protocol step really happens. Events carry only
public metadata (`fingerprint`, `public_key`, `eph_pub`, signatures, request id,
session id, seq, nonce, sizes). Private keys, shared secrets and session keys are
**never** placed in events; the UI masks them as `*****`.

## Security invariants

- A relay-provided key never silently replaces a pinned contact key.
- Approval is required for every session and is bound to a signed request id.
- Approval does not imply identity verification.
- Termination notices are signed and bound to the public session id; stale
  notices for other sessions are ignored.
- A message is accepted only if it decrypts under the current session keys and its
  authenticated sequence number is fresh.
