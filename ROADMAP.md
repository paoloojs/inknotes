# InkNotes Roadmap

**Goal:** Build **InkNotes** into a fast, rock-solid, offline-first handwritten note-taking and PDF annotation app for **Windows, Android, Linux, and macOS**, tailored to engineering and STEM workflows across **20 completed foundation milestones (M1–M20)** and the **`v0.9.9` → `v2.0`** release roadmap.

---

## Non-Regression Invariants (All Milestones)

1. **Calibrated Ink Engine (`lib/core/ink_engine/pipeline/`):**
   - Preserve the zero-lag bypass (`streamline <= 0.001` with `0.45 px` micro-jitter gate and single-pass `[0.2, 0.6, 0.2]` interior spatial cleanup) and gentle One-Euro cutoff ramp in `input_filter.dart` / `stroke_smoother.dart`.
   - Do not alter the 5 calibrated pen profiles (`ballpoint`, `fountainPen`, `brushPen`, `pencil`, `highlighter`) in `pressure_mapper.dart`, Centripetal Catmull-Rom interpolation in `stroke_smoother.dart`, or `StrokeOutlineBuilder` without explicit review.
   - Do not reintroduce destructive RDP decimation on `PointerUp` in `stroke_session.dart` (committed ink must remain visually identical to live ink).
2. **Data Backwards Compatibility:**
   - `InkBinaryCodec` (`INK1` v1–v4, currently `currentVersion = 4` with compact per-point timestamps) must always decode all previously saved `.ink` files losslessly; new fields bump `currentVersion` while keeping legacy readers intact.
   - `PageSidecarData` (`.json`) and `LocalDatabase` (`Drift` `schemaVersion`) must migrate additively.
   - Persisted relative paths always use POSIX `/` separators for cross-platform compatibility.
3. **Milestone Quality Gate:**
   - Every milestone closes with `flutter gen-l10n`, `flutter analyze` (0 errors/warnings), `flutter test` passing, and manual verification of acceptance criteria.
4. **Offline-First & Zero-Telemetry Network Policy:**
   - InkNotes must remain **100% functional offline** with **zero automatic or background network traffic** by default.
   - Any future network capability (WebDAV/Google Drive sync, version check) must be **strictly opt-in or explicitly triggered by the user**, with zero telemetry, zero device identifiers, zero automatic crash reporting, and zero proprietary vendor SDKs (e.g., Google Play Services).
   - Update checking must be limited to a single anonymous public HTTPS `GET` against GitHub Releases (`releases/latest`) triggered solely by an explicit user action.

---

## Milestone Overview

| Block | ID | Title | Complexity | Status |
| :---: | :---: | :--- | :---: | :---: |
| **Block 1**<br>*Core Hardening* | **M1** | Data Integrity: Library PDF Export Parity, POSIX Paths & Layer 2 `RepaintBoundary` | Low | Completed |
| | **M2** | Unified `PageObject` Undo/Redo, Deferred Tap-vs-Drag & Safe Transform UX | Medium | Completed |
| | **M3** | `ViewportController` & `InputRouter` Extraction (Zero `setState` Pan/Zoom + Fling) | Medium | Completed |
| | **M4** | O(1) Incremental Live Stroke Baking, LRU Picture Cache & Lazy Page Hydration | Medium | Completed |
| | **M5** | Modular UI/Repository Refactor & Persistent Editor Preferences (`preferences.json`) | Medium | Completed |
| **Block 2**<br>*UX & Core Parity* | **M6** | Precision Eraser (`PrecisionEraser`), Bi-Color Cursor, Auto-Deselect & Compact Pill | Medium | Completed |
| | **M7** | Advanced Lasso: Freehand/Rect, Full-Selection, Object Lock, Screenshot & Floating Toolbar | High | Completed |
| | **M8** | 3 Quick Pen Slots, Read-Only Mode, Lock Zoom, Keep Screen On & "Back to Page" Pill | Low | Completed |
| | **M9** | Outline/TOC (Manual + PDF TOC), Jump to Page N, In-Notebook Search & PDF Reading Filters | Medium | Completed |
| | **M10** | Library Polish (Grid/List, Pinned, Folders on Top, Page Presets, Engineering/Isometric/Cornell) & Shortcuts | Medium | Completed |
| **Block 3**<br>*STEM & Productivity* | **M11** | Vertical Insert Space Tool (`SpaceCut`) for Strokes & Page Objects | Medium | Completed |
| | **M12** | Virtual Ruler, Set Squares (45°/30°/60°) & Protractor with Geometric Snapping (`cm` / `°`) | Medium | Completed |
| | **M13** | Infinite Whiteboard (`whiteboard`) with Unbounded 2D Canvas, Grid & Minimap | High | Completed |
| | **M14** | Pure-Dart Offline LaTeX Equations (`EquationPageObject`) & Study Tape (Page Show/Hide All) | Medium | Completed |
| | **M15** | Hold-to-Shape Upgrades, Parametric STEM Shapes Pack & Flexible/Bulk PDF Export | Medium | Completed |
| **Block 4**<br>*Android & Sync* | **M16** | Android Stylus Optimization (Side Button Latch, Palm Cooldown) & 2/3-Finger Undo/Redo | Medium | Completed |
| | **M17** | Native Android Packaging (PDF Intents/`SEND_MULTIPLE`, Split View, Protected PDFs & Release APK) | Medium | Completed |
| | **M17.5** | Persistence, Security & Android Hardening (Pre-Sync Gate) | Medium | Completed |
| | **M18** | Offline-First Sync Layer (`.inkpack` ZIP, `SyncRemoteProvider`, Syncthing-Safe Manifests, WebDAV 3-Way Merge & Tombstone Sync) | High | Completed (`v0.7.0` / `v0.8.0`) |
| | **M18.5** | Optional Google Drive Sync Adapter (`SyncRemoteProvider`, PKCE + `client_secret` + Scope Auto-Disconnect) & Manual Update Checker | Medium | Completed (`v0.7.0`–`v0.8.0`) |
| **Block 5**<br>*Power Workflows* | **M19** | Zoombox (Magnified Writing Window), Two-Page Spread View, Zoom Raster Cache (`PageStrokeCache`) & Library UX Polish | Medium | Completed (`v0.8.0`) |
| | **M20** | Reusable Vector Elements Library (`INK1` + Tags) & Internal Hyperlinks | Medium | Completed (`v0.9.0`) |

