# YapSafe V2 — Live Security Demonstration Guide

A four-minute, isolated-lab demonstration of packet confidentiality, ciphertext
tamper rejection, and trusted-identity impersonation detection. This is an
optional external security demonstration, not normal YapSafe operation. The
presenter runs a terminal menu on an external observer VM (for example Kali in
Parallels) while Alice, Bob and the Go relay run on the relay/controller host.

## Isolated lab architecture

```
 Relay/controller host (`<mac-lab-ip>`)          External observer VM (`<kali-ip>`)
 ──────────────────────────────────────          ─────────────────────────────────
 Alice/Bob RelayController test harness
        │
        │ TCP <kali-ip>:<demo-port>
        ▼
                                          socat listener on <kali-ip>:<demo-port>
                                                    │ TShark captures <iface> port <demo-port>
                                                    │ forwards to <mac-lab-ip>:<demo-port>
                                                    ▼
 Go demo relay bound to <mac-lab-ip>:<demo-port>  ◄───────┘
 (attack mode disabled; isolated lab network)
```

- Demo relay default: **`10.211.55.2:17001`** (override with
  `YAPSAFE_DEMO_RELAY_ADDR`). Normal `localhost:7001` operation is untouched and
  can run at the same time.
- Observer proxy default: **`10.211.55.4:17001`** (override with
  `YAPSAFE_DEMO_KALI_IP` / `YAPSAFE_DEMO_RELAY`).
- TShark captures the external VM interface defaulting to **`eth0`** (override
  with `YAPSAFE_DEMO_IFACE`) for TCP port **17001** by default.
- No public internet relay, port forwarding, credentials, private keys, seeds
  or session keys are printed or stored in the guide/logs.

## Demo-only configuration

These variables only affect the optional demo scripts; normal YapSafe ignores
them and continues to default to `localhost:7001` with its normal data store.

| Variable | Purpose | Default |
| --- | --- | --- |
| `YAPSAFE_DEMO_RELAY_ADDR` | Relay-host demo bind address | `10.211.55.2:17001` |
| `YAPSAFE_DEMO_KALI_HOST` | SSH alias/host for observer VM | `kali` |
| `YAPSAFE_DEMO_KALI_IP` | Observer VM address | `10.211.55.4` |
| `YAPSAFE_DEMO_IFACE` | Capture interface on observer VM | `eth0` |
| `YAPSAFE_DEMO_VM` | Parallels VM name (if `prlctl` is present) | `Kali-Linux` |
| `YAPSAFE_DEMO_MAC_USER` | SSH user for the relay/controller host | current local user |
| `YAPSAFE_DEMO_RELAY` | Proxy address used by isolated GUI launchers | `10.211.55.4:17001` |
| `YAPSAFE_DEMO_DATA_SUBDIR` | Isolated demo app data subdirectory | `demo` |

The installed `~/yapsafe-demo` wrapper on the observer VM records the relay
host/user/path/interface settings written by `prepare_demo.sh`; manual Python
runs may set `YAPSAFE_DEMO_MAC_USER`, `YAPSAFE_DEMO_MAC_HOST`,
`YAPSAFE_DEMO_MAC_ROOT`, `YAPSAFE_DEMO_RELAY_PORT` and `YAPSAFE_DEMO_IFACE`.

## Files

| Path | Purpose |
| --- | --- |
| `scripts/demo/prepare_demo.sh` | One-command Mac-side preparation and runner installation |
| `scripts/demo/start_relay.sh` | Starts/restarts the demo relay on the configured demo address |
| `scripts/demo/yapsafe_demo.py` | Observer-VM terminal menu runner (installed by `prepare_demo.sh` as `~/yapsafe-demo`) |
| `scripts/demo/demo_agent.sh` | Mac-side SSH test agent used by the Kali runner |
| `scripts/demo/demo_scenarios_test.dart` | Real `RelayController` scenarios 1–3 |
| `docs/audit/LIVE_DEMO_VERIFICATION.md` | Actual verification results and evidence |

## Preparation (once per lab boot)

From a terminal at the repository root:

```bash
cd /path/to/YapSafe
./scripts/demo/prepare_demo.sh
```

The script optionally starts the configured Parallels VM, verifies the observer
VM has `tshark`, `socat` and `python3`, checks non-root capture capability,
ensures the dedicated observer→relay-host demo SSH key is authorized, builds
`build/yapsafe-relay`, checks the debug macOS app build, restarts the demo relay
with attack controls disabled, and installs `~/yapsafe-demo` on the observer VM.

