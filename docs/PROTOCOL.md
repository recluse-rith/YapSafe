# YapSafe Protocol

Transport: TCP, one JSON object per line (NDJSON). Byte fields are base64.
`||` denotes concatenation. `LP(x)` denotes length-prefixed encoding:
`be16(len(x)) || x`. Variable-length fields in signed messages are always
length-prefixed so the signed bytes are unambiguous.

Public keys are 32 bytes; Ed25519 signatures 64 bytes.

## Envelope

```json
{"type": "...", "from": "<id>", "to": "<id>", "body": <object|string>, "text": "..."}
```

The relay forwards any envelope addressed with `to` (including `connreq`,
`connaccept`, `connreject`, `hello`, `reply`, `msg` and `sessionend`). It handles
`getkey` and `setattack` itself.

## 1. Identity

One long-term Ed25519 key pair per user. Fingerprint = first 16 bytes of
SHA-256(public key), hex. Contacts store `{peer_id: public_key}`; a verified set
records which fingerprints the user confirmed out of band. A relay-provided key
that differs from a pinned contact key is **never** applied automatically.

## 2. Relay login

Relay sends `{type:"challenge", body:<base64 32 random bytes>}`.
Client replies `{type:"login", from:<id>, body:{public_key, signature}}` where
`signature = Ed25519.Sign(idKey, "YapSafe-v1|login" || challenge || id)`.
The relay pins the first key per name (TOFU, `relay-users.json`) and rejects
later logins under that name with a different key.

## 3. Key directory

Client → relay: `{type:"getkey", text:"<peer>"}`.
Relay → client: `{type:"key", from:"<peer>", body:<base64 public key>}` (or `error`).

Client behaviour:

- unknown peer → store the key as first-contact (TOFU) and require an explicit
  fingerprint verification before the initiator requests a session;
- known peer with the **same** key → continue;
- known peer with a **different** key → reject the update, abort any pending
  attempt for that peer, show an identity-change warning, and only replace the
  key after the user explicitly verifies the new fingerprint.

## 4. Authenticated connection approval (per session)

A saved contact does **not** authorize a session.

Initiator → responder:

```json
{"type":"connreq","to":"bob","body":{
  "request_id":"<hex 16 bytes>",
  "ts":<unix millis>,
  "signature":"<base64>"
}}
```
`signature = Ed25519.Sign(idKey,
  "YapSafe-v1|connreq" || LP(rid) || LP(from) || LP(to) || ts_be8)`.

The responder verifies the signature against the pinned key, checks expiry
(±120 s) and duplicate request ids, and shows the popup. If the requester's key is
unknown, the responder fetches it first and then re-processes the request. The
responder automatically adopts the requester as the current peer — no manual peer
selection is needed.

Responder → initiator on accept:

```json
{"type":"connaccept","to":"alice","body":{
  "request_id":"<same>",
  "signature":"<base64>"
}}
```
`signature = Ed25519.Sign(idKey,
  "YapSafe-v1|connaccept" || LP(rid) || LP(responder) || LP(requester))`.

On reject: `{"type":"connreject","to":"alice","text":"<reason>"}`.
The initiator verifies the accept signature and that `request_id` matches its
pending request before starting the handshake.

Concurrency rules: a request during an active session is rejected with
`busy: active session`; a second pending request is rejected with
`busy: pending request`; when both sides request simultaneously, the
alphabetically smaller identity drives the handshake and the other side cancels
its own pending request.

Approval ≠ verification. Accepting a request does not add the peer to the verified
set.

## 5. Handshake (only after approval)

1. Alice: ephemeral X25519 pair `eph_A`;
   `sig_A = Ed25519.Sign(idKey, "YapSafe-v1|init" || eph_A || "bob")`,
   sends `hello {from,to,eph_pub,signature}`.
2. Bob verifies against the pinned key, creates `eph_B`,
   `sig_B = Ed25519.Sign(idKey, "YapSafe-v1|resp" || eph_B || "alice" || eph_A)`.
3. `shared = X25519(eph_priv, peer_eph_pub)`.
4. `salt = eph_A || eph_B`.
   `HKDF-SHA256(secret=shared, salt, info="YapSafe session")` → 64 bytes:
   `key_A→B = okm[0:32]`, `key_B→A = okm[32:64]`.
5. **Session identifier** (public):
   `session_id = hex(HKDF-SHA256(secret=shared, salt, info="YapSafe session id", 16))`.
   A dedicated HKDF output, domain-separated from the encryption keys; it exposes
   no key bytes. Both endpoints derive the same value.