---

## Block 1 — Core Hardening & Structural Refactor (Completed)

### M1 — Data Integrity: Library PDF Export Parity, POSIX Paths & Layer 2 Cache *(Completed)*
- Shared `ExportablePageData` / `NotebookExportHelper` pipeline so Library and Editor PDF exports produce identical vector output (ink, shapes, text boxes, sticky notes, images, and rotation).
- Persisted relative paths use POSIX `/` separators with backwards-compatible resolution of legacy Windows `\` paths.
- Layer 2 committed ink wrapped in `RepaintBoundary` with collision-free `hiddenStrokeIds` cache key checks.

### M2 — Unified `PageObject` Undo/Redo & Safe Object UX *(Completed)*
- All object operations (add, move, resize, edit, delete) participate in the per-page `InkCommandStack` with coalesced drag/text edits.
- Deferred tap-vs-drag creation for `TextBox` and `StickyNote` prevents accidental spawns during pan/pinch.
- Floating mini-toolbar hides while transforming; resize handles stay zoom-invariant across `50%–300%`.

### M3 — `ViewportController` & `InputRouter` Extraction *(Completed)*
- Pan, wheel scroll, and pinch-to-zoom update only the transform matrix via `ViewportController` (zero widget-tree `setState` rebuilds).
- Touch scrolling features `FrictionSimulation` fling inertia interrupted immediately on the next tap.
- Pointer routing, palm rejection, and 0°/90°/180°/270° rotated page coordinate mapping live in dedicated, unit-tested modules.

### M4 — Long-Stroke O(1) Live Baking, LRU Cache & Lazy Page Hydration *(Completed)*
- Opaque live strokes incrementally bake settled prefix chunks so 400+ point strokes remain O(1) per frame.
- `PageCacheBudget` enforces LRU eviction of off-screen `ui.Picture` caches.
- Multi-page notebooks hydrate on demand (`±2` window around active page) and remember `lastOpenedPageIndex`, while exports and duplication force hydration transparently.

### M5 — Modular Refactor, Fluidity Polish, Preferences & Multilingual UI *(Completed)*
- Split monolithic toolbar, library, and repository files into focused, maintainable modules.
- Added atomic `preferences.json` persistence (`EditorPreferencesStore`) with silent fallback on corruption.
- Added pre-M5 fluidity upgrades (Layer 2.5/3 `RepaintBoundary`, live highlighter beneath committed pens, throttled opt-in diagnostics, floating zoom pill, image rasters under ink, 5 one-tap pen thickness presets, pinch focal clamp).
- Added official Flutter `l10n` (`app_en.arb` + `app_it.arb`) and persistent language switcher in Settings.

---

## Block 2 — UX Polish & Core Parity

### M6 — Precision Eraser (`PrecisionEraser`), Auto-Deselect & Compact Eraser Pill *(Completed)*
- **Goal:** Add partial-stroke **Precision Eraser** alongside Whole-Stroke Eraser, preserving width/pressure on cut fragments with atomic `ReplaceStrokesCommand` Undo/Redo.
- **UI & Ergonomics:** Compact secondary pill under toolbar (`Precision` / `Whole Stroke`, `Highlighters only`, **Eraser Auto-Deselect** toggle to switch back automatically to the previous tool after finishing an erase stroke, and 3 quick diameter dots), bi-color canvas cursor (translucent amber `#FF9800` for Precision vs red `#F44336` for Whole Stroke with `2px` center crosshair), custom vector eraser icon, and 1-finger touch-erase deferral to avoid accidental erases during pinch-zoom.
- **Complexity:** Medium

### M7 — Advanced Lasso: Freehand/Rectangular, Full Selection, Object Lock, Screenshot & Floating Toolbar *(Completed)*
- **Goal:** Support **Freehand**, **Rectangular**, and **Tap-to-select** Lasso modes with per-type filters (*Ink*, *Shapes*, *Text*, *Images*, *Sticky Notes*), a **Full Selection Only** toggle (select only objects fully enclosed within the lasso perimeter), and **Object Lock / Unlock** to protect background diagrams or reference elements from accidental edits.
- **Transforms & UX:** 4 corner resize handles, rotation stem with 15° snap (auto-flipping downward when `bounds.top < 36pt`), and a **screen-space floating action toolbar** clamped inside viewport bounds (*Duplicate* with smart offset, *Recolor*, *Lock / Unlock*, **Lasso Screenshot** to copy or export the selected region as a crisp PNG, *Cut / Copy / Paste* across pages, *Delete*).
- **Complexity:** High

