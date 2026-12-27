# InkNotes Architecture

This document provides a high-level architectural map of **InkNotes**, explaining how its pure-Dart vector ink engine, high-frequency Flutter canvas, state boundaries, and offline-first local storage fit together.

For byte-level storage specifications (`INK1` binary format, `.json` sidecars, and `preferences.json`), see [FILE_FORMAT.md](FILE_FORMAT.md). For strict non-regression invariants and verification gates, see [../AGENTS.md](../AGENTS.md).

---

## 1. Layered Architecture

InkNotes is structured into four unidirectional layers. Both the core ink engine (`lib/core/ink_engine/`) and the shared document model (`lib/core/document_model/`) are **100% pure Dart** with zero Flutter UI imports and zero imports from `lib/features/`, making geometry, smoothing, outline generation, hit-testing, page objects, sidecar serialization, and binary serialization independently testable and portable across Windows, Linux, macOS, and Android.

```mermaid
flowchart TD
    App["App Shell (lib/app/ + lib/l10n/)"]

    subgraph Features["Feature Layer (lib/features/)"]
        Library["Library Feature (lib/features/library/)\nFolders, Speed-Dial FAB, Notebooks, Trash, PDF Import/Export, Backups"]
        Editor["Editor Feature (lib/features/editor/)\nMulti-Page & Spread Canvas, Zoombox, PageStrokeCache, Toolbar, Objects, Search"]
        Sync["Sync Feature (lib/features/sync/)\n.inkpack ZIP, SyncRemoteProvider, ManifestSyncEngine, Tombstone Sync, WebDAV & Google Drive"]
        Updates["Updates Feature (lib/features/updates/)\nManual On-Demand GitHub Releases Checker"]
    end

    subgraph Shared["Shared Layer (lib/shared/)"]
        Dirs["AppDirectories (POSIX path resolution)"]
        Wake["ScreenWakeLockService"]
        Theme["AppTheme & ThemeModeNotifier"]
    end

    subgraph Core["Pure-Dart Core Layer (lib/core/ — zero Flutter UI deps)"]
        DocModel["document_model/ (PageObject hierarchy, PageSidecarData, PageConflictMetadata, STEM shapes)"]
        Models["ink_engine/models/ (Stroke, StrokePoint, StrokeStyle, PageInkDocument, Geometry)"]
        Pipeline["ink_engine/pipeline/ (StrokeInputFilter, PressureMapper, StrokeSmoother, OutlineBuilder)"]
        Spatial["ink_engine/spatial/ (QuadTree & SpatialIndex)"]
        Tools["ink_engine/tools/ (EraserEngine, LassoEngine, ScribbleDetector, HoldToShapeRecognizer)"]
        History["ink_engine/history/ (InkCommandStack)"]
        Codec["ink_engine/serialization/ (InkBinaryCodec INK1 v1/v2/v3/v4)"]
    end

    App --> Library
    App --> Editor
    App --> Sync
    App --> Updates
    App --> Shared
    Library --> Shared
    Library --> Core
    Editor --> Library
    Editor --> Shared
    Editor --> Core
    Sync --> Library
    Sync --> Shared
    Sync --> Core
```

### Key Package Boundaries

