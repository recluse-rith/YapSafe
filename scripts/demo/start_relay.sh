#!/usr/bin/env bash
# Starts a dedicated demo-only relay bound to the Parallels host-only address.
# Demo attack mode is intentionally NOT enabled.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ART="$ROOT/build/demo-artifacts"
BIN="$ROOT/build/yapsafe-relay"
ADDR="${YAPSAFE_DEMO_RELAY_ADDR:-10.211.55.2:17001}"
PIDFILE="$ART/relay.pid"
mkdir -p "$ART"

if [ ! -x "$BIN" ]; then
  echo "Missing relay binary: $BIN (run scripts/demo/prepare_demo.sh)" >&2
  exit 1
fi

if [ -f "$PIDFILE" ]; then
  old="$(cat "$PIDFILE" 2>/dev/null || true)"
  if [ -n "$old" ] && kill -0 "$old" 2>/dev/null; then
    kill "$old" 2>/dev/null || true
    for _ in $(seq 1 30); do
      kill -0 "$old" 2>/dev/null || break
      sleep 0.1
    done
    kill -9 "$old" 2>/dev/null || true
  fi
  rm -f "$PIDFILE"
fi

# Reset demo relay user pins so repeated isolated demos start clean.
rm -f "$ART/relay-users.json"
: > "$ART/relay.log"
nohup "$BIN" -addr "$ADDR" -users "$ART/relay-users.json" >>"$ART/relay.log" 2>&1 &
pid=$!
echo "$pid" > "$PIDFILE"

host="${ADDR%:*}"
port="${ADDR##*:}"
for _ in $(seq 1 80); do
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "Demo relay exited early. Log:" >&2
    cat "$ART/relay.log" >&2
    exit 1
  fi
  if python3 - "$host" "$port" <<'PY' 2>/dev/null
import socket, sys
s = socket.create_connection((sys.argv[1], int(sys.argv[2])), timeout=0.3)
s.close()
PY
  then
    echo "Demo relay listening on $ADDR (attack mode disabled)"
    exit 0
  fi
  sleep 0.1
done
echo "Demo relay did not become reachable on $ADDR" >&2
cat "$ART/relay.log" >&2
exit 1
