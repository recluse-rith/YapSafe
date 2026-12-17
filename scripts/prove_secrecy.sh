#!/usr/bin/env bash
# Proves that an eavesdropper (tcpdump/Wireshark) and a man-in-the-middle relay
# cannot read YapSafe messages, using the real relay and two real Go clients.
# Usage: bash scripts/prove_secrecy.sh      (asks for sudo: packet capture needs root)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT=7099
IFACE=lo; [ "$(uname)" = Darwin ] && IFACE=lo0
PCAP="$ROOT/build/secrecy_capture.pcap"
SECRET="TOP-SECRET-$RANDOM$RANDOM"
WORK="$(mktemp -d)"
trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf "$WORK"' EXIT
FAILED=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAILED=1; }

command -v tcpdump >/dev/null || { echo "tcpdump is required for packet capture" >&2; exit 1; }

echo "Building relay and client..."
(cd "$ROOT/relay_go" && go build -o "$WORK/server" ./cmd/server && go build -o "$WORK/client" ./cmd/client)
cd "$WORK"
./client init alice > alice.id
./client init bob > bob.id
pubkey() { sed -n 's/^Public key: *//p' "$1"; }
./client add -id alice bob "$(pubkey bob.id)" > /dev/null
./client add -id bob alice "$(pubkey alice.id)" > /dev/null

# Runs a relay in mode $1 ('' = honest), then Alice sends $SECRET to Bob. Output: bob.log, alice.log, relay.log.
chat() {
  ./server -addr ":$PORT" -attack "$1" > relay.log 2>&1 &
  local relay=$!
  sleep 1
  sleep 6 | ./client chat -id bob -peer alice -server "localhost:$PORT" > bob.log 2>&1 &
  local bob=$!
  sleep 1
  (sleep 3; echo "$SECRET"; sleep 2) | ./client chat -id alice -peer bob -server "localhost:$PORT" > alice.log 2>&1 || true
  wait "$bob" || true
  kill "$relay" 2>/dev/null; wait "$relay" 2>/dev/null || true
}

echo
echo "Secret message Alice will send: $SECRET"
echo
echo "[1] Eavesdropper: capturing all relay traffic on $IFACE port $PORT"
sudo -v
mkdir -p "$(dirname "$PCAP")"
# Write pcap via stdout so the file belongs to you, not root.
if command -v timeout >/dev/null 2>&1; then
  sudo timeout 12 tcpdump -i "$IFACE" -U -w - "tcp port $PORT" > "$PCAP" 2>/dev/null &
else
  sudo tcpdump -i "$IFACE" -U -w - "tcp port $PORT" > "$PCAP" 2>/dev/null &
fi
CAP=$!
sleep 2
chat ""
sleep 1
sudo kill "$CAP" 2>/dev/null || true
wait "$CAP" 2>/dev/null || true
sleep 1

grep -q "alice: $SECRET" bob.log && pass "Bob received and decrypted the secret" || fail "Bob did not receive the secret (see $WORK/bob.log)"
grep -aq '"ciphertext"' "$PCAP" && pass "capture contains the encrypted message packets" || fail "capture is empty: nothing was sniffed"
grep -aq "$SECRET" "$PCAP" && fail "secret found in plaintext on the wire!" || pass "secret NOT found anywhere in the captured bytes"
echo "  What the attacker actually saw (one message packet):"
grep -ao '{"type":"msg"[^}]*}' "$PCAP" | tail -1 | cut -c1-220 | sed 's/^/    /' || true
echo "  Full capture saved to $PCAP (open it in Wireshark, filter: tcp.port == $PORT)"

for mode in mitm tamper; do
  echo
  case $mode in
    mitm)   echo "[2] Man-in-the-middle relay: swaps the handshake keys for its own" ;;
    tamper) echo "[3] Active attacker relay: flips a bit in every encrypted message" ;;
  esac
  chat "$mode"
  grep -q "ATTACK" relay.log && pass "relay performed the attack" || fail "relay did not attack"
  grep -qh "REJECTED" bob.log alice.log && pass "clients detected it: $(grep -h -m1 REJECTED bob.log alice.log | head -1)" || fail "attack was not detected"
  grep -q "$SECRET" bob.log && fail "attacked message was accepted" || pass "secret was never accepted through the attacker"
done

echo
[ "$FAILED" = 0 ] && echo "ALL CHECKS PASSED" || { echo "SOME CHECKS FAILED"; exit 1; }