| Layer | Directory | Responsibility |
| :--- | :--- | :--- |
| **Pure-Dart Ink Engine** | `lib/core/ink_engine/` | Vector geometry, 2D input filtering, pressure/width mapping, Centripetal Catmull-Rom smoothing, causal incremental outline generation, quad-tree hit-testing, tool recognizers, unified undo/redo stack, and `INK1` binary serialization (`128 MB` decompression cap). |
| **Shared Document Model** | `lib/core/document_model/` | Pure-Dart shared page-object, page-style, and sidecar domain (`document_model.dart` barrel): `sealed class PageObject` (`page_object.dart` + modular parts `page_object_json`, `shape_page_object`, `shape_scribble_target`, `text_and_link_page_objects`, `media_and_study_page_objects`), `page_object_enums.dart`, `PageSidecarData` (`page_sidecar_data.dart`), `PageConflictMetadata` (`page_conflict_metadata.dart`), `PageStyle` / `PaperTemplate` / `PageBackground` (`page_style.dart`), and parametric STEM shape geometry (`stem_shape_types.dart`, `stem_shape_builders.dart`, `stem_shapes_geometry.dart`). Consumed unidirectionally by `editor`, `library`, `sync`, `elements`, and `l10n`, eliminating cross-feature imports to `features/editor/domain/`. |
| **Editor Feature** | `lib/features/editor/` | Multi-page continuous viewport, `TwoPageSpreadView`, `ZoomboxOverlay`/`ZoomboxPanel`, pointer routing & palm rejection, GPU `ui.Picture` + `PageStrokeCache` raster ink caching, interactive page objects (`Shape`, `Text`, `StickyNote`, `Image`, `Equation`, `StudyTape`), responsive toolbar, sidebar (Thumbnails / Outline / Bookmarks), and async search. |
| **Library Feature** | `lib/features/library/` | Nested folders, Speed-Dial FAB, custom HSV/Hex covers, file-type sort, favorites, recoverable Trash, Drift SQLite persistence, atomic `.ink`/`.json` storage with `.bak` recovery, rotating SQLite backups, PDF import (`pdfrx`), and vector PDF export (`pdf` via `NotebookExportHelper`). |
| **Sync & Updates Features** | `lib/features/sync/`, `lib/features/updates/` | Offline-first `.inkpack` ZIP backup/restore, `SyncRemoteProvider` adapters (Syncthing folder, WebDAV, optional Google Drive OAuth PKCE), deterministic 3-way `ManifestSyncEngine`, `NotebookTombstoneStore`, and strictly manual GitHub Releases update checks. |
| **Shared & App Shell** | `lib/shared/`, `lib/app/`, `lib/core/platform/`, `lib/core/widgets/`, `lib/l10n/` | Platform storage root (`AppDirectories`), screen wake-lock wrapper, Light/Dark themes (`material_ui` / `cupertino_ui`), shared `CustomColorPickerDialog`, Android intent bridge (`AndroidIntentService`), desktop single-instance file-open bridge (`IncomingFilePathParser`, `DesktopFileOpenService`, `DesktopFileOpenCoordinator`), and `app_en.arb` / `app_it.arb` localization. |

---

## 2. Real-Time Ink Pipeline & Canvas Layers

### 2.1 Stroke Processing Pipeline

Every live pen or highlighter stroke flows through a causal, single-implementation pipeline designed for zero lag by default and exact visual parity between live rendering and committed ink (`committed == live`, with **no** destructive RDP decimation on `PointerUp`).