### M8 — 3 Quick Pen Slots, Read-Only Mode, Lock Zoom, Keep Screen On & "Back to Page" Pill *(Completed)*
- **Goal:** 3 independent, persisted quick-access pen slots in the toolbar (`1`/`2`/`3` shortcuts), a **Read-Only** toggle that turns all pointer input into safe scrolling/zooming, **Lock Zoom** (freezes the current zoom scale so 2-finger drags behave as pure pan without accidental zoom shifts), **Keep Screen On** toggle (prevents screen sleep during lectures and study sessions), subtle save-status indicator, and a 4-edge directional **"Back to page"** pill (`↑`/`↓`/`←`/`→` when the active page moves >40px off-screen) with smooth `280ms` `easeOutCubic` camera re-centering.
- **Complexity:** Low

### M9 — Outline/TOC (Manual + PDF TOC), Jump to Page N, Search & PDF Reading Filters *(Completed)*
- **Goal:** 3-tab Editor sidebar (`Thumbnails` | `Outline` | `Bookmarks`) with drag-and-drop page reordering, manual outline headings (`PageSidecarData.outlineTitle`), and automatic PDF Table of Contents via `pdfrx`.
- **Navigation & Reading:** "Go to page N" dialog, async in-notebook text search (text boxes, sticky notes, outline titles, PDF text), and screen-only PDF color filters (`Original` / `Night` / `Sepia`) via `ColorFilter.matrix`.
- **Complexity:** Medium

### M10 — Library Polish, STEM Templates & Context-Aware Shortcuts *(Completed)*
- **Goal:** Grid/List view toggle, **Pinned Notes** for quick top-of-library access, **Keep Folders on Top** sorting toggle, enhanced "New Notebook" dialog with page size presets (`A4`, `A5`, `US Letter`, `16:9`) and orientation (`Portrait`/`Landscape`), plus procedural **Engineering Grid 5x5** (major/minor vector grid lines), **Isometric**, and **Cornell** vector templates (all supported in vector PDF export).
- **Desktop Ergonomics:** Context-aware keyboard shortcuts (`1/2/3`, `H`, `E`, `L`, `S`, `T`, `Ctrl+F`, `Ctrl+0/+/-`, `F11`) automatically disabled while typing in any `EditableText`, plus a `?` shortcuts help dialog.
- **Complexity:** Medium

---

## Block 3 — STEM & Productivity Features (Completed)

### M11 — Vertical Insert Space Tool (`SpaceCut`) *(Completed)*
- **Goal:** Drag a horizontal cut line downward or upward to open or compact vertical space, shifting all strokes and `PageObject`s below the cut line together in a single atomic Undo/Redo step (keeping PDF backgrounds intact).
- **Complexity:** Medium

### M12 — Virtual Ruler, Set Squares & Protractor (`Ruler`, `Set Squares` & `Protractor`) *(Completed)*
- **Goal:** Pure-Dart geometric snapping engine (`ruler_engine.dart`) with draggable/rotatable straight ruler (cm ticks scaled to zoom, 0°/45°/90° snap), **Set Squares** (`45°/45°` and `30°/60°` technical triangles), and protractor (degree dial and circular arc snapping), with quick tap gestures for 45°/90° incremental rotation and zero overhead when hidden.
- **Complexity:** Medium

### M13 — Infinite Whiteboard (`whiteboard`) *(Completed)*
- **Goal:** Unbounded 2D canvas supporting arbitrary negative and positive coordinates, viewport-aligned infinite background grid/dots, `15%–500%` zoom, "Fit to content", optional lightweight minimap, and bounding-box PDF export—reusing the existing `INK1` (`v1–v4`) binary format.
- **Complexity:** High

### M14 — Pure-Dart Offline LaTeX Equations & Study Tape *(Completed)*
- **Goal:** Lightweight `EquationPageObject` rendered offline in pure Dart (zero WebView/Python/ONNX dependencies) with quick STEM symbol chips and crisp PDF export, plus `TapePageObject` (**Study Tape**) for tap-to-reveal active recall (working even in Read-Only mode) with a page-level **Show All / Hide All Study Tape** quick toggle.
- **Complexity:** Medium

### M15 — Hold-to-Shape Upgrades, Parametric STEM Shapes Pack & Flexible/Bulk PDF Export *(Completed)*
- **Goal:** Add freehand **Arrow** recognition, single-loop anti-false-positive guard (`pathLen / hullPerimeter <= 1.25`), and tangent-guided polygon closure in `shape_recognizer.dart`, alongside a pure-Dart vector **Parametric STEM Shapes Pack** (Cartesian coordinate axes, vectors, curly brackets, and multi-vertex polylines). Extend `ExportPdfDialog` with page ranges (`All`, `Current`, `Bookmarked`, custom `1-5`), Study Tape toggle, content-aware multi-page tiling for large whiteboards, optional **Rasterized PDF Export** for maximum viewer/print compatibility, and **Bulk Export** for multi-notebook export directly from the Library.
- **Complexity:** Medium

---

## Block 4 — Android Packaging & Offline-First Sync

### M16 — Android Stylus Optimization & Multi-Finger Gestures *(Completed)*
- **Goal:** Native-grade tablet stylus support: side button hold-to-erase/lasso latch (via `PointerEvent.buttons` and Bluetooth/USI `KeyEvent`), post-stylus palm rejection cooldown (`~900–1500ms`), and configurable 2-finger tap (`Undo`) / 3-finger tap (`Redo`) that never conflict with pinch-zoom.
- **Complexity:** Medium

