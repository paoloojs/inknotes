<div align="center">

# InkNotes

**Offline-first handwritten notes, infinite whiteboards, and PDF annotation — built for engineering and STEM.**
Pressure-sensitive ink, offline LaTeX, and your notes in plain local files. Zero accounts, zero cloud lock-in, zero telemetry.

[![CI](https://github.com/paoloojs/inknotes/actions/workflows/ci.yml/badge.svg)](https://github.com/paoloojs/inknotes/actions/workflows/ci.yml)
[![Release](https://img.shields.io/badge/Release-v1.0.4-2563EB)](https://github.com/paoloojs/inknotes/releases/tag/v1.0.4)
[![License: MPL 2.0](https://img.shields.io/badge/License-MPL_2.0-brightgreen.svg)](LICENSE)

[Download](#download) · [Screenshots](#screenshots) · [Features](#features) · [Documentation](#project-documentation)

<!-- TODO: replace the screenshot below with a short demo GIF (writing with pressure, Zoombox, hold-to-shape). -->
![InkNotes editor](docs/screenshots/Editor.png)

</div>

---

## Download

Pre-built binaries for every platform are published on the [**GitHub Releases**](https://github.com/paoloojs/inknotes/releases) page, alongside a unified `SHA256SUMS.txt` checksum file covering every artifact.

| Platform | Download | Notes |
| :--- | :--- | :--- |
| **Windows (x64)** | Installer (`InkNotes-<version>-windows-setup.exe`) or Portable Archive (`.zip`) | Primary target. No admin rights required. |
| **Android (`arm64-v8a`)** | Release APK (`InkNotes-<version>-android-arm64.apk`) | Native stylus support, Split View. F-Droid submission in preparation. |
| **Linux (x64)** | AppImage (`.AppImage`) or Portable Tarball (`.tar.gz`) | `chmod +x` the AppImage and run it. Stylus coverage is community-tested. |
| **macOS** | Disk Image (`.dmg`) | Experimental, unsigned/unnotarized: right-click → Open on first launch. |

<!-- Ready to activate once microsoft/winget-pkgs#498114 is merged:
### Install via Windows Package Manager (`winget`)

```powershell
winget install paoloojs.InkNotes
```
-->

> **Windows SmartScreen:** open-source Windows builds are currently unsigned while SignPath Foundation code signing is being onboarded, so Windows may show a SmartScreen warning on first run — click **More info → Run anyway**. Always verify downloads against the `SHA256SUMS.txt` attached to each release; see [SECURITY.md](SECURITY.md).

> **macOS Gatekeeper:** macOS builds are not yet Apple-notarized. On first launch, **Right-click (or Control-click) `InkNotes.app` → Open → Open**, or allow it under **System Settings → Privacy & Security**.

---

## Screenshots

| Library | Editor & Ink Canvas |
| :---: | :---: |
| ![Library view](docs/screenshots/Library.png) | ![Editor canvas](docs/screenshots/Editor.png) |

---

## Why InkNotes?

| | |
| :--- | :--- |
| 🔒 **100% offline-first** | No accounts, no subscriptions, no analytics, no background network traffic. Sync is strictly opt-in and user-owned: `.inkpack` backups, Syncthing folder, WebDAV, or your own Google Drive. See [PRIVACY.md](PRIVACY.md). |
| ✍️ **Real ink feel** | Pure-Dart vector ink engine with hardware pressure & tilt, calibrated pen profiles, and a zero-lag default input path. No WebViews, no heavyweight ML runtimes. |
| 🧮 **Built for STEM** | Offline LaTeX equations, parametric 2D/3D shapes, virtual ruler / set squares / protractor, Zoombox magnified writing, two-page spread, and procedural engineering templates. |
| 📄 **Serious PDF support** | Password-protected PDFs, reading filters, internal hyperlinks, and crisp vector export — full notebook, page ranges, or bulk from the Library. |
| 🗂️ **Open file format** | Strokes live in a compact, versioned, byte-level documented format (`INK1`) with human-readable JSON sidecars and a strictly local SQLite index. See [docs/FILE_FORMAT.md](docs/FILE_FORMAT.md). |
| 🆓 **Free & open source** | MPL-2.0, clean-room architecture, designed for longevity and community ownership. |

### How it compares

| | InkNotes | OneNote | GoodNotes | Notability |
| :--- | :---: | :---: | :---: | :---: |
| Account required | **No** | Yes | Yes | Yes |
| Works fully offline | **Yes** | Partial | Partial | Partial |
| Telemetry / analytics | **None** | Yes | Yes | Yes |
| Open, documented file format | **Yes** | No | No | No |
| Subscription | **No — free** | No | Yes | Yes |
| Windows · Android · Linux · macOS | **All four** | Win/Mac/Web | Win/Android/iOS | Apple only |

---

## Features

Implemented through **Milestone M20 (`v1.0.4`)**.

**Writing**
- 4 calibrated pens (Fountain, Ballpoint, Brush, Pencil) in 3 quick slots, plus a translucent Highlighter rendered beneath ink
- Hardware pressure & tilt with mouse fallback, optional stabilization, solid/dashed/dotted lines
- Precision Eraser with stroke splitting, whole-stroke eraser, scribble-to-erase, hold-to-shape (lines, arrows, circles, polygons)
- Advanced Lasso: selection filters, resize/rotate, cross-page clipboard, reusable vector Elements Library, internal hyperlinks
- Palm rejection with configurable post-stylus cooldown, side-button latch, 2/3-finger undo/redo

**Layouts & STEM tools**
- Zoombox magnified writing window with auto-advance and carriage return
- Two-page spread view and infinite whiteboards with minimap
- Offline LaTeX equations (bundled STIX Two Math) and Study Tape for active recall
- Virtual ruler, set squares, protractor, parametric STEM shapes, SpaceCut insert-space

**PDF & notebooks**
- Multi-page notebooks with outline, bookmarks, in-notebook search, and page templates (lined, grid, isometric, Cornell…)
- PDF import and annotation, password-protected PDFs, night/sepia reading filters
- Vector PDF export with page ranges, rasterized mode, and bulk export from the Library

**Library, sync & backups**
- Nested folders, pinned notes, favorites, trash, automatic rotating SQLite backups
- Portable `.inkpack` backup/restore with checksum verification
- Opt-in sync via Syncthing folder, WebDAV, or Google Drive, with conflict copies and tombstones; secrets in the OS keystore
- Dark/light/system themes, Zen mode, English & Italian UI

Full milestone history: [ROADMAP.md](ROADMAP.md) · Release notes: [CHANGELOG.md](CHANGELOG.md)

---

## Palm Rejection Behavior

InkNotes implements **software-level pointer-kind palm rejection**:

- Input routing (`InputRouter`) inspects Flutter's `PointerDeviceKind` to keep `stylus` / `invertedStylus` (and mouse) on the drawing/editing path while routing `touch` input exclusively to viewport pan and pinch-to-zoom when Palm Rejection is enabled.
- Multi-finger and deferred touch handling prevents accidental marks, object spawns, or erases while starting a pinch-zoom gesture.
- **Post-stylus palm rejection cooldown (`0–1500 ms`, default `1100 ms`):** Configurable in Settings (*Stylus & Touch Gestures*), suppressing accidental resting-palm touch contacts briefly after stylus contact or hover while never blocking stylus input. Hardware proximity-based rejection prior to first stylus hover still depends on the host OS and digitizer driver.

---

## Performance & Engine Benchmarks

InkNotes' pure-Dart ink engine (`lib/core/ink_engine/`) focuses on keeping the Dart-side geometry path fast and allocation-light (zero-lag default filter + O(1) incremental live chunk baking + bounded LRU `ui.Picture` cache + resolution-aware `PageStrokeCache` capped at `2048px` for smooth GPU zoom on dense strokes). End-to-end glass-to-ink latency still remains subject to Flutter's standard vsync/frame pacing and the host OS compositor.

Measured on Windows x64 via the reproducible pure-Dart benchmark harness (`dart run tool/benchmark_incremental_outline.dart`, production default `chunkSamples = 32`):

| Benchmark Scenario | Legacy Sublist / Full Rebuild | Incremental Builder (`chunkSamples = 32`) | Incremental Builder (`chunkSamples = 128`) | Speedup |
| :--- | :---: | :---: | :---: | :---: |
| **T4 — 1,000 raw pts (972 accepted) @ 60 Hz paint** | `53.8 µs/event` | **`11.6 µs/event`** (`23.3 µs/frame`) | `9.9 µs/event` (`19.7 µs/frame`) | **4.6× – 5.4×** |
| **T4 — 1,000 raw pts (972 accepted) @ 120 Hz paint** | `100.9 µs/event` | **`19.7 µs/event`** (`19.7 µs/frame`) | `20.1 µs/event` (`20.1 µs/frame`) | **~5.1×** |
| **T6 — Pen-up `finish()` on 5,000 raw pts (4,828 accepted, 48,959 verts)** | `28.94 ms` | **`7.94 ms`** | — | **~3.6×** |

Reproduce locally on your machine:

```bash
dart run tool/benchmark_incremental_outline.dart
```

---

## Known Limitations

- **Unsigned Windows & non-notarized macOS binaries:** Pre-built Windows releases are not yet Authenticode-signed (Windows SmartScreen prompts on first execution), and macOS builds are not yet Apple-notarized (macOS Gatekeeper requires **Right-click / Control-click `InkNotes.app` → Open → Open** or approval under *System Settings → Privacy & Security* on first launch).
- **Linux / macOS stylus hardware coverage:** Pre-built Linux (`AppImage` / `.tar.gz`) and macOS (`.dmg`) builds are distributed on GitHub Releases, while stylus and digitizer hardware coverage on those platforms is currently community-tested.
- **Flutter frame-pacing latency floor:** While the Dart geometry pipeline runs in ~20 µs/frame on desktop, InkNotes does not yet use OS-specific front-buffer rendering or predictive stylus APIs (such as DirectInk / Android `MotionEvent` low-latency front-buffer), so visual latency follows Flutter's standard frame pipeline.
- **No application-level encryption at rest (yet):** Local notebooks, `.ink` files, `.json` sidecars, and `library.sqlite` are currently stored unencrypted on disk (relying on OS/device full-disk encryption). Optional app lock and encryption at rest are planned for `v1.3`.
- **Custom `.ink` storage format:** Page ink is persisted in InkNotes' custom ZLib-compressed `INK1` binary format rather than a generic interchange format (e.g., raw SVG). However, the format is **100% open, versioned (`v1–v4`), and byte-level documented** in [docs/FILE_FORMAT.md](docs/FILE_FORMAT.md), and every notebook or whiteboard can be exported to standard vector PDF offline.

---

## Keyboard Shortcuts & Canvas Controls

Editor keyboard shortcuts work reliably across toolbar and canvas focus and automatically pause while typing inside any text field (`EditableText`) or when a modal dialog is open.

| Shortcut / Input | Action | Notes |
| :--- | :--- | :--- |
| `1` / `2` / `3` *(top row or numpad)* | Switch Quick Pen Slot 1 / 2 / 3 | Disabled in Read-Only mode |
| `H` / `E` / `L` / `S` / `T` | Highlighter / Eraser / Lasso / Shapes / Text Box | Disabled in Read-Only mode |
| `I` | Insert Vertical Space (`SpaceCut`) | Disabled in Read-Only mode |
| `R` | Toggle Virtual Ruler & Geometry Tools | Disabled in Read-Only mode |
| `F` / `M` | Fit Whiteboard to Content / Toggle Minimap | Active on Infinite Whiteboards |
| `Ctrl+Z` / `Cmd+Z` | Undo | Supports key repeat; disabled in Read-Only mode |
| `Ctrl+Y` or `Ctrl+Shift+Z` / `Cmd+Shift+Z` | Redo | Supports key repeat; disabled in Read-Only mode |
| `Ctrl+C` / `Ctrl+X` / `Ctrl+V` | Copy / Cut / Paste active Lasso selection | Cross-page clipboard (`X`/`V` disabled in Read-Only) |
| `Delete` / `Backspace` | Delete active Lasso selection or selected unlocked object | Disabled in Read-Only mode |
| `Ctrl+F` / `Cmd+F` | Open in-notebook search bar | `Enter` jumps to next match; `Esc` closes |
| `Ctrl+G` / `Cmd+G` | Open "Jump to Page N" dialog | Notebooks only |
| `Ctrl++` / `Ctrl+-` / `Ctrl+0` | Zoom In / Zoom Out / Reset Zoom | — |
| `Page Up` / `Page Down` | Previous / Next page | Supports key repeat |
| `F11` | Toggle Zen / Fullscreen toolbar | Available even in Read-Only mode |
| `?` | Open Keyboard Shortcuts Help dialog | Available even in Read-Only mode |
| `Esc` | Close search bar, clear Lasso, deselect object & unfocus text | — |
| `Space + Left-Drag` / `Middle-Drag` / `Right-Drag` | Pan canvas with mouse | Always available |
| `Ctrl + Scroll Wheel` / `Cmd + Scroll Wheel` | Zoom around cursor | Acts as scroll when **Lock Zoom** is enabled |
| `Shift + Scroll Wheel` | Horizontal scroll | — |

---

## Building from Source

### Prerequisites

- **Flutter SDK** `3.50+` (Dart `3.14+`, `stable` channel)
- Platform toolchains:
  - **Windows**: Visual Studio with *Desktop development with C++*
  - **Linux**: `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `liblzma-dev`
  - **macOS**: Xcode + CocoaPods
  - **Android**: Android SDK & NDK

### Setup

```bash
git clone https://github.com/paoloojs/inknotes.git
cd inknotes
flutter pub get
flutter gen-l10n
```

### Run & Verify

```bash
flutter analyze
flutter test
```

### Build Targets

```bash
# Windows (primary target)
flutter build windows --debug
flutter build windows --release

# Linux (x64)
flutter build linux --release

# macOS
flutter build macos --release

# Android (arm64-v8a release APK — see docs/RELEASING.md for signing setup)
flutter build apk --release --target-platform android-arm64
```

---

## Project Documentation

- [**docs/ARCHITECTURE.md**](docs/ARCHITECTURE.md) — Layered architecture, real-time ink pipeline, `PageStrokeCache` & `RepaintBoundary` canvas stack, M19 Zoombox & Two-Page Spread modules, Tombstone Sync & Google Drive OAuth flows, state boundaries, and persistence design.
- [**docs/FILE_FORMAT.md**](docs/FILE_FORMAT.md) — Byte-level specification of the open `INK1` binary stroke format (`v1–v4`), page sidecar `.json`, `.inkpack` archives, sync manifests & tombstones, `preferences.json`, and SQLite storage.
- [**docs/RELEASING.md**](docs/RELEASING.md) — Release checklist, version-bump files, GitHub Actions secrets, packaging, and artifact verification guide.
- [**docs/DEVICE_MATRIX.md**](docs/DEVICE_MATRIX.md) — Hardware & stylus compatibility matrix (Samsung S Pen, Lenovo, Surface, Xiaomi, Linux/Wacom, experimental macOS status) and `1.0.0-rc.1` tester checklist.
- [**docs/LATENCY_BASELINE.md**](docs/LATENCY_BASELINE.md) — Reproducible pen-to-frame software latency harness (`StylusLatencyTracker`), Windows baseline metrics, and standardized 240 fps camera protocol.
- [**ROADMAP.md**](ROADMAP.md) — Incremental development plan across completed milestones (M1–M20 through `v1.0.4`) and upcoming `v1.1` → `v2.0` features and distribution polish.
- [**CHANGELOG.md**](CHANGELOG.md) — Release history and notable changes in *Keep a Changelog* format.
- [**PRIVACY.md**](PRIVACY.md) — Offline-first, zero-telemetry privacy policy and Google Drive opt-in OAuth scope disclosure.
- [**CONTRIBUTING.md**](CONTRIBUTING.md) — Onboarding map, development workflow, benchmarks, code generation, and `.arb` translation guide.
- [**SECURITY.md**](SECURITY.md) — Vulnerability reporting process, SignPath code signing policy, and opt-in network/privacy security model.
- [**SUPPORT.md**](SUPPORT.md) — Bug reporting, diagnostic log export, feature requests, and community support channels.
- [**NOTICE**](NOTICE) & [**TRADEMARK.md**](TRADEMARK.md) — Third-party attributions and InkNotes name/logo branding policy.
- [**CODE_OF_CONDUCT.md**](CODE_OF_CONDUCT.md) — Community standards and collaboration guidelines.
- [**AGENTS.md**](AGENTS.md) — Strict non-regression invariants, verification gates, and rules for contributors and AI coding agents.

---

## License

InkNotes is free software licensed under the **Mozilla Public License 2.0 (MPL-2.0)**. See [LICENSE](LICENSE) for the full text.

Releases up to `v0.9.8` remain licensed under GPLv3 for recipients; all development after `v0.9.8` is licensed under MPL-2.0.

See also [NOTICE](NOTICE) for third-party attributions, [TRADEMARK.md](TRADEMARK.md) for name and logo usage guidelines, and [SUPPORT.md](SUPPORT.md) for support channels.