```mermaid
flowchart LR
    Raw["Raw PointerEvent\n(120-240 Hz stylus/mouse)"]
    Router["InputRouter\n(Palm rejection, 1100 ms cooldown,\n0/90/180/270 deg coord map)"]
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
| **2a** | Committed Highlighters | `CommittedInkPainter` (`highlightersOnly`) | Draws offscreen `ui.Image` from `PageStrokeCache` (capped at `2048px`) with instant `PageInkCache` `ui.Picture` fallback. |
| **2a-live** | Live Highlighter | `ActiveHighlighterPainter` | Renders active highlighter strokes **beneath committed pen ink** for zero lift-off jump on `PointerUp`, fully isolated from `PageStrokeCache`. |
| **2b** | Committed Pens | `CommittedInkPainter` (`pensOnly`) | Draws offscreen `ui.Image` from `PageStrokeCache` (with instant `PageInkCache` fallback; re-baked only on mutation or after debounced post-zoom settle). |
| **2.5** | Page Objects & Handles | `PageObjectsLayer` | Renders shapes, text boxes, sticky notes, equations, study tape, plus selection borders, zoom-invariant resize/rotation handles, and contextual mini-toolbars (with image rasters suppressed here since Layer 1c already drew them). |
| **3** | Active Overlay | `ActiveOverlayPainter` | 120 Hz live pen strokes (baked chunks + tail), Hold-to-Shape preview, bi-color eraser cursor, lasso trail/handles, and preset shape creation preview — strictly decoupled from committed raster cache. |
| **3b** | Laser Trail & Overlays | `LaserOverlayPainter`, `GeometryToolOverlay`, `ZoomboxOverlay` | Dedicated lightweight boundaries for the ephemeral fading laser trail, virtual drafting tools, and the draggable/resizable Zoombox target frame on the active page. |

#### Zoom Raster Cache (`PageStrokeCache`) & Memory Bounds

To eliminate pinch-zoom lag on pages containing dense scribbles (thousands of overlapping segments), `PageStrokeCache` (`lib/features/editor/rendering/page_stroke_cache.dart`) complements `PageInkCache` as a thin `ChangeNotifier` facade coordinating focused collaborators under `lib/features/editor/rendering/stroke_cache/`:

- **`stroke_cache_models.dart`:** Immutable snapshots (`CachedRasterImages`), bake job specs (`StrokeBakeRequest`, `StrokeBakeKind`), render queries/descriptors (`StrokeRenderQuery`, `StrokeRenderDescriptor`), and raster output containers (`StrokeLayerRasterResult`).
- **`stroke_cache_policy.dart` (`StrokeCachePolicy`):** Pure, stateless resolution capping (`<= 2048px`), effective raster scale calculation, LOD zoom-rebuild threshold checks (`>= 20%`), baked-prefix identity validation, sub-layer visibility detection, and warm-tail partitioning.
- **`stroke_raster_snapshot_store.dart` (`StrokeRasterSnapshotStore`):** Single owner of committed Layer 2a/2b GPU `ui.Image` handles, snapshot metadata, baked stroke prefix references, and warm-tail stroke slices for deterministic leak-free disposal.
- **`stroke_bake_scheduler.dart` (`StrokeBakeScheduler`):** Monotonic generation/epoch guard, 1-in-flight async bake serialization (coalescing queued follow-up requests), and zoom/mutation/incremental-merge debounce timers with same-frame mutation deduplication.
- **`stroke_layer_rasterizer.dart` (`StrokeLayerRasterizer`):** `PictureRecorder` → `ui.Image` full and incremental-merge rasterizer with synchronous `ui.Image.clone()` protection and `finally` disposal of transient pictures/clones.
- **`stroke_bake_executor.dart` (`StrokeBakeExecutor`):** Orchestrates full bakes, incremental tail merges, debounced zoom/mutation/merge callbacks, and rebuild counters.

Key runtime invariants:

- **O(1) GPU zoom/pan:** On bounded pages, `CommittedInkPainter` draws cached offscreen `ui.Image` textures (separate highlighters and pens textures to preserve optical layering). During active pinch-zoom, pan, or fling (`isViewportInteracting == true`), existing textures are scaled directly on the GPU with zero vector re-tessellation and zero widget rebuilds.
- **VRAM cap (`<= 2048px`) & debounced sharpening:** Target pixel dimensions are aspect-ratio clamped so `max(widthPx, heightPx) <= 2048px` even at `300%–500%` zoom. Once viewport interaction settles and zoom changed by `>= 20%`, a `150 ms` debounced async `Picture.toImage` bake refreshes textures while keeping the previous image visible (zero flicker).
- **Active-stroke isolation:** Live ink (`ActiveHighlighterPainter`, `ActiveOverlayPainter`) never touches `PageStrokeCache`; when a stroke commits and increments `document.revision`, incremental append keeps warm textures intact (rendering only newly appended tail strokes on top until debounced merge), while incompatible edits release stale images immediately as `PageInkCache` vectors render seamlessly.
- **Notebook-wide LRU budget:** `PageCacheBudget` (`lib/features/editor/rendering/page_cache_budget.dart`) caps simultaneously cached `PageInkCache` picture pairs at **12 pages** (LRU eviction) while pinning the active page and its immediate `±1` neighbors.

### 2.3 M19 Power Writing & Reading Modules (Zoombox & Two-Page Spread)

Both M19 features live in dedicated state and widget modules outside `CanvasController` (keeping the facade at **383 LOC**, `<= 400` LOC):

- **Zoombox (`zoombox_controller.dart`, `zoombox_overlay.dart`, `zoombox_panel.dart`):**
  - `ZoomboxController` (`ChangeNotifier`) owns `isEnabled`, page-clamped `targetRect`, `magnification` (`2.0x–4.0x`, default `2.5x`), `autoAdvanceEnabled`, `leftMarginX`, deterministic navigation (`advanceRight()` with 25% overlap, `advanceLeft()`, `carriageReturn()`, `advanceOrCarriageReturn()`), and uniform aspect-preserving bidirectional coordinate mapping (`panelToPage` / `pageToPanel`).
  - `ZoomboxOverlay` renders the translucent target frame with drag/resize handles directly inside the active page's `Stack` (claiming pointers so dragging the frame never draws ink).
  - `ZoomboxPanel` docks at the bottom of `EditorScreen` (~34% viewport height on paginated/PDF notebooks; hidden on Infinite Whiteboards), reuses `PageStrokeCache` and all page painters, forwards stylus/pen pointer events via `panelToPage` directly to `page.canvasController`, and schedules a cancellable debounced auto-advance (`520 ms`) on pen-up inside the right-side auto-advance strip.
- **Two-Page Spread View (`page_layout_mode.dart`, `two_page_spread_view.dart`):**
  - `EditorPageLayoutMode` (`singlePage`, `twoPageSpread`, persisted in `preferences.json`) and `PageSpreadLayout` handle deterministic `(0, 1)`, `(2, 3)` pairing (leaving odd final pages unpaired on the left), pair navigation, range formatting (`1–2 / 6`, `5 / 5`), and automatic `singlePage` enforcement on Infinite Whiteboards.
  - `TwoPageSpreadView` renders both pages side-by-side with a subtle book-spine divider, reuses `PageStrokeCache` on both pages, drives pinch-zoom/pan via a zero-`setState` `ValueNotifier<Matrix4>`, hydrates both pages lazily via `ensurePageLoaded`, and automatically switches active-page focus (`setCurrentPageIndexFromScroll`) when a stylus touches either page without resetting camera zoom/pan.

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
        NbCtrl["NotebookEditorController (Thin Facade)"]
        NbMods["state/notebook_editor/\n(State/Policies, Lifecycle, Navigation,\nPageMutation, CrossPageLassoTransfer)"]
        Hydr["NotebookHydrationCoordinator\n(Lazy +-2 window + cache pinning)"]
        Auto["NotebookAutosaveCoordinator\n(1200ms debounce + serialized _saveChain)"]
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
    NbCtrl --> NbMods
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
- **Shared Document Model (`lib/core/document_model/`):** `PageObject` (and all 7 sealed subtypes), `PageSidecarData`, `PageConflictMetadata`, and parametric STEM shape geometry live in strictly acyclic pure-Dart modules under `lib/core/document_model/` (re-exported via `document_model.dart`). `lib/features/library/`, `lib/features/sync/`, `lib/features/elements/`, and `lib/l10n/` import `core/document_model/document_model.dart` directly with zero cross-feature imports to `features/editor/domain/page_objects.dart`; `lib/features/editor/domain/page_objects.dart` and `stem_shapes.dart` remain thin compatibility barrels for existing editor callers and tests.
- **Modular Editor UI, Notebook Coordination, Viewport, Input Routing & LaTeX Domain:**
  - `NotebookEditorController` (`lib/features/editor/state/notebook_editor_controller.dart`) is a thin public `ChangeNotifier` facade coordinating its extracted session collaborators under `lib/features/editor/state/notebook_editor/` alongside the persistence/PDF helpers in `lib/features/editor/state/notebook/`:
    - `notebook_editor_state.dart` (`NotebookEditorState`, `NotebookEditorPolicies`): shared mutable notebook session state plus pure stateless policies for page-dimension sanitization, initial page index resolution, post-delete active-index transitions, replacement dimensions, outline-title normalization, and clockwise 90° rotation arithmetic.
    - `notebook_cross_page_lasso_transfer.dart` (`NotebookCrossPageLassoTransfer`): cross-page selection extraction (excluding locked objects), bounded-page transform clamping, collision-safe stroke/object cloning across all 7 sealed `PageObject` subtypes, and atomic source/target Undo/Redo transfers.
    - `notebook_navigation_coordinator.dart` (`NotebookNavigationCoordinator`): active-page selection, continuous-scroll focus sync, bounded internal-hyperlink back-stack history (skipping deleted pages), and same-/cross-notebook hyperlink dispatch.
    - `notebook_page_mutation_coordinator.dart` (`NotebookPageMutationCoordinator`): page insertion, synchronous/async duplication, deletion with last-page replacement, reordering with active-page preservation, rotation/bookmark/outline/style mutations, and image-asset import/resolution.
    - `notebook_lifecycle_coordinator.dart` (`NotebookLifecycleCoordinator`): persisted stub loading, lazy hydration window delegation, zero-hydration search sidecar merging (`mergeUnhydratedSidecar`), and PDF import session mounting/starter replacement.
  - `ViewportController` (`lib/features/editor/state/viewport_controller.dart`) is a thin public `ChangeNotifier` facade coordinating focused collaborators under `lib/features/editor/state/viewport/`:
    - `cardinal_scroll_axis_locker.dart` (`CardinalScrollAxisLocker`, `LockedScrollAxis`): per-gesture 4-direction cardinal scroll-axis lock at fit zoom.
    - `viewport_strip_layout.dart` (`PageSlot`, `StripLayout`, `StripLayoutCache`): vertical/horizontal multi-page strip geometry computation, slot hit-testing with edge slop, and page-hash memoization.
    - `viewport_geometry.dart` (`ViewportGeometry`): pure stateless coordinate conversions (`viewport <-> strip <-> rotated page`), pan clamping, fit-to-page/fit-to-content framing, wheel axis mapping, and focal-anchored/pinch zoom math.
    - `viewport_visibility.dart` (`OffscreenDirection`, `ViewportVisibility`, `ViewportCullingTracker`): visible world-rect bounds, bucketed slot culling, active-page intersection scoring, and 4-edge off-screen indicator computation.
    - `viewport_motion_driver.dart` (`ViewportMotionDriver`): interruptible `FrictionSimulation` fling inertia, smooth recenter/fit-to-content camera interpolation, and `Ticker` lifecycle management.
    - `viewport_status_notifiers.dart` (`ViewportStatusNotifiers`) and `viewport_camera_engine.dart` (`ViewportCameraEngine`): low-frequency secondary `ValueNotifier` synchronization (`cullingRevision`, `offscreenDirection`, `interactingListenable`, zoom sync) and stateful camera orchestration.
  - `InputRouter` (`lib/features/editor/rendering/input_router.dart`) and `TwoPageSpreadInputRouter` (`lib/features/editor/presentation/widgets/two_page_spread_input_router.dart`) are thin surface-specific facades sharing a unified pointer-routing and palm-rejection architecture under `lib/features/editor/rendering/input_routing/`:
    - `palm_rejection_arbiter.dart` (`PalmRejectionArbiter`): single shared palm-rejection and stylus-priority state machine (active stylus lock, post-stylus cooldown via `StylusPalmCooldownTracker`, touch-down classification, multi-touch preemption, stylus preemption, touch-fling gating, and pressure normalization) consumed by both routers with zero duplicated state.
    - `palm_first_viewport_rollback_controller.dart` (`PalmFirstViewportRollbackController`): pure-Dart state machine that snapshots single-finger camera transforms when palm rejection is enabled (`readOnlyMode == false`) and instantaneously rolls back accidental palm-first shifts (`< 85 px` within `250 ms`), halting active single-finger pans/flings before stylus hover or down-point mapping across single-page, whiteboard, and two-page spread surfaces.
    - `viewport_navigation_handler.dart` (`TouchVelocityTracker`, `CanvasNavigationGestureHandler`): mouse pan, 1-finger touch pan + sliding-window fling inertia, 2-finger pinch-zoom, cardinal scroll-axis locking, and wheel/scale signals.
    - `page_object_routing_helper.dart` (`DeferredTapSpawnController`, `PageObjectRoutingHelper`): deferred TextBox/StickyNote/StudyTape tap-vs-drag creation, oriented object/handle hit-testing, and `PageObjectsBridge` callback wiring.
    - `canvas_hover_cursor_controller.dart` (`CanvasHoverCursorController`): hover-only polyline rubber-band and eraser cursor previews across pages.
    - `pointer_canvas_dispatcher.dart` (`PointerCanvasDispatcher`), `pointer_down_router.dart` (`PointerDownRouter`), `input_routing_surface.dart` (`InputRoutingSurface`), and `canvas_input_routing_engine.dart` (`CanvasInputRoutingEngine`): shared pointer lifecycle orchestration, stylus side-button latch sync, and multi-finger tap Undo/Redo dispatch parameterized cleanly per surface (`ViewportController` strip vs. `TwoPageSpreadCamera` spread).
  - `LatexEngine` (`lib/features/editor/domain/latex_engine.dart`) is a pure-Dart thin facade re-exporting immutable AST models and coordinating focused, strictly acyclic modules under `lib/features/editor/domain/latex/` (`latex_ast`, `latex_symbols`, `latex_scanner`, `latex_command_parser`, `latex_parser`, `latex_plain_text`) with zero Flutter UI imports.
  - `LatexLayoutEngine` (`lib/features/editor/domain/latex_layout/latex_layout_engine.dart`, paired with `latex_layout_metrics`, `latex_layout_boxes`, and `latex_layout_structures`) is a shared pure-Dart mathematical box-tree layout engine (`width`, `ascent`, `descent`, fractions, radicals, inline/stacked scripts, matrices/cases, binomials, stretchy delimiters, and accents) parameterized solely by a pluggable `LatexGlyphMeasurer`. Both the Flutter Canvas facade (`lib/features/editor/rendering/latex_painter.dart` + `rendering/latex/latex_canvas_glyphs.dart`) and the vector PDF exporter (`lib/features/library/data/pdf_export/pdf_latex_renderer.dart`, `pdf_latex_math_boxes.dart`, `pdf_latex_decorations.dart`, `pdf_latex_winansi.dart`) consume this single layout engine to guarantee Canvas/PDF structural parity without duplicating math layout metrics.
  - `EditorToolbar` is decomposed under `lib/features/editor/presentation/widgets/toolbar/` into a 3-zone anti-clipping layout (`ToolbarLeftZone`, `ScrollableToolbarCenter` + `ToolbarCenterTools`, `ToolbarRightZone`) and a centralized `ToolbarPopoverHost`.
  - `PageObjectsLayer` is decomposed under `lib/features/editor/presentation/widgets/page_objects/` (`PageImageRasterLayer`, `PageObjectItem`, `ObjectMiniToolbar`, `RotateStemPainter`), with `PageObjectItem` acting as a thin facade delegating to focused sub-modules under `page_objects/item/` (`page_object_drag_controller`, `page_object_interaction_wrapper`, `page_object_text_bodies`, `page_object_media_and_link_bodies`, `page_object_study_tape_body`).
  - `ShapeSettingsPopover` (`lib/features/editor/presentation/widgets/shape_settings_popover.dart`) is a thin popover facade coordinating focused sub-modules under `lib/features/editor/presentation/widgets/shape_settings/` (`shape_settings_preview`, `shape_grid_section`, `shape_stem_section`, `shape_style_controls`, `shape_color_sections`).
  - `SettingsDialog` (`lib/features/library/presentation/widgets/settings_dialog.dart`) is a thin Riverpod dialog facade coordinating focused, decoupled section widgets under `lib/features/library/presentation/widgets/settings/` (`settings_section_primitives`, `settings_appearance_section`, `settings_stylus_gestures_section`, `settings_data_navigation_section`, `settings_updates_section`, `settings_integrity_banner`, `settings_diagnostics_section`) with zero cross-feature imports to `lib/features/editor/` inside the extracted sub-modules.
- **Throttled diagnostics:** `CanvasDiagnosticsTracker` updates `InputDiagnostics` at `>= 100 ms` intervals only when the opt-in diagnostics overlay is active.

---

## 4. Persistence Architecture

All user data lives locally under `<ApplicationSupportDir>/ink_notes/` (`AppDirectories`), combining a relational SQLite index with compact, independently stored binary stroke blobs and JSON sidecars.

```mermaid
flowchart LR
    Editor["NotebookEditorController\n(Autosave 1200ms debounce)"]
    Prefs["EditorToolNotifier &\nThemeModeNotifier"]
    Repo["LibraryRepository"]

    subgraph LocalStorage["Local Storage Root (AppDirectories)"]
        SQLite["library.sqlite\n(Drift v4: Folders, Notebooks, Pages)"]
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

