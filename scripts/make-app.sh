#!/usr/bin/env bash
# Wraps the binary into build/iPhoneExplorer.app (ad-hoc signed, for use on your own Mac).
#   ./scripts/make-app.sh [path-to-binary]
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh

BIN="${1:-}"
if [ -z "$BIN" ]; then
  swift build -c release
  BIN="$(swift build -c release --show-bin-path)/iPhoneExplorer"
fi

APP="build/iPhoneExplorer.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/iPhoneExplorer"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>iPhone Explorer</string>
  <key>CFBundleDisplayName</key><string>iPhone Explorer</string>
  <key>CFBundleIdentifier</key><string>com.example.iPhoneExplorer</string>
  <key>CFBundleExecutable</key><string>iPhoneExplorer</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"
echo "Created $APP"
