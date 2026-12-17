#!/usr/bin/env bash
# Launches the real YapSafe GUI with an isolated demo identity/data store.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export YAPSAFE_DATA_SUBDIR="${YAPSAFE_DEMO_DATA_SUBDIR:-demo}"
exec "$ROOT/scripts/_launch.sh" demo_alice