- **Transactional Repository Decomposition (`lib/features/library/data/library_repository.dart`):** `LibraryRepository` is a thin public facade (zero imports from `lib/features/editor/`) delegating to strictly acyclic, single-responsibility collaborators under `lib/features/library/data/repository/`:
  - `library_repository_policies.dart` (`LibrarySortOption`, `LibraryRepositoryPolicies`): pure stateless domain rules for title/search normalization, file-type sorting (`Notebook -> Whiteboard -> PDF`), 1-second SQLite-safe tombstone restore timestamps, Trash stream deduplication/projection, and cycle-safe folder breadcrumb traversal.
  - `library_record_mapper.dart` (`LibraryRecordMapper`): pure Drift row ↔ domain entity mappers and upsert companion builders for `Folders`, `Notebooks`, and `Pages`.
  - `library_page_store.dart` (`LibraryPageStore`): page streams, queries, dense index shifting/reindexing, reordering, style mutations, soft-delete/restore/purge, and `.ink`/sidecar/image persistence.
  - `library_notebook_store.dart` (`LibraryNotebookStore`): notebook streams, queries, CRUD, favorites/pinning/folder moves, tombstone-aware restore/purge, and rollback-safe batch image import.
  - `library_folder_store.dart` (`LibraryFolderStore`): folder hierarchy streams, case-insensitive `ensureFolderByName`, cycle-safe breadcrumbs, soft-delete, tombstone-aware restore, and child-reparenting purge.
  - `library_trash_store.dart` (`LibraryTrashStore`): unified reactive Trash stream aggregation (`watchTrashItems`) and ordered `emptyTrash()` purge across notebooks, pages, and folders.
