# Threat Model

## Assets

- Message plaintext.
- Identity private keys (Ed25519 seeds) and ephemeral private keys.
- Session encryption keys and X25519 shared secret.

## Adversaries considered

1. **Passive network observer** — can capture packets.
2. **Curious/malicious relay** — routes envelopes, may read/tamper/drop/reorder/replay,
   substitute keys, or forge control messages.
3. **Active MITM** — tries to substitute ephemeral keys in the handshake.
4. **Impersonator** — connects under another user's name.
5. **Local attacker after keys** — only relevant if the device is compromised.

## Defences

| Threat | Defence |
|---|---|
| Eavesdropping | AES-256-GCM under keys only endpoints hold |
| Tampering | GCM tag; from/to/seq bound in AAD |
| Replay | sequence numbers + `last_seen`; handshake `eph_A` binding; approval request ids |
| MITM | Ed25519 signatures over ephemeral keys, checked against trusted keys |
| Impersonation | signed relay login + key pinning; signatures against trusted contacts |
| Forged/replayed approval | Ed25519 signature over length-prefixed request id |
| Forged/replayed termination | Ed25519 signature + public session id bound to the current session |
| Silent identity replacement | pinned key is never overwritten; explicit fingerprint re-verification required |
| Cross-session termination replay | termination carries the session id; mismatched ids are ignored |
| Name hijack at relay | TOFU key pin per name; signed challenge |
| Key compromise later | ephemeral X25519 → forward secrecy |

## Trust assumptions

- Users verify fingerprints **out of band**; TOFU alone is not authentication.
- The device and its OS storage are trusted while unlocked.
- The relay key directory is not trusted for authenticity, only as a convenience.

## Explicitly NOT covered

- Metadata privacy (who/when/size).
- Denial of service / message dropping by the relay.
- First-contact key substitution by a malicious relay (mitigated only by fingerprint
  verification before chatting).
- Stolen unlocked device / compromised OS.
- Double-ratchet, post-compromise security, multi-device, group messaging.
- No third-party security audit; not production-grade.

## Known protocol caveats

- Approval `connreject` is informational; a dropped/forged reject is handled by
  timeout/verify flow rather than trust.
- There is a single message key per direction per session (no per-message ratchet).
- A malicious relay can drop the authenticated `sessionend` notice. The local
  endpoint stops immediately and a relay disconnect invalidates the session, but
  guaranteed remote termination cannot be enforced against a relay that silently
  drops packets. This is a stated limitation, not a hidden claim.
- The public session id is derived from the shared secret with a dedicated HKDF
  label. It is an identifier, not key material; it must never be treated as a
  secret or used as a key.
