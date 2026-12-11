# Student Defense Guide

Plain-language walkthrough of the important parts so you can explain and defend them.

## "Where is the encryption done?"

`lib/crypto/ys_crypto.dart` (Dart) and `relay_go/crypto/` (Go). The relay is in
`relay_go/cmd/server` and only routes JSON envelopes; it never has keys or plaintext.

## Key functions

- `YSession.encrypt/decrypt` (`ys_crypto.dart`) — AES-256-GCM, nonce, AAD, replay.
- `Initiator.start` / `finish`, `respond` — signed X25519 handshake + HKDF.
- `RelayController._requestConnection` / `_onConnReq` / `acceptRequest` /
  `_onConnAccept` — authenticated connection approval.
- `RelayController._emit` — records real protocol events for the UI.
- `relay_go/cmd/server` `getkey`/`setattack` — key directory + lab control.

## Questions you should be able to answer

1. **Why is a saved contact not enough to start a session?**
   Because identity is pinned, but each *session* still needs explicit approval so a
   stale/impersonation attempt isn't silently accepted. Approval is signed and bound
   to a request id, so the relay can't forge or replay it.

2. **How does the relay fail to read messages?**
   Only the endpoints derive the AES-256-GCM keys from the X25519 shared secret. The
   relay only forwards base64 ciphertext.

3. **What stops replay?**
   Sequence numbers bound in the AAD + `last_seen` check; handshake `eph_A` binding;
   approval request-id tracking and expiry.

4. **What stops MITM?**
   Ephemeral keys are Ed25519-signed and verified against the trusted/pinned key; a
   swapped ephemeral key invalidates the signature. Fingerprint verification defeats
   first-contact substitution.

5. **Where does forward secrecy come from?**
   Fresh ephemeral X25519 keys per session, discarded after confirmation.

6. **Why is Base64 not encryption?**
   It's reversible encoding. The confidentiality comes from AES-GCM, not the text form.

7. **What is NOT protected?**
   Metadata, DoS, stolen unlocked device, group/multi-device, post-compromise
   security. See docs/THREAT_MODEL.md.

## How to demonstrate quickly

- Open **Explorer** to show real handshake events and counters.
- Open **Inspector** on a message to show seq/nonce/AAD/tag/ciphertext.
- Use **Lab** → `tamper`/`replay` and show the client reject.
- Run `sudo tcpdump -i lo0 -A tcp port 7001` and show no plaintext.
