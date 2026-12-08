#!/usr/bin/env bash
# ADVANCED: one binary containing both arm64 and x86_64 slices.
# Needs BOTH Homebrew installs with libimobiledevice:
#   /opt/homebrew  (native arm64)
#   /usr/local     (Intel, installed under Rosetta:  arch -x86_64 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
#                   then: arch -x86_64 /usr/local/bin/brew install libimobiledevice libplist pkgconf)
# The slices still point at their own Homebrew dylibs, so this is for your own Macs.
# For distributing to other people, bundle the dylibs (see README).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh

build_arch() {
  local arch="$1" prefix="$2"
  [ -d "$prefix/lib/pkgconfig" ] || { echo "Missing Homebrew at $prefix for $arch" >&2; exit 1; }
  PATH="$prefix/bin:$PATH" \
  PKG_CONFIG_PATH="$prefix/lib/pkgconfig:$prefix/share/pkgconfig" \
    swift build -c release --arch "$arch" --scratch-path ".build-$arch"
}

build_arch arm64  /opt/homebrew
build_arch x86_64 /usr/local

mkdir -p build
lipo -create \
  ".build-arm64/arm64-apple-macosx/release/iPhoneExplorer" \
  ".build-x86_64/x86_64-apple-macosx/release/iPhoneExplorer" \
  -output build/iPhoneExplorer-universal
lipo -info build/iPhoneExplorer-universal
./scripts/make-app.sh build/iPhoneExplorer-universal
