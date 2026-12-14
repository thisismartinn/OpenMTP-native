# Notices and credits

This project is a native Swift + AppKit re-implementation inspired by, and
built upon, prior open-source work. All credit for the original application
and its MTP kernel belongs to the authors below.

## OpenMTP (upstream application)

- **Project:** OpenMTP — "Advanced Android File Transfer Application for macOS"
- **Author:** Ganesh Rathinavel
- **Repository:** https://github.com/ganeshrvel/openmtp
- **Website:** https://openmtp.ganeshrvel.com
- **License:** MIT (see below)

This repository is **not** a fork of OpenMTP's Electron/React application.
The Electron UI is not used here; the app is being rewritten natively in
Swift + AppKit for performance and simplicity. The MTP engine (Kalam, below)
is reused because it embodies years of real-device compatibility work.

Upstream MIT license (from `ganeshrvel/openmtp`, `LICENSE`):

> The MIT License (MIT)
>
> Copyright (c) 2010-present Ganesh Rathinavel
>
> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all
> copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
> IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
> FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
> AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
> LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
> SOFTWARE.

## Kalam kernel (vendored in `Vendor/kalam-src/`)

- The Go FFI wrapper in `Vendor/kalam-src/` is copied verbatim from
  `ganeshrvel/openmtp` at `ffi/kalam/native/`, upstream commit
  `5da350b69c6d0d4aed67a063498ee89c7448400a` (2026-09-23).
- It wraps:
  - **[go-mtpx](https://github.com/ganeshrvel/go-mtpx)** by Ganesh Rathinavel —
    the high-level MTP layer forming the core of OpenMTP
    (pinned in `Vendor/kalam-src/go.mod` to `v0.0.0-20240426092756-18f12db021cc`).
  - **[go-mtpfs](https://github.com/ganeshrvel/go-mtpfs)** —
    "Mount MTP devices over FUSE" / low-level MTP-USB implementation
    (pinned to `v1.0.4-0.20240426083057-1c3302b3c476`;
    its `LICENSE` is a BSD-style license, Copyright (c) 2012 Google Inc.)

`Scripts/build-kalam.sh` in this repo is a shell re-implementation of
upstream's `ffi/kalam/native/scripts/build-arm-seg5.mjs` (macOS 26/27
`dlopen` fix, Go ≥ 1.26). The original upstream scripts are retained in
`Vendor/kalam-src/scripts/` for reference.

## libusb

`Scripts/build-kalam.sh` downloads the pinned Homebrew libusb 1.0.30 bottle
(arm64, Tahoe) from `ghcr.io/v2/homebrew/core/libusb`. libusb is distributed
under the GNU Lesser General Public License (LGPL-2.1-or-later);
see https://libusb.info . The built `libusb-seg5.dylib` is not committed to
this repository — it is produced locally by the build script.

## Legacy kernel credit (from upstream)

OpenMTP's legacy MTP mode was built upon
[android-file-transfer-linux](https://github.com/whoozle/android-file-transfer-linux)
by Vladimir Menshakov. (Not used by this native rewrite, credited here for
completeness as part of the upstream lineage.)
