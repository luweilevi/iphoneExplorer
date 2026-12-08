#!/usr/bin/env bash
# One-time setup: installs libimobiledevice and checks that SwiftPM will be able to find it.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh

echo "Architecture: $(uname -m)   Homebrew prefix: $HOMEBREW_PREFIX"
brew install libimobiledevice libplist pkgconf

echo "libimobiledevice version: $(pkg-config --modversion libimobiledevice-1.0)"
echo "Library flags: $(pkg-config --cflags --libs libimobiledevice-1.0)"
echo
echo "Setup OK. Next: ./scripts/build.sh --run"
