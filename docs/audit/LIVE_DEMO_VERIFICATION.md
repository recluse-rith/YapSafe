# YapSafe V2 — Live Demo Verification Report

Date of verification: 17 December 2026 (macOS host local date; Kali artifact
directory names use the VM's local clock, `20261216-...`).

## Environment and isolation

- Repository: `/Users/rith/YapSafe` (on macOS host).
- Parallels VM: `Kali-Linux`, running. SSH alias from Mac: `kali`.
- Mac host-only lab address: `10.211.55.2`; Kali addresses: `10.211.55.4` and
  `10.33.211.66` (both on `eth0`). Runner uses `10.211.55.4`.
- Kali tools: TShark 4.6.6, `socat`, `python3`; `dumpcap` has
  `cap_net_admin,cap_net_raw=eip`; non-root TShark capture on `eth0` verified.
- Dedicated Kali→Mac demo SSH key tested (`MAC_REVERSE_SSH_OK`); private key
  material is not recorded here.
- Isolated demo port: relay bound only to `10.211.55.2:17001`; Kali socat
  bound only to `10.211.55.4:17001`; normal Mac loopback port `7001` is
  separate and was not changed.
- Demo relay command line observed:
  `/Users/rith/YapSafe/build/yapsafe-relay -addr 10.211.55.2:17001 -users /Users/rith/YapSafe/build/demo-artifacts/relay-users.json`
  — no `-attack` and no `-allow-demo-attacks`. Relay log records
  `attack mode: ""`.
- Demo identities are generated in temporary directories; normal app data was
  not overwritten. Read-only check after verification showed
  `normal_identities: ['alice', 'bob']` and existing
  `contacts_alice.json`, `contacts_bob.json`, `verified_alice.json`,
  `verified_bob.json` unchanged/present.

## Final scenario runs (three passes each)

Final runner code was executed sequentially from the Kali menu. Each run has a
separate Kali artifact directory. Logs are also stored on the Mac under
`build/demo-artifacts/`.

### Scenario 1 — Packet interception / confidentiality

Final binding update log: `build/demo-artifacts/final-s1-bound.log`.
Three of three runs passed.

| Artifact directory (Kali) | Marker | Packets captured | Pcap bytes | Encrypted `type:msg` envelopes (with ciphertext) | Marker in raw capture | Marker in decoded TCP payload | Bob received marker | Result |
| --- | --- | ---: | ---: | ---: | --- | --- | --- | --- |
| `20261216-205350-41a8` | `YAP-DEMO-CONF-3c60f239ba35cb83` | 113 | 20192 | 8 (8) | False | False | True | PASS |
| `20261216-205356-4dbc` | `YAP-DEMO-CONF-848c9c0b0312cc44` | 113 | 20184 | 8 (8) | False | False | True | PASS |
| `20261216-205402-fdd5` | `YAP-DEMO-CONF-46b84d3e144d03f5` | 114 | 20284 | 8 (8) | False | False | True | PASS |

Each run also reported `session_established=true`, `alice_secure=true`,
`bob_secure=true`, and `RESULT: PASS`. The Mac harness itself reported
`marker_received=true` from Bob's controller, while TShark's raw capture and
decoded TCP payload contained no marker.

### Scenario 2 — Controlled ciphertext tampering

Final log: `build/demo-artifacts/final-verification-all.log`.
Three of three runs passed. This is a **controlled injection**: the Mac
in-process proxy flips one ciphertext bit; it is not claimed to be a Kali
in-flight attacker.

| Artifact directory (Kali) | Tampered ciphertext prefix (first 24 chars) | Auth failures | Warning event | Subsequent legitimate message | Result |
| --- | --- | --- | --- | --- | --- |
| `20261216-205245-bbb2` | `Evnm8Ga11uNiH6ydvzTLx7Mt` | 0 → 1 | `AUTHENTICATION_FAILED` (`Rejected message seq 3 (bad tag / tampered)`, phase Messaging) | received | PASS |
| `20261216-205249-6aa4` | `8zJBw0C1WIZkZDQQc8d301XI` | 0 → 1 | same | received | PASS |
| `20261216-205252-a2b5` | `x5G03OdMWYo4RUEBl5wLxXw4` | 0 → 1 | same | received | PASS |

All runs: first legitimate message received (`legit1_received=true`), tampered
plaintext not delivered (`tampered_delivered_as_plaintext=false`), and
`legit2_received_after_warning=true`.

### Scenario 3 — Controlled trusted-identity impersonation

Final log: `build/demo-artifacts/final-verification-all.log`.
Three of three final runs passed. This is a **controlled injection**: the test
harness supplies a different generated key for the previously pinned peer ID
through `handleKeyMessage`; it is not claimed that the relay was actually
compromised.

| Artifact directory (Kali) | Expected pinned fingerprint | Presented fingerprint | Detected change | Pinned key preserved | Authorized | Blocked | Result |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `20261216-205256-07b9` | `9ac7 578f 3ffb d372 9d7b 2537 5d67 e89e` | `939c 082f 1d7f b697 fefc ddea e5fd 457f` | True | True | False | True | PASS |
| `20261216-205300-4306` | `06fc 1a8c cf27 d997 a547 49b5 aa8a 99b8` | `96ed 3269 4d8f 8488 89f9 cc1b 2caa 778a` | True | True | False | True | PASS |
| `20261216-205303-84b7` | `5de7 ee5b 10d8 66db 5dbe 652b 2464 1f8f` | `8c1b 3a22 001b b09a 0ecf 74f8 3f3c 6048` | True | True | False | True | PASS |

All runs reported `trust_state=changed`, `warning_event=IDENTITY_KEY_CHANGED`,
`identity_change_detected=true`, `pinned_key_preserved=true`,
`connection_authorized=false`, and `blocked=true` with reason that the identity
key for the peer changed and must be verified first.

## Normal localhost:7001 compatibility verification

While the demo relay remained bound to `10.211.55.2:17001` with
`attack mode: ""`, a separate relay was started on `127.0.0.1:7001` using a
temporary users file. The real Flutter harness ran Scenario 1 directly against
`127.0.0.1:7001` with marker `YAP-NORMAL-LOCALHOST-7001-CHECK`; it reported
`marker_received=true`, `session_established=true`, `alice_secure=true`,
`bob_secure=true`, `result=PASS`. The relay log recorded
`relay listening on 127.0.0.1:7001 (attack mode: "")`. The temporary relay was
then stopped. Evidence: `build/demo-artifacts/normal-localhost-7001-check.log`.

## Additional checks

- `flutter analyze`: **No issues found**.
- `flutter test`: **61 tests passed**.
- `cd relay_go && go test ./...`: `yapsafe/cmd/server` and `yapsafe/crypto`
  passed; CLI packages have no test files.
- Demo relay build (`go build -o build/yapsafe-relay ./cmd/server`) succeeded.

## Issues encountered and resolved during preparation

1. Initial Scenario 1 capture-only check failed to parse encrypted envelopes
   because the `tshark -z follow` call needed an explicit stream index and
   traffic was initially routed directly to the Mac relay instead of via Kali.
   Fixed by routing test clients to `10.211.55.4:17001`, enumerating TCP
   streams, following each raw stream, and binding socat only to
   `10.211.55.4:17001`. Final three runs pass.
2. Two Scenario 3 test invocations were accidentally started in parallel and
   one failed with a Flutter shared-build `NativeAssetsManifest.json` race.
   Added a serializing lock in `scripts/demo/demo_agent.sh`; subsequent
   sequential final runs passed 3/3. The runner menu is sequential.
3. The demo port was moved from 7001 to 17001 so the normal relay's default
   `:7001` binding cannot conflict with the demo. Normal `localhost:7001`
   compatibility was then verified while the demo relay was running.

## Limitations

- The demo exercises the real Flutter controller/relay protocol engine from a
  terminal harness rather than clicking through the GUI; app-view expectations
  are documented in the guide but the four-minute run itself uses the terminal
  menu.
- Scenarios 2 and 3 deliberately use controlled test injections so they are
  deterministic and safe; only Scenario 1 claims direct observation of actual
  isolated-lab wire traffic through the Kali proxy.
- Artifacts are local to the lab and may contain encrypted traffic and public
  handshake metadata; they contain no private keys or session secrets.
