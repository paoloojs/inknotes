# InkNotes Architecture

This document provides a high-level architectural map of **InkNotes**, explaining how its pure-Dart vector ink engine, high-frequency Flutter canvas, state boundaries, and offline-first local storage fit together.

For byte-level storage specifications (`INK1` binary format, `.json` sidecars, and `preferences.json`), see [FILE_FORMAT.md](FILE_FORMAT.md). For strict non-regression invariants and verification gates, see [../AGENTS.md](../AGENTS.md).

---

## 1. Layered Architecture

InkNotes is structured into four unidirectional layers. The core ink engine under `lib/core/ink_engine/` is **100% pure Dart** with zero Flutter UI imports, making geometry, smoothing, outline generation, hit-testing, and binary serialization independently testable and portable across Windows, Linux, macOS, and Android.

```mermaid
flowchart TD
    App["App Shell (lib/app/ + lib/l10n/)"]

    subgraph Features["Feature Layer (lib/features/)"]
        Library["Library Feature (lib/features/library/)\nFolders, Notebooks, Trash, PDF Import/Export, Backups"]
        Editor["Editor Feature (lib/features/editor/)\nMulti-Page Canvas, Toolbar, Popovers, Page Objects, Search"]
    end

    subgraph Shared["Shared Layer (lib/shared/)"]
        Dirs["AppDirectories (POSIX path resolution)"]
        Wake["ScreenWakeLockService"]
        Theme["AppTheme & ThemeModeNotifier"]
    end

    subgraph Core["Pure-Dart Ink Engine (lib/core/ink_engine/ — zero Flutter UI deps)"]
        Models["models/ (Stroke, StrokePoint, StrokeStyle, PageInkDocument, Geometry)"]
        Pipeline["pipeline/ (StrokeInputFilter, PressureMapper, StrokeSmoother, OutlineBuilder)"]
        Spatial["spatial/ (QuadTree & SpatialIndex)"]
        Tools["tools/ (EraserEngine, LassoEngine, ScribbleDetector, HoldToShapeRecognizer)"]
        History["history/ (InkCommandStack)"]
        Codec["serialization/ (InkBinaryCodec INK1 v1/v2/v3)"]
    end

    App --> Library
    App --> Editor
    App --> Shared
    Library --> Shared
    Library --> Core
    Editor --> Library
    Editor --> Shared
    Editor --> Core
```

### Key Package Boundaries

| Layer | Directory | Responsibility |
| :--- | :--- | :--- |
| **Pure-Dart Ink Engine** | `lib/core/ink_engine/` | Vector geometry, 2D input filtering, pressure/width mapping, Centripetal Catmull-Rom smoothing, causal incremental outline generation, quad-tree hit-testing, tool recognizers, unified undo/redo stack, and `INK1` binary serialization. |
| **Editor Feature** | `lib/features/editor/` | Multi-page continuous viewport, pointer routing & palm rejection, GPU `ui.Picture` ink caching, interactive page objects (`Shape`, `Text`, `StickyNote`, `Image`), responsive 3-zone toolbar, sidebar (Thumbnails / Outline / Bookmarks), and async search. |
| **Library Feature** | `lib/features/library/` | Nested folders, favorites, search/sort, recoverable Trash, Drift SQLite persistence, atomic `.ink`/`.json` storage, rotating SQLite backups, PDF import (`pdfrx`), and vector PDF export (`pdf` via `NotebookExportHelper`). |
| **Shared & App Shell** | `lib/shared/`, `lib/app/`, `lib/l10n/` | Platform storage root (`AppDirectories`), screen wake-lock wrapper, Light/Dark themes (`material_ui` / `cupertino_ui`), and `app_en.arb` / `app_it.arb` localization. |

---

## 2. Real-Time Ink Pipeline & Canvas Layers

### 2.1 Stroke Processing Pipeline

Every live pen or highlighter stroke flows through a causal, single-implementation pipeline designed for zero lag by default and exact visual parity between live rendering and committed ink (`committed == live`, with **no** destructive RDP decimation on `PointerUp`).

```mermaid
flowchart LR
    Raw["Raw PointerEvent\n(120-240 Hz stylus/mouse)"]
    Router["InputRouter\n(Palm rejection, 220ms cooldown,\n0/90/180/270 deg coord map)"]
    Filter["StrokeInputFilter\n(Zero-lag bypass @ 0.45 px OR\nisotropic 2D One-Euro + curvature boost)"]
    Smoother["IncrementalStrokeSmoother\n(Cusp/arc-aware 0.2/0.6/0.2 pass +\nCentripetal Catmull-Rom alpha=0.5)"]
    Pressure["PressureMapper\n(5 calibrated ToolPhysicsProfiles:\nballpoint, fountain, brush, pencil, highlighter)"]
    Outline["IncrementalStrokeOutlineBuilder\n(Unified _advance pipeline,\nO(1) settled chunks + rollback tail/finish)"]
    Cache["PageInkCache & RepaintBoundary\n(Live baked Picture + tail ->\nCommitted ui.Picture on PointerUp)"]

    Raw --> Router --> Filter --> Smoother --> Pressure --> Outline --> Cache
```