- **Serialized save chain (`NotebookAutosaveCoordinator`):** Debounced ink/sidecar flushes (`1200 ms`), page reordering, duplication, and `lastOpenedPageIndex` writes all queue on a single sequential `_saveChain` so concurrent edits never race on disk. If an unhydrated page becomes dirty, it hydrates and merges before writing so existing annotations are never overwritten.
- **Atomic writes:** `.ink`, `.json`, `session.json`, `preferences.json`, `settings.json`, `source.pdf`, and SQLite backup snapshots are written to `<file>.tmp` with `flush: true` before replacing the target file.
- **Self-contained notebooks:** Imported PDFs (`source.pdf`) and images (`assets/<uuid>.<ext>`) are copied into the notebook directory so moving or deleting original external files never breaks annotations.
- **Lazy page hydration:** Opening a notebook reads only SQLite stubs and `session.json`, then hydrates `.ink` and `.json` files lazily for the active page and its `±2` neighbor window (`NotebookHydrationCoordinator`). Full-notebook PDF export and duplication force hydration transparently.
- **Shared PDF export pipeline:** Both Library and Editor PDF exports use `ExportablePageData` and `NotebookExportHelper` backed by `PdfExportService` (`package:pdf`) for identical vector output across ink, shapes, text boxes, sticky notes, images, templates, and page rotation.
- **Rotating local backups:** `DatabaseBackupService` triggers once per session (`autoBackupTriggerProvider`) when more than 6 hours have elapsed since the latest verified backup, running SQLite's online `VACUUM INTO`, validating the 16-byte SQLite header, and retaining the newest 5 snapshots.

