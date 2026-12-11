# Security Test Results

All commands below were run from this repository on macOS. The equivalent Linux
and Windows commands are documented in the README. Results reflect the actual runs
for this revision (branch `test` / `main`).

## Commands

```bash
cd ~/YapSafe
flutter analyze
flutter test
flutter build macos --debug

cd relay_go
go vet ./...
go test ./...
go test -race ./...
```

## Results

| Suite | Command | Result |
|---|---|---|
| Flutter analyzer | `flutter analyze` | **No issues found** |
| Flutter tests | `flutter test` | **29/29 passed** |
| macOS debug build | `flutter build macos --debug` | **Built** |
| Go vet | `go vet ./...` | **clean** |
| Go unit tests | `go test ./...` | **14/14 passed** (`yapsafe/crypto`) |
| Go race detector | `go test -race ./...` | **passed** |
| App launch smoke test | built `.app` started against a real relay | **stayed running**, no crash |

## Flutter test breakdown (29)

### `test/integration_test.dart` — 13 (real Go relay, no mocks)

The test builds and starts the Go relay itself. Each test creates fresh
identities and uses relay-only connections (no peer preselection).

1. **relay-only connection** — both clients connect; no session, no session id,
   `sendText` is a no-op, no messages are produced.
2. **presence** — Alice connects while Bob is offline: she sees `Unavailable` and
   the request waits (no exception/popup). When Bob connects, the pending request
   resumes automatically and both see each other as active; when Bob disconnects,
   Alice receives the offline update.
3. **offline request resumes for either side** — Bob (the alphabetically larger
   ID) requests Alice while she is offline; the request waits. When Alice connects,
   Bob's pending request is delivered automatically, Alice's popup appears and the
   session completes — even though Bob's key for Alice is still unverified (the
   verification warning is shown but does not block delivery).
4. **automatic request + approval + bidirectional chat** — Alice requests Bob by
   ID; Bob automatically receives the popup without selecting a peer; after
   approval the X25519 handshake completes and messages flow both ways. Both
   endpoints derive the **same session id**.
5. **rejection** — Bob rejects; no session is established on either side and both
   remain connected to the relay.
6. **Alice-initiated termination** — Bob receives and validates the authenticated
   notice, both sessions are invalidated, and packets/messages from the terminated
   session are rejected.
7. **Bob-initiated termination** — Alice's messaging is disabled after Bob ends the
   session; both remain connected.
8. **reconnection** — a new approval produces fresh ephemeral keys and a
   **different session id**; messages flow in the new session.
9. **stale termination notice** — a captured, correctly signed notice for session 1
   is replayed during session 2 and is ignored (a `STALE_TERMINATION_IGNORED` event
   is recorded); a correctly signed notice for session 2 still terminates it.
10. **public-key substitution** — a relay-supplied key that differs from the pinned
   contact key does not overwrite it; the identity-change state is raised, a new
   request is blocked until explicit verification, and only explicit verification
   replaces the key. A live authenticated session is not broken by the directory
   change.
11. **peer unavailable** — after the peer disconnects from the relay, sending is
    blocked locally (nothing is encrypted or added to the chat).
12. **packets from a terminated session** — an exact encrypted packet captured
   before termination is re-delivered after the session ends and is rejected
   (nothing decrypts, no chat message is added).
13. **repeated legitimate plaintext** — two `"Hello"` messages are accepted
    (different packets/sequence numbers); no replay rejection is recorded.

### `test/lab_test.dart` — 4 (real crypto, isolated)

- Tampering: authentic packet decrypts, bit-flipped packet is rejected by GCM.
- Replay: repeated plaintext accepted, duplicated encrypted packet rejected.
- Identity substitution: substituted ephemeral key and substituted identity key
  both rejected.
- Lab isolation: running all experiments leaves a separate controller's session,
  messages and events untouched.

### `test/ui_test.dart` — 6

- Sidebar contains exactly `Secure Chat`, `Security Lab`, `Settings`; the removed
  standalone screens do not exist.
- Switching to another section and back does **not** replay the completed
  handshake (sections stay alive; no duplicate connection log).
- Messaging composer is absent before an authenticated session.
- Handshake visualization reveals real events progressively; Skip reveals the rest.
- After the session, the composer exists and clicking a bubble opens the inline
  inspector (AAD, pipeline, perspectives) which closes without leaving chat.
- Security Lab exposes three self-contained experiments and the Wireshark section;
  running the replay experiment displays `ATTACK REJECTED` with the real result.

### `test/responsive_test.dart` — 5

The full three-section UI is pumped at **800×600, 1024×768, 1280×800, 1440×900
and 1920×1080**; every section is opened and the test fails on any layout
exception or RenderFlex overflow.

### `test/widget_test.dart` — 1

The app boots and renders a `MaterialApp` past the splash.

## Go tests (14)

Cover handshake both ways, ciphertext hiding plaintext, tampered ciphertext/header,
replay, wrong key, reflection, impersonation, unknown peer, swapped ephemeral key
(MITM), reply from an old session, identity/contact persistence, RFC 5869 HKDF
vectors and relay login proof.

## Manual verification performed

- Built the macOS debug app and launched it against a real Go relay; the process
  stayed running with no startup errors (GUI interaction itself was not scripted).
- The real Alice↔Bob flow (relay-only connect → request → automatic popup →
  approval → progressive handshake → bidirectional messages → termination) is
  covered end-to-end by the integration suite using actual sockets, not mocks.

## Not automated here

- Windows/Linux desktop builds (no toolchain in this environment).
- Scripted GUI clicking across two real windows. The protocol path they exercise is
  covered by the integration tests above; the rendered UI is covered by the widget
  and responsive tests.
