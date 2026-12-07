# YapSafe Protocol v1

Two users, Alice (initiator) and Bob (responder), talk through an untrusted relay server.
`||` means byte concatenation. All public keys are 32 bytes.

## 1. Identity (one time)

- Each user generates a long-term **Ed25519** key pair and keeps the private key in a file (mode 0600).
- Users exchange public keys out of band and compare **fingerprints** (first 16 bytes of SHA-256 of the public key, in hex) in person.
- Each user stores trusted keys in a contacts file: `{"user_id": "<base64 public key>"}`.

## 1b. Relay login

The relay sends `{type: challenge, body: 32 random bytes}`. The client answers
`{type: login, from: <id>, body: {public_key, signature}}` with
`signature = Ed25519.Sign(identity_key, "YapSafe-v1|login" || challenge || id)`.
The relay remembers the first key used with each name (trust on first use, saved in `relay-users.json`)
and rejects later logins under that name with a different key, so nobody can take over someone else's messages.
This only protects routing. Message security never depends on the relay.

## 2. Handshake (every session)

1. Alice makes an ephemeral **X25519** key pair (`eph_A`) and sends
   `{from: alice, to: bob, eph_pub: eph_A, signature: sig_A}` where
   `sig_A = Ed25519.Sign(alice_key, "YapSafe-v1|init" || eph_A || "bob")`.
2. Bob looks up `alice` in his contacts. Unknown user, or a signature that does not verify against the **trusted** key: reject.
3. Bob makes `eph_B` and replies `{from: bob, to: alice, eph_pub: eph_B, signature: sig_B}` where
   `sig_B = Ed25519.Sign(bob_key, "YapSafe-v1|resp" || eph_B || "alice" || eph_A)`.
   Including `eph_A` binds the reply to this session, so an old reply cannot be replayed. Alice verifies it the same way.
4. Both compute `shared = X25519(my_eph_priv, their_eph_pub)`.
5. `HKDF-SHA256(secret = shared, salt = eph_A || eph_B, info = "YapSafe session")` gives 64 bytes:
   bytes 0..31 are `key_A→B`, bytes 32..63 are `key_B→A`. One key per direction means the two sides never encrypt under the same key.
6. **Key confirmation:** right after verifying the reply, Alice sends an encrypted message with an empty plaintext (seq 1). Bob keeps using his current session until a message decrypts under the new keys, and only then switches. A replayed old `hello` gets a reply but never a valid confirmation, so it cannot replace a working session. Empty messages are not shown to the user.
7. Both drop their ephemeral private keys. Later theft of the identity keys cannot decrypt past sessions (**forward secrecy**).

When a client rejects a `hello` or `reply`, it sends the peer `{type: reject, to: <peer>, text: <reason>}` so the other side knows the handshake failed. It is not signed (the relay can forge or drop it), so clients only display it and never change session state because of it.

The `|init` and `|resp` labels add role separation to the `"YapSafe-v1"` prefix, so a signature made for one step can never be accepted at the other.

## 3. Sending

- `seq` starts at 1 and goes up by 1 per message sent, per session.
- `nonce` = 12 random bytes.
- `AAD = len(from) || from || len(to) || to || seq` (lengths are 2-byte big-endian, seq is 8-byte big-endian).
- `ciphertext = AES-256-GCM.Seal(key_dir, nonce, plaintext, AAD)` (the 16-byte tag is appended).
- Wire format: `{from, to, seq, nonce, ciphertext}` (JSON, byte fields base64).

## 4. Receiving

1. `from`/`to` must match the session's peer and me, otherwise reject.
2. If `seq <= last_seq_seen`: reject as a **replay**.
3. GCM Open with the same AAD. If it fails: reject (tampered, or wrong key).
4. Only now set `last_seq_seen = seq` and show the message. Updating after step 3 means a forged message cannot push the counter forward and block real ones.

## 5. Threats covered

| Threat | Defence |
|---|---|
| Interception | AES-256-GCM with keys only the two clients know |
| Tampering | GCM tag; `from`, `to`, `seq` are in the AAD |
| Impersonation / MITM | Ed25519 signatures on ephemeral keys, checked against trusted keys |
| Name hijacking at the relay | Signed login challenge; relay pins the first key per name |
| Replay | `seq` in AAD + `seq <= last_seen` check; `eph_A` in `sig_B` for handshakes; key confirmation before the responder switches sessions |
| Key compromise later | Ephemeral X25519 keys give forward secrecy |

**The server sees** user IDs, ephemeral public keys, signatures, seq numbers, nonces and ciphertext. It cannot read or undetectably change messages.

**Not covered** (worth naming in the report): metadata (who talks to whom, when, message sizes), denial of service by the server dropping messages, a stolen device with its identity file, and someone claiming a name at the relay before its real owner first logs in.
