# Architecture

## Components

- **Flutter client (`lib/`)** — UI + Dart crypto + protocol state machine.
  - `crypto/ys_crypto.dart`: Ed25519 identity, signed X25519 handshake, HKDF-SHA256,
    AES-256-GCM session with replay check. Byte-compatible with the Go package.
  - `relay/relay_controller.dart`: TCP socket, relay login, TOFU key fetch,
    fingerprint verification, **connection approval**, handshake, messaging, and a
    structured `CryptoEvent` stream.
  - `main.dart`: 5-area UI (Chat, Connection Explorer, Message Inspector, Security
    Lab, Learn) driven entirely by real events/state.
- **Go relay (`relay_go/cmd/server`)** — untrusted message router plus a key
  directory (`getkey`) and a lab control (`setattack`). Never sees plaintext.
- **Go CLI client (`relay_go/cmd/client`)** — reference implementation of the
  same protocol; used for interoperability.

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
  [*] --> Connected: TCP + signed relay login
  Connected --> KeyKnown: fetch/verify peer key (TOFU + fingerprint)
  KeyKnown --> RequestPending: initiator sends signed connreq
  RequestPending --> Approved: recipient Accept (signed connaccept)
  RequestPending --> Rejected: recipient Reject (connreject)
  Approved --> Handshaking: X25519 hello/reply
  Handshaking --> Secure: key confirmation (empty AES-GCM msg)
  Secure --> Connected: disconnect invalidates keys
  Rejected --> Connected
```

## Event architecture

`RelayController._emit(type, phase, summary, data, explain, ok)` records a
`CryptoEvent` at the exact point a protocol step really happens. The UI consumes
these events for the Connection Explorer and Security dashboard. Events carry only
public metadata (`fingerprint`, `eph_pub`, `seq`, `nonce`, sizes, request ids).
Private keys, shared secrets and session keys are **never** placed in events.

## Separation of concerns

Crypto is pure and testable (`ys_crypto.dart`), networking/state is in the
controller, and presentation is in `main.dart`. The relay has no access to plaintext.