**Stage details:**

1. **`StrokeInputFilter` (`lib/core/ink_engine/pipeline/input_filter.dart`):**
   - **Zero-lag default (`streamline <= 0.001`):** Bypasses temporal filtering completely and passes raw coordinates through a `0.45` logical px spatial distance gate (`zeroLagMinDistance`) to remove hardware micro-jitter while preserving tight 8–12 pt cursive letterforms (`a`, `e`, `o`, `d`, `g`).
   - **Stabilized path (`streamline > 0.001`):** Applies an isotropic 2D One-Euro filter (`_OneEuroFilter2D`) driven by 2-step Euclidean speed plus a coherent-turn angular-rate boost (active only when consecutive turns share curvature sign) so circular letters never squash flat. `minCutoff` ramps exponentially from `18.0 Hz` down to `1.8 Hz`, and `beta` from `0.12` to `0.015`.
   - **Pressure resolution:** Trusts varying hardware stylus pressure (holding the last valid reading on spurious `0.0` lift-off packets) and falls back to velocity-derived pressure for mouse or non-pressure input when `simulatePressure` is enabled.
2. **`IncrementalStrokeSmoother` (`lib/core/ink_engine/pipeline/stroke_smoother.dart`):**
   - Runs a cusp- and coherent-arc-preserving `[0.2, 0.6, 0.2]` spatial pass on interior `(x, y)` coordinates only (endpoints and pressure untouched): tapers neighbor weights down on sharp cusps (`45° -> 90°`) and coherent tight arcs (`12° -> 24°`).
   - Subdivides segments with exact **Centripetal Catmull-Rom** ($\alpha = 0.5$) interpolation using curvature-adaptive step counts (5–18 subpoints per segment).
3. **`PressureMapper` (`lib/core/ink_engine/pipeline/pressure_mapper.dart`):**
   - Maps normalized pressure, instantaneous stroke velocity, and entry/exit tapers into a physical half-width using `perfect_freehand`-style thinning across 5 calibrated `ToolPhysicsProfile` profiles (`ballpoint`, `fountainPen`, `brushPen`, `pencil`, `highlighter`).
4. **`IncrementalStrokeOutlineBuilder` (`lib/core/ink_engine/pipeline/outline_builder.dart`):**
   - Maintains **one unified stage implementation** (`_advance({required bool endOfStream})`) shared by causal streaming (`add()`), live `tail()`, and committed `finish()` via append-only buffer checkpoint/rollback (zero side effects).
   - Enforces causal stability gates before settling chunks (`chunkSamples = 32`): pressure mode latches after `kPressureLatchPoints = 12` deduplicated raw points, start taper settles once `totalLen >= max(0.35, 5 * baseWidth * taperStartFactor)`, and end taper plus binomial radius/normal lookahead keep the live tip unsettled until confirmed.
   - Opaque solid pen strokes emit immutable `FinalizedChunk` slices baked incrementally into a live `ui.Picture` inside `StrokeSession`, keeping long strokes **O(1) per frame**. Translucent tools (highlighter, pencil), uniform shapes, and dashed/dotted patterns evaluate on the integral path to prevent alpha-overlap or dash-phase seams.

### 2.2 Canvas `RepaintBoundary` Layer Stack

Inside `PageCanvasView` (`lib/features/editor/presentation/widgets/page_canvas_view.dart`), each visible page card isolates heavy layers in separate `RepaintBoundary` subtrees so 120 Hz active strokes never re-rasterize PDFs, templates, committed ink, or page objects:

