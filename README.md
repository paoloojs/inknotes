# InkNotes

[![CI](https://github.com/paoloojs/inknotes/actions/workflows/ci.yml/badge.svg)](https://github.com/paoloojs/inknotes/actions/workflows/ci.yml)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-3.50%2B-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Platforms](https://img.shields.io/badge/Platform-Windows--first%20%7C%20Linux%2FmacOS%20%28source%29%20%7C%20Android%20%28M16--M17%29-475569)](#platform-support)

**InkNotes** is a lightweight, **Windows-first, offline-first** handwritten note-taking, infinite whiteboard, and PDF annotation app built with Flutter. Tailored for engineering, mathematics, and STEM workflows, it pairs a pure-Dart vector ink engine with hardware stylus pressure & tilt support, virtual drafting tools, and local SQLite + compressed `.ink` storage — with zero accounts, zero cloud lock-in, and zero telemetry.

---

## Why InkNotes?

- **100% Offline-First & Zero Telemetry:** No accounts, no subscriptions, no analytics SDKs, and no cloud lock-in — your notes stay on your device in plain local files.
- **Open, Documented File Format (`INK1`):** Strokes are stored in a compact, versioned ZLib-compressed binary format (`INK1` v1/v2/v3) alongside human-readable JSON sidecars and a standard SQLite index ([docs/FILE_FORMAT.md](docs/FILE_FORMAT.md)).
- **Built for Engineering & STEM Workflows:** Calibrated pressure-sensitive pens, Precision Eraser, Hold-to-Shape, a 21-shape 2D/3D STEM library, Virtual Ruler / Set Squares (`45°` & `30°/60°`) / Protractor, Vertical Insert Space (`SpaceCut`), Infinite Whiteboards, high-DPI PDF annotation with vector PDF export, and procedural STEM vector templates.
- **Lightweight Pure-Dart Ink Engine:** Zero-lag default input path (`streamline = 0`), optional isotropic 2D One-Euro stabilization, Centripetal Catmull-Rom curves, and O(1) incremental live stroke baking — with zero embedded WebViews or heavyweight ML runtimes.
- **Free & Open Source (GPLv3):** Clean-room architecture designed for longevity and community ownership.

---

## Platform Support

InkNotes is currently developed and verified **Windows-first**:

| Platform | Status | Notes |
| :--- | :--- | :--- |
| **Windows (x64)** | **Primary / Pre-built Releases** | Locally verified primary target. Unsigned Installer (`.exe`) & Portable Archive (`.zip`) in [GitHub Releases](https://github.com/paoloojs/inknotes/releases). |
| **Linux / macOS** | **Buildable from Source (Experimental)** | Core logic is pure-Dart with POSIX relative paths; compiles from source, not yet stylus-tested or distributed as pre-built binaries. |
| **Android** | **Planned (M16–M17)** | Native Android stylus optimization (side-button latch, post-stylus cooldown, multi-finger Undo/Redo) and signed `arm64-v8a` APK packaging are scheduled for M16–M17. |

---

## Download

Pre-built **Windows (x64)** binaries — both the **Installer** (`.exe`, no admin required) and the **Portable Archive** (`.zip`) with `SHA256SUMS.txt` — are available on the [**GitHub Releases**](https://github.com/paoloojs/inknotes/releases) page.

<!-- Ready to activate once microsoft/winget-pkgs#498114 is merged:
### Install via Windows Package Manager (`winget`)

```powershell
winget install paoloojs.InkNotes
```
-->

> **Windows SmartScreen & Integrity:** Because open-source builds are currently unsigned while SignPath Foundation code signing is being onboarded, Windows may show a SmartScreen warning on first run — click **More info → Run anyway** to launch InkNotes. Always verify downloads against `SHA256SUMS.txt`; see [SECURITY.md](SECURITY.md) for our code signing and security policy.

---

## Features

Implemented through **Milestone M13** (see [ROADMAP.md](ROADMAP.md) for the full M1–M20 plan):

- **Pure-Dart Ink Engine (`core/ink_engine`)**
  - 4 calibrated writing instruments (**Fountain Pen**, **Ballpoint**, **Brush Pen**, **Pencil**) across **3 independent Quick Pen Slots (`1`/`2`/`3`)**, plus translucent **Highlighter** rendered beneath pen ink with zero lift-off jump.
  - Hardware stylus pressure & tilt support (with velocity fallback for mouse/non-pressure devices), one-tap thickness presets, optional stabilization ramp, and solid/dashed/dotted line patterns.
  - **O(1) incremental live stroke baking** for long continuous strokes and lossless commit (`committed == live`, with zero destructive decimation on pen-up).
  - **Precision Eraser (M6)** with pressure-preserving stroke splitting, *Highlighters only* filter, *Auto-deselect*, bi-color cursor, and compact popover — alongside **Whole-Stroke Eraser** and **Scribble-to-erase** (optionally including shapes & highlighters).
  - **Hold-to-Shape** snapping (lines, circles, polygons), **Advanced Lasso (M7)** (freehand/rectangular/tap selection, per-type filters, full-selection toggle, resize/rotate handles, object lock, cross-page clipboard, PNG screenshot, and screen-space floating toolbar), and ephemeral **Laser Pointer**.
  - **Pointer-Kind Palm Rejection & Smooth Navigation:** Software routing separates `PointerDeviceKind` (stylus/mouse drawing vs touch pan & pinch-to-zoom) with touch-gesture deferral to avoid accidental erases/spawns during pinch-zoom, smooth touch fling inertia, **Read-Only** mode, **Lock Zoom**, **Keep Screen On**, and a dedicated floating zoom pill. *(See [Palm Rejection Behavior](#palm-rejection-behavior) below for hardware/OS caveats.)*
- **STEM & Layout Tools (M11–M13)**
  - **Vertical Insert Space (`SpaceCut`, M11):** Drag a horizontal cut line downward to open space or upward to compact space (with safe clamping preventing `y < 0` or overlaps), shifting all strokes and unlocked `PageObject`s together in a single atomic Undo/Redo step with zero-`setState` live preview while leaving PDF backgrounds untouched.
  - **Virtual Ruler, Set Squares & Protractor (M12):** Pure-Dart geometric snapping engine (`ruler_engine.dart`) featuring a draggable/rotatable **Ruler** (`cm`/`mm` zoom-adaptive ticks, magnetic `0°/45°/90°` snapping), **`45°/45°` & `30°/60°` Set Squares** (3-edge snapping), and **Protractor** (`0°–180°` radial dial, arc + base snapping), with quick-tap `+45°`/`+90°` rotation, live `cm`/`°` readout, and O(1) zero-overhead bypass when hidden.
  - **Infinite Whiteboard (`whiteboard`, M13):** Unbounded 2D canvas supporting arbitrary negative and positive coordinates for strokes, `PageObject`s, eraser, lasso, and geometry tools; viewport-aligned infinite background ruling, extended **`15%–500%` zoom**, **Fit to content** (`F`), optional interactive **Minimap** (`M`), and **bounding-box vector PDF export** reusing the existing `INK1` v3 format losslessly.
- **Multi-Page Notebooks & PDF Annotation (M1–M10)**
  - Continuous vertical or horizontal scrolling across multi-page notebooks with lazy `±2` page hydration, bounded **LRU `ui.Picture` caching**, and a 4-edge directional **"Back to page"** pill.
  - High-resolution local PDF import powered by `pdfrx` (PDFium), screen-only **PDF reading filters** (*Original* / *Night* / *Sepia*), and crisp **vector PDF export** (full notebook or single page, aligned between Library and Editor).
  - 3-tab editor sidebar (**Pages** with drag-and-drop reorder, **Outline** with manual headings + automatic PDF Table of Contents, and **Bookmarks**), **"Go to page N"** (`Ctrl+G`), and async **in-notebook search** (`Ctrl+F`) across text boxes, sticky notes, outline titles, and PDF text.
  - Page size presets (**A4**, **A5**, **US Letter**, **16:9** in Portrait/Landscape) and procedural vector templates (**Blank**, **Lined**, **Wide Ruled**, **Grid**, **Fine Grid**, **Dotted**, **Hexagonal**, **Engineering Grid 5×5**, **Isometric**, **Cornell**) on **White**, **Cream**, or **Dark** paper with adaptive ink.
- **Rich Page Objects**
  - Insert, lock, rotate, and manipulate **21 Preset 2D/3D STEM Shapes**, **Text Boxes**, **Sticky Notes**, and **Images** (image rasters render beneath ink so you can write and highlight directly over diagrams and screenshots).
  - Unified per-page **Undo/Redo** (`Ctrl+Z` / `Ctrl+Y`) across ink strokes, `SpaceCut` shifts, and page objects.
- **Offline-First Local Library & Versioned Storage**
  - **Grid / List view** toggle, **Pinned Notes**, **Keep Folders on Top**, nested folders, favorites filter, search, sorting, recoverable **Trash**, and automatic rotating local **SQLite** backups.
  - Atomic ZLib-compressed **versioned `INK1` binary codec** (v1/v2/v3 backwards-compatible `.ink` page files) with additive `.json` sidecars and POSIX-normalized relative paths.
  - Persisted editor preferences (`preferences.json`), **Dark / Light / System** themes, **Zen / Fullscreen** mode (`F11`), context-aware keyboard shortcuts + `?` help dialog, and **Multilingual UI (English & Italian)** with instant in-app switching.

---

## Palm Rejection Behavior

InkNotes implements **software-level pointer-kind palm rejection**:

- Input routing (`InputRouter`) inspects Flutter's `PointerDeviceKind` to keep `stylus` / `invertedStylus` (and mouse) on the drawing/editing path while routing `touch` input exclusively to viewport pan and pinch-to-zoom when Palm Rejection is enabled.
- Multi-finger and deferred touch handling prevents accidental marks, object spawns, or erases while starting a pinch-zoom gesture.
- **Hardware proximity-based palm suppression** (ignoring a resting palm before or right after stylus hover/contact) still depends on the host OS and digitizer driver (e.g., Windows Ink). Dedicated **post-stylus palm cooldown (`~900–1500 ms`)** and tablet stylus tuning are scheduled in [**M16**](ROADMAP.md#m16--android-stylus-optimization--multi-finger-gestures).

---

## Performance & Engine Benchmarks

InkNotes' pure-Dart ink engine (`lib/core/ink_engine/`) focuses on keeping the Dart-side geometry path fast and allocation-light (zero-lag default filter + O(1) incremental live chunk baking + bounded LRU `ui.Picture` cache). End-to-end glass-to-ink latency still remains subject to Flutter's standard vsync/frame pacing and the host OS compositor.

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

- **Unsigned Windows binaries (SmartScreen):** Pre-built Windows releases are not yet Authenticode-signed, so Windows SmartScreen prompts on first execution.
- **Android & non-Windows stylus maturity:** Pre-built Android APKs and dedicated Android tablet stylus optimizations are planned for **M16–M17**. Linux and macOS builds compile from source but have not yet been stylus-tested.
- **Flutter frame-pacing latency floor:** While the Dart geometry pipeline runs in ~20 µs/frame on desktop, InkNotes does not yet use OS-specific front-buffer rendering or predictive stylus APIs (such as DirectInk / Android `MotionEvent` low-latency front-buffer), so visual latency follows Flutter's standard frame pipeline.
- **Custom `.ink` storage format:** Page ink is persisted in InkNotes' custom ZLib-compressed `INK1` binary format rather than a generic interchange format (e.g., raw SVG). However, the format is **100% open, versioned (v1/v2/v3), and byte-level documented** in [docs/FILE_FORMAT.md](docs/FILE_FORMAT.md), and every notebook or whiteboard can be exported to standard vector PDF offline.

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

# Linux (experimental)
flutter build linux --release

# macOS (experimental)
flutter build macos --release

# Android (in development — M16–M17)
flutter build apk --release --target-platform android-arm64
```

---

## Project Documentation

- [**docs/ARCHITECTURE.md**](docs/ARCHITECTURE.md) — Layered architecture, real-time ink pipeline, `RepaintBoundary` canvas stack, state boundaries, and persistence design.
- [**docs/FILE_FORMAT.md**](docs/FILE_FORMAT.md) — Byte-level specification of the open `INK1` binary stroke format (v1/v2/v3), page sidecar `.json`, `preferences.json`, and SQLite storage.
- [**docs/RELEASING.md**](docs/RELEASING.md) — Release checklist, versioning, packaging, and artifact verification guide.
- [**ROADMAP.md**](ROADMAP.md) — Incremental development plan across completed milestones (M1–M13) and upcoming releases (M14–M20: Offline LaTeX & Study Tape, Parametric STEM Shapes & Bulk Export, Android Stylus & Packaging, Offline-First Sync, Zoombox & Spread View, Vector Elements & Hyperlinks).
- [**CHANGELOG.md**](CHANGELOG.md) — Release history and notable changes in *Keep a Changelog* format.
- [**CONTRIBUTING.md**](CONTRIBUTING.md) — Onboarding map, development workflow, benchmarks, code generation, and `.arb` translation guide.
- [**SECURITY.md**](SECURITY.md) — Vulnerability reporting process, SignPath code signing policy, and local-first privacy model.
- [**CODE_OF_CONDUCT.md**](CODE_OF_CONDUCT.md) — Community standards and collaboration guidelines.
- [**AGENTS.md**](AGENTS.md) — Strict non-regression invariants, verification gates, and rules for contributors and AI coding agents.

---

## License

InkNotes is free software licensed under the **GNU General Public License v3.0 (GPLv3)**. See [LICENSE](LICENSE) for the full text.
