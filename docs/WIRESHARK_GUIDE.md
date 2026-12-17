# Wireshark / Packet Verification Guide

Goal: prove the relay and network only ever see **ciphertext + public metadata**,
never message plaintext or keys.

The relay port is configurable; examples use **7001**.

## One-command proof

```bash
bash scripts/prove_secrecy.sh
```

Runs the real relay and two Go reference CLI clients (primitive/wire parity, not the Flutter GUI), captures loopback traffic with `tcpdump` (asks for sudo), sends a random secret and checks it never appears in the captured bytes. It then runs the relay as a MITM (`-attack mitm`) and as a packet tamperer (`-attack tamper`) and checks both attacks are detected and rejected. The capture is saved to `build/secrecy_capture.pcap` for Wireshark.

## macOS (loopback)

```bash
sudo tcpdump -i lo0 -A tcp port 7001
```
Or Wireshark: choose `lo0`, display filter `tcp.port == 7001`.

## Linux (loopback) — including Kali / Parrot

```bash
sudo tcpdump -i lo -A tcp port 7001
```
Wireshark: choose `lo`, filter `tcp.port == 7001`.

To capture as a normal user instead of root (Debian/Kali/Parrot/Ubuntu):

```bash
sudo dpkg-reconfigure wireshark-common     # answer Yes
sudo usermod -aG wireshark "$USER"
# log out and back in, then:
wireshark
```

## Windows

1. Install Wireshark (bundles Npcap).
2. Install Npcap with the **"Support loopback traffic"** option.
3. Capture the *Adapter for loopback traffic* interface.
4. Display filter: `tcp.port == 7001`.

## What you should see

JSON envelopes such as:

```json
{"type":"msg","body":{"from":"alice","to":"bob","seq":2,
 "nonce":"...","ciphertext":"...base64..."}}
```

- Base64 ciphertext, 12-byte nonce, sequence number, public keys and signatures.
- The message text you typed does **not** appear anywhere in the capture.
- `type:"hello"`/`"reply"` expose ephemeral public keys and signatures (public by design).

## What you should NOT see

- Plaintext of messages.
- Ed25519 private seeds, X25519 private keys, shared secret, or session keys.

## Metadata still visible

IP addresses, ports, packet sizes, timing, and who-talks-to-whom. This is an
acknowledged limitation, not a bug in the encryption.

## Note on TLS

YapSafe's confidentiality comes from application-layer end-to-end encryption, not
transport TLS. If a TLS tunnel were added, it would hide metadata from the network
but would not replace the E2E guarantees (the relay must still not read plaintext).

## Caveat

The absence of readable plaintext in a capture does not by itself prove overall
protocol security; it demonstrates the confidentiality of message content under the
documented threat model.
