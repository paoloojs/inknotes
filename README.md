# InkNotes

[![CI](https://github.com/paoloojs/inknotes/actions/workflows/ci.yml/badge.svg)](https://github.com/paoloojs/inknotes/actions/workflows/ci.yml)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-3.50%2B-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Platforms](https://img.shields.io/badge/Platforms-Windows%20%7C%20Linux%20%7C%20macOS%20%7C%20Android-475569)](#platform-support)

**InkNotes** is a lightweight, offline-first handwritten note-taking and PDF annotation app built with Flutter. Designed for engineering, mathematics, and STEM workflows, it combines a low-latency pure-Dart ink pipeline with native stylus palm rejection, hardware pressure support, and local SQLite + compressed `.ink` storage—with zero cloud lock-in or telemetry.

---

## Platform Support

| Platform | Status | Notes |
| :--- | :--- | :--- |
| **Windows** | **Available & Tested** | Installer (`.exe`) & Portable Archive (`.zip`) in [GitHub Releases](https://github.com/paoloojs/inknotes/releases). |
| **Linux / macOS** | **Buildable / Experimental** | Builds from source; not yet stylus-tested. |
| **Android** | **Planned (M16–M17)** | Native Android stylus & touch workflow scheduled in the roadmap. |

---

## Download

Pre-built Windows (x64) binaries — both the **Installer** (`.exe`, no admin required) and the **Portable Archive** (`.zip`) with `SHA256SUMS.txt` — are available on the [**GitHub Releases**](https://github.com/paoloojs/inknotes/releases) page.

> **Windows SmartScreen:** Because open-source builds are currently unsigned, Windows may show a SmartScreen warning on first run — click **More info → Run anyway** to launch InkNotes.

---

## Features

- **Low-Latency Pure-Dart Ink Pipeline (`core/ink_engine`)**
  - 4 calibrated writing instruments (**Fountain Pen**, **Ballpoint**, **Brush Pen**, **Pencil**) plus translucent **Highlighter** rendered beneath pen ink with zero lift-off jump.
  - Hardware stylus pressure & tilt support (with velocity fallback for mouse/non-pressure devices), one-tap thickness presets, optional stabilization ramp, and solid/dashed/dotted line patterns.
  - **O(1) incremental live stroke baking** for long continuous pen strokes and lossless commit (`committed == live`, with zero destructive decimation on pen-up).
  - **Precision Eraser (M6)** with pressure-preserving stroke splitting, *Highlighters only* filter, *Auto-deselect*, bi-color cursor, and compact settings popover — alongside **Whole-Stroke Eraser** and **Scribble-to-erase** (optionally including shapes & highlighters).
  - **Hold-to-Shape** snapping (lines, circles, polygons), **Advanced Lasso** selection, resize/rotate transforms & floating toolbar, and ephemeral **Laser Pointer**.
  - Native **Palm Rejection** distinguishing stylus/mouse from touch pan & pinch-to-zoom, with smooth touch fling inertia and dedicated floating zoom pill.
- **Multi-Page Notebooks & PDF Annotation**
  - Continuous vertical or horizontal scrolling across multi-page notebooks with lazy page hydration and bounded **LRU `ui.Picture` caching**.
  - High-resolution local PDF import powered by `pdfrx` (PDFium) and crisp **vector PDF export** (full notebook or single page, with toggles for paper template and paper background).
  - Vector paper templates (**Blank**, **Lined**, **Wide Ruled**, **Grid**, **Fine Grid**, **Dotted**, **Hexagonal**) on **White**, **Cream**, or **Dark** paper with adaptive ink.
  - Collapsible thumbnails drawer with bookmarks filter, page duplication, 90° rotation, and insert before/after.
- **Rich Page Objects**
  - Insert, lock, and manipulate **Preset Shapes**, **Text Boxes**, **Sticky Notes**, and **Images** (image rasters sit beneath ink so you can write and highlight directly over diagrams and screenshots).
  - Unified per-page **Undo/Redo** (`Ctrl+Z` / `Ctrl+Y`) across both ink strokes and page objects.
- **Offline-First Local Library & Versioned Storage**
  - Nested folders, favorites filter, search, sorting, recoverable **Trash**, and automatic rotating local **SQLite** backups.
  - Atomic ZLib-compressed **versioned `INK1` binary codec** (v1/v2/v3 backwards-compatible `.ink` page files) with additive `.json` sidecars and POSIX-normalized relative paths.
  - Persisted editor preferences (`preferences.json`), **Dark / Light / System** themes, and **Multilingual UI (English & Italian)** with instant in-app switching.

---

## Screenshots

| Library | Editor & Ink Canvas |
| :---: | :---: |
| ![Library view](docs/screenshots/Library.png) | ![Editor canvas](docs/screenshots/Editor.png) |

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
# Windows
flutter build windows --debug
flutter build windows --release

# Linux
flutter build linux --release

# macOS
flutter build macos --release

# Android
flutter build apk --release --target-platform android-arm64
```

---

## Project Documentation

- [**CHANGELOG.md**](CHANGELOG.md) — Release history and notable changes in *Keep a Changelog* format.
- [**ROADMAP.md**](ROADMAP.md) — Incremental development plan across completed and upcoming milestones (3 Pen Slots, Outline/Search, Insert Space, Ruler/Protractor, Infinite Whiteboard, Offline LaTeX, Android Stylus & Offline-First Sync).
- [**CONTRIBUTING.md**](CONTRIBUTING.md) — Pull request guidelines, quality checks, and adding `.arb` translations.
- [**AGENTS.md**](AGENTS.md) — Architecture invariants, verification gates, and rules for contributors and AI coding agents.

---

## License

InkNotes is free software licensed under the **GNU General Public License v3.0 (GPLv3)**. See [LICENSE](LICENSE) for the full text.
