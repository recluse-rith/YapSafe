#!/usr/bin/env bash
# Linux launcher for YapSafe (Ubuntu, Debian, Kali, Parrot, ...).
# Usage: bash scripts/run_linux.sh relay|alice|bob|both
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="${1:-}"

find_app() {
  local candidates=(
    "$ROOT/build/linux/x64/debug/bundle/yapsafe_app"
    "$ROOT/build/linux/arm64/debug/bundle/yapsafe_app"
    "$ROOT/build/linux/x64/release/bundle/yapsafe_app"
    "$ROOT/build/linux/arm64/release/bundle/yapsafe_app"
  )
  local c
  for c in "${candidates[@]}"; do
    if [ -x "$c" ]; then
      printf '%s\n' "$c"
      return 0
    fi
  done
  # Last resort: search the build tree.
  c="$(find "$ROOT/build/linux" -type f -name yapsafe_app -perm -u+x 2>/dev/null | head -n1 || true)"
  if [ -n "$c" ]; then
    printf '%s\n' "$c"
    return 0
  fi
  return 1
}

APP="$(find_app || true)"
if [ -z "${APP}" ]; then
  echo "YapSafe Linux app not built yet. Run:" >&2
  echo "  cd \"$ROOT\" && flutter build linux --debug" >&2
  exit 1
fi

launch() {
  local profile="$1"
  YAPSAFE_PROFILE="$profile" "$APP"
}

case "$MODE" in
  relay)
    exec bash "$ROOT/scripts/run_relay.sh"
    ;;
  alice)
    launch alice
    ;;
  bob)
    launch bob
    ;;
  both)
    launch alice &
    sleep 1
    launch bob &
    wait
    ;;
  *)
    echo "usage: bash scripts/run_linux.sh relay|alice|bob|both" >&2
    exit 2
    ;;
esac