| Z-Order (Bottom → Top) | Layer | Widget / Painter | Purpose |
| :---: | :--- | :--- | :--- |
| **1a** | PDF Background | `PdfPageLayer` (`pdfrx`) | Renders imported PDF pages with optional screen-only `ColorFilter.matrix` reading filters (`Original` / `Night` / `Sepia`). |
| **1b** | Paper & Template | `PaperTemplatePainter` | Pure-vector paper surface (`White` / `Cream` / `Dark`) and ruling guides (`Blank`, `Dotted`, `Lined`, `Wide Ruled`, `Grid`, `Fine Grid`, `Hexagonal`). |
| **1c** | Image Rasters | `PageImageRasterLayer` | Renders `ImagePageObject` bitmaps **beneath ink** so users can write and highlight directly over diagrams and screenshots. |
| **2a** | Committed Highlighters | `CommittedInkPainter` (`highlightersOnly`) | Draws cached `ui.Picture` from `PageInkCache`. |
| **2a-live** | Live Highlighter | `ActiveHighlighterPainter` | Renders active highlighter strokes **beneath committed pen ink** for zero lift-off jump on `PointerUp`. |
| **2b** | Committed Pens | `CommittedInkPainter` (`pensOnly`) | Draws cached `ui.Picture` from `PageInkCache` (rebuilt only when `document.revision`, `hiddenStrokeIds`, or `isDarkBackground` changes). |
| **2.5** | Page Objects & Handles | `PageObjectsLayer` | Renders shapes, text boxes, sticky notes, plus selection borders, zoom-invariant resize/rotation handles, and contextual mini-toolbars (with image rasters suppressed here since Layer 1c already drew them). |
| **3** | Active Overlay | `ActiveOverlayPainter` | 120 Hz live pen strokes (baked chunks + tail), Hold-to-Shape preview, bi-color eraser cursor, lasso trail/handles, and preset shape creation preview. |
| **3b** | Laser Trail | `LaserPointerPainter` | Dedicated lightweight boundary for the ephemeral fading laser pointer. |

Memory across large notebooks (50–300 pages) is bounded by `PageCacheBudget` (`lib/features/editor/rendering/page_cache_budget.dart`), which caps simultaneously cached `PageInkCache` picture pairs at **12 pages** (LRU eviction) while pinning the active page and its immediate `±1` neighbors.

---

## 3. State Boundaries & Controller Pattern

InkNotes enforces a strict separation between **low-frequency UI/repository state** (Riverpod) and **high-frequency canvas/viewport state** (`ChangeNotifier` / `ValueNotifier`), ensuring zero widget-tree `setState()` rebuilds during pan, zoom, scroll, or `PointerMove`.

```mermaid
flowchart TD
    subgraph Riverpod["Low-Frequency State (Riverpod)"]
        ToolProv["editorToolProvider (EditorToolNotifier)\nPen slots, tool settings, language, filters"]
        LibProv["libraryRepositoryProvider & StreamProviders\nFolders, Notebooks, Trash, Backups"]
        ThemeProv["themeModeProvider (ThemeModeNotifier)"]
    end

    subgraph NotebookCoord["Notebook-Level Coordination (ChangeNotifier)"]
        NbCtrl["NotebookEditorController"]
        Hydr["NotebookHydrationCoordinator\n(Lazy +-2 window + cache pinning)"]
        Auto["NotebookAutosaveCoordinator\n(350ms debounce + serialized _saveChain)"]
        PdfC["NotebookPdfCoordinator\n(pdfrx lifecycle + TOC/Outline)"]
        Ops["NotebookPageOperations &\nNotebookLassoClipboard"]
    end

    subgraph HotPath["High-Frequency Canvas Hot Path (Zero setState)"]
        Viewport["ViewportController\n(Matrix4 transform, fling inertia, culling)"]
        Router["InputRouter\n(Palm rejection, touch pan/pinch, object claim)"]
        Canvas["CanvasController (Thin Facade, implements CanvasHost)"]
        GRouter["CanvasGestureRouter"]
        Sessions["Ephemeral GestureSessions\n(Stroke, Eraser, LassoGesture, ShapeCreate, Laser)"]
        ToolCtrls["Persistent Tool Controllers\n(LaserTrail, EraserHover, LassoSelectionController)"]
        Bridge["PageObjectsBridge\n(Unified Ink + PageObject Undo/Redo)"]
    end

    ToolProv -. "read on PointerDown / watch in toolbar" .-> Router
    LibProv --> NbCtrl
    NbCtrl --> Hydr
    NbCtrl --> Auto
    NbCtrl --> PdfC
    NbCtrl --> Ops
    NbCtrl --> Canvas
    Router --> Viewport
    Router --> Canvas
    Canvas --> GRouter
    GRouter --> Sessions
    Canvas --> ToolCtrls
    Sessions --> Bridge
    ToolCtrls --> Bridge
```

### Architectural Rules for State & UI Modules