### M17 — Native Android Configuration & Release APK *(Completed)*
- **Goal:** Signed `arm64-v8a` Release APK setup (`key.properties` gitignored), Android `VIEW`, `SEND`, and `SEND_MULTIPLE` intent filters for opening/sharing `.pdf` and image files directly into InkNotes, **Password-Protected PDF** prompt & unlock support, Scoped Storage (`content://`) compatibility, **Multi-Instance Split View** support on tablets, `android:hasFragileUserData="true"` to safeguard local notes on uninstall, and `android:largeHeap="true"`.
- **Complexity:** Medium

### M17.5 — Persistence, Security & Android Hardening (Pre-Sync Gate) *(Completed)*
- **Goal:** Harden local persistence, Android release packaging, and untrusted-file security boundaries before introducing cross-device sync in M18:
  - **P0 — Data Integrity & Lifecycle:**
    - True atomic file writes (direct `rename` with safe fallback), automatic startup recovery of orphaned `.tmp` files, and rolling `.bak` backup of the last known-good version.
    - Resilient autosave: restore dirty sets on write failure, isolate `try/catch` per page, and surface a visible `NotebookSaveStatus.error` state in the UI with a *Retry* action (never display "Saved" after a failed write).
    - Guaranteed save flush on `AppLifecycleState` transitions (`paused` / `inactive` / `detached`) and on desktop window close.
  - **P0 — Android Release Safety:**
    - Finalize the canonical `applicationId` (e.g., `io.github.paoloojs.inknotes`) before broader distribution.
    - Set `android:allowBackup="false"` in `AndroidManifest.xml` to prevent silent, inconsistent OS cloud backups of `library.sqlite`.
    - Enforce fail-fast in the `build-android` job of `.github/workflows/release.yml` on tagged releases whenever keystore signing secrets are missing (never attach debug-signed APKs to a release).
  - **P1 — Pre-Sync Security & Runtime Stability:**
    - Strict relative-path confinement (`p.isWithin(root, ...)`, rejecting `..` traversal and disabling `fallbackAbsPath` for imported files).
    - Upper bound on `zlib` decompression size and strict `NaN`/`Inf`/bounds validation in the `INK1` codec, plus `.corrupt` quarantine with user notification for damaged `.ink` files.
    - Move Android intent file copying (`MainActivity.kt`) off the UI thread with file-size limits and automatic cleanup of `cache/incoming_intents/`.
    - Safe downscaling of high-resolution imported images (`cacheWidth` / `ResizeImage`).
- **Complexity:** Medium

### M18 — Offline-First Sync Layer (`.inkpack` ZIP, `SyncRemoteProvider`, Syncthing-Safe, WebDAV & Tombstone Sync) *(Completed — `v0.7.0` / `v0.8.0`)*
- **Goal:** User-owned cross-device sync with zero proprietary cloud accounts, built around an abstract **`SyncRemoteProvider`** interface powering the deterministic sync engine (`manifest.json` + SHA-256 page hashes + 3-way merge + non-destructive `[Conflict]` page copies):
  1. **Portable `.inkpack` ZIP export & restore *(First Deliverable)*:** Full lossless backup/restore of strokes, sidecars, PDFs, and images into a user-chosen folder (also directly importable from the Library Speed-Dial FAB as of `v0.8.0`).
  2. **Syncthing-safe external notebooks directory** with atomic per-notebook `manifest.json` + SHA-256 page hashes (keeping `library.sqlite` strictly local and self-reconciling).
  3. **Optional pure-Dart WebDAV adapter (`SyncRemoteProvider`)** with deterministic per-page 3-way merge and non-destructive `[Conflict]` page copies whenever the same page is edited offline on two devices.
  4. **Persistent Tombstone Sync (`v0.8.0`):** Permanent deletions (`purgeNotebook`) write local (`sync_tombstones.json`) and remote (`notebooks/<id>.tombstone.json`) tombstones so deleted notebooks propagate cleanly across all providers without resurrecting, while strictly newer offline edits win and clear the tombstone.
- **Complexity:** High

### M18.5 — Optional Google Drive Sync Adapter & Manual Update Checker *(Completed — `v0.7.0`–`v0.8.0`)*
- **Goal:** Add strictly opt-in convenience integrations without compromising InkNotes' offline-first, zero-telemetry guarantees (Invariant #4):
  1. **Google Drive Sync Adapter (100% opt-in):** Implements the `SyncRemoteProvider` interface using standard OAuth 2.0 (PKCE + optional Desktop `client_secret`, Android/HyperOS `AppLifecycleState.resumed` foreground wait + transient retry, and automatic session disconnect when switching between `drive.appdata` and `drive.file`) and plain HTTPS REST API calls, disabled by default and built with zero proprietary vendor SDKs or Google Play Services dependencies.
  2. **Manual Update Checker in Settings (100% manual on-demand):** Adds a *"Check for updates"* button in Settings (**no automatic background checks**) that sends a single anonymous `GET` request to `https://api.github.com/repos/paoloojs/inknotes/releases/latest`, compares the version locally, and opens the direct GitHub Release page in the system browser in full compliance with Invariant #4.
- **Complexity:** Medium

---

## Block 5 — Power Workflows & Reusable Knowledge (Completed)

