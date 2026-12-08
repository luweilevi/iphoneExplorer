#!/usr/bin/env bash
# Native build for the Mac you are on (arm64 on Apple Silicon, x86_64 on Intel).
#   ./scripts/build.sh          build only
#   ./scripts/build.sh --run    build and launch
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh

swift build -c release
BIN="$(swift build -c release --show-bin-path)/iPhoneExplorer"
echo "Built: $BIN"

if [ "${1:-}" = "--run" ]; then
  exec "$BIN"
fi