6. Key confirmation: initiator sends an encrypted **empty** message (seq 1). The
   responder switches to the new session only after it decrypts.
7. Ephemeral private keys are dropped (forward secrecy).

Labels `|login`, `|init`, `|resp`, `|connreq`, `|connaccept`, `|sessionend`
provide domain separation.

## 6. Messages

- `seq` starts at 1, +1 per message per session.
- `nonce` = 12 random bytes (CSPRNG).
- `AAD = be16(len(from))||from||be16(len(to))||to||be64(seq)`.
- `ciphertext = AES-256-GCM.Seal(key_dir, nonce, plaintext, AAD)` (16-byte tag appended).
- Wire: `{type:"msg", body:{from,to,seq,nonce,ciphertext}}`.

Receive: check from/to; reject `seq <= last_seq` (replay); GCM Open; only then
update `last_seq`. A packet from a terminated session is rejected because the
session keys and state are gone.

## 7. Session termination

Either endpoint may terminate. The terminating side:

1. invalidates the local session immediately (keys discarded),
2. sends:

```json
{"type":"sessionend","to":"bob","body":{
  "session_id":"<hex 16 bytes>",
  "signature":"<base64>"
}}
```

`signature = Ed25519.Sign(idKey,
  "YapSafe-v1|sessionend" || LP(session_id_bytes) || LP(from) || LP(to))`.

The receiver:

1. requires a live session with that exact peer,
2. requires the notice's `session_id` to equal the **current** session id
   (a notice for an old or unknown session is ignored),
3. ignores duplicates (the session id is recorded as terminated),
4. verifies the Ed25519 signature against the pinned peer key,
5. discards the session keys and disables messaging.

Both users remain connected to the relay. A new conversation requires a new
approval and fresh ephemeral keys.

Known limitation: the relay can drop the notice; the local side still terminates
and a relay disconnect invalidates the session, but guaranteed remote termination
cannot be enforced against a malicious relay.

## 8. Lab control (relay)

`{type:"setattack", text:"tamper|replay|mitm|"}` changes the relay's demo attack
mode **only when the relay is started with `-allow-demo-attacks`** (disabled by
default so a logged-in user cannot tamper with other sessions). The startup
`-attack tamper|replay|mitm` flag remains available for controlled CLI demos.
The YapSafe desktop client does **not** use `setattack`: the Security Lab runs
self-contained local experiments with the real crypto code and never touches a
live conversation.

## YapSafe V2 additions

- **Automatic session activation**: after `hello`/`reply`, each endpoint verifies
  the peer's Ed25519 handshake signature, computes the X25519 shared secret, and
  derives the directional AES-256-GCM keys plus the public session id with
  domain-separated HKDF-SHA256. The initiator sends an encrypted empty
  key-confirmation message; the responder verifies it under the new keys. Both
  endpoints then mark the session secure automatically. There is no human SAS
  code exchange and no `sas_confirm`/`sas_reject` wire type.
- **Optional fingerprint verification**: persistent contact keys remain
  trust-on-first-use. Users may independently compare the contact fingerprint and
  mark it verified; this is optional and separate from session establishment.
  The Security Center timeline distinguishes an encrypted session from
  independently verified identity. Unexpected pinned-key changes stay blocked
  until explicitly acknowledged.
- **Manual rekey**: `rekey_req` carries `{session_id, request_id, signature}`
  where the signature covers
  `LP("YapSafe-v2|rekey_req") || LP(sid) || LP(request_id) || LP(from) || LP(to)`.
  It is bound to the active session, single-use per request id, and followed by a
  fresh `hello`/`reply` handshake plus automatic key confirmation. On activation
  the old session keys are destroyed and its session id is retired.
- **Inner encrypted payloads**: `YSession` plaintext may be UTF-8 text or a JSON
  object with `kind`:
  - `file_meta`: `{kind, transfer_id, name, size, sha256, chunks}`;
  - `file_chunk`: `{kind, transfer_id, index, total, data}` (256 KiB raw chunks,
    5 MiB max total, allowlisted extensions);
  - `disappearing_text`: `{kind, msg_id, ttl_sec: 10, text}`;
  - `disappearing_reveal`: `{kind, msg_id, session_id}`.
  All are carried inside ordinary `msg` AEAD envelopes; the relay schema is
  unchanged. File names and metadata are encrypted; recipients verify chunk
  order/length/SHA-256 and must explicitly save files (never auto-open).
