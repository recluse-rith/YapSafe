#!/usr/bin/env bash
# Launch Alice and Bob as two independent instances on one Mac.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$DIR/_launch.sh" alice &
sleep 1
"$DIR/_launch.sh" bob &
wait
