# YapSafe — Limitations

**Audited commit:** `90f65547caa9b9b596c92f17ed74a60028f951cb` (+ uncommitted R-01…R-04 remediation, 2026-12-16)
This file records limitations that remain after the audit and follow-up remediation. It distinguishes **documented/design limitations** (accepted within the threat model) from **remaining implementation limitations**. Nothing here is unresolved Critical/High, and all four Low findings from the baseline audit (F-01…F-04) have been remediated in the working tree.

---

## 1. Threat-model limitations (explicitly out of scope)

These are stated in `docs/THREAT_MODEL.md` and are acceptable for the academic scope. They are **not** defects, but the report must not imply protection against them.

| Limitation | Consequence |
|---|---|
| Metadata privacy | The relay sees who talks to whom, when, message sizes and timing. |
| Denial of service / message dropping | A relay (or buggy network) can drop, delay or reorder packets; see also F-03 (remediated for `setattack` broadcast). |
| First-contact key substitution / name squatting | TOFU only; mitigated by out-of-band fingerprint verification (F-06). |
| Stolen unlocked device / compromised OS | Identity seeds and live session keys are readable by a process that can read memory. |
| Relay dropping the termination notice | A malicious relay can suppress `sessionend`; the local side still stops, but remote termination cannot be forced. |
| Group messaging, multi-device, double ratchet | Not implemented. |
| Third-party assurance | This is an independent academic audit, not a certification. |

---

## 2. Interoperability limitations

| Limitation | Detail | Finding |
|---|---|---|
| Go CLI has no approval/termination | The shipped CLI implements the base handshake only (`connreq`, `connaccept`, `connreject`, `sessionend` are not implemented). Flutter requires signed approval, so a Flutter↔Go authenticated session does **not** complete. Primitive and wire parity (HKDF, ASCII and non-ASCII AAD, AES-GCM) are verified. | F-05, SEC09-T4 |
| Desktop builds | Only macOS was exercised in this audit; Windows/Linux were not built here (the project documents them as supported). | — |

---

## 3. Cryptographic design limitations

| Limitation | Detail | Finding |
|---|---|---|
| Forward secrecy is architectural, not demonstrated | Session keys come from ephemeral X25519, and long-term identity keys are used only for signatures, so compromise of an identity key does not directly yield past session keys. However, memory erasure is not implemented, so "key destruction" cannot be experimentally proven. | SEC06-T3, SEC06-T4 |
| No secure key disposal / zeroization | Dart retains `keyAB`/`keyBA`; the `destroyed` flag is never set. Go sets the initiator ephemeral private key to `nil` but relies on GC and does not zeroize. | F-07 |
| Random 96-bit GCM nonces | Per-message random nonces; collision probability grows after ~2³² messages. Acceptable for the scale, but a counter construction is stronger. | F-08 |
| One message key per direction per session | No per-message ratchet, so there is no post-compromise security; a session-key compromise exposes the whole session (not past sessions). | THREAT_MODEL, S-01 |
| One-way key confirmation | The initiator marks the session secure after the responder's signed reply; the responder confirms when it decrypts the initiator's empty confirmation message. A malicious responder can cause a failed session only. | S-01 |

---

## 4. Protocol / implementation limitations (remaining)

| Limitation | Detail | Finding |
|---|---|---|
| Relay logs full envelopes | Ciphertext + metadata are logged; no plaintext. | F-09 |
| Unauthenticated `connreject` | A forged rejection can only abort/slow an attempt, not establish a session. | S-02 |
| Request-id replay set resets on reconnect | A signed `connreq` replayed within the ±120 s window after reconnect could re-prompt (requires user approval). | S-03 |
| Relay key directory is TOFU | First-contact peer keys are fetched from the relay; pinning only helps after out-of-band verification. | F-06, S-04 |
| Test stability | One transient 30 s timeout on the first full Flutter run; not reproducible in subsequent runs. | F-11 |
| Demo keys in Git history | Removed from the current tree in `c2d3218` but recoverable from history; treat as compromised. | F-10 |

*(Note: Baseline Low findings **F-01** [`0644` seed store], **F-02** [default-enabled `setattack`], **F-03** [`setattack` lock-across-I/O stall], and **F-04** [Dart UTF-16 AAD length prefix] were remediated in the working tree on 2026-12-16 and verified by regression tests; see `FINDINGS.md` and `REMEDIATION_PLAN.md`.)*

---

## 5. What this audit does **not** establish

- It does not prove the absence of all vulnerabilities; it verifies the stated properties with targeted tests and source review.
- Network observation via a recording proxy is **supporting evidence**, not absolute proof of confidentiality (e.g. it does not rule out covert side channels).
- It does not demonstrate memory-level key erasure or resistance to a compromised host.
- It does not cover Windows/Linux runtime behaviour (Windows `chmod` no-op in `_restrictMode` relies on OS per-user profile ACLs).
- It does not constitute a production security certification.
