# iPhone Explorer (macOS)

A Finder-style file browser for a USB-connected iPhone, built with SwiftUI and
[libimobiledevice](https://libimobiledevice.org). Browse folders, download to your Mac,
and upload from your Mac. Drag files out of the window into Finder, or drop Finder files onto the
window (or onto a folder row) to upload. Delete, rename and new folder are built in.

## Requirements
- macOS 14+, Xcode 15+ (or the Command Line Tools with Swift 5.9+)
- [Homebrew](https://brew.sh)

## Quick start
```bash
./scripts/setup.sh          # installs libimobiledevice, checks pkg-config
./scripts/build.sh --run    # builds for THIS Mac and launches
./scripts/make-app.sh       # optional: build/iPhoneExplorer.app
```
Plug in the iPhone, unlock it, tap **Trust** and enter the passcode.

## Intel and Apple Silicon
Nothing in the code or `Package.swift` is architecture-specific. The C library is found
through `pkg-config`, and `scripts/env.sh` picks `/opt/homebrew` (Apple Silicon) or
`/usr/local` (Intel) automatically. Run the same three commands on either Mac and you get a
native build. `scripts/build-universal.sh` makes a fat binary if you have both Homebrew installs.

Open in Xcode: `File > Open…` the folder (it opens the Swift package). Launch Xcode from a
terminal after `source scripts/env.sh` so it sees `PKG_CONFIG_PATH`:
`source scripts/env.sh && open -a Xcode .`

## What you can browse
| Location | How | Access |
|---|---|---|
| Photos & Media (`/DCIM`, etc.) | `com.apple.afc` | read; writes are mostly refused by iOS |
| Apps with file sharing enabled | `house_arrest` (`VendDocuments`) + AFC | read and write |
| System files, other apps' data | not possible without a jailbreak | – |

## Drag and drop, delete, rename
- **Phone -> Mac:** drag a file or folder by its name into Finder or onto the Desktop. It is copied
  off the phone when you drop it. One item per drag; for several, select them and use Download.
- **Mac -> phone:** drop files anywhere on the window (uploads to the open folder) or onto a folder row.
- **New Folder** (Cmd-Shift-N), **Rename** (toolbar or right-click), **Delete** (toolbar, right-click, or the Delete key; asks first).
- iOS blocks changes in the photo library and system folders, so these work in app folders only.

## Layout
```
Sources/CLibIMobileDevice/       C module map (headers via pkg-config)
Sources/iPhoneExplorer/
  Device/DeviceConnection.swift  usbmuxd discovery, pairing, app list, opens AFC clients
  Device/AFCClient.swift         list / stat / download / upload (recursive)
  Device/DeviceSession.swift     serial queue + async API so the UI never blocks
  ExplorerViewModel.swift        polling, navigation, transfers
  Views/                         sidebar, file table, breadcrumb, progress bar
scripts/                         setup, build, make-app, build-universal
```

## Troubleshooting
- No device found: run `idevice_id -l` in Terminal. If that is empty, try another cable/port.
- “Tap Trust”: unlock the phone and accept; the app retries every 2 seconds.
- Build can't find libimobiledevice: run via `scripts/build.sh`, or `source scripts/env.sh` first.
- An app is missing from the sidebar: it has not enabled file sharing (`UIFileSharingEnabled`).

## Distributing to other people (later)
The binary links Homebrew dylibs by absolute path. To ship it, copy the dylibs into the app
bundle (e.g. with `dylibbundler`, once per architecture, then `lipo`), and sign and notarize.

## Next steps
Multi-item drag out (needs an AppKit NSTableView), sortable columns, thumbnails, multiple
phones, cancel transfers.