---

## 5. Offline-First Sync, Tombstones & Opt-In Google Drive OAuth

All sync logic under `lib/features/sync/` is **100% opt-in, pure-Dart, and zero-background-traffic**:

- **Portable `.inkpack` Archives (`lib/features/sync/data/inkpack_service.dart`):**
  - Thin facade coordinating focused collaborators under `lib/features/sync/data/inkpack/` (`inkpack_models`, `inkpack_security`, `inkpack_streaming_io`, `inkpack_export_collector`, `inkpack_archive_encoder`, `inkpack_archive_extractor`, `inkpack_manifest_validator`, `inkpack_page_validator`) alongside `InkpackImportCommitter` and `InkpackImportHelpers`.
  - Streams single-notebook and full-library ZIP snapshots directly between disk and background isolates (`Isolate.run`), enforcing anti-zip-slip, anti-SQLite, anti-symlink, decompressed-size caps, SHA-256 checksums, `INK1` structural decode, and transactional DB/filesystem rollback.
- **Abstract `SyncRemoteProvider` & `ManifestSyncEngine` (`lib/features/sync/data/manifest_sync_engine.dart`):**
  - Thin facade coordinating focused collaborators under `lib/features/sync/data/manifest_sync/` (`manifest_sync_models`, `manifest_sync_security`, `manifest_sync_planner`, `local_manifest_builder`, `remote_discovery_service`, `sync_payload_transfer`, `notebook_transfer_executor`, `page_conflict_copy_writer`, `page_merge_executor`, `notebook_merge_coordinator`, `notebook_sync_dispatcher`) alongside `SyncStateStore`, `SyncRemoteLockManager`, `SyncTombstoneReconciler`, and `SyncStreamingTransfer`.
  - Reconciles per-notebook manifests (`notebooks/<id>/manifest.json` with SHA-256 page/asset hashes) against `LocalFolderSyncProvider` (Syncthing-safe), `WebDavSyncProvider`, or `GoogleDriveSyncProvider`, while keeping `library.sqlite`, `sync_state.json`, and `sync_tombstones.json` strictly local.
  - Concurrent offline edits to the same page produce non-destructive `[Conflict]` page copies rather than silently overwriting user ink.
