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
- `RelayController.endSession` / `handleSessionEnd` — authenticated, session-bound
  bilateral termination.
- `RelayController._onKey` — pinned-key enforcement (never silently overwritten).
- `YSession.create` — derives the public session id with a separate HKDF label.
- `Laboratory` (`crypto/lab.dart`) — isolated lab experiments using real crypto.
- `relay_go/cmd/server` `getkey` — key directory. Demo attacks are the startup
  `-attack` flag or runtime `setattack` only when the relay is explicitly launched
  with `-allow-demo-attacks` (off by default); the app's Lab never uses them.

## Questions you should be able to answer

1. **Why is relay connectivity not a session?**
   Being connected to the relay only provides presence and a key directory. Each
   *session* needs explicit approval so a stale/impersonation attempt isn't silently
   accepted. Approval is signed and bound to a request id, so the relay can't forge
   or replay it. Approval is also separate from fingerprint verification.

1b. **How can one side end the conversation safely?**
   The ending side discards its keys immediately and sends a signed termination
   notice bound to the public session id. The peer verifies the signature and the
   session id before discarding its own session, so an old notice cannot end a newer
   session.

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

- Watch the progressive handshake feed in **Chats** (Slow/Normal/Fast/Skip).
- Click a message bubble for the inline inspector (seq/nonce/AAD/tag/ciphertext).
- Use **Security Center** timeline/filtering to show authentication failures,
  replay rejection, identity-key change warnings, rekeying and termination.
- Press **End session** on one side and watch both sides terminate.
- Run the isolated lab/security tests (`flutter test test/lab_test.dart`,
  `flutter test test/audit_v2_network_test.dart`) to show real tamper/replay/
  identity-substitution rejections.
- For optional external packet capture, see `docs/WIRESHARK_GUIDE.md`; it is not
  required for normal YapSafe operation.
