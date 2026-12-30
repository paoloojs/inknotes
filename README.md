# InkNotes

[![CI](https://github.com/paoloojs/inknotes/actions/workflows/ci.yml/badge.svg)](https://github.com/paoloojs/inknotes/actions/workflows/ci.yml)
[![Version](https://img.shields.io/badge/Release-v1.0.4-2563EB)](https://github.com/paoloojs/inknotes/releases/tag/v1.0.4)
[![License: MPL 2.0](https://img.shields.io/badge/License-MPL_2.0-brightgreen.svg)](LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-3.50%2B-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Platforms](https://img.shields.io/badge/Platform-Windows%20x64%20%7C%20Android%20arm64%20%7C%20Linux%20x64%20%7C%20macOS-475569)](#platform-support)

**InkNotes** is a lightweight, **offline-first** handwritten note-taking, infinite whiteboard, and PDF annotation app built with Flutter for **Windows, Android, Linux, and macOS**. Tailored for engineering, mathematics, and STEM workflows, it pairs a pure-Dart vector ink engine with hardware stylus pressure & tilt support, virtual drafting tools, offline LaTeX equations, and local SQLite + compressed `.ink` storage — with zero accounts, zero cloud lock-in, and zero telemetry.

---

## Why InkNotes?

- **100% Offline-First & Zero Telemetry:** No accounts, no subscriptions, no analytics SDKs, and no background network traffic — your notes stay on your device in plain local files, with strictly opt-in user-owned sync (`.inkpack`, Syncthing folder, WebDAV, or Google Drive) and a manual on-demand update check ([PRIVACY.md](PRIVACY.md)).
- **Open, Documented File Format (`INK1`):** Strokes are stored in a compact, versioned ZLib-compressed binary format (`INK1` v1–v4, including compact per-point timestamps) alongside human-readable JSON sidecars, atomic sync manifests/tombstones, and a strictly local SQLite index ([docs/FILE_FORMAT.md](docs/FILE_FORMAT.md)).
- **Built for Engineering & STEM Workflows:** Calibrated pressure-sensitive pens, **Zoombox** magnified writing window with auto-advance, **Two-Page Spread View**, **Reusable Vector Elements Library** & **Internal Hyperlinks**, Precision Eraser, Hold-to-Shape (including Arrows), Parametric 2D/3D STEM Shapes Pack, Virtual Ruler / Set Squares (`45°` & `30°/60°`) / Protractor, Vertical Insert Space (`SpaceCut`), Infinite Whiteboards, pure-Dart Offline LaTeX Equations (with bundled STIX Two Math) & Study Tape, password-protected PDF support with flexible/bulk/rasterized PDF export, and procedural STEM vector templates.
- **Lightweight Pure-Dart Ink Engine & Zoom Raster Cache:** Zero-lag default input path (`streamline = 0`), optional isotropic 2D One-Euro stabilization, Centripetal Catmull-Rom curves, O(1) incremental live stroke baking, and a resolution-aware `PageStrokeCache` (`ui.Image` offscreen cache capped at `2048px`) for fluid zooming even on dense scribbles — with zero embedded WebViews or heavyweight ML runtimes.
- **Free & Open Source (MPL-2.0):** Clean-room architecture designed for longevity and community ownership.

---

## Platform Support

InkNotes distributes pre-built releases on [GitHub Releases](https://github.com/paoloojs/inknotes/releases) for **Windows (x64)**, **Android (`arm64-v8a`)**, **Linux (x64)**, and **macOS**:

| Platform | Status | Notes |
| :--- | :--- | :--- |
| **Windows (x64)** | **Primary / Pre-built Releases** | Locally verified primary target. Installer (`InkNotes-<version>-windows-setup.exe`, no admin required) & Portable Archive (`InkNotes-<version>-windows-x64.zip`) on [GitHub Releases](https://github.com/paoloojs/inknotes/releases). |
| **Android (`arm64-v8a`)** | **Supported / Pre-built APK (v0.6.0+)** | Native stylus optimization (side-button latch, post-stylus palm cooldown, 2/3-finger Undo/Redo), Split View with adaptive 2-row toolbar, Scoped Storage (`content://`) intents, and `arm64-v8a` Release APK (`InkNotes-<version>-android-arm64.apk`) on [GitHub Releases](https://github.com/paoloojs/inknotes/releases). **F-Droid submission in preparation** (`packaging/fdroid/io.github.paoloojs.inknotes.yml`). |
| **Linux (x64)** | **Pre-built GitHub Releases** | AppImage (`InkNotes-<version>-linux-x64.AppImage`) & Portable Tarball (`InkNotes-<version>-linux-x64.tar.gz`) on [GitHub Releases](https://github.com/paoloojs/inknotes/releases). Core logic is pure-Dart with POSIX relative paths; stylus hardware coverage is community-tested. |
| **macOS** | **Experimental (Pre-built DMG)** | Disk Image (`InkNotes-<version>-macos.dmg`) on [GitHub Releases](https://github.com/paoloojs/inknotes/releases). Explicitly **experimental** until CI runners, App Sandbox entitlements, and physical hardware are verified (unsigned/unnotarized; requires right-click → Open on first launch; see [docs/DEVICE_MATRIX.md](docs/DEVICE_MATRIX.md)). |

---

## Download

Pre-built binaries for all supported platforms are published on the [**GitHub Releases**](https://github.com/paoloojs/inknotes/releases) page alongside a unified `SHA256SUMS.txt` checksum file covering every release artifact:

- **Windows (x64):** Installer (`InkNotes-<version>-windows-setup.exe`, no admin required) and Portable Archive (`InkNotes-<version>-windows-x64.zip`).
- **Android (`arm64-v8a`):** Pre-built APK (`InkNotes-<version>-android-arm64.apk`). *F-Droid submission is in preparation (`packaging/fdroid/io.github.paoloojs.inknotes.yml`).*
- **Linux (x64):** AppImage (`InkNotes-<version>-linux-x64.AppImage` — mark executable with `chmod +x InkNotes-<version>-linux-x64.AppImage` and run) and Portable Tarball (`InkNotes-<version>-linux-x64.tar.gz`).
- **macOS:** Disk Image (`InkNotes-<version>-macos.dmg` — mount the DMG and drag `InkNotes.app` into `/Applications`).

<!-- Ready to activate once microsoft/winget-pkgs#498114 is merged:
### Install via Windows Package Manager (`winget`)

```powershell
winget install paoloojs.InkNotes
```
-->

> **Windows SmartScreen & Checksum Verification:** Because open-source Windows builds are currently unsigned while SignPath Foundation code signing is being onboarded, Windows may show a SmartScreen warning on first run — click **More info → Run anyway** to launch InkNotes. Always verify downloads for any platform against the unified `SHA256SUMS.txt` file attached to each release; see [SECURITY.md](SECURITY.md) for our code signing and security policy.

> **macOS First Launch (Gatekeeper):** Because macOS builds are currently not Apple-notarized, macOS Gatekeeper may block the app on first launch. To open it, **Right-click (or Control-click) `InkNotes.app` → Open → Open**, or allow it under **System Settings → Privacy & Security**.

---

## Features

Implemented through **Milestone M20 (`v1.0.4`)** (see [ROADMAP.md](ROADMAP.md) for the full M1–M20 plan and `v1.0.4` → `v2.0` roadmap, and [CHANGELOG.md](CHANGELOG.md) for `v0.9.2`–`v1.0.4` hardening, `MPL-2.0` + `DCO 1.1` governance, direct object editing & Lasso parity, compact responsive toolbar, auto-grow rich text boxes, Zoombox object parity, zero-streak OKLCH highlighter, proportional hover cursor & `StylusProbe`, palm-first rollback, Elements sync parity, BiDi/RTL accessibility, desktop file associations, SBOM/SLSA/Winget release automation, and `v1.0.1`–`v1.0.4` stylus, cross-page handoff, universal Lasso OBB, pinch-zoom/undo polish, storage/credential security, editor lifecycle/rich-text/read-only, stroke cache/PDF/view parity, and concurrent sync/library/backup hardening):

- **Pure-Dart Ink Engine & Zoom Performance (`core/ink_engine` + `PageStrokeCache`)**
  - 4 calibrated writing instruments (**Fountain Pen**, **Ballpoint**, **Brush Pen**, **Pencil**) across **3 independent Quick Pen Slots (`1`/`2`/`3`)**, plus translucent **Highlighter** rendered beneath pen ink with zero lift-off jump.
  - Hardware stylus pressure & tilt support (with velocity fallback for mouse/non-pressure devices), one-tap thickness presets, optional stabilization ramp, and solid/dashed/dotted line patterns.
  - **O(1) incremental live stroke baking** for long continuous strokes, lossless commit (`committed == live`, with zero destructive decimation on pen-up), and resolution-aware offscreen **`PageStrokeCache`** (`ui.Image` capped at `2048px` with debounced post-zoom sharpening and active-stroke isolation) eliminating pinch-zoom lag even on dense scribbles.
  - **Precision Eraser (M6)** with pressure-preserving stroke splitting, *Highlighters only* filter, *Auto-deselect*, bi-color cursor, and compact popover — alongside **Whole-Stroke Eraser** and **Scribble-to-erase** (optionally including shapes & highlighters).
  - **Hold-to-Shape (M15)** snapping (lines, freehand **Arrows**, circles, polygons with single-loop hull anti-false-positive guard and tangent-guided closure), **Advanced Lasso (M7)** (freehand/rectangular/tap selection, per-type filters, full-selection toggle, resize/rotate handles, object lock, cross-page clipboard, PNG screenshot, and screen-space floating toolbar), and ephemeral **Laser Pointer**.
  - **Stylus Optimization, Palm Cooldown & Multi-Finger Gestures (M16):** Software routing separates `PointerDeviceKind` (stylus/mouse drawing vs touch pan & pinch-to-zoom) with configurable **post-stylus palm rejection cooldown (`0–1500 ms`)**, **stylus side-button latch** (hold-to-erase / hold-to-lasso via `PointerEvent.buttons` and Bluetooth/USI `KeyEvent`s with non-blocking latch badge), configurable **2-finger tap (`Undo`) / 3-finger tap (`Redo`)**, smooth touch fling inertia, **Read-Only** mode, **Lock Zoom**, **Keep Screen On**, and a dedicated floating zoom pill. *(See [Palm Rejection Behavior](#palm-rejection-behavior) below.)*
- **Reusable Vector Elements Library & Internal Hyperlinks (M20 — `v0.9.0`–`v0.9.1`)**
  - **Reusable Vector Elements Library:** Save Lasso selections, LaTeX equations, and STEM shapes as lossless local vector assets (`INK1`-backed, stored atomically under `<supportDir>/elements/`), search and filter by category, and stamp onto any page with unified Undo/Redo.
  - **Internal Hyperlinks:** Link text, shapes, or regions to target pages within the same notebook or across notebooks (`InternalLinkPageObject`), with navigation back-stack, floating **Back** pill, broken-link detection, and vector/raster PDF export parity.
  - **Bundled STIX Two Math & Canvas Workflow Upgrades (`v0.9.0`–`v0.9.1`):** Bundled `STIXTwoMath-Regular.ttf` (SIL OFL 1.1) with extended STEM LaTeX (`matrix`/`pmatrix`/`bmatrix`/`vmatrix`/`cases`, math accents, `\binom`, `\mathbb`, stacked display limits), **Cross-Page Lasso Transfer** with `O(1)` unclipped drag preview, and opt-in **Fit-Zoom Cardinal Scroll Lock**.
- **Power Writing & Reading Layouts (M19)**
  - **Zoombox (Magnified Writing Window):** Bottom-anchored magnified writing panel (`2.0x–4.0x`, default `2.5x`) with exact bidirectional `panelToPage` / `pageToPanel` coordinate mapping, a draggable/resizable target frame overlay on the active page, quick controls (`←`, `→`, `↵`, Auto-Advance toggle, `-`/`+` zoom, close), and an optional right-edge **Auto-Advance** zone that smoothly steps forward (keeping 25% context overlap) and automatically performs a **carriage return** at the right margin.
  - **Two-Page Spread View:** Side-by-side book layout (`(0, 1)`, `(2, 3)`, handling odd last pages cleanly) with persisted layout preference, pair navigation (`1–2 / 6`, `5 / 5`), full-spread pinch-zoom & pan reusing `PageStrokeCache`, and **automatic active-page focus** when touching or writing with a stylus on either the left or right page (automatically forced to single-page on Infinite Whiteboards).
- **Offline-First Sync, Portable Backups & Manual Update Checker (M18–M18.5)**
  - **Portable `.inkpack` Archives:** Lossless ZIP backup and non-destructive restore of single notebooks or the full library (`.ink`, sidecars, `source.pdf`, images, and `manifest.json` with SHA-256 verification, anti-zip-slip, and `256 MB` decompression cap), also importable directly from the Library Speed-Dial FAB.
  - **Cross-Device Sync (`SyncRemoteProvider`):** Deterministic per-notebook manifests with SHA-256 page/asset hashes, 3-way page merge with non-destructive **`[Conflict]`** copies, and persistent **Tombstone Sync** (`notebooks/<id>.tombstone.json`) propagating permanent deletions cleanly while preserving strictly newer offline edits — keeping `library.sqlite` strictly local.
  - **User-Owned Sync Adapters (100% Opt-In, Pure Dart):** **Syncthing-safe local folder**, manual **WebDAV** (HTTPS), and optional **Google Drive** (OAuth 2.0 PKCE + REST v3 supporting hidden `drive.appdata` or visible `InkNotes` `drive.file` folder, with automatic session disconnect on scope change). All sync secrets (WebDAV password, Google Drive OAuth tokens, and optional custom client secret) are persisted via OS-native **`SecureCredentialStore`** (Android Keystore, Windows DPAPI, macOS Keychain, Linux SecretService) with automatic session-only in-memory fallback — never in `sync_preferences.json`.
  - **Manual Update Checker:** Opt-in *"Check for updates"* button in Settings performing a single anonymous HTTPS `GET` to GitHub Releases (`releases/latest`) only when tapped — zero background checks.
- **STEM & Layout Tools (M11–M15)**
  - **Vertical Insert Space (`SpaceCut`, M11):** Drag a horizontal cut line downward to open space or upward to compact space (with safe clamping preventing `y < 0` or overlaps), shifting all strokes and unlocked `PageObject`s together in a single atomic Undo/Redo step with zero-`setState` live preview while leaving PDF backgrounds untouched.
  - **Virtual Ruler, Set Squares & Protractor (M12):** Pure-Dart geometric snapping engine (`ruler_engine.dart`) featuring a draggable/rotatable **Ruler** (`cm`/`mm` zoom-adaptive ticks, magnetic `0°/45°/90°` snapping), **`45°/45°` & `30°/60°` Set Squares** (3-edge snapping), and **Protractor** (`0°–180°` radial dial, arc + base snapping), with quick-tap `+45°`/`+90°` rotation, live `cm`/`°` readout, and O(1) zero-overhead bypass when hidden.
  - **Infinite Whiteboard (`whiteboard`, M13):** Unbounded 2D canvas supporting arbitrary negative and positive coordinates for strokes, `PageObject`s, eraser, lasso, and geometry tools; viewport-aligned infinite background ruling, extended **`15%–500%` zoom**, **Fit to content** (`F`), optional interactive **Minimap** (`M`), and **content-aware multi-page A4 tiled PDF export** reusing the existing `INK1` (`v1–v4`) format losslessly.
  - **Offline LaTeX Equations & Study Tape (M14):** Pure-Dart offline LaTeX equation renderer (`EquationPageObject`, shortcut `Q`) with live preview, STEM symbol chips, and vector PDF export; active-recall **Study Tape** (`TapePageObject`, shortcut `K`) with tap-to-reveal in Edit & Read-Only modes and per-page Show/Hide All toggle.
  - **Parametric STEM Shapes Pack & Flexible/Bulk PDF Export (M15):** Vector Cartesian coordinate axes (4-quadrant / 1st-quadrant), directed vectors, curly brackets, and interactive multi-vertex polylines; custom PDF page ranges (`All`, `Current`, `Bookmarked`, custom `1-5`), Study Tape export modes, optional **Rasterized PDF Export**, and **Bulk PDF Export** directly from the Library.
- **Native Android Tablet Support (M16–M17)**
  - Native **`arm64-v8a` Release APK** with `VIEW` / `SEND` / `SEND_MULTIPLE` intent filters for `.pdf` and `image/*` files using **Scoped Storage (`content://`)** without legacy storage permissions.
  - **Password-Protected PDF** unlock dialog with strictly in-memory session password caching, **Multi-Instance Split View** with an adaptive **2-row compact editor toolbar** (`width < 680 px`) and clamped scrollable tool popovers, mobile-clean tooltips (desktop shortcuts hidden on Android/iOS), `hasFragileUserData="true"`, and `largeHeap="true"`.
- **Multi-Page Notebooks & PDF Annotation (M1–M10)**
  - Continuous vertical or horizontal scrolling across multi-page notebooks with lazy `±2` page hydration, bounded **LRU `ui.Picture` caching**, and a 4-edge directional **"Back to page"** pill.
  - High-resolution local PDF import powered by `pdfrx` (PDFium), screen-only **PDF reading filters** (*Original* / *Night* / *Sepia*), and crisp **vector PDF export** (full notebook or single page, aligned between Library and Editor).
  - 3-tab editor sidebar (**Pages** with drag-and-drop reorder, **Outline** with manual headings + automatic PDF Table of Contents, and **Bookmarks**), **"Go to page N"** (`Ctrl+G`), and async **in-notebook search** (`Ctrl+F`) across text boxes, sticky notes, outline titles, and PDF text.
  - Page size presets (**A4**, **A5**, **US Letter**, **16:9** in Portrait/Landscape) and procedural vector templates (**Blank**, **Lined**, **Wide Ruled**, **Grid**, **Fine Grid**, **Dotted**, **Hexagonal**, **Engineering Grid 5×5**, **Isometric**, **Cornell**) on **White**, **Cream**, or **Dark** paper with adaptive ink.
- **Rich Page Objects**
  - Insert, lock, rotate, and manipulate **21 Preset 2D/3D STEM Shapes**, **Text Boxes**, **Sticky Notes**, and **Images** (image rasters render beneath ink so you can write and highlight directly over diagrams and screenshots).
  - Unified per-page **Undo/Redo** (`Ctrl+Z` / `Ctrl+Y`) across ink strokes, `SpaceCut` shifts, and page objects.
- **Offline-First Local Library & Versioned Storage**
  - **Speed-Dial FAB & Dedicated Creation Dialogs:** Animated `+` Speed-Dial FAB (*New notebook*, *New infinite whiteboard*, *Import PDF*, *Import backup (.inkpack)*), dedicated Notebook/Whiteboard creation flows, **custom HSV/Hex cover colors** with WCAG adaptive text/icon contrast, **Grid / List view** toggle, **Pinned Notes**, **Keep Folders on Top**, nested folders, favorites filter, search, **file-type sorting** (*Notebook → Whiteboard → PDF*), recoverable **Trash**, and automatic rotating local **SQLite** backups.
  - Hardened atomic writes with `.bak` rolling snapshots, `.tmp` startup recovery, `.corrupt.*` quarantine (with `128 MB` `InkPayloadTooLargeException` separation), ZLib-compressed **versioned `INK1` binary codec** (`v1–v4` backwards-compatible `.ink` page files), additive `.json` sidecars, and POSIX-normalized relative paths.
  - **Local Storage & Encryption Status:** Notebooks, `.ink` files, `.json` sidecars, imported PDFs, and `library.sqlite` are stored locally without application-level encryption at rest (relying on your OS/device storage encryption; optional app lock and at-rest encryption are planned for `v1.3`).
  - Persisted editor preferences (`preferences.json`), **Dark / Light / System** themes, **Zen / Fullscreen** mode (`F11`), context-aware keyboard shortcuts + `?` help dialog, and **Multilingual UI (English & Italian)** with instant in-app switching.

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

## Screenshots

| Library | Editor & Ink Canvas |
| :---: | :---: |
| ![Library view](docs/screenshots/Library.png) | ![Editor canvas](docs/screenshots/Editor.png) |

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