### M19 — Zoombox, Two-Page Spread View, Zoom Raster Cache & Library UX Polish *(Completed — `v0.8.0`)*
- **Delivered in `v0.8.0` (`0.8.0+11`, 402 tests):**
  - **Zoombox (Magnified Writing Window):** Bottom-anchored writing panel (`ZoomboxPanel`, `ZoomboxController`, `2.0x–4.0x`) with exact `panelToPage` / `pageToPanel` coordinate mapping, interactive draggable/resizable page frame overlay (`ZoomboxOverlay`), and right-edge Auto-Advance with debounce + automatic carriage return.
  - **Two-Page Spread View:** Side-by-side layout (`TwoPageSpreadView`, `PageSpreadLayout`, persisted `EditorPageLayoutMode`) with deterministic page pairing (even & odd page counts), pair navigation (`1–2 / 6`, `5 / 5`), full-spread pinch-zoom/pan, and automatic active-page focus on stylus touch (forced to single-page on Infinite Whiteboards).
  - **Zoom Raster Cache (`PageStrokeCache`):** Resolution-aware offscreen `ui.Image` raster cache (capped at `2048px` with debounced post-zoom sharpening) + active-stroke isolation for lag-free zoom on dense scribbles.
  - **Library UX Polish:** Animated Speed-Dial FAB (*New notebook*, *New infinite whiteboard*, *Import PDF*, *Import backup .inkpack*), dedicated creation dialogs, file-type sorting, and custom HSV/Hex cover colors with adaptive WCAG contrast.
- **Complexity:** Medium

### M20 — Reusable Vector Elements Library & Internal Hyperlinks *(Completed — `v0.9.0`)*
- **Delivered in `v0.9.0` (503 tests; followed by `v0.9.1` with 521 tests):**
  - **Reusable Vector Elements Library:** Save Lasso selections, LaTeX equations, and STEM shapes as lossless local vector assets (`INK1`-backed, persisted atomically under `<supportDir>/elements/`), search/filter by category, and stamp onto any page offline with unified `InkCommandStack` Undo/Redo.
  - **Internal Hyperlinks:** Clickable, backwards-compatible internal links (`InternalLinkPageObject`) connecting text, shapes, or regions to specific pages within the same notebook or across notebooks, complete with navigation back-stack, floating **Back** pill, broken-link detection, and vector/raster PDF export parity.
  - **STEM LaTeX & Workflow Polish (`v0.9.0`–`v0.9.1`):** Bundled `STIXTwoMath-Regular.ttf` (SIL OFL 1.1) with matrices/environments, math accents, `\binom`, `\mathbb`, and stacked display limits, plus Cross-Page Lasso Transfer and opt-in Fit-Zoom Cardinal Scroll Lock in `v0.9.1`.
- **Complexity:** Medium

---

## Next / Planned (Post-`v1.0.2` → `v2.0`)

*(Phase 0 quality/CI guardrails, Phase 1 sync/storage/E2E/latency/device-matrix hardening, Phase 2 14-module architectural decomposition, the `v0.9.9` governance/UX milestone, and the `v1.0.0` quick wins and supply-chain release were completed across `v0.9.2`–`v1.0.0` — see [CHANGELOG.md](CHANGELOG.md) for full release notes.)*

| Release | Focus | Status |
| :---: | :--- | :---: |
| **`v0.9.9`** | Governance (`MPL-2.0` + `DCO 1.1`), Tablet P0 Direct-Editing Fixes, Responsive Toolbar & Rich Text Box | Completed |
| **`v1.0.0`** | Stabilization, High-Impact Quick Wins, SBOM/SLSA Provenance & Distribution | Completed |
| **`v1.1`** | Lossless Incremental PDF Engine, PDF Text Selection, Tiled Cache, Tilt/Ink Physics & Multi-Document Workspace | Planned |
| **`v1.2`** | Cross-Notebook `FTS5` Search, Command Palette, Element-Level 3-Way Sync (`INK1` v5) & Interoperability | Planned |
| **`v1.3`** | Pure-Dart Interactive STEM Math & 60 fps Graphs, Timestamp-Synced Audio, Page Layers & Opt-In Encryption | Planned |
| **`v2.0`** | Opt-In Offline OCR & Reactive Math Notes, Sub-Frame Native Stylus Latency & iPadOS Target | Planned |

---

### `v0.9.9` — Governance, Tablet P0 Fixes & Responsive UX *(Completed)*
- **Licensing & Governance:**
  - Transitioned project license to **MPL-2.0** with **DCO 1.1** sign-off enforcement in CI, SPDX license headers (`REUSE.toml` + CI check), `.git-blame-ignore-revs`, `CODEOWNERS`, `NOTICE`, `TRADEMARK.md`, and `SUPPORT.md`.
- **P0 Direct Post-Creation Editing & Lasso Toolbar Mutual Exclusion:**
  - Move object mini-toolbars and resize/rotation handles up to `PageObjectsLayer` (full-page coordinate space with `>= 44×44 dp` touch hit targets) to eliminate out-of-bounds `Stack` hit-test clipping on Shapes, Sticky Notes, and Text Boxes.
  - Prioritize pointer claiming in `InputRouter` (`PointerDownRouter`) for the active selected object's mini-toolbar, handles, and body so edits never spawn duplicate objects or trigger unintended page pan.
  - Share a single `TapRegion.groupId` between `TextField` and its mini-toolbar and set `canRequestFocus: false` on formatting buttons so changing style never dismisses the virtual keyboard or unmounts the bar.
  - Enforce toolbar mutual exclusion with the Lasso: display a single unified toolbar when Lasso selects one object (zero strokes), and hide `ObjectMiniToolbar` in favor of `LassoFloatingToolbar` on multi-object or mixed stroke+object selections.
  - Guarantee immediate post-creation editing parity (drag, resize, rotate, border/fill color, thickness, dash style, duplicate, lock, z-order, delete) and allow tapping existing objects of the active tool type to re-select and edit them directly.
