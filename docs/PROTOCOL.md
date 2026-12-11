# YapSafe Protocol (v1 + approval extension)

Transport: TCP, one JSON object per line (NDJSON). Byte fields are base64.
`||` denotes concatenation. All public keys are 32 bytes; signatures 64 bytes.

## Envelope

```json
{"type": "...", "from": "<id>", "to": "<id>", "body": <object|string>, "text": "..."}
```

The relay forwards any envelope addressed via `to`. It handles `getkey` and
`setattack` itself (never forwarded).

## 1. Identity

Long-term Ed25519 key pair per user. Fingerprint = first 16 bytes of
SHA-256(public key), hex. Contacts store `{peer_id: public_key}`; a verified set
records which fingerprints the user confirmed out of band.

## 2. Relay login

Relay sends `{type:"challenge", body:<base64 32 random bytes>}`.
Client replies `{type:"login", from:<id>, body:{public_key, signature}}` where
`signature = Ed25519.Sign(idKey, "YapSafe-v1|login" || challenge || id)`.
Relay pins the first key per name (TOFU, `relay-users.json`) and rejects later
logins under that name with a different key.

## 3. Key directory

Client → relay: `{type:"getkey", text:"<peer>"}`.
Relay → client: `{type:"key", from:"<peer>", body:<base64 public key>}` (or `error`).
The client fetches an unknown peer key, then requires the user to verify the
fingerprint before proceeding.

## 4. Authenticated connection approval (per session)

A saved contact does **not** authorize a session. The initiator sends:

```json
{"type":"connreq","to":"bob","body":{
  "request_id":"<hex 16 bytes>",
  "ts":"<unix millis>",
  "signature":"<base64>"
}}
```
`signature = Ed25519.Sign(idKey, "YapSafe-v1|connreq" || rid || from || to || ts_be8)`.

Responder verifies the signature against the trusted contact key, checks expiry
(±120s) and duplicate `request_id`, then shows an approval popup. On accept:

```json
{"type":"connaccept","to":"alice","body":{
  "request_id":"<same>",
  "signature":"<base64>"
}}
```
`signature = Ed25519.Sign(idKey, "YapSafe-v1|connaccept" || rid || responder || requester)`.

On reject: `{"type":"connreject","to":"alice","text":"<reason>"}`.
The initiator verifies the accept signature and that `request_id` matches its
pending request before starting the handshake. The relay cannot forge or replay
an approval (signature + bound id).

## 5. Handshake (only after approval)

1. Alice: ephemeral X25519 pair `eph_A`;
   `sig_A = Ed25519.Sign(idKey, "YapSafe-v1|init" || eph_A || "bob")`,
   sends `hello {from,to,eph_pub,signature}`.
2. Bob verifies against trusted key, creates `eph_B`,
   `sig_B = Ed25519.Sign(idKey, "YapSafe-v1|resp" || eph_B || "alice" || eph_A)`.
3. `shared = X25519(eph_priv, peer_eph_pub)`.
4. `HKDF-SHA256(secret=shared, salt=eph_A||eph_B, info="YapSafe session")` → 64 bytes:
   `key_A→B = okm[0:32]`, `key_B→A = okm[32:64]`.
5. Key confirmation: initiator sends an encrypted **empty** message (seq 1). The
   responder switches to the new session only after it decrypts.
6. Ephemeral private keys are dropped (forward secrecy).

Labels `|init`/`|resp`/`|connreq`/`|connaccept`/`|login` give domain separation.

## 6. Messages

- `seq` starts at 1, +1 per message per session.
- `nonce` = 12 random bytes (CSPRNG).
- `AAD = be16(len(from))||from||be16(len(to))||to||be64(seq)`.
- `ciphertext = AES-256-GCM.Seal(key_dir, nonce, plaintext, AAD)` (16-byte tag appended).
- Wire: `{type:"msg", body:{from,to,seq,nonce,ciphertext}}`.

Receive: check from/to; reject `seq <= last_seq` (replay); GCM Open; only then
update `last_seq`.

## 7. Lab control

`{type:"setattack", text:"tamper|replay|mitm|"}` — relay changes attack mode and
broadcasts `{type:"attackstatus", text:<mode>}`. Only meaningful for the local lab.
