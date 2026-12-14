# OpenMTP-native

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

🚧 **In development — Phases 0–3 of 6 complete**

- [x] Phase 0 — Repo created, upstream cloned locally as reference
- [x] Phase 1 — Kalam kernel builds and `dlopen`s on macOS 27 (arm64);
      verified end-to-end against a real device (Nothing A069P, MTP mode)
      via `Scripts/kalam-probe.c`: Initialize → FetchStorages → Walk("/") → Dispose
- [x] Phase 2 — Swift ↔ Kalam FFI bridge (`async`/`await` over C callbacks);
      `kalam-swift-probe` CLI and 10 unit tests pass against real-device JSON fixtures
- [x] Phase 3 — AppKit shell: split-pane browser (local ↔ device);
      verified launching in both mock mode and real-device mode
      (`OPENMTP_USE_REAL_DEVICE=1`, Nothing A069P root listing = 16 entries)
- [ ] Phase 4 — Real device support (USB hotplug, storage picker)
- [ ] Phase 5 — Transfers: upload/download >4 GB, drag & drop, file operations
- [ ] Phase 6 — Packaging: signed `.app`/`.dmg`, CI, docs

## Why native?

OpenMTP (Electron) ships a full Chromium + Node runtime. This rewrite aims
for the opposite end of the trade-off:

- No Electron, no JavaScript runtime, no third-party Swift dependencies
- Pure AppKit (`NSSplitView` + `NSTableView` panes), `async`/`await` throughout
- Targets: <15 MB app bundle (excl. the Kalam dylib), <50 MB idle RAM, <1 s launch

## Architecture

```
┌──────────────────────── Swift + AppKit (this repo) ────────────────────────┐
│  OpenMTPNative app   Split-pane browsers, drag & drop, transfers, menus   │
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

## Building & running the app

```sh
./Scripts/build-kalam.sh                 # once: builds Vendor/lib/arm64/*.dylib
swift test                               # unit tests (fixtures + mock session)

swift run kalam-swift-probe              # Phase 2 CLI: print device root listing

swift build --product OpenMTPNative      # build the app
./.build/debug/OpenMTPNative             # mock device (no phone needed)
OPENMTP_USE_REAL_DEVICE=1 OPENMTP_DEBUG=1 ./.build/debug/OpenMTPNative
                                         # real device via Kalam; debug logs to stderr
```

The device pane auto-connects on launch; **Connect/Reconnect** and the
toolbar button retry. Set the phone's USB mode to **File Transfer / MTP**
and unlock it before connecting. `KALAM_DYLIB` overrides the dylib search
path (default: `Vendor/lib/arm64/kalam-seg5.dylib` relative to the working
directory / executable, then app-bundle `Contents/Frameworks/`).

## Using it (once built)

1. Connect an Android device by USB.
2. On the phone, set USB mode to **File Transfer / MTP** (not "charging only").
3. Browse internal storage / SD card, drag files either way.

## License

MIT — see [LICENSE](LICENSE). Third-party attributions (OpenMTP, Kalam,
go-mtpx, go-mtpfs, libusb) are in [NOTICE.md](NOTICE.md).
