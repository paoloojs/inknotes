# Changelog

All notable changes to **InkNotes** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.0] - 2026-11-29

### Added

- **Milestone 9 — Navigation, Search & PDF Reading:**
  - **3-Tab Editor Sidebar (`Pages` | `Outline` | `Bookmarks`):** Added drag-and-drop page reordering (`ReorderableListView.builder` with persisted order), manual page outline headings (`PageSidecarData.outlineTitle`, backwards-compatible sidecar JSON), and automatic hierarchical PDF Table of Contents loaded via `pdfrx` (`PdfDocument.loadOutline`) that stays synchronized across page reorderings.
  - **"Jump to Page N" Dialog (`Ctrl+G`):** Accessible from the toolbar page indicator, page menu, and `Ctrl+G` shortcut with `1..N` range validation.
  - **Debounced Async In-Notebook Search (`Ctrl+F`):** Floating search overlay scanning manual outline headings, text boxes, sticky notes, and cached PDF page text (`pdfrx` `loadText`) case-insensitively with context snippets, match navigation, and automatic lazy hydration of unvisited pages.
  - **Screen-Only PDF Reading Filters (`Original` / `Night` / `Sepia`):** Persisted in `preferences.json` and applied strictly on screen via `ColorFilter.matrix` on `PdfPageLayer` without re-rasterizing PDFium bitmaps or altering vector PDF exports.
- **Tools, 2D/3D STEM Shapes & Universal Rotation:**
  - **3 Independent Configurable Pens (`Pen 1` / `Pen 2` / `Pen 3`):** Each slot independently stores its pen type, line style (`Solid` / `Dashed` / `Dotted`), per-slot *Hold for straight line* toggle, thickness, stabilization, and saved custom colors, backed by a live sine-wave preview popover.
  - **Pure-Flutter HSV + Hex Color Picker & Live-Preview Highlighter Popover:** Added an offline HSV wheel + Hex input color dialog and a live-preview Highlighter configuration popover.
  - **21-Shape 2D & 3D STEM Library:** Expanded preset shapes to 12 2D primitives and 9 3D STEM solids with dashed hidden back edges, a 2-page shape popover with fill / no-fill controls, and a 7-action contextual floating shape toolbar.
  - **Universal Rotation with Magnetic `15°` Snap:** Enabled smooth continuous rotation with magnetic `15°` snapping, live degree readout, and atomic Undo/Redo across both Lasso selections (handwriting, Hold-to-Shape strokes, and mixed object selections) and direct selection of all page objects (`Shape`, `Text`, `Sticky Note`, `Image`) with faithful rotated rendering in PNG region screenshots and vector PDF export.

### Changed

- **Performance — Unified `IncrementalStrokeOutlineBuilder` stages:** Unified causal streaming, live `tail()`, and committed `finish()` paths via checkpoint/rollback in `outline_builder.dart` (reduced from 1151 to 786 lines with zero duplicate stage formulas, guarded by the T5 no-side-effects invariant, achieving `4.16×` faster `finish()` on 5000-point strokes).
- **Responsive 3-Zone Anti-Clipping `EditorToolbar`:** Reorganized the editor toolbar into 3 responsive zones with mouse-wheel horizontal scrolling and removed redundant inline color swatches.
- **Architecture — `PageObjectsBridge` migration:** Completed migration of page-object callbacks from `CanvasController` to `PageObjectsBridge`.

### Fixed

- **Binary Codec Hardening:** Added preventive bounds-checking in `InkBinaryCodec.decode` so truncated or corrupted `.ink` payloads fail cleanly with a strict `FormatException`.
- **Localization Cleanup:** Removed remaining hardcoded Italian domain labels in favor of ARB-localized strings.
- **Lasso Rotation Handle Accessibility:** Fixed `LassoFloatingToolbar` overlapping the Lasso rotation handle by automatically positioning the toolbar clear of the handle across all viewport bounds, zoom levels, and page rotations.
- **Lint & Verification:** Enabled the `unawaited_futures` lint rule with 0 analyzer issues and 202/202 passing tests.

## [0.2.1] - 2026-11-29

### Fixed

- **Focus-independent keyboard shortcuts:** Registered editor shortcuts (`Ctrl+Z`, `Ctrl+Y` / `Ctrl+Shift+Z`, and Quick Pen Slots `1` / `2` / `3`, including numpad) via `HardwareKeyboard.instance.addHandler(...)` so shortcuts continue working reliably after clicking toolbar buttons, popovers, or canvas areas while staying safely suppressed inside `EditableText`, inactive routes, and Read-Only mode.
- **Zero toolbar layout shift on autosave:** Relocated `ToolbarSaveStatusBadge` out of the main tools row into a dedicated fixed-size corner slot (`SizedBox` + `AnimatedOpacity`), eliminating button reflow during `idle` → `saving` → `saved` transitions.
- **Live-to-committed ink parity:** Eliminated live chunk joint artifacts and double anti-aliasing seams, achieving pixel-mask parity (`live == committed` with `maskMismatch = 0`, verified by automated T2/T3 raster tests).

### Changed

- **Performance — Causal incremental stroke outline builder:** Added `IncrementalStrokeOutlineBuilder` with causal prefix-stability for live stroke rendering (`4.5x–6.1x` faster live outline updates on long strokes, guarded by T0/T1/T2/T3 regression invariants).
- **Architecture — Modular `CanvasController` facade & sessions:** Refactored `CanvasController` into a thin facade/router delegating ephemeral pointer gestures to `GestureSession` implementations (`StrokeSession`, `EraserSession`, `LassoGestureSession`, `ShapeCreateSession`, `LaserSession`) and persistent tool state to dedicated controllers (`LaserTrail`, `EraserHover`, `LassoSelectionController`), backed by 157/157 passing tests including full characterization coverage.

