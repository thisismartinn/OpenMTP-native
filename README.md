# OpenMTP-native

[![Build](https://github.com/thisismartinn/OpenMTP-native/actions/workflows/build.yml/badge.svg)](https://github.com/thisismartinn/OpenMTP-native/actions/workflows/build.yml)

A lightweight, native **Swift + AppKit** Android (MTP) file-transfer app for
macOS — a from-scratch native re-implementation inspired by
[OpenMTP](https://github.com/ganeshrvel/openmtp), with the goal of being
lightweight, fast, and simple where the original uses Electron.

> **Credit:** OpenMTP and its Kalam MTP kernel were created by
> [Ganesh Rathinavel](https://github.com/ganeshrvel). This project exists
> because of that work — see [NOTICE.md](NOTICE.md) for full attribution
> and licenses. If you want the mature, feature-complete application,
> download OpenMTP from https://openmtp.ganeshrvel.com .

## Status

🚧 **In development — all phases (0–6) complete; hardening continues**

- [x] Phase 0 — Repo created, upstream cloned locally as reference
- [x] Phase 1 — Kalam kernel builds and `dlopen`s on macOS 27 (arm64);
      verified end-to-end against a real device (Nothing A069P, MTP mode)
      via `Scripts/kalam-probe.c`: Initialize → FetchStorages → Walk("/") → Dispose
- [x] Phase 2 — Swift ↔ Kalam FFI bridge (`async`/`await` over C callbacks);
      `kalam-swift-probe` CLI and 10 unit tests pass against real-device JSON fixtures
- [x] Phase 3 — AppKit shell: device browser pane (simplified to a
      single pane later — no local-disk browser; uploads via file
      picker/Finder drag, downloads to a chosen folder);
      verified launching in both mock mode and real-device mode
      (Nothing A069P root listing = 16 entries). Real device is the
      default; the mock is opt-in via `OPENMTP_USE_MOCK_DEVICE=1`
- [x] Phase 4 — Real device support: USB hotplug auto-connect via IOKit
      matching notifications (Android vendor-ID filtered), storage picker
- [x] Phase 5 — Transfers in the UI: transfer bar with progress/speed and
      queue (`TransferCoordinator`), upload file picker + Finder
      drag-and-drop, Download button + download-folder picker,
      context menus,
      file operations (new folder / rename / delete) and keyboard
      shortcuts (⌘N ⌘D ⌘R ⌫ ⌘C ⌘V, ⌘A)
- [x] Phase 6 — Packaging: `package-app.sh` builds an ad-hoc-signed
      `.app` (dylibs in `Contents/Frameworks`, generated icon) + `.dmg`;
      GitHub Actions CI builds Kalam, runs tests, and packages the app

## Why native?

OpenMTP (Electron) ships a full Chromium + Node runtime. This rewrite aims
for the opposite end of the trade-off:

- No Electron, no JavaScript runtime, no third-party Swift dependencies
- Pure AppKit (single `NSTableView` device browser + transfer bar), `async`/`await` throughout
- Targets: <15 MB app bundle (excl. the Kalam dylib), <50 MB idle RAM, <1 s launch

## Architecture

```
┌──────────────────────── Swift + AppKit (this repo) ────────────────────────┐
│  OpenMTPNative app   Device browser, upload/download, transfers, menus  │
│  KalamBridge         C callbacks → async/await, JSON Codable models        │
│  MTP domain          MTPDeviceSession protocol (Kalam + Mock impls)        │
└───────────────────────────────┬────────────────────────────────────────────┘
                                │ C FFI, JSON in/out (same protocol as upstream JS)
┌───────────────────────────────▼────────────────────────────────────────────┐
│  kalam-seg5.dylib    Kalam kernel (Go): go-mtpx + go-mtpfs over libusb    │
└────────────────────────────────────────────────────────────────────────────┘
```

The Swift side talks to Kalam through the identical FFI surface upstream's
JavaScript uses (`Initialize`, `FetchStorages`, `Walk`, `UploadFiles`,
`DownloadFiles`, `RenameFile`, `DeleteFile`, `MakeDirectory`, `FileExists`,
`FetchDeviceInfo`, `Dispose`), behind a `MTPDeviceSession` protocol so the
UI can be developed and tested against a mock device with no hardware.

## Building the Kalam kernel

Requires Go ≥ 1.26 (required for a macOS 26/27-loadable dylib — see upstream's
`build-arm-seg5.mjs`) and Xcode Command Line Tools / Xcode.

```sh
brew install go pkg-config   # Go >= 1.26
./Scripts/build-kalam.sh     # -> Vendor/lib/arm64/kalam-seg5.dylib (+ libusb-seg5.dylib)
```

Verified on macOS 27.3 / Apple Silicon: the dylib `dlopen`s cleanly and
exports all 11 FFI symbols. Built artifacts under `Vendor/lib/` are
git-ignored; the Go source they are built from is vendored in
`Vendor/kalam-src/` with provenance (see [NOTICE.md](NOTICE.md)).

## Packaging (`.app` / `.dmg`)

```sh
./Scripts/package-app.sh    # -> build/OpenMTPNative.app + build/OpenMTPNative-0.1.0.dmg
open build/OpenMTPNative.app
```

The bundle is ad-hoc signed (no paid Apple Developer ID needed for personal
use; right-click → Open on first launch if Gatekeeper asks). Set
`SIGN_IDENTITY="Developer ID Application: …"` to sign with a real identity
(hardened runtime is then enabled). Total app size is ~4.4 MB.

## Building & running the app

```sh
./Scripts/build-kalam.sh                 # once: builds Vendor/lib/arm64/*.dylib
swift test                               # unit tests (fixtures + mock session)

swift run kalam-swift-probe              # Phase 2 CLI: print device root listing

swift build --product OpenMTPNative      # build the app
./.build/debug/OpenMTPNative             # real device by default (empty state if none plugged in)
OPENMTP_USE_MOCK_DEVICE=1 ./.build/debug/OpenMTPNative
                                         # development mock only (fake phone, no hardware needed)
OPENMTP_DEBUG=1 ./.build/debug/OpenMTPNative
                                         # + debug logs to stderr
```

The device pane auto-connects on launch and, in real-device mode, whenever
a phone is plugged in (USB watcher); unplugging marks it disconnected.
**Connect/Reconnect** and the toolbar button also retry manually. Set the
phone's USB mode to **File Transfer / MTP** and unlock it before connecting.
`KALAM_DYLIB` overrides the dylib search path (default:
`Vendor/lib/arm64/kalam-seg5.dylib` relative to the working directory /
executable, then app-bundle `Contents/Frameworks/`).

The window is a single device browser — no local-disk pane. When
connected, the native unified toolbar places **Back / Forward**
navigational controls beside the native window title & device subtitle,
and **Upload**, **Download**, **Delete**, and a native collapsing
**Search** field (`NSSearchToolbarItem`) on the trailing edge (all
customizable via **View → Customize Toolbar…**). While disconnected, the
window drops the toolbar cleanly and shrinks to a compact connecting /
device-status sheet showing actionable connection feedback. The bottom
area hosts a Finder-style **Path Bar** (with storage switcher on
multi-storage devices, clickable breadcrumbs, and Finder drop targets),
a centered **Status Bar** (item/selection counts and available space),
and a compact auto-hiding **Transfer Bar** (indeterminate preparation,
byte progress, speed, queue count, **Show in Finder**, and error
retention).

Transfers run serially through `TransferCoordinator` (Cancel stops UI
updates — Kalam has no cancel API, so a device-side transfer may still
finish in the background). Dragging files from Finder onto the list, a
folder row, an empty folder, or any breadcrumb in the Path Bar uploads
them; dragging device items *out* to Finder/Desktop downloads via file
promises (folders download recursively).

Keyboard shortcuts:
- `Return` inline rename · `⌘O` / `⌘↓` open folder · `⇧⌘N` new folder ·
  `⌘⌫` delete immediately (with confirmation) · `⌘I` Get Info (single
  or multiple items)
- `⌘U` upload · `⇧⌘D` download · `⌘C` copy name(s) · `⌥⌘C` copy
  path(s) · `⌘V` upload files copied in Finder · `⌘A` select all
- `⌘[` back · `⌘]` forward · `⌘↑` enclosing folder · `⇧⌘G` go to folder ·
  `⌘R` refresh · `⌘F` search (`Esc` clears/closes) · `⇧⌘.` show hidden
  files · `⌥⌘P` path bar · `⌘/` status bar

## Using it (once built)

1. Connect an Android device by USB.
2. On the phone, set USB mode to **File Transfer / MTP** (not "charging only").
3. Browse internal storage / SD card; click ⬆ to upload, select files
   and click ⬇ to download them to your download folder.

## License

MIT — see [LICENSE](LICENSE). Third-party attributions (OpenMTP, Kalam,
go-mtpx, go-mtpfs, libusb) are in [NOTICE.md](NOTICE.md).
