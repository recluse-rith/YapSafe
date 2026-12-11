#!/usr/bin/env bash
# Shared launcher: YAPSAFE_PROFILE selects a saved identity at startup.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/build/macos/Build/Products/Debug/yapsafe_app.app/Contents/MacOS/yapsafe_app"
if [ ! -x "$BIN" ]; then
  echo "YapSafe app not built yet. Run: flutter build macos --debug" >&2
  echo "(or 'flutter run -d macos' once, which also builds it)" >&2
  exit 1
fi
PROFILE="${1:?usage: $0 <profile>}"
export YAPSAFE_PROFILE="$PROFILE"
exec "$BIN"