- **Responsive InkNotes-Native Toolbar (Zero Overflow in Portrait & Landscape):**
  - Icon-first controls (`40–44 dp` targets with color/state micro-indicators) with tooltips restricted to mouse/stylus hover or intentional long-press (zero accidental touch tooltips).
  - **3 Quick Pen Slots (`1 · 2 · 3`):** all 3 displayed as compact colored nibs in Landscape; compacted to the active slot plus a fast `1 / 2 / 3` switcher in Portrait.
  - **Insert & STEM Hub (`+` / `Σ`):** groups Sticky Notes, Photo, LaTeX Equation, Elements Library, and Internal Links (promoting key items to top level on wide Landscape viewports).
  - **Sticky Sheet & Study Hub:** groups Ruler/Set Squares/Protractor, SpaceCut, Study Tape, and Laser, dynamically showing the last selected tool on the bar for 1-tap alternation with the Pen.
  - **Floating `Undo / Redo` Pill** anchored in a thumb-accessible corner, compact Palm Reject hand toggle, document overflow menu (`•••` for templates, PDF import, two-page spread, Zoombox, read-only, shortcuts, diagnostics), and a configurable slot model in `EditorPreferencesStore` ready for user-pinned favorites.
- **Auto-Grow Rich Text Box & Floating Formatting Bar:**
  - Viewport- and keyboard-aware floating formatting pill anchored above the active text box (text color + `CustomColorPickerDialog`, font size stepper/presets, `B / I / U / S`, alignment, bulleted/numbered/interactive checklists, text highlight & box background/border, font family Sans/Serif/Mono, indent, internal link insertion, save to Elements, default style, lock/duplicate/delete).
  - Backwards-compatible additive `TextPageObject` properties and per-selection `spans: List<TextStyleSpan>` powered by a pure-Flutter `RichTextEditingController` (zero WebView/external dependencies), keeping plain-text `text` intact for zero-hydration search.
  - Smart list continuation on Enter (auto-exit on double Enter), vertical auto-grow with lateral width handles, automatic cleanup of untouched empty boxes on blur, and full PDF vector export parity in `pdf_objects_renderer.dart`.

---

### `v1.0.0` — Stabilization, Quick Wins & Verified Distribution *(Completed)*
- **High-Impact Quick Wins *(All 6 Completed)*:**
  - [x] **Zoombox Object Parity:** render a transformed read-through `PageObjectsLayer` inside `ZoomboxPanel` so LaTeX equations, shapes, text boxes, sticky notes, Study Tape, and internal links remain visible while writing in the magnified window.
  - [x] **Zero-Streak OKLCH Highlighter & 3 Nib Tips:** add pure-Dart OKLCH perceptual color calibration (inverse `multiply`/`screen` for light/dark paper), per-color opaque `saveLayer` compositing (`BlendMode.darken` / `BlendMode.lighten`) to eliminate overlap streaks, and selectable `Round`, `Chisel 22°`, and `Rectangle` tips.
  - [x] **Proportional Hover Cursor & `StylusProbe`:** display a zoom-scaled hover preview ring (`baseWidth * zoom`) for Pen, Highlighter, and Lasso, plus a `StylusProbe` hardware diagnostic & per-device stylus button learner in Settings.
  - [x] **Palm-First Viewport Rollback (`250 ms`):** snapshot the camera matrix on single-finger touch start and revert unintended palm pan/fling (`< 85 px`) whenever stylus hover or contact arrives within `250 ms`.
  - [x] **Elements Sync & Backup Parity:** include `elements/` (`elements/manifest.json`) in `.inkpack` archives and `ManifestSyncEngine`.
  - [x] **Accessibility, BiDi/RTL & Desktop Polish:** replace whole-canvas `ExcludeSemantics` with targeted semantic nodes for text, sticky notes, equations (`LatexPlainText`), links, and outlines; remove hardcoded `TextDirection.ltr` in painters with proper BiDi/RTL detection and Unicode FSI/PDI isolation; add Windows/Linux desktop file associations and single-instance handoff for `.pdf` and `.inkpack`.
- **CI Guardrails, Supply-Chain Provenance & Distribution Automation *(Completed)*:**
  - [x] **CI Architectural Ratchet Checks:** automated file LOC ceilings and feature import boundary enforcement (`tool/check_arch_ratchets.dart`) wired into CI and local verification scripts.
  - [x] **CycloneDX 1.5 SBOM Generation:** deterministic pure-Dart generator (`tool/generate_sbom.dart`) wired into `.github/workflows/release.yml`, publishing `inknotes-v<version>-sbom.cdx.json` on GitHub Releases and in `SHA256SUMS.txt`.
  - [x] **SLSA Build Provenance Attestations:** `actions/attest-build-provenance` in `.github/workflows/release.yml` (least-privilege OIDC `id-token: write` + `attestations: write` scoped exclusively to the release job), with end-user verification documented in [SECURITY.md](SECURITY.md).
  - [x] **Winget Manifest Automation:** pure-Dart Winget v1.6.0 manifest generator (`tool/generate_winget_manifests.dart` + `packaging/winget/README.md`) producing ready-to-submit `paoloojs.InkNotes` manifests automatically in release CI.
