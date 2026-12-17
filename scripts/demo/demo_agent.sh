#!/usr/bin/env bash
# Mac-side execution agent invoked from Kali over SSH. Runs real YapSafe
# controller scenarios and returns concise evidence; no secrets are printed.
set -euo pipefail
export PATH="$HOME/develop/flutter/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ART="$ROOT/build/demo-artifacts"
mkdir -p "$ART"
cmd="${1:-help}"

run_scenario() {
  local name="$1" scenario="$2" label="$3"
  local result="$ART/${name}-result.txt"
  local log="$ART/${name}-flutter.log"
  rm -f "$result" "$log"
  # Serialize Flutter test invocations: parallel runs share build/ and can
  # race while copying generated test assets.
  local lock="$ART/.demo-flutter.lock"
  local waited=0
  while ! mkdir "$lock" 2>/dev/null; do
    sleep 0.2
    waited=$((waited + 1))
    if [ "$waited" -gt 450 ]; then
      echo "MAC_HARNESS_FAILED scenario=$scenario (timed out waiting for demo test lock)"
      exit 1
    fi
  done
  trap 'rmdir "$lock" 2>/dev/null || true' EXIT INT TERM
  set +e
  (
    cd "$ROOT"
    YAPSAFE_DEMO_RESULT_FILE="$result" \
      flutter test scripts/demo/demo_scenarios_test.dart \
      --plain-name "$label"
  ) >"$log" 2>&1
  local rc=$?
  set -e
  rmdir "$lock" 2>/dev/null || true
  trap - EXIT INT TERM
  if [ "$rc" -ne 0 ]; then
    echo "MAC_HARNESS_FAILED scenario=$scenario rc=$rc"
    tail -40 "$log"
    exit "$rc"
  fi
  if [ ! -s "$result" ]; then
    echo "MAC_HARNESS_FAILED scenario=$scenario (no result file)"
    tail -40 "$log"
    exit 1
  fi
  cat "$result"
}

case "$cmd" in
  start-relay)
    "$ROOT/scripts/demo/start_relay.sh"
    ;;
  scenario1)
    : "${YAPSAFE_DEMO_MARKER:?YAPSAFE_DEMO_MARKER required}"
    : "${YAPSAFE_DEMO_RELAY:?YAPSAFE_DEMO_RELAY required}"
    "$ROOT/scripts/demo/start_relay.sh" >/dev/null
    export YAPSAFE_DEMO_MARKER YAPSAFE_DEMO_RELAY
    run_scenario scenario1 1 "Scenario 1"
    ;;
  scenario2)
    run_scenario scenario2 2 "Scenario 2"
    ;;
  scenario3)
    run_scenario scenario3 3 "Scenario 3"
    ;;
  *)
    echo "usage: demo_agent.sh {start-relay|scenario1|scenario2|scenario3}" >&2
    exit 2
    ;;
esac