- **Thin `CanvasController` facade (`lib/features/editor/state/canvas_controller.dart`):** Owns only page-level infrastructure (`PageInkDocument`, `PageInkCache`, listenables, `CanvasDiagnosticsTracker`, and `PageObjectsBridge`) and exposes the narrow `CanvasHost` interface.
- **One gesture = one `GestureSession` (`lib/features/editor/state/sessions/`):** Ephemeral pointer-gesture state (active points, Hold-to-Shape timers, live transforms, transient erase maps) is encapsulated in `StrokeSession`, `EraserSession`, `LassoGestureSession`, `ShapeCreateSession`, or `LaserSession`, orchestrated by `CanvasGestureRouter` and cleaned up deterministically in `cancel()`.
- **Persistent page-scoped tool state (`lib/features/editor/state/tools/`):** Cross-gesture state lives in `LaserTrail`, `EraserHover`, and `LassoSelectionController` rather than on `CanvasController`.
- **Unified Undo/Redo via `PageObjectsBridge`:** Both ink strokes and `PageObject` mutations (creation, coalesced typing, drag/resize/rotation, lock toggle, scribble-to-erase, and mixed lasso transforms) execute through each page's single `InkCommandStack`.
- **Modular Editor UI:**
  - `EditorToolbar` is decomposed under `lib/features/editor/presentation/widgets/toolbar/` into a 3-zone anti-clipping layout (`ToolbarLeftZone`, `ScrollableToolbarCenter` + `ToolbarCenterTools`, `ToolbarRightZone`) and a centralized `ToolbarPopoverHost`.
  - `PageObjectsLayer` is decomposed under `lib/features/editor/presentation/widgets/page_objects/` (`PageImageRasterLayer`, `PageObjectItem`, `ObjectMiniToolbar`, `RotateStemPainter`).
- **Throttled diagnostics:** `CanvasDiagnosticsTracker` updates `InputDiagnostics` at `>= 100 ms` intervals only when the opt-in diagnostics overlay is active.

---

## 4. Persistence Architecture

All user data lives locally under `<ApplicationSupportDir>/ink_notes/` (`AppDirectories`), combining a relational SQLite index with compact, independently stored binary stroke blobs and JSON sidecars.

```mermaid
flowchart LR
    Editor["NotebookEditorController\n(Autosave 350ms debounce)"]
    Prefs["EditorToolNotifier &\nThemeModeNotifier"]
    Repo["LibraryRepository"]

    subgraph LocalStorage["Local Storage Root (AppDirectories)"]
        SQLite["library.sqlite\n(Drift v2: Folders, Notebooks, Pages)"]
        Backups["backups/library_backup_*.sqlite\n(VACUUM INTO, 6h interval, max 5)"]
        Ink["notebooks/{id}/pages/{pageId}.ink\n(INK1 v3 binary + ZLib level 6)"]
        Sidecar["notebooks/{id}/pages/{pageId}.json\n(PageSidecarData: objects, rotation, bookmark, outline)"]
        Assets["notebooks/{id}/source.pdf,\nassets/{uuid}.{ext}, session.json"]
        AppJson["preferences.json & settings.json"]
    end

    Editor --> Repo
    Repo --> SQLite
    Repo --> Ink
    Repo --> Sidecar
    Repo --> Assets
    SQLite --> Backups
    Prefs --> AppJson
```

### Key Persistence Guarantees

- **Serialized save chain (`NotebookAutosaveCoordinator`):** Debounced ink/sidecar flushes (`350 ms`), page reordering, duplication, and `lastOpenedPageIndex` writes all queue on a single sequential `_saveChain` so concurrent edits never race on disk. If an unhydrated page becomes dirty, it hydrates and merges before writing so existing annotations are never overwritten.
- **Atomic writes:** `.ink`, `.json`, `session.json`, `preferences.json`, `settings.json`, `source.pdf`, and SQLite backup snapshots are written to `<file>.tmp` with `flush: true` before replacing the target file.
- **Self-contained notebooks:** Imported PDFs (`source.pdf`) and images (`assets/<uuid>.<ext>`) are copied into the notebook directory so moving or deleting original external files never breaks annotations.
- **Lazy page hydration:** Opening a notebook reads only SQLite stubs and `session.json`, then hydrates `.ink` and `.json` files lazily for the active page and its `±2` neighbor window (`NotebookHydrationCoordinator`). Full-notebook PDF export and duplication force hydration transparently.
- **Shared PDF export pipeline:** Both Library and Editor PDF exports use `ExportablePageData` and `NotebookExportHelper` backed by `PdfExportService` (`package:pdf`) for identical vector output across ink, shapes, text boxes, sticky notes, images, templates, and page rotation.
- **Rotating local backups:** `DatabaseBackupService` triggers once per session (`autoBackupTriggerProvider`) when more than 6 hours have elapsed since the latest verified backup, running SQLite's online `VACUUM INTO`, validating the 16-byte SQLite header, and retaining the newest 5 snapshots.
