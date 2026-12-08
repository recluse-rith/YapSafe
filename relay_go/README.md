# YapSafe

YapSafe is an end-to-end encrypted messenger for two people. They agree on keys with a signed X25519 handshake, encrypt messages with AES-256-GCM, and talk through a relay server that only ever sees ciphertext. The relay is treated as untrusted, and the attack modes below show what happens when it misbehaves.

It uses only the Go standard library and needs Go 1.20 or newer (for `crypto/ecdh`).

## Requirements and setup (Windows, macOS, Linux)

You only need the Go toolchain. There are no third-party modules, no `npm`/`pip` step, and nothing to compile ahead of time; `go run` builds and runs in one step.

1. Install Go 1.20 or newer from <https://go.dev/dl/> and make sure it is on your `PATH`:
   ```
   go version
   ```
   It must print `go1.20` or higher. If you see `command not found`, reopen your terminal after installing (or add Go's `bin` directory to `PATH`).
2. Get the project folder onto your machine and open a terminal **inside that folder** (the one containing `go.mod`). Every command below is run from there.
   - Windows: use PowerShell or `cmd`. The commands are identical.
   - macOS/Linux: any shell works.
3. Confirm everything works before setting up the relay:
   ```
   go build ./...
   go test ./crypto/ -v
   go run ./cmd/demo
   ```

Notes for a smooth run on any device:

- The first `go run` may take a few seconds while Go caches the build. Later runs are instant.
- If your firewall asks for permission when you start the relay, allow it (needed only for the two-machine setup).
- The relay defaults to TCP port **7001**. On older macOS, port 7000 is taken by the AirPlay Receiver, which is why 7001 is used. If 7001 is also busy, pick any free port with `-addr :<port>` on the server and `-server localhost:<port>` on the clients.
- Corporate/school machines: no outbound internet is required at runtime; the app only talks to `localhost` (or your chosen host/port).

## Quick check

```
go test ./crypto/ -v
go run ./cmd/demo
```

The tests cover the handshake, tampering, replay, wrong keys, impersonation and MITM. The demo runs everything in one terminal: it creates Alice and Bob, runs the handshake, sends two messages, prints what the relay would see, then tries seven attacks and shows each one being rejected. Use it when you want the whole story without setting up the relay.

## Live demo: relay and two clients

Open three terminals, all in this folder.

### 1. Start the relay

```
# Terminal 1
go run ./cmd/server
```

The relay prints every message it forwards. Keep this terminal visible during the demo: it shows that the relay only sees user IDs, public keys, signatures, sequence numbers, nonces and ciphertext, never the text people type.

### 2. Create Alice and Bob

Skip this step if `alice.key` and `bob.key` already exist and you have not changed them.

```
# Terminal 2
go run ./cmd/client init alice

# Terminal 3
go run ./cmd/client init bob
```

Each `init` prints a fingerprint and a public key. Then each person adds the other's public key:

```
go run ./cmd/client add -id alice bob <bob's public key>
go run ./cmd/client add -id bob alice <alice's public key>
```

`add` prints the contact's fingerprint. In a real setup Alice and Bob compare fingerprints in person, so they know the key belongs to the right person.

If you run `init` again for someone, they get a new key, and the other person must run `add` again. Otherwise every handshake fails with `handshake signature is invalid`.

### 3. Chat

```
# Terminal 2
go run ./cmd/client chat -id alice -peer bob

# Terminal 3
go run ./cmd/client chat -id bob -peer alice
```

Start them in any order. The handshake runs once both are connected, and both sides print `secure session with ...` and the other person's fingerprint. Type a line and press Enter to send it.

Alice starts the handshake because her ID comes first alphabetically. This stops both sides from starting at the same moment.

A person counts as online only while their `chat` command is running. If one side prints `relay: bob is offline, message dropped`, start the other client; the handshake is sent again automatically when they connect.

### Files the demo creates

- `<id>.key` is the private identity key. It is saved with mode 0600; never share it.
- `<id>-contacts.json` holds the public keys this person trusts. The client reads it when `chat` starts, so restart `chat` after running `add`.
- `relay-users.json` is the relay's record of which key each name logged in with. It refuses later logins under that name with a different key. Use `-users <file>` to pick another file.

To run on two machines, start the relay on machine A with `-addr :7001` (or any free port) and give each client on machines A and B `-server <A's IP or hostname>:7001`, for example:

```
# Machine A (the relay host)
go run ./cmd/server -addr :7001

# On both machines (use A's LAN IP, e.g. 192.168.1.20)
go run ./cmd/client chat -id alice -peer bob -server 192.168.1.20:7001
```

Both machines must be on the same network, and machine A's firewall must allow inbound TCP on that port.

## Capturing traffic with Wireshark (proves the relay only sees ciphertext)

This shows, at the packet level, that the plaintext you type never leaves the client in the clear.

1. Start the relay (`go run ./cmd/server`) and both `chat` clients as in the live demo, but do **not** create a session yet, or just restart them after capturing begins.
2. Begin capturing the relay traffic. On the same machine use the loopback interface; for the two-machine setup capture on the relay host's LAN interface.
   - Wireshark GUI: pick the interface (macOS: `lo0` for local, `en0` for LAN; Windows: "Adapter for loopback traffic" or "Ethernet/Wi-Fi"), then set the display filter `tcp.port == 7001`.
   - Terminal alternative (macOS/Linux): `sudo tcpdump -i lo0 -A tcp port 7001` (use `-i en0` for LAN).
3. In a client type a distinctive message such as `secret-canary-123` and send it.
4. Read the captured bytes. You will see the JSON envelope with **base64-encoded ciphertext, nonces, sequence numbers, public keys and signatures**, but the string `secret-canary-123` will not appear anywhere:
   ```
   {"from":"alice","to":"bob","seq":2,"nonce":"...","ciphertext":"..."}
   ```
   Searching the capture (Wireshark: Ctrl/Cmd+F, "Packet bytes", search `secret-canary-123`) finds nothing. The message text is only recoverable by the peer holding the session keys.
5. Wireshark still shows **metadata** the relay needs to route: who talks to whom (`from`/`to`), timestamps and message sizes. Name this in the report as the acknowledged limitation.

To capture the misbehaving relay, start it with `-attack tamper` or `-attack replay` first; the captured envelopes are identical in shape, which demonstrates the attack is invisible in the clear but still rejected by the receiver.

## Attack scenarios

For each attack, stop everything with Ctrl+C, start the relay in the mode shown, then start Alice and Bob again with the `chat` commands above.

### Tampering

```
go run ./cmd/server -attack tamper
```

The relay flips one bit in the ciphertext of every message. AES-GCM checks an authentication tag, so the changed message fails to decrypt:

```
!! REJECTED message seq 1: decryption failed: message was tampered with or used the wrong key
```

Bob rejects even seq 1, which is the empty confirmation Alice sends after the handshake, so Bob never gets a working session. If he types, he sees `no secure session yet`.

### Replay

```
go run ./cmd/server -attack replay
```

The relay delivers every message twice. Each message carries a sequence number, and the receiver rejects any number it has already seen. Every message appears once, followed by:

```
!! REJECTED message seq 2: replayed or out-of-order message (seq too old)
```

You also see a rejected seq 1 before anyone types. That is the replayed handshake confirmation.

### Man in the middle

```
go run ./cmd/server -attack mitm
```

The relay swaps the ephemeral key in the handshake for one of its own, hoping to read the traffic. Alice signed her original key, so the signature no longer matches and Bob refuses:

```
!! REJECTED handshake from "alice": handshake signature is invalid
```

Bob then tells Alice, who sees:

```
!! bob rejected the handshake: handshake signature is invalid (unverified notice from the relay)
```

### Impersonation

Use the normal relay (`go run ./cmd/server`). Make a fake Alice with her own key in a subfolder:

```
mkdir fake && cd fake
go run ../cmd/client init alice
cp ../alice-contacts.json .
go run ../cmd/client chat -id alice -peer bob
```

The relay has the real Alice's key on record, so it refuses the login:

```
relay: alice is registered with a different key
```

To show that Bob would catch her even if the relay let her in, restart the relay with a fresh users file so it has no record of Alice:

```
go run ./cmd/server -users demo.json
```

Start the fake Alice first, then the real Bob. Bob checks the handshake against the Alice key in his contacts, and the fake one does not match:

```
!! REJECTED handshake from "alice": handshake signature is invalid
```

### Unknown peer

Use the normal relay. Create Carol, who has never exchanged keys with Bob:

```
go run ./cmd/client init carol
go run ./cmd/client chat -id carol -peer bob
```

In another terminal:

```
go run ./cmd/client chat -id bob -peer carol
```

Both clients warn at startup that the other is not in their contacts. Bob starts the handshake, and Carol rejects it:

```
!! REJECTED handshake from "bob": peer is not a trusted contact: "bob"
```

Bob is told:

```
!! carol rejected the handshake: peer is not a trusted contact: "bob" (unverified notice from the relay)
```

Alice and Bob can still talk to each other as normal, because Carol is not in either of their contact files.

### About the "rejected the handshake" notice

The notice is not signed, so the relay could fake it or drop it. The client marks it as unverified and only prints it. It never changes or closes a session, so a fake notice cannot break a working chat.

## Troubleshooting

- `go: command not found` / `'go' is not recognized`: Go is not installed or not on `PATH`. Reinstall from <https://go.dev/dl/> and reopen the terminal.
- `go.mod requires go >= 1.20`: upgrade Go. `go version` must show 1.20 or newer.
- `bind: address already in use` when starting the relay: another program owns the port. On macOS this is often AirPlay on port 7000 (already avoided by the 7001 default). Start the relay on a free port, e.g. `go run ./cmd/server -addr :7001`, and pass the same port to clients with `-server localhost:7001`.
- `connection refused` from a client: the relay is not running, or `-server` points at the wrong host/port. Start the relay first.
- `relay: bob is offline, message dropped`: the other person's `chat` command is not running yet. Start it; the handshake retries automatically.
- `handshake signature is invalid` after re-running `init`: keys changed. Re-run `add` on both sides so each stores the other's current public key.
- `relay: alice is registered with a different key`: `relay-users.json` remembers the first key for that name (and the local files may be from a different machine). Delete `relay-users.json` before restarting the relay for a fresh demo, or use `-users <other-file>`.
- Two machines cannot connect: confirm they are on the same network, use the relay host's LAN IP (not `localhost`), and allow the port through the host firewall.
- To start fresh: delete the generated `*.key`, `*-contacts.json` and `relay-users.json`, then redo `init`/`add`.

## Files

- `crypto/identity.go`: Ed25519 identity keys, save and load, fingerprints, trusted contacts.
- `crypto/handshake.go`: the signed X25519 handshake and HKDF key derivation.
- `crypto/session.go`: AES-256-GCM `Encrypt` and `Decrypt`, with the sequence number replay check.
- `crypto/crypto_test.go`: tests for the handshake, tampering, replay, wrong key, impersonation and MITM.
- `cmd/demo/main.go`: the one-terminal demo.
- `cmd/server/main.go`: the relay, which sends one JSON envelope per line over TCP and has the `-attack` modes.
- `cmd/client/main.go`: the command-line client with `init`, `add` and `chat`.
- `PROTOCOL.md`: the protocol spec that the client and the crypto package both follow.

## Crypto API (for the client side)

```go
import ys "yapsafe/crypto"

me, _ := ys.GenerateIdentity("alice"); me.Save("alice.key")
fmt.Println(ys.Fingerprint(me.PublicKey()))  
me, _ = ys.LoadIdentity("alice.key")
contacts, _ := ys.LoadContacts("contacts.json")

// Alice (initiator)
in, hello, err := ys.StartHandshake(me, "bob")  
sess, err := in.Finish(contacts, reply)

// Bob (responder)
sess, reply, err := ys.Respond(me, contacts, hello)  // send reply to Alice


msg, err := sess.Encrypt([]byte("hi"))  
text, err := sess.Decrypt(msg)           
```