Prerequisites for the example lab VM: an SSH-reachable observer VM (for example
a Parallels Kali VM) with `tshark` + `socat`, and SSH access from the relay host
to that VM. The defaults match the original Parallels/Kali lab (`kali`,
`10.211.55.4`, `Kali-Linux`, `eth0`); override them with the environment
variables above for another network. If a dependency is missing, the
preparation script stops and asks for explicit approval; it never runs `sudo`
or installs packages automatically.

## Running the live demonstration

In a Kali terminal:

```bash
~/yapsafe-demo
```

The menu appears:

```
YAPSAFE SECURITY DEMONSTRATION
1. Packet interception
2. Ciphertext tampering
3. Identity impersonation
4. Exit

Select 1-4:
```

Select `1`, `2`, then `3`, pressing Enter after each result to return to the
menu. Select `4` to exit the menu. The demo relay stays running for repeated
runs; normal `localhost:7001` operation is independent.

### Non-interactive fallback (if the menu is undesirable)

The same runner can be driven with stdin:

```bash
printf '1\n\n4\n' | ~/yapsafe-demo   # Scenario 1
printf '2\n\n4\n' | ~/yapsafe-demo   # Scenario 2
printf '3\n\n4\n' | ~/yapsafe-demo   # Scenario 3
```

## Four-minute live script

| Time | Action | Narration and expected result |
| --- | --- | --- |
| 0:00–0:20 | Show Kali terminal and start `~/yapsafe-demo` | "Alice and Bob are real YapSafe clients on the Mac host. Traffic deliberately goes through this Kali proxy on isolated port 17001, where TShark captures it. The demo relay is bound only to the Mac's Parallels host-only address." |
| 0:20–1:35 | Choose `1. Packet interception` | The harness creates isolated Alice/Bob identities (never the normal profiles), completes real login/approval/Ed25519-signed ephemeral X25519 handshake, derives directional AES-256-GCM keys with HKDF-SHA256, and automatically activates the session after authenticated key confirmation. Alice sends a unique harmless marker. Expected: `RESULT: PASS`, `session_established=true`, `marker_received=true`, captured packets > 0, `Encrypted 'type:msg' envelopes on wire: 8 (with ciphertext: 8)`, and **both** `Plaintext marker present in raw capture: False` and `... decoded TCP payload: False`. Explain the marker exists in plaintext on Alice's and Bob's screens but only as authenticated ciphertext on the wire; the visible `type:"msg"` envelope metadata is not the message content. |
| 1:35–2:40 | Choose `2. Ciphertext tampering` | **Clearly label this as controlled injection:** the Mac in-process proxy flips one bit in the ciphertext field of one live message. Expected: `legit1_received=true`, `tampered_delivered_as_plaintext=false`, `auth_failures_after=1`, `warning_event=AUTHENTICATION_FAILED`, `warning_summary=Rejected message seq 3 (bad tag / tampered)`, `warning_phase=Messaging`, `legit2_received_after_warning=true`, and `RESULT: PASS`. Explain AES-GCM authentication: modifying ciphertext produces a tag failure rather than a corrupted plaintext message; the bad sequence is rejected and the session/transport continues for legitimate traffic. |
| 2:40–3:35 | Choose `3. Identity impersonation` | **Clearly label this as controlled injection:** the test harness presents a different generated key for the already-pinned Bob ID through the controller's key-update path. Expected: expected and presented fingerprints differ, `identity_change_detected=true`, `pinned_key_preserved=true`, `connection_authorized=false`, `blocked=true`, `trust_state=changed`, `warning_event=IDENTITY_KEY_CHANGED`, and `RESULT: PASS`. Explain trust-on-first-use pinning: a relay-supplied replacement key is never silently applied; the warning preserves the old pinned key and blocks new sessions until the user explicitly verifies the new fingerprint out of band. |
| 3:35–4:00 | Return to menu, choose `4`, point to artifacts | "Every run saves separate evidence under `~/yapsafe-demo-artifacts/`; the demo relay has attack controls disabled, and the normal app's Alice/Bob data and localhost:7001 flow were not modified." |

### What appears in the app's Secure Chat view

The live runner drives the real Flutter `RelayController` protocol engine
without opening the GUI; its output is the terminal evidence for the four-minute
demonstration. In the normal app UI, the same events are surfaced as:

- **Scenario 1:** Alice and Bob show the verified session/chat view after
  fingerprint verification and automatic key confirmation; the message text is
  visible only inside each endpoint's chat, while the wire capture shows only
  encrypted `msg` envelopes.
- **Scenario 2:** the tampered message never appears as delivered chat text; the
  Security Events/handshake feed reports an authentication failure for the
  tampered packet, while later legitimate messages still appear.