- **Tombstone Sync Propagation (`lib/features/sync/domain/notebook_tombstone.dart`):**
  - Permanent notebook deletions (`LibraryRepository.purgeNotebook`, also invoked by `emptyTrash` and `purgeFolder`) record a local tombstone (`notebookId`, `deletedAtUtcMs`, `deviceId`) atomically in `<root>/sync_tombstones.json`. Restoring or recreating an active notebook with the same ID removes the local tombstone.
  - During *Sync Now*, `ManifestSyncEngine` discovers both `notebooks/<id>/manifest.json` and `notebooks/<id>.tombstone.json` in a single `listFiles(prefix: 'notebooks')` pass:
    - **Local deletion → cloud:** Deletes all remote files under `notebooks/<id>/**` and uploads `notebooks/<id>.tombstone.json`.
    - **Remote tombstone → local:** Skips downloading absent notebooks; purges an older local copy (`latestLocalUpdatedAt <= tombstone.deletedAtUtcMs`) and records the tombstone locally; if local or remote edits are strictly newer (`latestUpdatedAt > tombstone.deletedAtUtcMs`), the newer edit wins, clearing both local and remote tombstones and republishing the notebook.
- **Google Drive REST v3 Provider (`lib/features/sync/data/google_drive_sync_provider.dart`):**
  - Thin facade implementing `ConditionalSyncRemoteProvider`, `StreamingSyncRemoteProvider`, and `SyncSessionCacheAware` over pure `dart:io` `HttpClient` (zero proprietary Google SDKs), coordinating focused collaborators under `lib/features/sync/data/google_drive/` (`google_drive_models`, `google_drive_protocol`, `google_drive_retry_policy`, `google_drive_http_client`, `google_drive_folder_index`, `google_drive_transfer_client`) alongside `GoogleDriveSessionCache`, `GoogleDriveConditionalHelper`, and `GoogleDriveStreamingHelper`.
