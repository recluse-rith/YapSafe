#!/usr/bin/env bash
# One-command Mac-side preparation for the four-minute live security demo.
set -euo pipefail
export PATH="$HOME/develop/flutter/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
ART="$ROOT/build/demo-artifacts"
KALI_HOST="${YAPSAFE_DEMO_KALI_HOST:-kali}"
KALI_IP="${YAPSAFE_DEMO_KALI_IP:-10.211.55.4}"
MAC_RELAY_ADDR="${YAPSAFE_DEMO_RELAY_ADDR:-10.211.55.2:17001}"
mkdir -p "$ART"

echo "==> Checking Parallels Kali VM"
if command -v prlctl >/dev/null 2>&1; then
  state="$(prlctl list -a 2>/dev/null | awk '/Kali-Linux/{print $2; exit}')"
  if [ "$state" != "running" ]; then
    echo "    Starting Kali-Linux VM..."
    prlctl start Kali-Linux >/dev/null
  fi
else
  echo "    prlctl not found (assuming Kali is already running)" >&2
fi

for _ in $(seq 1 30); do
  if ssh -o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=4 "$KALI_HOST" true 2>/dev/null; then
    break
  fi
  sleep 2
done
ssh -o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=6 "$KALI_HOST" 'echo "    Kali reachable: $(hostname) $(hostname -I)"'

echo "==> Checking Kali tools (TShark, socat, python3)"
ssh -o BatchMode=yes -o LogLevel=ERROR "$KALI_HOST" 'for t in tshark socat python3; do command -v "$t" >/dev/null || { echo "Missing Kali dependency: $t" >&2; echo "Ask the user before installing, e.g.: sudo apt-get update && sudo apt-get install -y tshark socat" >&2; exit 1; }; done; echo "    tshark: $(tshark --version | head -1)"; echo "    socat: $(command -v socat)"'
ssh -o BatchMode=yes -o LogLevel=ERROR "$KALI_HOST" 'getcap "$(command -v dumpcap)" 2>/dev/null | sed "s/^/    /" || true'
ssh -o BatchMode=yes -o LogLevel=ERROR "$KALI_HOST" 'timeout 2 tshark -i eth0 -a duration:1 >/dev/null 2>"$HOME/.cache/yapsafe-tshark-probe.log" || rc=$?; rc=${rc:-0}; if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ]; then cat "$HOME/.cache/yapsafe-tshark-probe.log" >&2; exit 1; fi; echo "    non-root capture probe ok"'

echo "==> Ensuring Kali -> Mac demo SSH key (stored only in ~/.ssh)"
PUB="$(ssh -o BatchMode=yes -o LogLevel=ERROR "$KALI_HOST" 'if [ ! -f ~/.ssh/id_ed25519_yapsafe_demo ]; then ssh-keygen -q -t ed25519 -N "" -f ~/.ssh/id_ed25519_yapsafe_demo -C yapsafe-demo-kali-to-mac; fi; cat ~/.ssh/id_ed25519_yapsafe_demo.pub')"
touch "$HOME/.ssh/authorized_keys"
chmod 600 "$HOME/.ssh/authorized_keys"
if ! grep -Fq "$PUB" "$HOME/.ssh/authorized_keys"; then
  printf 'from="%s" %s\n' "$KALI_IP" "$PUB" >> "$HOME/.ssh/authorized_keys"
fi
ssh -o BatchMode=yes -o LogLevel=ERROR "$KALI_HOST" "ssh -o BatchMode=yes -o LogLevel=ERROR -o StrictHostKeyChecking=accept-new -i ~/.ssh/id_ed25519_yapsafe_demo rith@${MAC_RELAY_ADDR%:*} 'echo MAC_REVERSE_SSH_OK'"

echo "==> Building Go demo relay"
(cd relay_go && go build -o "$ROOT/build/yapsafe-relay" ./cmd/server)

echo "==> Checking macOS Flutter app build"
if [ ! -x "$ROOT/build/macos/Build/Products/Debug/yapsafe_app.app/Contents/MacOS/yapsafe_app" ]; then
  echo "    Building debug macOS app..."
  flutter build macos --debug >/dev/null
fi
echo "    app binary present"

echo "==> Starting dedicated demo relay (attack mode disabled)"
"$ROOT/scripts/demo/start_relay.sh"
sleep 0.5
ssh -o BatchMode=yes -o LogLevel=ERROR "$KALI_HOST" "timeout 3 bash -c '</dev/tcp/${MAC_RELAY_ADDR%:*}/${MAC_RELAY_ADDR##*:}' && echo '    Kali can reach Mac relay'"

echo "==> Installing terminal demo runner on Kali"
ssh -o BatchMode=yes -o LogLevel=ERROR "$KALI_HOST" 'cat > "$HOME/yapsafe-demo" && chmod 700 "$HOME/yapsafe-demo"' < "$ROOT/scripts/demo/yapsafe_demo.py"
ssh -o BatchMode=yes -o LogLevel=ERROR "$KALI_HOST" 'mkdir -p "$HOME/yapsafe-demo-artifacts"'
ssh -o BatchMode=yes -o LogLevel=ERROR "$KALI_HOST" 'python3 -m py_compile "$HOME/yapsafe-demo" && echo "    runner installed: ~/yapsafe-demo"'

echo
echo "Demo ready. From Kali run:"
echo "  ~/yapsafe-demo"
echo "Normal localhost operation remains unchanged: demo uses isolated port 17001, not localhost:7001."