## [0.2.0] - 2026-11-29

### Added

- **Milestone 6 — Precision Eraser:**
  - Pressure-preserving stroke splitting (`PrecisionEraser`) that cuts strokes cleanly along the eraser path without distorting remaining segments.
  - *Highlighters only* erase filter to remove highlighting while leaving pen ink intact.
  - *Auto-deselect* option to automatically return to the previously active writing instrument on pointer up.
  - Bi-color eraser cursor clearly distinguishing Precision mode from Whole-Stroke mode.
  - Compact eraser settings popover with quick size presets, mode switch, and filters.
- **Milestone 7 — Advanced Lasso & Object Lock:**
  - Freehand and rectangular lasso selection modes, proportional resize and rotation handles, floating action toolbar, region screenshot export, and per-object lock support.
- **Milestone 8 — Editor Ergonomics & Focus Controls:**
  - **3 Quick Pen Slots** persisted in `preferences.json` with context-aware `1` / `2` / `3` keyboard shortcuts automatically disabled inside any `EditableText`.
  - **Read-Only Mode** toggle in the editor toolbar routing all pointer inputs (mouse, touch, stylus) strictly to safe viewport scrolling and zooming.
  - **Lock Zoom** toggle in the floating zoom pill (persisted in preferences) freezing the zoom scale so 2-finger drags and `Ctrl+wheel` act as pure pan/scroll.
  - **Keep Screen On** toggle backed by `wakelock_plus` behind a testable `ScreenWakeLockService` abstraction with automatic release on editor exit (`dispose`) and persisted preference.
  - Discreet zero-canvas-rebuild autosave status indicator (*Saving…* / *Saved*) driven by a dedicated `NotebookSaveStatus` notifier.
  - 4-edge directional **"Back to page"** pill (`↑` / `↓` / `←` / `→` when the active page moves `> 40px` off-screen) with smooth `280ms` `Curves.easeOutCubic` camera re-centering in `ViewportController`.
- **Ink Engine Regression & Resilience Suite:**
  - Added pure-Dart invariant tests (`test/core/ink_engine_invariants_test.dart`) guarding `committed == live` stroke parity, `INK1` codec round-trip and malformed-input safety, and a 500-point pipeline micro-benchmark.

### Changed

- Updated `README.md` with a Platform Support matrix, transparent architecture highlights, and removal of stale screenshot placeholder text.
- Refined `AGENTS.md` with two-tier verification gates (Fast Gate vs. Full Gate), explicit GPLv3-compatible dependency policy, and aligned platform parity guidance.

## [0.1.0] - 2026-11-28

Initial open-source release covering **Milestones M1–M5**.

### Added

- **Pure-Dart Vector Ink Pipeline (`lib/core/ink_engine/`):**
  - Calibrated writing tools (**Fountain Pen**, **Ballpoint**, **Brush Pen**, **Pencil**) and translucent **Highlighter** rendered beneath committed pen ink with zero lift-off jump.
  - Zero-lag default input path (`streamline = 0.0`, `1.0` px micro-jitter gate, `[0.2, 0.6, 0.2]` interior spatial pass) with optional exponential One-Euro stabilization ramp, hardware pressure/tilt support, velocity fallback, solid/dashed/dotted line styles, Scribble-to-erase, Hold-to-Shape snapping, Whole-Stroke Eraser, Lasso, and ephemeral Laser Pointer.
  - O(1) incremental live stroke baking for long pen strokes, lossless pen-up commit, and versioned ZLib-compressed `INK1` (v1/v2/v3) binary stroke serialization.
- **Multi-Page Editor & PDF Annotation:**
  - Continuous vertical/horizontal scrolling, lazy page hydration, bounded LRU `ui.Picture` caching, native palm rejection, and floating zoom controls.
  - Local PDF import powered by `pdfrx` (PDFium) and vector PDF export (single page or full notebook, with template and background toggles).
  - Vector paper templates (Blank, Lined, Wide Ruled, Grid, Fine Grid, Dotted, Hexagonal) on White, Cream, and Dark paper with adaptive ink.
  - Rich page objects (Preset Shapes, Text Boxes, Sticky Notes, Images rendered beneath ink), thumbnails drawer with bookmarks/rotation/duplication, and unified per-page Undo/Redo.
- **Offline-First Local Library & Preferences:**
  - Nested folders, favorites, search, sorting, recoverable Trash, Drift SQLite database, atomic `.ink`/`.json` storage with POSIX relative paths, and rotating local backups.
  - Persisted editor preferences (`preferences.json`), Light/Dark/System themes, and multilingual UI (**English** and **Italian**) with instant in-app switching.
- **Windows Distribution:**
  - Windows (x64) Inno Setup installer (`.exe`), portable archive (`.zip`), `SHA256SUMS.txt`, and automated GitHub Releases workflow.

[Unreleased]: https://github.com/paoloojs/inknotes/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/paoloojs/inknotes/compare/v0.2.1...v0.3.0
[0.2.1]: https://github.com/paoloojs/inknotes/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/paoloojs/inknotes/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/paoloojs/inknotes/releases/tag/v0.1.0