- **Google Drive OAuth 2.0 PKCE (`lib/features/sync/data/google_drive_oauth_client.dart`):**
  - Uses standard Authorization Code + PKCE with a local loopback redirect (`127.0.0.1`), supporting optional Desktop `client_secret` (`INKNOTES_GDRIVE_CLIENT_SECRET` build-time define or override in `SyncSettingsDialog`) required by Google Desktop OAuth clients.
  - Tokens (`GoogleDriveTokens`) live strictly in volatile session memory (`googleDriveSessionTokensProvider`), are never persisted or logged, and are automatically cleared whenever the user switches storage scope (`drive.appdata` ↔ `drive.file`) to prevent stale-scope `HTTP 403` errors.
  - **Android/HyperOS background resilience:** After the browser redirects back to `127.0.0.1`, if the app is still transitioning from background (`AppLifecycleState != resumed`), `GoogleDriveOAuthClient` waits up to `30s` for `AppLifecycleState.resumed` and retries transient `SocketException`/`HttpException` failures (up to 4 attempts, `1.5s` backoff) before surfacing sanitized Google `error_description` details.

---

## 6. Desktop File Associations & Single-Instance Handoff

Windows and Linux desktop builds support opening `.pdf` and `.inkpack` files directly from the OS file manager or CLI while keeping a single active Flutter engine instance:

- **Unified Dart Bridge (`lib/core/platform/incoming_file_path_parser.dart`, `desktop_file_open_service.dart`):**
  - `IncomingFilePathParser` decodes `file://` URIs (including `%20` and Unicode), strips outer quotes, ignores CLI switches (`-` / `--`), and accepts **only** existing regular files ending in `.pdf` or `.inkpack` (case-insensitive), logging rejected entries via `LocalLogService` with path redaction.
  - `DesktopFileOpenService` seeds cold-start arguments from `main(List<String> args)`, listens on `MethodChannel('inknotes/desktop_file_open')` (`openFiles`), buffers files arriving before the first frame, deduplicates rapid repeated deliveries, and drains sequentially in FIFO order once `InkNotesApp` attaches `DesktopFileOpenCoordinator` (`lib/app/desktop_file_open_coordinator.dart`).
  - `.pdf` files reuse `LibraryRepository.importPdfAsNotebook` and open the created notebook in `EditorScreen`; `.inkpack` files run read-only `InkpackService.inspectInkpack` first and always prompt via confirmation dialog (or `InkpackCollisionDialog` on ID collision) before importing — never overwriting local data silently.
- **Windows Win32 Single-Instance & Associations (`windows/runner/single_instance.h/.cpp`, `flutter_window.cpp`, `packaging/windows/inknotes.iss`):**
  - Acquires per-user mutex `Local\InkNotes_SingleInstance_Mutex`; secondary launches locate the tagged primary `FlutterWindow`, bring it to the foreground, forward UTF-8 arguments via bounded `SendMessageTimeoutW(..., WM_COPYDATA, ...)` (`<= 64 KiB`, magic `0x494E4B46`), and exit `0` cleanly.
  - Inno Setup registers dedicated ProgID `InkNotes.InkPack` (`application/x-inknotes-inkpack`) for `.inkpack` and registers `.pdf` strictly under `OpenWithProgids` / `SupportedTypes` so the user's default PDF viewer is never overridden.
- **Linux GTK/GIO Single-Instance & Freedesktop Metadata (`linux/runner/my_application.cc`, `packaging/linux/io.github.paoloojs.inknotes.desktop`, `io.github.paoloojs.inknotes.xml`):**
  - Uses `GtkApplication` with `G_APPLICATION_HANDLES_OPEN` so secondary invocations forward `GFile*` arguments over D-Bus to the primary instance, call `gtk_window_present`, and dispatch paths over `inknotes/desktop_file_open`.
  - Ships a Freedesktop `.desktop` entry (`Exec=ink_notes %U`, `MimeType=application/pdf;application/x-inknotes-inkpack;`, `SingleMainWindow=true`) and Shared MIME Info XML defining `application/x-inknotes-inkpack` (`*.inkpack`, sub-class of `application/zip`).
