#!/usr/bin/env bash
# Source this file. It finds Homebrew on either Mac type and points pkg-config at it:
#   Apple Silicon -> /opt/homebrew      Intel -> /usr/local
for candidate in /opt/homebrew/bin/brew /usr/local/bin/brew; do
  if [ -x "$candidate" ]; then
    eval "$("$candidate" shellenv)"
    break
  fi
done

if ! command -v brew >/dev/null 2>&1; then
  echo "Homebrew not found. Install it from https://brew.sh first." >&2
  return 1 2>/dev/null || exit 1
fi

export PKG_CONFIG_PATH="$HOMEBREW_PREFIX/lib/pkgconfig:$HOMEBREW_PREFIX/share/pkgconfig:${PKG_CONFIG_PATH:-}"

# macOS 27's Command Line Tools declare SwiftUI.@State as an external macro
# (SwiftUIMacros.StateMacro) but do not ship libSwiftUIMacros.dylib. That plugin
# comes with Xcode. The macOS 26.5 SDK still implements @State as a property
# wrapper, and a binary built against it runs on this Mac.
swiftui_macros_installed() {
  local root path
  root="$(xcode-select -p 2>/dev/null || true)"
  [ -n "$root" ] || return 1
  for path in \
    "$root/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" \
    "$root/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" \
    "$root/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib"
  do
    [ -f "$path" ] && return 0
  done
  return 1
}

if [ -z "${SDKROOT:-}" ] && ! swiftui_macros_installed; then
  developer_dir="$(xcode-select -p 2>/dev/null || true)"
  fallback=""
  if [ -n "$developer_dir" ] && [ -d "$developer_dir/SDKs" ]; then
    fallback="$(find "$developer_dir/SDKs" -maxdepth 1 -type d -name 'MacOSX26*.sdk' | sort -V | tail -n 1)"
  fi
  if [ -n "$fallback" ]; then
    export SDKROOT="$fallback"
    echo "SwiftUIMacros plugin not found; building against $SDKROOT" >&2
  else
    echo "SwiftUI @State is a macro in this SDK, and the SwiftUIMacros plugin is not installed." >&2
    echo "Install Xcode, then: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
    return 1 2>/dev/null || exit 1
  fi
fi
