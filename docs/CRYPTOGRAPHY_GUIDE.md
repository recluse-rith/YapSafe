# Cryptography Guide

## Identity — Ed25519

Each user has one long-term Ed25519 key pair. The 32-byte private seed is the only
secret persisted (Flutter: app support dir; Go: file mode 0600). Public keys are
exchanged out of band; the **fingerprint** (SHA-256 of the public key, first 16 bytes,
hex) is compared in person to bind a name to a key.

## Relay login

The relay sends a random 32-byte challenge; the client signs
`"YapSafe-v1|login" || challenge || id`. This proves key ownership to the relay so a
name can't be hijacked while its owner is registered (TOFU pin).

## Ephemeral exchange — X25519

Every session generates fresh ephemeral X25519 key pairs. The shared secret
`X25519(my_priv, peer_pub)` is never transmitted. Ephemeral private keys are dropped
after key confirmation → **forward secrecy** (later identity-key theft can't decrypt
past sessions).

## Key derivation — HKDF-SHA256

```
okm = HKDF-SHA256(secret = shared, salt = eph_A || eph_B, info = "YapSafe session", len = 64)
key_A→B = okm[0:32]
key_B→A = okm[32:64]
```
Separate directional keys mean the two sides never encrypt under the same key.

## Encryption — AES-256-GCM

- 12-byte random nonce per message (CSPRNG).
- AAD binds `from`, `to`, and `seq` (big-endian lengths/seq), preventing metadata
  tampering and reordering.
- Output is ciphertext with an appended 16-byte authentication tag.
- Decryption fails closed if the tag doesn't verify.

### Nonce safety

Nonces are random per message under a given directional key. For a random 96-bit
nonce with a bounded number of messages per session, collision risk is negligible;
sessions are short-lived and keys are unique per session.

## Replay protection

- Application messages: monotonic `seq`; receiver rejects `seq <= last_seen` and only
  advances the counter after successful authentication.
- Handshake: `eph_A` is bound into the responder signature, so an old reply can't be
  replayed into a new session; key confirmation switches the responder only on a
  message that decrypts under the new keys.
- Approval: request ids + expiry + duplicate tracking + signatures.

## Encoding vs encryption

Base64/hex are **encoding** (reversible, no secret). Seeing base64 in a packet is not
proof of security by itself; what matters is that the bytes are AES-GCM ciphertext
under keys the observer lacks.

## Do not roll your own

Both clients use established libraries for Ed25519, X25519, AES-GCM; HKDF is composed
from the library HMAC. This is an educational prototype, not audited.