- **`v1.0.0` Release & `v1.0.x` Follow-Ups:**
  - [x] Final `v1.0.0` (`1.0.0+24`) version bump, documentation alignment, and automated **GitHub Releases** / **Winget** manifest readiness.
  - Extended multi-device hardware verification across stylus tablets and multi-hundred-page PDFs in [`docs/DEVICE_MATRIX.md`](docs/DEVICE_MATRIX.md), plus Windows Authenticode code signing (once public adoption thresholds required by open-source signing programs are met), **F-Droid**, **Flathub**, and **Google OAuth verification** (leveraging [PRIVACY.md](PRIVACY.md)), continue as non-blocking **`v1.0.x`** follow-ups.

---

### `v1.1` — Lossless PDF Engine, Ink Physics & Multi-Document Workspace *(Planned)*
- **Lossless Incremental / Pass-Through PDF Export (ISO 32000-1 §7.5.6, Pure Dart):**
  - Append vector Form XObject overlays (`/InkNotesOv`) and incremental `xref` + `/Prev` sections directly onto source PDFs without rasterizing original pages—preserving 100% selectable text, original vector typography, bookmarks/outlines, and links in milliseconds (keeping `package:pdf` as fallback for pure-note notebooks and optional rasterized export).
  - Emit an invisible selectable text layer (`3 Tr`) beneath rendered STIX Two Math LaTeX equations so exported formulas stay searchable and copyable in external PDF readers.
- **PDF Text Interaction & Clip Tool:**
  - Expose `pdfrx` word/line geometry for direct PDF text selection, copy, and text-snapped highlighting.
  - **Desktop mouse-select vs. pen-write:** dragging with a mouse selects/copies/highlights PDF text while the stylus continues writing ink without switching tools; on tablets, finger long-press selects text and opens a contextual menu (*Copy*, *Highlight*, *Create Internal Link*, *Create Sticky Note*).
  - **PDF Clip Tool:** clip a figure or definition from a PDF onto a note/whiteboard while preserving its extracted text in metadata for searchability.
- **Tiled Raster Cache (`512×512`) with Frame Budget:**
  - Introduce `TiledStrokeCache` indexed by `(tileX, tileY, zoomBucket)` for Infinite Whiteboards and deep zoom (`> 2.2×`), querying `QuadTree.queryRect` with double-buffered slots, localized dirty-tile invalidation on stroke commit, and a strict `<= 2 tiles/frame` (`<= 2.5 ms`) raster budget (paired with `QuadTree` empty-branch pruning and local-radius hit-testing).
- **Active Tilt/Azimuth Physics, Pressure Curves & Ink Fidelity:**
  - Activate the `tiltX`/`tiltY` channels already stored in `INK1` while keeping legacy `tilt == 0` rendering unchanged: **Pencil side-of-lead shading** (progressive width expansion and opacity/grain modulation above tilt threshold) and **elliptical Calligraphy nib** (circle-space enclosed-disc pruning to eliminate corner artifacts).
  - Configurable **pressure response curve** (`Linear`, `Soft`, `Firm`, custom 2-point Bézier) with live test pad in Pen Settings.
  - **Lossless multi-attribute RDP** on interior committed points (strict geometry, pressure, tilt, and timing tolerances with intact tapers) to reduce point counts while preserving live-vs-committed parity, plus **zoom-out ink energy conservation** (alpha attenuation floor instead of stroke bloating at `15%–50%` whiteboard zoom).
- **Multi-Tab & Split-Editor Workspace:**
  - Tab bar backed by LRU-cached `NotebookEditorController` instances (`< 50 ms` switching) and side-by-side **Split-Editor** layout (e.g., theory PDF alongside an exercise notebook or whiteboard), plus a 4-edge dockable toolbar, unlimited saved pen presets, and an optional radial Pen Wheel.

---

### `v1.2` — Global Search, Element-Level Sync & Interoperability *(Planned)*
- **Local Cross-Notebook Full-Text Search & Knowledge Graph:**
  - Strictly local **SQLite `FTS5`** index in `library.sqlite` incrementally updated on sidecar save (indexing notebook titles, outlines, text boxes, sticky notes, LaTeX source/plain-text, internal link labels, and extracted PDF/clip text).
  - Instant **Command Palette (`Ctrl+K`)** opening directly to matching pages and centering target objects (`< 15 ms`), alongside notebook/page **Tags**, **bidirectional Backlinks** (*"Linked from..."*), and a lightweight knowledge graph view.
- **Element-Level 3-Way Sync & `INK1` v5 Codec:**
  - Evolve `PageMergeExecutor` from page-level `[Conflict]` copies to **UUID-based element-level 3-way merge** `(base, local, remote)` with an in-page **Visual Diff** overlay (additions, edits, removals) for true same-object conflicts.
  - Additive **`INK1` v5** binary encoding (preserving lossless `v1–v4` readers): deduplicated `StrokeStyle` palette table, sub-decimicron quantization, per-stroke channel flags (`0` bytes for absent tilt/pressure/timestamps), and ZigZag + LEB128 delta-varint compression for 3×–5× smaller stroke payloads and faster sync.
  - Offload heavy `INK1` compression and export pipelines onto background `Isolate`s.
- **Open Interoperability & Custom Templates:**
  - Vector **SVG**, full-page **PNG/WebP**, and **Markdown + LaTeX** exports.
  - Pure-Dart **`.xopp` (Xournal++)** import and user-defined custom page templates.