- **Scenario 3:** the identity-warning view reports that the security key for
  the peer changed, shows the old/new fingerprints, preserves the pinned key,
  and blocks the connection until the presenter chooses explicit trust or
  rejection.

## Expected output summary

| Scenario | Required evidence |
| --- | --- |
| 1 — Packet interception | `RESULT: PASS`; marker received by Bob; captured packets > 0; 8 encrypted `type:msg` envelopes with ciphertext; marker absent from raw pcap and decoded TCP payload |
| 2 — Ciphertext tampering | `RESULT: PASS`; first legitimate message delivered; tampered text not delivered; `auth_failures` increases; `AUTHENTICATION_FAILED`; subsequent legitimate message delivered |
| 3 — Identity impersonation | `RESULT: PASS`; different expected/presented fingerprints; `identity_change_detected=true`; `pinned_key_preserved=true`; `connection_authorized=false`; `blocked=true`; `IDENTITY_KEY_CHANGED` |

## Scenario cryptography in one line each

1. **Confidentiality:** ephemeral X25519 + HKDF-SHA256 gives directional
   AES-256-GCM session keys inside the Ed25519-authenticated handshake;
   attackers see ciphertext and envelope metadata, not plaintext.
2. **Integrity/authenticity:** AES-GCM's authentication tag rejects a modified
   ciphertext byte before decryption can deliver plaintext.
3. **Identity pinning:** the first accepted key for a peer ID is pinned; a later
   different key triggers an out-of-band-verification warning and is not applied
   automatically.

## Artifacts and cleanup

Each Kali run creates a separate directory:

```
~/yapsafe-demo-artifacts/<Kali timestamp>-<random>/
  <iface>-port<demo-port>.pcapng # Scenario 1 only (default eth0-port17001.pcapng)
  scenario1-result.txt           # Scenario 1 only
  scenario2-result.txt           # Scenario 2 only
  scenario3-result.txt           # Scenario 3 only
  mac-output.txt
  socat.log / tshark.log         # Scenario 1
```

Mac-side result files are in `build/demo-artifacts/`. The pcap contains
encrypted application payloads and public handshake metadata only; still keep
artifacts local to the lab.

To stop the demo relay when finished (optional, from the repository root):

```bash
kill "$(cat build/demo-artifacts/relay.pid)" 2>/dev/null || true
```

Normal localhost operation is unchanged and does not require stopping the demo
relay:

```bash
cd /path/to/YapSafe
./scripts/run-relay.sh          # normal relay on localhost:7001 (unchanged)
./scripts/setup.sh              # normal app launch instructions
```

## Troubleshooting

- **Kali/observer VM not running:** on the relay host run
  `prlctl start "${YAPSAFE_DEMO_VM:-Kali-Linux}"`, then rerun
  `./scripts/demo/prepare_demo.sh`.
- **`MAC_HARNESS_FAILED` / Flutter asset error:** parallel test launches once
  raced while copying shared generated assets. The Mac agent now serializes
  test runs with `build/demo-artifacts/.demo-flutter.lock`. If a killed run left
  a stale lock directory, remove it from the repository root with
  `rmdir build/demo-artifacts/.demo-flutter.lock` and retry.
- **Port 17001 busy on Mac:** inspect with
  `lsof -nP -iTCP:17001 -sTCP:LISTEN`; the preparation/start script restarts a
  previously recorded demo relay only. Do not kill unrelated services.
- **Port 17001 busy on Kali:** check `ss -ltnp 'sport = :17001'`; stop only the
  stale `socat` process from an interrupted demo run.
- **TShark permission denied:** verify
  `getcap "$(command -v dumpcap)"` on Kali. Do not use `sudo` without asking
  the user; the current VM has the needed capabilities and runs capture as the
  normal user.
- **SSH failure from Kali to Mac:** rerun `./scripts/demo/prepare_demo.sh` on
  the Mac to check/recreate the dedicated demo key authorization.
- **A scenario reports FAIL:** keep the printed artifact path and logs; do not
  claim success. Re-run under the isolated lab only.

## Scope and honesty notes

- Scenario 1 is observed on real isolated-lab wire traffic using TShark.
- Scenario 2 uses a controlled in-process bit-flip proxy on the Mac to make the
  tamper event deterministic and repeatable; it is not a claim that the Kali VM
  altered packets in flight.
- Scenario 3 uses a controlled key-injection call into the real controller key
  handling path to simulate a malicious/compromised directory response; it is
  not a claim that the relay was actually compromised during the demo.
- The demo does not enable the relay's `-allow-demo-attacks` flag or any
  `-attack` mode.
