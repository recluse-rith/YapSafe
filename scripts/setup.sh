#!/usr/bin/env bash
# Reproducible local setup for YapSafe (macOS tested; Linux/Windows untested).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing dependency: $1" >&2
    echo "Install it first: $2" >&2
    exit 1
  fi
}

need flutter "https://docs.flutter.dev/get-started/install"
need go "https://go.dev/doc/install"

echo "==> Flutter: $(flutter --version | head -1)"
echo "==> Go: $(go version)"

echo "==> Fetching Flutter packages"
flutter pub get

echo "==> Fetching Go modules and building relay"
(cd relay_go && go mod download && go build -o "$ROOT/build/yapsafe-relay" ./cmd/server)

if [ "${1:-}" != "--no-build" ]; then
  if [ "$(uname -s)" = "Darwin" ]; then
    echo "==> Building macOS desktop client (debug)"
    if ! flutter build macos --debug; then
      echo "macOS build failed. Ensure Xcode and CocoaPods are installed." >&2
      exit 1
    fi
  elif [ "$(uname -s)" = "Linux" ]; then
    echo "==> Linux desktop build is not verified in this project; run 'flutter build linux --debug' after installing GTK tooling."
  else
    echo "==> Windows: use scripts/run_windows.ps1 and 'flutter build windows --debug'."
  fi
fi

echo "Setup complete. Next:"
echo "  ./scripts/run-relay.sh        # terminal 1 (Go relay on this machine)"
echo "  ./scripts/run-alice.sh        # terminal 2"
echo "  ./scripts/run-bob.sh          # terminal 3"