---

### `v1.3` — Interactive STEM Math, Audio Sync, Layers & Encryption *(Planned)*
- **Pure-Dart STEM Math Engine (`0 MB` ML) & 60 fps `GraphPageObject`:**
  - 100% pure-Dart `core/math_engine/` (recursive AST parser, exact `BigInt` rational/continued-fraction and floating arithmetic, matrices/determinants/RREF/linear systems, symbolic simplification and derivatives, adaptive Simpson numerical integration) paired with a pen-first large-key (`48 dp`) mathematical keypad.
  - Interactive **`GraphPageObject`** at 60 fps: function and parametric plotting, automatic POI detection (zeros, Y-intercept, local extrema, inflection points via bisection), draggable **live tangent tracer** (`dy/dx`), shaded **Simpson definite integral** (`∫ f(x) dx` and `∫ |f(x)| dx`), automatic **parameter sliders** (`a, b, ω, φ`), optional Bode / `s-z` plane plots, and 100% vector PDF export.
- **Inline LaTeX/`mhchem`, Geometric Hold-Adjust & Whiteboard Pagination:**
  - Inline LaTeX (`\(...\)`, `$$...$$`, configurable `$...$`) and chemical notation (`\ce{...}` / `mhchem`) inside `TextPageObject`, plus extended parser support (`align`/`aligned`, `\cancel`, `\underbrace`/`\overbrace`, `\color`).
  - **Geometric Hold-Adjust** after Hold-to-Shape: keep the stylus down to refine vertices with magnetic **Thales' circle `90°` snapping**, symmetry/isosceles/equilateral guides, and neighbor alignment.
  - **Collapsible Sticky Notes** (margin icon collapse with mini-sketch/formula support), non-destructive shape eraser cuts & adaptive `RegionFill`, and **XY-Cut whitespace segmentation** with pull-or-break carryover for zero-clip Whiteboard PDF export.
- **Timestamp-Synced Audio Notes:**
  - Local audio recordings (`notebooks/<id>/assets/`) synchronized to `INK1` v4 `timestampMicros` for **tap-to-seek** on any stroke and time-synced lecture replay (updating [PRIVACY.md](PRIVACY.md) for opt-in `RECORD_AUDIO` permission).
- **User Page Layers, Encryption & Object Time Machine:**
  - Backwards-compatible **User Page Layers** (`layerId`, default `0`) with per-layer visibility, lock, and opacity.
  - Opt-in **App Lock (PIN / Biometrics)**, **at-rest & Sync E2EE encryption** (**Argon2id + XChaCha20-Poly1305** AEAD / SQLCipher evaluation — gated on dedicated human cryptographic review), and per-object **Object Time Machine** revision restore.

---

### `v2.0` — Opt-In Offline OCR & Reactive Math Notes, Native Stylus Latency & iPadOS *(Planned)*
- **Modular 3-Tier Opt-In Offline OCR & Reactive Math Notes:**
  - Preserves Invariant #4 strictly: **0 MB** models in the base installer, **0 MB** idle RAM (automatic session unload after `60 s` inactivity + mutual model-family eviction inside a lane-throttled `Isolate`), **F-Droid-safe** builds via an abstract `RecognitionBackend` (`NoOpRecognitionBackend` fallback), and on-demand **SHA-256-verified** ONNX model packs (compact text pack + quantized INT8 STEM formula pack).
  - **Handwriting Search:** idle-gated spatio-temporal stroke line segmentation (leveraging `INK1` v4 `timestampMicros` and incremental cluster hashing) indexed into strictly local SQLite `FTS5` with 3-tier fuzzy matching.
  - **Lasso → Digital Text:** structure-aware conversion to `TextPageObject` (paragraphs, indentation, lists, estimated font size and ink color) committed as a single undoable command.
  - **Equations → LaTeX, Solutions & Graphs:** normalized multi-object formula rasterization (including `Line`/`Arrow` shapes) feeding `EquationPageObject`, exact/decimal solver, matrix/derivative actions, and interactive `GraphPageObject` insertion.
  - **Reactive Math Notes (`4+3=`, `a=3`, `b=5`, `a^2+3b^2+6=`):** lightweight `EqualsTriggerDetector` with cancellable debounce (`450 ms`), top-down positional `PageMathEnvironment` (spatial clustering on Infinite Whiteboards, cycle detection, symbol-table OCR disambiguation, optional SI dimensional units), non-invasive ghost preview with handwritten `StrokeFont` or typographic `EquationPageObject` output, and reactive `MathResultPageObject` dependency recalculation (coalesced Undo/Redo + frozen rendered output for PDF and no-AI-pack parity).
- **Sub-Frame Native Stylus Bridge, Prediction & Study Workflows:**
  - Optional native stylus history bridges (**Android** `MotionEvent.getHistorical*` / optional low-latency front-buffer overlay; **Windows** `GetPointerPenInfoHistory` on `WM_POINTERUPDATE`) paired with optional **damped kinematic tip prediction** (`<= 12–16 px`, never persisted).
  - Pure-Dart **teachable mathematical symbol templates (`$1`/`$P` with negative veto)**, **FSRS v4 spaced-repetition scheduling** integrated into Study Tape, and an optional Android home-screen quick-note widget.
- **iPadOS & Apple Pencil Target:**
  - Native **iPadOS** build and **Apple Pencil** support enabled by the **MPL-2.0** license transition and verified static-linking dependency compliance.

