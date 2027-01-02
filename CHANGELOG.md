# Changelog

All notable changes to **InkNotes** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.5] - 2027-01-02

### Fixed
- **Android & Desktop Native Bridges, Release Supply-Chain & Tooling (`PR-H5` / #56):**
  - Disabled Android 15/16 multi-instance system UI (`PROPERTY_SUPPORTS_MULTI_INSTANCE_SYSTEM_UI=false`) and switched `MainActivity` to `launchMode="singleTask"` to prevent uncoordinated multi-engine SQLite/file writes, guarded `onCreate` against duplicate launch-intent re-imports on Activity recreation, added FIFO `ArrayDeque` + Dart readiness handshake across `IntentChannelBridge.kt` and `AndroidIntentService`, and enforced `ACTION_SEND_MULTIPLE` limits (`50` files, `250 MiB` cumulative).
  - Removed the Windows UIPI bypass (`MSGFLT_ALLOW`) on `WM_COPYDATA`, extended `FindPrimaryInstanceWindow()` polling to `5 s`, added native cold-start file-open buffering (`getPendingFiles`) on Windows and Linux, added `WM_FONTCHANGE` null-checks and `OnDestroy` `HWND` preservation, made `DesktopFileOpenCoordinator._defaultOpenNotebook` non-blocking, added RFC 8089 `file://localhost/...` support, and aligned Windows/Linux/macOS metadata and packaging (`Runner.rc`, `inknotes.iss` `uninsdeletekeyifempty`, Linux `io.github.paoloojs.inknotes`, macOS `InkNotes.app` and `MainMenu.xib`).
  - Pinned and verified the `appimagetool` `1.9.1` SHA-256 digest in `packaging/linux/package_linux.sh`, hardened `.github/workflows/release.yml` (hard fail on tag/pubspec version mismatch, full SPDX/ratchet/format/Kotlin unit-test gates, SLSA attestations & Draft Release restricted to release-signed tags, escaped `android/key.properties`) and `.github/workflows/ci.yml` (removed silent macOS `continue-on-error`, `-j 2` on `windows-verify`), extended `check_docs_sync.dart`/`generate_sbom.dart`/`verify.{ps1,sh}`/`wt.ps1`/`check_arch_ratchets.dart`/`REUSE.toml`, and hardened `integration_test/` teardown and monotonic benchmark timestamps.
- **LaTeX Edge Cases, UI Responsiveness, Native Resource Cleanup & Hot-Path Performance (`PR-H6` / #57):**
  - Fixed unclosed `\left` inside braced groups (`\frac{\left(a+b}{c}`) in `LatexParser`/`LatexCommandParser` and added finite / `> 0` `fontSize` guards in `LatexLayoutMetrics`/`LatexLayoutEngine`.
  - Eliminated `RenderFlex` overflows across narrow split-screen (`320–360 dp`), landscape + IME, and `1.6x` text scaling in editor and library dialogs, toolbars (exposing full-notebook Export PDF and Search in the narrow overflow menu `< 480 dp`), popovers, Zoombox dock/header, Lasso/text toolbars, `ToolTuningPanel` (with `42 pt` highlighter support), `NotebookSearchBar`, `InternalLinkPageObject`, `NotebookCard`, and `TrashView`/`BackupHistoryDialog`/`MoveNotebookDialog`; fixed `CreateInternalLinkDialog` error fallback, scrolled checklist hit-testing, bottom-edge rotate handle flip, Android `buttons == 0` stylus taps, unconditional `Transform.rotate` with `file.stat()` image reload, wake-lock/Zen restoration after cross-notebook links, `FloatingZoomPill` tap-to-unlock, `untitledWhiteboard` default title, and localized the remaining 5 hardcoded UI strings (EN/IT).
  - Closed native `TextPainter` (`ui.Paragraph`) and `ui.Codec` leaks across hot-path painters, LaTeX, `LassoScreenshotService` (`<= 2400 px` decode cap), and `PdfRasterRenderer`; moved PDF isolate handoff to zero-copy `TransferableTypedData`; added session `HttpClient`/`SecurityContext` pooling, `MKCOL` caching, and BFS directory/depth caps in `WebDavSyncProvider` and `GoogleDriveHttpClient`; made `LocalLogService` `initialize`/`hasLogs`/`readLogs` truly async with `flush: true` limited to `error`/`fatal`; and optimized raster cache LRU (`touchBudget()`), pending bake preservation, single-path dashed lasso rendering, `SingleShapeObjectPainter.shouldRepaint`, Whiteboard image `RepaintBoundary`, `WhiteboardMinimap`, night-mode overlay surfaces, and `LibraryAppBar` search updates.

### Changed
- **Hardware Verification & Release Alignment (`v1.0.5`):** Updated the **Lenovo Idea Tab 11 (Android 16)** entry in `docs/DEVICE_MATRIX.md` for `v1.0.5` re-testing and aligned `README.md`, `ROADMAP.md`, `SECURITY.md`, `PRIVACY.md`, and Windows/F-Droid packaging metadata for the `v1.0.5` (`1.0.5+29`) patch release.

## [1.0.4] - 2026-12-30

### Fixed
- **Stroke Cache, PDF Export/Import, View Parity & Ink Engine Auxiliaries (#53):**
  - Eliminated stale pre-zoom dimensions, broken 1-slot serialization across `invalidate()`, and undo-during-merge corruption in the stroke raster cache (`StrokeBakeExecutor`, `StrokeBakeScheduler`, `StrokeLayerRasterizer`), and enforced the `3072 px` GPU texture cap in `PdfPageLayer` on large CAD/poster PDFs.
  - Fixed vector PDF export crashes on non-Latin-1 `StickyNotePageObject` text (`€`, curly quotes, Greek letters, emojis), moved `ImagePageObject` below the ink layer in vector PDF export, fixed uniform aspect-ratio scaling on wide PDF backdrops, disambiguated duplicate-title failure keys in bulk export, moved `PdfImportService` cleanup strictly after `pdfDoc.dispose()` (fixing Windows file-lock errors), shipped Android SAF multi-PDF ZIP export via `FilePicker.saveFile` with `ConcurrentModificationError`/trash guards, hardened `PdfPasswordDialog` IME privacy flags, and handled `launchUrl == false` in `SettingsUpdatesSection`.
  - Delivered cross-view parity across unbounded Whiteboard coordinates (`GeometryTool`, `SpaceCut`), `LassoScreenshotService` (PDF backdrop, Whiteboard world-space, page rotation, StickyNote clipping, localized empty-region error), rotated directional highlighter hover cursors, `PaperTemplatePainter` dark-surface checks, `TwoPageSpreadView` Lasso/Polyline overlays, and `ZoomboxPanel` (non-drawing tool filtering, shape callbacks, page rotation, stylus side button & palm arbiter, `contentRect`-anchored auto-advance, sharp ink/PDF scaling).
  - Applied surgical hardening fixes to auxiliary modules in `lib/core/ink_engine/` (encode sanitization in `InkBinaryCodec`, baseline-anchored `RecognizedShape.adjustedTo` + `_sampleSegment` cap, accurate `ScribbleDetector` segment/polygon hit-testing, sentinel `Rect2D.empty`, `OklchHighlighterColor` finiteness guards, parent-held spanning items in `QuadTreeSpatialIndex`, lazy-sorted `PageInkDocument` with atomic `applyTransientErase`, reduced allocations in `HighlighterTipGeometry`, iterative `_rdp` in `PointDecimator`), keeping the 4 frozen pipeline files (`input_filter.dart`, `pressure_mapper.dart`, `stroke_smoother.dart`, `outline_builder.dart`) strictly untouched and preserving `INK1` v1–v4 compatibility.
  - Added defensive `copy + delete` quarantine fallback in `PageStorageRecovery.moveToQuarantine` and stabilized Windows CI widget test polling loops with `Stopwatch(15s)`.
- **Concurrent Sync Integrity, Library Folders, Backups, Updates & Theme Persistence (#54):**
  - Eliminated concurrent sync remote payload corruption (`SHA-256 mismatch`) across Notebooks and Elements via optional, backwards-compatible content-addressed remote blob paths (`inkBlobPath`/`sidecarBlobPath`, `elements/<id>.<sha16>.*`), deferred obsolete remote deletes until conditional manifest commit (`If-Match`), and deterministic deferred conflict copies.
  - Reconciled `remote.folderPath` in Case C notebook merges, enforced connection/receive/idle timeouts and byte caps across Google Drive HTTP/OAuth and chunked WebDAV uploads, moved local token clearance before remote revocation in `SyncSettingsDialog`, defended `sync.lock.json` against future/inverted clock skew, surfaced `SyncWarningKind.corruptSyncState` for corrupt `sync_tombstones.json`, wrapped `downloadWholeNotebook` in an atomic Drift transaction, completed `.inkpack` rollback for pre-existing directories and `<root>/elements`, and aligned `GoogleDriveFolderIndex.listFiles` with `DriveMatchingFile.compareWinner`.
  - Made `softDeleteFolder`/`restoreFolder` recursive and cycle-safe with orphaned-parent reset to root, moved `LibraryTrashStore.watchTrashItems` to per-subscriber `Stream.multi`, made `folderBreadcrumbProvider` reactive to live folder renames, escaped SQL `LIKE` wildcards (`\`, `%`, `_`), and serialized `DatabaseBackupService` with safe abort on busy `wal_checkpoint` and single `PRAGMA quick_check`.
  - Enforced strict SemVer validation and rejected `draft`/`prerelease` payloads in `UpdateCheckerService` (preserving manual-only policy), and added `_hasUserMutated`/`ref.mounted` guards plus serialized `AtomicFileIo` persistence in `ThemeModeNotifier`.

### Changed
- **Hardware Verification & Release Alignment (`v1.0.4`):** Updated the **Lenovo Idea Tab 11 (Android 16)** entry in `docs/DEVICE_MATRIX.md` for `v1.0.4` re-testing and aligned `README.md`, `ROADMAP.md`, `SECURITY.md`, `PRIVACY.md`, and Windows/F-Droid packaging metadata for the `v1.0.4` (`1.0.4+28`) patch release.

## [1.0.3] - 2026-12-30

### Fixed
- **Security, Storage Integrity & Defensive JSON (#50):**
  - Eliminated plaintext credential leaks in `sync_preferences.json.bak` during `SyncCredentialMigration` and prevented transient keystore `PlatformException` errors from permanently latching in-memory fallback or blocking OS keystore deletion.
  - Enforced strict single-segment and confinement validation across `AppDirectories`, `PageStorageService`, and `InkpackSecurity` (blocking `""`, `"."`, `:`, NTFS ADS, control chars, trailing dots/spaces, and Windows reserved device names), confined cross-notebook `.inkpack` image paths, and added `maxEntryCount` (`20000`) against 0-byte multi-file ZIP bombs.
  - Added canonical per-path reader/writer locking and unique temporary files (`AtomicFileIo`), automatic `.ink.bak` recovery for 0-byte `.ink` files, `.json.bak` recovery in `loadPageSidecar`, and hardened `LibraryIntegrityService` (zero false positives on blank/unannotated PDF pages, `.tmp` promotion before quarantine, asset protection when sidecars are unreadable).
  - Replaced unprotected JSON casts and enforced finite/positive geometry validation across all 7 `PageObject` subtypes, `PageSidecarData`, `TextStyleSpan`, `ReusableElement`, `ElementsSyncManifest`, `EditorPreferencesStore`, and `TextBoxDefaults`, plus synchronized/atomic `ElementsRepository`, `ElementsTombstoneStore`, and monotonic `ElementsListNotifier`.
- **Editor Lifecycle, Rich-Text, Input Safety & Read-Only Mode (#51):**
  - Fixed permanent Draft TextBox data loss on `Undo → Redo`, captured synchronous snapshots on `dispose()` for unhydrated dirty pages and `lastOpenedPageIndex`, added post-`await` `isDisposed()`/`identical` guards and `PdfDocument` disposal, serialized `setPageStyleAt`/`importPdfFile` through `_saveChain`, stabilized `duplicatePageAsync`/`NotebookSearchService` by `pageId`, switched Cross-Page Lasso Transfer to fresh UUIDs + top `zIndex`, reallocated `zIndex` on `paste`/`duplicate`, and cleanly canceled active gesture sessions on `undo`/`redo`/`clearPage`/`clearLassoSelection`.
  - Fixed systematic rich-text span truncation in `pruneRedundant` on typing/smart-list/paste, added UTF-16 surrogate pair safety for emojis (`adjustForTextEdit`), fixed pure inserts at `span.end`, hardened `RichTextEditingController` (`isDisposed`, `withComposing`, surrogate-safe clamping, coalesced `syncFromModel`), fixed middle-line smart-list Enter and collapsed-cursor `pendingTypingStyle`, and deferred `StickyNotePageObject` controller sync with full offset clamping.
  - Replaced `normalizeRadians` loops with `O(1)` finite-safe reduction, added `NaN`/`<= 0` guards across viewport/spread cameras and input boundaries, fixed `CanvasHoverCursorController.dispose` use-after-dispose and overlapping non-stylus pointer freezes, restored 3-finger Redo during post-stylus cooldown without regressing pinch anti-undo, prevented palm contact from canceling stylus tap-spawn, and kept mid-drag handles/`PageObjectItem`/`ZoomboxOverlay` consistent.
  - Added post-`await` `mounted` guards across color pickers and editor PDF export, fixed the `CreateInternalLinkDialog` async notebook-switch race, and enforced Read-Only Mode across overflow menu actions, `+ Page`, and insertion tools.

### Changed
- **Hardware Verification & Release Alignment (`v1.0.3`):** Updated the **Lenovo Idea Tab 11 (Android 16)** entry in `docs/DEVICE_MATRIX.md` for `v1.0.3` re-testing and aligned `README.md`, `ROADMAP.md`, `SECURITY.md`, `PRIVACY.md`, and Windows/F-Droid packaging metadata for the `v1.0.3` (`1.0.3+27`) patch release.

## [1.0.2] - 2026-12-29

### Fixed
- **Universal Lasso OBB (#48):** Extended `LassoOrientedBox` to **all** non-empty Lasso selections (single stroke, multi-stroke, single `PageObject`, multi-object selections such as `TextBox + Shape`, and mixed selections), preserving orientation, center, cumulative `15°` magnetic snap, and symmetric handles across consecutive rotations, rotated resize, horizontal/vertical flip, duplicate/copy/cut/paste, lock, and Cross-Page Lasso Transfer (`lasso_obb_fitter.dart`, `cross_page_lasso_geometry.dart`).
- **Zero Involuntary Undo on Pinch-Zoom (#48):** Hardened `MultiFingerTapRecognizer` with inter-finger span (`6.0 px`), centroid displacement (`10.0 px`), and arrival window (`160 ms`) thresholds plus session-wide lockout until `activeTouchCount == 0` on viewport zoom/pan, promotion of held pointers after movement or hold timeout, multi-touch re-landing, `PointerCancel`, and stylus arrival.
- **Smooth Pinch-Zoom without Spikes or Hover Stalls (#48):** Switched `ViewportNavigationHandler` to a fixed pointer-pair `(baselineSpan, baselineScale)` baseline with `minPinchSpanPx = 24.0` and a `[0.33, 3.0]` teleport guard, enabled `allowPinchAboveTwoPointers: true` symmetrically across `InputRouter` and `TwoPageSpreadInputRouter`, added auto-recovery of a stuck `isStylusDown` lock on incoming `PointerHoverEvent(kind: stylus)`, pruned stale held pointers (`1500 ms`), and stopped counting `PointerCancelEvent` in `rejectedTouchEvents`.

### Changed
- **Hardware Verification & Release Alignment (`v1.0.2`):** Updated the **Lenovo Idea Tab 11 (Android 16)** entry in `docs/DEVICE_MATRIX.md` for `v1.0.2` re-testing and aligned `README.md`, `ROADMAP.md`, `SECURITY.md`, `PRIVACY.md`, and Windows/F-Droid packaging metadata for the `v1.0.2` (`1.0.2+26`) patch release.

## [1.0.1] - 2026-12-29

### Fixed
- **Stylus, Palm Rejection & Overlays (#44):** Immediately unblocked (`0 ms`) 2-finger pinch-zoom and pan during post-stylus palm cooldown and stylus hover (`CooldownTouchHoldTracker`), protected active multi-touch gestures from `PalmFirstViewportRollback`, expanded the `← Back to page N` pill hit target to `>= 44×44 dp` with immediate first-tap response (including Android 16 stylus taps reporting `buttons == 0`), and gave `ZoomboxOverlay` exclusive drag/resize priority for both stylus and touch input (including in `TwoPageSpreadView`).
- **Cross-Page Input Handoff (#45):** Added continuous cross-page handoff across page boundaries for Pen, Highlighter (Liang-Barsky boundary clipping with zero ghost points outside the page), Eraser (Whole-Stroke and Precision with independent per-page Undo/Redo), Laser Pointer, and the multi-page hover cursor across both continuous page strips and `TwoPageSpreadView`, plus clean boundary clamping for Shapes, `Study Tape`, and Lasso tracking.
- **Page Objects, Lasso OBB & Internal Links (#46):** Separated *Selected* state (full-body drag without `TextMagnifier` interference) from *Text Editing* state on Sticky Notes and Text Boxes with a priority top drag strip, aligned Lasso rotation and symmetric oriented bounding boxes (OBB) for single rotated `PageObject` selections (eliminating double rotation and drift), enabled direct dragging of Internal Links with both the Link and Lasso tools, integrated the color-wheel picker (`CustomColorPickerDialog`), and anchored newly created links explicitly at the tapped canvas point.

### Changed
- **Hardware Verification & Release Alignment (`v1.0.1`):** Recorded initial real-hardware Android 16 tablet findings for **Lenovo Idea Tab 11** in `docs/DEVICE_MATRIX.md` and aligned `README.md`, `ROADMAP.md`, `SECURITY.md`, `PRIVACY.md`, and Windows/F-Droid packaging metadata for the `v1.0.1` (`1.0.1+25`) patch release.

## [1.0.0] - 2026-12-28

### Added
- **Zoombox Object Parity:** Rendered a transformed read-through `PageObjectsLayer` inside `ZoomboxPanel` so LaTeX equations, shapes, text boxes, sticky notes, Study Tape, and internal links remain visible while writing in the magnified window.
- **Zero-Streak OKLCH Highlighter & 3 Nib Tips:** Added pure-Dart OKLCH perceptual color calibration for light and dark paper, per-color opaque `saveLayer` compositing (`BlendMode.darken` / `BlendMode.lighten`) to eliminate overlap streaks, and 3 selectable highlighter tips (`Round`, `Chisel 22°`, `Rectangle`).
- **Proportional Hover Cursor & `StylusProbe`:** Added a zero-rebuild, zoom-scaled hover preview cursor for Pen, Highlighter, and Lasso, plus an offline `StylusProbe` hardware diagnostic and per-device stylus side-button learner in Settings.
- **Palm-First Viewport Rollback (`250 ms`):** Added camera matrix snapshotting on single-finger touch start that automatically reverts accidental palm pans/flings (`< 85 px`) whenever stylus hover or contact arrives within `250 ms` across single-page notebooks, Infinite Whiteboards, and Two-Page Spread views.
- **Elements Sync & Backup Parity:** Included the reusable vector elements library (`elements/manifest.json` with SHA-256 content hashes, 3-way merge, and tombstone propagation) in `.inkpack` portable archives and `ManifestSyncEngine` across Syncthing/Local Folder, WebDAV, and Google Drive.
- **Accessibility, BiDi/RTL & Desktop Polish:** Replaced whole-canvas `ExcludeSemantics` with targeted `PageSemanticsOverlay` semantic nodes (text boxes, sticky notes, LaTeX equations via `LatexPlainText`, internal links, and outlines), added BiDi/RTL direction detection (`detectTextDirection` / `isolateBidi`) in canvas painters and PDF export, and added Windows/Linux `.pdf`/`.inkpack` file associations with single-instance handoff.

### Changed
- **CI, Supply-Chain & Distribution Readiness:** Enforced file-LOC and feature-import boundary ratchets (`tool/check_arch_ratchets.dart`) in CI and local verification scripts, added deterministic CycloneDX 1.5 SBOM generation (`tool/generate_sbom.dart`), wired least-privilege SLSA Build Provenance attestations (`actions/attest-build-provenance`) into `.github/workflows/release.yml`, and added automated Winget v1.6.0 manifest generation (`tool/generate_winget_manifests.dart`).
- **Release Alignment (`v1.0.0`):** Updated `ROADMAP.md` (marking `v1.0.0` completed), `README.md`, `SECURITY.md`, `PRIVACY.md`, and Windows/F-Droid packaging metadata for the `v1.0.0` (`1.0.0+24`) release.

## [0.9.9] - 2026-12-23

### Added
- **Compact Responsive Toolbar (P0):** Introduced an icon-first responsive editor toolbar with zero overflow across Portrait and Landscape viewports (`< 480`, `480–779`, `780–999`, `>= 1000 dp`), hover/long-press-only tooltips, 3 adaptive Pen slots, an *Insert & STEM* hub, a sticky *Sheet & Study* hub, a complete `•••` overflow menu, a floating `Undo / Redo` pill, an adaptive page indicator, and backwards-compatible `ToolbarPreferences`.
- **Auto-Grow Rich Text Box & Floating Formatting Bar:** Added backwards-compatible additive rich-text fields and per-selection `spans` on `TextPageObject`, a pure-Flutter `RichTextEditingController`, a keyboard-anchored floating formatting bar, smart lists (`• `, `1. `, `☐ `) with undoable interactive checklists, vertical auto-grow, automatic cleanup of newly created empty boxes on blur, persistent `TextBoxDefaults`, and vector/raster PDF export parity (`pdf_text_object_renderer.dart`).

### Changed
- **Licensing & Governance (MPL-2.0 + DCO 1.1):** Transitioned the project license from GPLv3 to the **Mozilla Public License 2.0 (MPL-2.0)** for all development after `v0.9.8` (releases up to `v0.9.8` remain licensed under GPLv3 for recipients), adopted the **Developer Certificate of Origin (DCO 1.1)** with an automated `dco-check` CI job on pull requests, added `SPDX-License-Identifier` headers with `REUSE.toml`, automated SPDX header checks in CI, and `.git-blame-ignore-revs`, plus repository governance files (`CODEOWNERS`, `NOTICE`, `TRADEMARK.md`, and `SUPPORT.md`).
- **Roadmap (`ROADMAP.md`):** Updated the forward release roadmap (`v0.9.9` → `v2.0`) and marked `v0.9.9` as completed.

### Fixed
- **Direct Object Editing & Lasso Parity (P0):** Lifted resize (`>= 44×44 dp`) and rotation (`>= 48×48 dp`) handles and object overlays to `PageObjectsLayer` for out-of-bounds hit-testing, prioritized pointer claiming in `InputRouter` and `TwoPageSpreadInputRouter`, unified `TapRegion` / `StylusTapTarget` focus handling, enforced toolbar mutual exclusion with the Lasso (unified toolbar when selecting 1 single object and 0 strokes), and restored full style and z-order editing parity on already-placed shapes.

## [0.9.8] - 2026-12-22

> **Pre-Release & Licensing Notice:** This pre-release is dedicated to gathering real-hardware validation reports on Android stylus tablets and Windows devices (see [`docs/DEVICE_MATRIX.md`](docs/DEVICE_MATRIX.md) and the `device_report` issue template). `v0.9.8` is the **final release distributed under GPLv3**; subsequent versions after the `v0.9.8` tag will transition to **MPL-2.0** + **DCO**.

### Changed
- **Architectural Modularization (Phase 2 Complete — 14 Decomposed Modules):** Completed the modular decomposition of large codebase files into focused, testable sub-modules with zero behavioral regressions:
  - **Sync & Packaging:** Split `manifest_sync_engine`, `inkpack_service`, and `google_drive_sync_provider` into cohesive modules (`manifest_sync/`, `inkpack/`, `google_drive/`).
  - **LaTeX Engine & Shared Canvas/PDF Layout Engine:** Split `latex_engine` into pure acyclic modules (`domain/latex/`) and unified the LaTeX layout engine across Canvas (`latex_painter`) and vector PDF rendering.
  - **Shared Core Document Domain (`lib/core/document_model/`):** Extracted `page_objects`, `stem_shapes`, and `PageStyle` into a neutral core package, eliminating all cross-feature imports from `library` and `sync` into `editor`.
  - **Editor Rendering, Input & State:** Split `page_stroke_cache`, unified palm-rejection logic across `input_router` and `two_page_spread_input_router`, and modularized `viewport_controller` and `notebook_editor_controller`.
  - **UI Widgets & Library Persistence:** Split `page_object_item`, `shape_settings_popover`, `settings_dialog`, and `library_repository` into focused modules and stores.
- **Quality & Reliability:** Expanded automated test coverage to **816 tests** (unit, widget, golden, and Windows E2E suites) with **zero changes to the core ink engine (`lib/core/ink_engine/`)** compared to `v0.9.7`.

### Fixed
- **Windows Application Icon (`app_icon.ico`):** Encoded sub-256 px frames as uncompressed 32-bit BMP/DIB for consistent rendering across Windows Explorer, taskbar, and installer surfaces.

## [0.9.7] - 2026-12-21

### Added
- **End-to-End Integration Test Suite (`integration_test/`):** Added a unified 4-flow E2E test suite (`all_e2e_test.dart`, `e2e_notebook_and_pdf_test.dart`, `e2e_intent_and_sync_test.dart`) verifying notebook creation with variable-pressure stylus persistence across cold restart, 2-page PDF import/annotation/export, Android cold/warm intents (`VIEW` / `SEND` + `file_too_large` guard), and Local Folder sync with bidirectional client convergence.
- **Android KVM Emulator E2E & Kotlin JUnit in CI:** Added the `android-e2e` KVM Android emulator job (`Nexus 4`, `--no-enable-impeller`, `tool/run_android_e2e.sh`) and Android Kotlin unit tests (`:app:testDebugUnitTest`) to `.github/workflows/ci.yml`, plus Android verification hooks in `tool/verify.ps1` and `tool/verify.sh`.
- **Stylus Latency Harness & Hardware Validation Docs:** Added `StylusLatencyTracker` (`lib/core/diagnostics/stylus_latency_tracker.dart`), a reproducible pen-to-frame benchmark (`integration_test/stylus_latency_benchmark_test.dart`), `docs/LATENCY_BASELINE.md`, `docs/DEVICE_MATRIX.md`, and the `.github/ISSUE_TEMPLATE/device_report.yml` hardware report template.
- **Linux & macOS Desktop Branding Icons:** Extended `tool/generate_app_icons.dart` (with pure-Dart `tool/vector_drawable_parser.dart` and regression tests) to generate the Linux runner/desktop icon (`linux/runner/my_application.cc`, `linux/CMakeLists.txt`, `packaging/linux/package_linux.sh`) and full macOS `AppIcon.appiconset` (16–1024 px).

### Changed
- **Experimental macOS Support Notice:** Explicitly marked macOS builds as **experimental** in `README.md` and `docs/DEVICE_MATRIX.md` until macOS CI runners, App Sandbox entitlements, and physical hardware are verified.

### Fixed
- **Narrow-Viewport `LibraryAppBar` Overflow:** Made `LibraryAppBar` responsive below `720 dp` via `LayoutBuilder`, switching inline search to an expandable compact search bar and grouping secondary actions in `LibraryAppBarOverflowMenu` while keeping the Settings button directly tappable — eliminating the `92 px` `RenderFlex` overflow on `384×640` (Nexus 4) and `360×640` viewports, covered by dedicated responsive widget tests.

## [0.9.6] - 2026-12-19

### Added
- **Concurrent Sync Protection:** Two-level protection with remote TTL lease lock (`sync.lock.json`) and conditional uploads (`ETag` / `If-Match` / `If-None-Match`) across WebDAV, Google Drive (with deterministic `POST` deduplication), and Local Folder (`.inklock` atomic sentinel).
- **Commutative Page Ordering:** Additive `pageOrder` and `pageOrderHlc` fields in `NotebookManifest` (fully backwards-compatible with `schemaVersion = 1`) for deterministic, commutative page-order merges.
- **Transactional `.inkpack` Import & Collision Dialog:** Atomic staging with SQLite/filesystem rollback on failure and interactive `Skip / Overwrite / Import as Copy` resolution (Drift schema `v4 -> v5` with `isImportedCopy`).
- **Format Forward-Compatibility:** Dedicated `UnsupportedFormatVersionException` (never quarantines or overwrites future `.ink` files from `.bak`), write-protection on future pages, optional `minReaderVersion` in sync manifests, and `INK1` v1–v4 binary fixtures in CI.
- **Custom CA Certificates for WebDAV:** Support for importing self-signed PEM/CRT CA certificates into an isolated `SecurityContext` for self-hosted Nextcloud/Synology instances.
- **Branding Icons:** Multi-resolution Windows `app_icon.ico` (16–256 px) and `512×512` PNG icon generated directly from the Android vector artwork.

### Changed
- **Streaming I/O & Google Drive Session Cache:** Migrated WebDAV, Google Drive, Local Folder, `_downloadWholeNotebook`, and desktop `.inkpack` exports to file-backed streaming transfers with chunked resumable uploads (> 5 MiB) and per-session `path -> fileId` caching.
- **Zero-Hydration Outline & Bookmarks:** Opening Outline/Bookmarks tabs and searching PDF outlines no longer hydrates `.ink` strokes into RAM.
- **Structured Metadata & l10n:** Replaced hardcoded `[Conflict]`, `(Imported)`, and `Page N` strings in the data layer with structured metadata and localized EN/IT UI rendering.

### Fixed
- **Anti-Trash Sidecar Guard:** Local pages with sidecar-only content (`.json` without `.ink`) are now protected from accidental trashing when still present on the remote.
- **Corrupt State Quarantine:** Corrupt `sync_state.json` and `sync_tombstones.json` files are quarantined (preserving valid partial entries) with localized warning banners in the Sync UI.
- **Tombstone Ordering & Pruning:** Enforced tombstone-first deletion (`tombstone -> manifest.json -> remaining files`), safe post-upload resurrection, and deterministic 90-day pruning.
- **Error Handling & Logging:** Closed all 5 `discarded_futures` sites from the Phase 0 audit and routed remaining `debugPrint` / silent `catch (_)` calls in `data/` and `state/` to `LocalLogService`.

## [0.9.5] - 2026-12-16

### Added
- Android Adaptive Icons (`mipmap-anydpi-v26`) with dark slate / blue InkNotes vector artwork and Material You monochrome layer.
- `tool/check_docs_sync.dart` to enforce version, `FILE_FORMAT.md` schema, and ARB key parity in CI.
- Blocking `test-gate` job (Ubuntu + Windows) in `.github/workflows/release.yml` and `ink_engine` benchmark smoke check in `.github/workflows/ci.yml`.
- `.git-blame-ignore-revs` to keep `git blame` clean across the global formatting pass.

### Changed
- Aligned `README.md`, `ROADMAP.md`, `PRIVACY.md`, `SECURITY.md`, and `docs/FILE_FORMAT.md` with `INK1 v4`, Drift schema `v4`, `SecureCredentialStore`, and local redacted diagnostic logs.
- Formatted all Dart files (`lib/`, `test/`, `tool/`) and enabled strict analyzer rules (`strict-casts`, `strict-inference`, `strict-raw-types`, `discarded_futures`, `avoid_dynamic_calls`, `prefer_final_locals`).
- Consolidated the color picker into `lib/core/widgets/` and extracted `PopoverStepperSlider`.

### Fixed
- Stabilized the `.inkpack` Speed-Dial FAB import test under parallel `verify.ps1` execution.
- Removed the orphan `sqlcipher_flutter_libs` rule from `android/app/proguard-rules.pro`.

## [0.9.4] - 2026-12-16

### Added

- **`INK1 v4` Binary Stroke Format:** compact per-point `timestampMicros` encoding (8-byte `int64` base timestamp + ZigZag LEB128 deltas, zero overhead when timestamps are absent) with full backward compatibility for `v1`–`v3` payloads.
- **Secure Sync Credential Storage:** platform-native `SecureCredentialStore` (`flutter_secure_storage` backed by Android Keystore, Windows DPAPI, macOS Keychain, and Linux SecretService) with automatic transparent migration of WebDAV/Google Drive credentials from legacy storage and a safe in-memory fallback with sanitized logging.
- **Golden UI & Visual Regression Suite:** deterministic golden tests (`test/golden/`) with canonical Windows baselines covering page templates, writing tools, LaTeX STEM rendering, and library views.

### Fixed

- **Google Drive Network Resilience:** added exponential-backoff retry for transient `HttpException` connection aborts/resets/closures (`Software caused connection abort`, `Connection reset by peer`, `Broken pipe`) and `HandshakeException` in `GoogleDriveSyncProvider`.

### Changed

- **CI/Release Workflow Hardening:** non-blocking `macos-latest`, `workflow_dispatch`, Node 24 GitHub Actions (`setup-java` v5, `download-artifact` v8), Gradle dependency caching (`setup-gradle` v6.5.0), APK build retries against transient Maven Central `429` rate limits, and Windows-canonical golden test execution (`--exclude-tags golden` on Ubuntu).

## [0.9.3] - 2026-12-14

### Added

- **Linux & macOS Official Releases:** added automated CI packaging for Linux (`InkNotes-X.Y.Z-linux-x64.AppImage` and `.tar.gz` with `.desktop` entry) and macOS (`InkNotes-X.Y.Z-macos.dmg`) attached to GitHub Releases with a unified `SHA256SUMS.txt`.
- **F-Droid Preparation:** added GPLv3 F-Droid metadata template (`packaging/fdroid/io.github.paoloojs.inknotes.yml`) and updated `docs/RELEASING.md`.

### Changed

- **Android R8 & Signing Guard:** enabled R8 code minification and resource shrinking (`isMinifyEnabled = true`, `isShrinkResources = true`) with conservative `proguard-rules.pro`, and blocked silent fallback to debug signing on release builds unless `-PallowDebugSigning=true` is explicitly passed.
- **CI/CD Supply-Chain Hardening:** pinned all GitHub Actions in `ci.yml` and `release.yml` to full 40-char commit SHAs, enabled the full `flutter test` suite on `windows-latest`, and added a Windows `unzip` PATH fallback.
- **macOS Entitlements & Docs:** added `com.apple.security.files.bookmarks.app-scope` entitlement and updated `README.md` with Linux/macOS/Gatekeeper installation instructions.

## [0.9.2] - 2026-12-14

### Security

- **Android Intent Hardening:** removed `file://` scheme from `ACTION_VIEW`, added canonical-path / private-directory checks and filename sanitization in `IncomingContentCopier.kt` and `IncomingIntentParser.kt`, covered by 23 new Kotlin JUnit tests.
- **OAuth & WebDAV Hardening:** loopback `/oauth2redirect` server now ignores invalid-state requests (HTTP 400) and keeps listening until valid callback or timeout; disabled HTTP redirects (`followRedirects = false`) in `WebDavSyncProvider` to prevent `Authorization` header leaks.
- **Diagnostic Log Privacy:** automatic redaction of local user paths (Windows/macOS/Linux/Android) on log read and export in `LocalLogService`.

### Changed

- **Sync Engine Reliability:** resilient `SyncStateStore.load()` with automatic quarantine + `SyncWarningKind.corruptSyncState`, safe tombstone-first deletion order with 90-day conservative pruning, `SyncRemoteLock` (TTL) + anti-trash guard (`remotePageStillExists`), and 3-way page reorder synchronization (`pageOrderHash`).
- **Google Drive Network Resilience:** exponential backoff with `Retry-After` on `429`/`403` rate-limit/`5xx` and `uploadType=resumable` for payloads > 5 MiB.
- **Tablet Memory Optimization:** capped default `InkCommandStack` depth to `120` and updated `NotebookSearchService` to read page sidecar JSONs directly without hydrating `.ink` files.
- Aligned `SECURITY.md` (`0.9.x`), `PRIVACY.md`, `README.md`, and `ROADMAP.md` (539/539 Dart + 23/23 Kotlin tests passing).

## [0.9.1] - 2026-12-14

### Added

- **Fit-Zoom Cardinal Scroll Lock (opt-in):** new editor setting (`lockScrollAxisAtFitZoom`) that locks panning to the 4 cardinal directions when viewing pages at fit zoom (`scale <= fitScale + 0.02`) and automatically switches to free 360° panning when zoomed in (single-page & two-page spread; always free on infinite whiteboard).
- **Cross-Page Lasso Transfer:** unclipped `O(1)` floating drag preview (`CrossPageLassoOverlayPainter`) and atomic transfer of selected strokes and unlocked objects across pages with Undo/Redo and out-of-bounds clamp.
- 2 new EN/IT localization keys (750/750 parity) and 18 new regression tests (521/521 total).

### Fixed

- **Android Stylus TextBox Interaction:** fixed Scribe `stylusHandwritingEnabled` bleed, shared `TapRegion` across `TextField`/handles, added stylus-safe raw `Listener` targets (`1px` drag slop) for mini-toolbar and resize/rotate handles, and prioritized existing object hit-testing in `InputRouter`.
- **New Page Dimension Consistency:** new pages now inherit `visualWidth × visualHeight` from the reference page (including non-A4 PDFs, rotated pages, and last-page replacement in `deletePage`) instead of falling back to hardcoded A4 portrait.

## [0.9.0] - 2026-12-13

### Added

- **Reusable Elements Library (M20):** save lasso selections, LaTeX equations, and STEM shapes as reusable local elements (`<supportDir>/elements/` with atomic writes), search/filter by category, and insert onto any page with unified `InkCommandStack` Undo/Redo.
- **Internal Hyperlinks (M20):** create backward-compatible internal links (`InternalLinkPageObject`) to pages within the same notebook or across notebooks, with navigation back-stack, floating Back pill, broken-link detection, and vector/raster PDF export parity.
- **Bundled STIX Two Math & Extended STEM LaTeX:** bundled `STIXTwoMath-Regular.ttf` (SIL OFL 1.1) with isolate-safe Phase-1 PDF loading; added matrices/environments (`matrix`, `pmatrix`, `bmatrix`, `vmatrix`, `cases`), math accents (`\vec`, `\hat`, `\overline`, `\bar`, `\dot`, `\ddot`, `\tilde`), `\binom`, `\mathbb` glyphs, stacked display-style limits on large operators, and quick-insert STEM presets with full Canvas ↔ PDF parity.
- 48 new EN/IT localization keys (748/748 parity) and 47 new tests (503/503 total).

### Changed

- Hardened `WebDavSyncProvider` with response size caps (256 MB binary / 16 MB XML) and receive timeouts.
- Hardened `DatabaseBackupService` with `PRAGMA wal_checkpoint(TRUNCATE)` on fallback and `PRAGMA quick_check` validation before accepting backups.
- Enabled the full `flutter test` suite in `.github/workflows/release.yml` and aligned `README.md`, `docs/ARCHITECTURE.md`, and `AGENTS.md`.

### Fixed

- Removed hardcoded Italian strings from `LibraryRepository` / `TrashItem`, delegating all user-facing strings to `AppLocalizations`.

## [0.8.2] - 2026-12-07

### Added

- **Accessibility (`Semantics`):** Added screen-reader `Semantics` annotations (`button`, `selected`, `header`, `liveRegion`, `textField`, localized labels/tooltips) across the editor toolbar (`EditorToolbar`, `ToolbarActionButtons`, `EditorExitZenButton`), `LibraryAppBar`, `NotebookCard`, and `SettingsDialog`, backed by new Semantics widget tests.
- **Per-Stroke Path Caching & Fluidity Suite:** Added `StrokePathCache` for theme-independent per-stroke geometry/`ui.Path` reuse and `test/features/dense_page_fluidity_test.dart` covering 0 committed-layer repaints during live drags and 520-stroke operation benchmarks.

### Changed

- **Monolith Decomposition:** Split `pdf_export_service.dart` (3,951 → 232 LOC) into 11 cohesive modules under `lib/features/library/data/pdf_export/` preserving Phase-1/Phase-2 isolate separation; modularized `editor_screen.dart`, `page_canvas_view.dart`, and `two_page_spread_view.dart` into 8 focused sub-widgets; split `sync_settings_dialog.dart` into 5 provider/status sections; and refactored Android `MainActivity.kt` (502 → 69 LOC) into `IncomingContentCopier`, `IncomingIntentParser`, and `IntentChannelBridge`.
- **O(1) Dense-Page Rendering & Incremental Cache:** Upgraded `PageStrokeCache` to incremental warm-layer appends on `pen-up` (keeping existing `ui.Image` textures warm with debounced/thresholded per-sublayer merges) and serialized/debounced GPU bakes on removals/undo, plus cached `ui.Picture` replay during Lasso and SpaceCut drags.
- **Zero-Stall Autosave:** Switched `PageStorageService.savePageStrokes` to flat `INK1` encoding with zero-copy `TransferableTypedData` into `Isolate.run`, raised default `autosaveDebounce` to `1200 ms`, and filtered `NotebookAutosaveCoordinator` by `document.revision`.

### Fixed

- **Dense-Page Fluidity on Android Tablets:** Eliminated progressive lag across writing, erasing, lasso, and undo on dense pages by removing `2× O(N·P)` synchronous outline/path rebuilds on `pen-up`/eraser/undo, removing duplicate stroke transforms and repeated object-list allocations in `LassoGestureSession`, caching world-space preview `ui.Picture` and content bounds in `WhiteboardMinimap`, filtering/deduplicating `LibraryRepository.watchTrashItems()` to stop offstage `LibraryScreen` rebuilds, and isolating `PageThumbnailsDrawer` and `EditorSaveStatusOverlay` with `RepaintBoundary`.

## [0.8.1] - 2026-12-07

### Added

- **Local Diagnostic Logging:** Added pure-Dart, offline-first `LocalLogService` with 2×1 MiB log rotation, wired global error handlers (`FlutterError.onError`, `PlatformDispatcher.onError`, `runZonedGuarded`) in `main.dart`, and added diagnostic log export in **Settings → Diagnostics**.
- **Library Integrity & Non-Destructive Repair:** Added offline `LibraryIntegrityService` ("Verify & repair library" in Settings) to scan SQLite vs on-disk `.ink`/`.json`/PDF/asset consistency, restore corrupt `.ink` pages from valid `.bak` snapshots, and archive orphan files to local quarantine without silent deletion.
- **Deterministic Sync, Progress & Cancellation:** Added backwards-compatible `HlcTimestamp` and revision metadata to `NotebookManifest` and `NotebookTombstone`, clock-skew protection (> 5 min future guard with `SyncWarning` + local log warnings), and live `SyncProgress` reporting + cooperative `SyncCancellationToken` with **Cancel** button in `SyncSettingsDialog`.
- **CI/CD & Localization:** Added Android `debug` APK builds on PRs and nightly Linux/macOS desktop builds in `.github/workflows/ci.yml` with explicit executed test counts across CI and local verify scripts, and consolidated 27 new EN/IT localization keys (700/700 parity).

### Changed

- **Performance & Background Isolates:** Offloaded `INK1` encode/decode + zlib (with synchronous immutable autosave snapshots and generation tracking), sync SHA-256 hashing / JSON manifest parsing, and Phase-2 vector PDF generation (`PdfExportService`) to `Isolate.run`.
- **Streaming `.inkpack` Archives:** Refactored `InkpackService` export/import to disk streaming with 64 KiB buffers, incremental SHA-256 verification, and mid-stream enforcement of the 256 MB uncompressed safety cap.
- **Drift Database Schema v4:** Upgraded `LocalDatabase` to `schemaVersion = 4` with real SQLite `FOREIGN KEY` constraints (`.references()`), additive v1/v2/v3 → v4 migration, and idempotent index creation (`CREATE INDEX IF NOT EXISTS`) in both `onCreate` and `onUpgrade`.
- **Reproducible Tooling & Layout:** Pinned Flutter `3.50.1` across `.github/workflows/ci.yml` and `.github/workflows/release.yml`, and relocated `page_stroke_cache.dart` to `lib/features/editor/rendering/`.

### Fixed

- **Safe Sync Tombstone Handling:** Remote sync tombstones now move local notebooks to the local **Trash** (`softDeleteNotebook`) instead of permanently purging them (`purgeNotebook`), preventing irreversible data loss from clock skew.
- **Orphan `.tmp` Recovery Hardening:** `PageStorageService.recoverOrphanTempFile` now validates `.ink.tmp` (`INK1` decoder) and `.json.tmp` files before promotion and quarantines corrupted `.tmp` files to `.corrupt.<timestamp>` while preserving primary and `.bak` files intact.
- **Android Tablet Taskbar Insets:** `CreateSpeedDialFab` (main FAB and expanded speed-dial menu), library grid/list bottom scroll clearance (`LibrarySliverShell`), and `TrashView` now respect bottom and lateral `MediaQuery.paddingOf(context)` insets so persistent system taskbars never cover primary actions.
- **Documentation Parity:** Aligned the palm rejection cooldown diagram to `1100 ms` in `docs/ARCHITECTURE.md` and translated remaining Italian strings in `CHANGELOG.md`.

## [0.8.0] - 2026-12-06

### Added

- **M19 — Zoombox (Writing Magnifier):**
  - Added a docked magnified writing panel (`ZoomboxPanel`, `2.0x`–`4.0x`, default `2.5x`) with exact bidirectional `panelToPage` / `pageToPanel` coordinate mapping, right-edge Auto-Advance zone with cancellable debounce + automatic carriage return at line end, quick navigation controls (`←`, `→`, `↵`, Auto toggle, `-`/`+` zoom, close), and an interactive draggable/resizable target frame overlay (`ZoomboxOverlay`) on the active page.
- **M19 — Two-Page Spread View:**
  - Added side-by-side two-page spread viewing and writing (`TwoPageSpreadView`, `EditorPageLayoutMode` persisted in editor preferences) with deterministic page pairing `(0, 1)`, `(2, 3)` (including unpaired odd final pages), pair navigation (`1–2 / 6`, `5 / 5`), pinch-zoom/pan over the full spread reusing `PageStrokeCache`, and automatic active-page focus when touching or writing on either page (hidden and forced to single-page on Infinite Whiteboards).
- **Library UX:**
  - Replaced the single create button with an animated Speed-Dial FAB (`New notebook`, `New infinite whiteboard`, `Import PDF`, `Import backup (.inkpack)`), dedicated Notebook/Whiteboard creation dialogs, file-type library sorting (`Notebook → Whiteboard → PDF`), and custom HSV/Hex cover colors (`CustomColorPickerDialog`) with WCAG adaptive foreground contrast.
- **Sync (Tombstone Propagation & Google Drive UX):**
  - Added persistent deletion tombstones (`sync_tombstones.json` locally and backwards-compatible `notebooks/<id>.tombstone.json` remotely across Syncthing, WebDAV, and Google Drive) so permanently deleted notebooks (`purgeNotebook`) propagate cleanly without resurrecting on subsequent syncs, while strictly newer offline edits win and clear the tombstone.
  - Added automatic Google Drive OAuth session disconnect with reconnect warning banner whenever switching storage scope (`drive.appdata` ↔ `drive.file`) while connected, preventing stale-scope `HTTP 403` errors.

### Changed

- **Performance (Zoom Raster Cache):**
  - Introduced resolution-aware offscreen `ui.Image` raster caching (`PageStrokeCache`, capped at `2048px` longest side with debounced post-zoom sharpening) and active-stroke layer isolation so pinching/zooming dense scribbles remains smooth at O(1) GPU cost with zero per-frame vector retessellation.

## [0.7.2] - 2026-12-06

### Fixed

- **Google Drive OAuth on Android/HyperOS & Desktop (`GoogleDriveOAuthClient`):**
  - Added `client_secret` support (`INKNOTES_GDRIVE_CLIENT_SECRET` build-time define with optional override in `SyncPreferencesStore` / `SyncSettingsDialog`) in `exchangeAuthorizationCode` and `refreshAccessToken` as required by Google for Desktop OAuth clients even with PKCE.
  - Surfaced sanitized Google `error_description` details inside `GoogleDriveOAuthException` while redacting secrets and never logging tokens.
  - Added foreground-resume wait (`AppLifecycleState.resumed`, up to `30s`) before exchanging the OAuth code after browser redirect plus automatic retry (up to 4 attempts, `1.5s` delay) on transient `SocketException` / `HttpException` network errors caused by Android/HyperOS background network restrictions.

### Changed

- **Release CI (`.github/workflows/release.yml`):** Wired optional `--dart-define=INKNOTES_GDRIVE_CLIENT_SECRET` alongside `INKNOTES_GDRIVE_CLIENT_ID` into Windows and Android release builds.

## [0.7.1] - 2026-12-06

### Fixed

- **Android Release Network Permission:** Added `<uses-permission android:name="android.permission.INTERNET" />` to `android/app/src/main/AndroidManifest.xml` so Android release APKs can execute user-initiated on-demand Update Checker, WebDAV sync, and Google Drive OAuth loopback (`127.0.0.1`) requests (guarded by a static manifest assertion in `test/features/m17_5_hardening_test.dart`).

### Changed

- **Release CI (`.github/workflows/release.yml`):** Wired optional `--dart-define=INKNOTES_GDRIVE_CLIENT_ID` from repository secret `INKNOTES_GDRIVE_CLIENT_ID` into both `flutter build windows --release` and `flutter build apk --release` builds (gracefully falling back to empty when unset).

## [0.7.0] - 2026-12-06

### Breaking / Migration Note (Android)

- **Canonical Android `applicationId`:** The Android package/application ID has been finalized to **`io.github.paoloojs.inknotes`** (previously `com.personal.inknotes.ink_notes`). Users who installed `v0.6.0` on Android will see `v0.7.0` install as a separate app alongside `v0.6.0`; you can export your notes from `v0.6.0` or use the new `.inkpack` portable archive once upgraded.

### Added

- **Persistence, Security & Android Hardening (M17.5):**
  - Hardened atomic disk writes in `PageStorageService` with flushed `.tmp` swap, rolling `.bak` snapshots of the last known-good version, automatic startup promotion of orphaned `.tmp` files, `.corrupt.<timestamp>` quarantine with backup recovery notifications, and complete cleanup of `.bak`/`.tmp`/`.corrupt.*` companions on permanent page purge.
  - Made autosave resilient per page with an explicit `NotebookSaveStatus.error` badge + **Retry** button in the editor toolbar and guaranteed save flush on `AppLifecycleState` transitions and desktop window close.
  - Enforced strict relative-path confinement (`AppDirectories.normalizeRelativePath` + `p.isWithin`), blocked untrusted external `fallbackAbsPath` reads by default, added high-DPI raster image downscaling (`cacheWidth`), and hardened `InkBinaryCodec` with finite/range validation and a **`128 MB`** ZLib decompression cap (`InkPayloadTooLargeException` separated cleanly from corrupt `FormatException` payloads so oversized canvases are never quarantined or overwritten).
  - Hardened Android packaging & intents: finalized `io.github.paoloojs.inknotes`, disabled inconsistent OS cloud backups (`android:allowBackup="false"`), moved `ContentResolver` intent copies off the UI thread with a `100 MB` size cap (surfacing a localized user error on oversized files), added automatic `incoming_intents` cache cleanup, and enforced fail-fast in `.github/workflows/release.yml` on tagged releases whenever Android keystore signing secrets are missing.
- **Offline-First Sync & Backup Layer (M18):**
  - Added lossless portable **`.inkpack`** ZIP export & restore (`InkpackService`) for individual notebooks and full libraries (`.ink`, sidecars, `source.pdf`, images, and `manifest.json` with SHA-256 verification), featuring anti-zip-slip, anti-zip-bomb (`256 MB` cap), `INK1` validation, and non-destructive `(Imported)` handling on ID collisions.
  - Introduced the abstract **`SyncRemoteProvider`** architecture and deterministic **`ManifestSyncEngine`** with atomic per-notebook `manifest.json` (SHA-256 page/asset hashes), 3-way merge (`sync_state.json`), and non-destructive **`[Conflict]`** page copies on concurrent offline edits.
  - Added **Syncthing-safe** external directory sync (`LocalFolderSyncProvider`) keeping `library.sqlite` strictly local and self-reconciling, plus a 100% opt-in pure-Dart **WebDAV** adapter (`WebDavSyncProvider`, Basic Auth, HTTPS enforced, strictly in-memory password) accessible from `SyncSettingsDialog`.
- **Optional Google Drive Sync & Manual Update Checker (M18.5):**
  - Added a 100% opt-in pure-Dart **Google Drive** `SyncRemoteProvider` (`GoogleDriveOAuthClient` OAuth 2.0 PKCE + `GoogleDriveSyncProvider` REST v3 supporting `drive.appdata` and `drive.file`) with zero proprietary SDKs or Google Play Services and strictly in-memory session tokens, plus macOS network client/server entitlements.
  - Added a strictly manual **"Check for updates"** button in **Settings → About & Updates** (`UpdateCheckerService`) that performs a single anonymous HTTPS `GET` to GitHub Releases (`releases/latest`) only when tapped, compares SemVer locally, validates the GitHub release URL, and opens the release page in the system browser (zero background checks, zero telemetry).

## [0.6.0] - 2026-12-06

### Added

- **STEM & PDF Export (M15):**
  - Upgraded Hold-to-Shape recognition with freehand **Arrow** detection, a single-loop anti-false-positive guard (`pathLen / hullPerimeter <= 1.25`), and tangent-guided polygon closure.
  - Added the pure-Dart vector **Parametric STEM Shapes Pack**: Cartesian coordinate axes (4-quadrant and 1st-quadrant), directed vectors, curly brackets (left/right/top/bottom), and interactive multi-vertex open/closed polylines.
  - Extended `ExportPdfDialog` and `PdfExportService` with flexible page ranges (`All`, `Current`, `Bookmarked`, custom `1-3, 5`), Study Tape export modes (*Current*, *All hidden worksheet*, *All revealed*, *Exclude*), content-aware multi-page A4 tiling for large whiteboards, optional **Rasterized PDF Export** for legacy viewer/printer compatibility, and **Bulk PDF Export** directly from the Library.
- **Android Stylus & Touch Gestures (M16):**
  - Added **Stylus Side Button Latch** (hold-to-erase or hold-to-lasso via `PointerEvent.buttons` and Bluetooth/USI `KeyEvent`s) with a zero-`setState()` floating latch indicator badge and automatic restoration of the previous writing tool on release without mutating saved preferences.
  - Added configurable **Post-Stylus Palm Rejection Cooldown** (`0–1500 ms`, default `1100 ms`) across stylus contact and hover events.
  - Added configurable **2-Finger Tap (`Undo`)** and **3-Finger Tap (`Redo`)** gestures with movement/duration guards so they never conflict with pinch-zoom or pan and stay disabled in Read-Only mode.
- **Android Native Release & Polish (M17):**
  - Configured signed/release-ready Android **`arm64-v8a` APK** builds with gitignored `android/key.properties` (falling back safely to debug signing when absent) and automated `build-android` packaging in `.github/workflows/release.yml`.
  - Added Android `VIEW`, `SEND`, and `SEND_MULTIPLE` intent filters for `.pdf` and `image/*` files with a Kotlin `ContentResolver` bridge for **Scoped Storage (`content://`)** compatibility (no legacy storage permissions).
  - Added **Password-Protected PDF** support (`pdfrx` `passwordProvider`), a dedicated `PdfPasswordDialog` with retry/cancel handling, and a strictly in-memory session password cache (`PdfPasswordStore`).
  - Enabled tablet **Multi-Instance Split View**, `android:hasFragileUserData="true"`, and `android:largeHeap="true"`, paired with an adaptive **2-row compact editor toolbar** (`width < 680 px`) with clamped scrollable tool popovers and desktop keyboard shortcut hints hidden on Android/iOS.

## [0.5.0] - 2026-12-05

### Added

- **Milestone 11 — Vertical Insert Space (`SpaceCut`, shortcut `I`):**
  - Added a dedicated `SpaceCutSession` gesture tool to drag a horizontal cut line downward (opening vertical space) or upward (compacting space), shifting all strokes and `PageObject`s below the cut line together in a single atomic per-page Undo/Redo command while leaving PDF backgrounds untouched.
  - Added zero-`setState()` live drag preview (cut line, shaded delta band, and live visual shift) plus toolbar entry and context-aware `I` shortcut.
- **Milestone 12 — Virtual Ruler, Set Squares (`45°/45°`, `30°/60°`) & Protractor (shortcut `R`):**
  - Added a pure-Dart geometric engine (`ruler_engine.dart`) powering a draggable/rotatable **Ruler** with zoom-calibrated `cm` ticks and magnetic `0°/45°/90°` angle snapping, **45°/45°/90°** and **30°/60°/90° Set Squares** snapping along all 3 edges, and a **0°–180° Protractor** with circular-arc and straight-base snapping.
  - Added quick-tap `45°`/`90°` incremental rotation, toolbar selector, context-aware `R` shortcut, and O(1) zero-overhead bypass whenever geometry tools are hidden.
- **Milestone 13 — Infinite Whiteboard (`whiteboard`):**
  - Added unbounded 2D canvas mode (`notebookType == 'whiteboard'`) supporting arbitrary positive and negative coordinates across strokes, page objects, eraser, lasso, and geometry tools while reusing the existing `INK1` v3 binary format and Drift schema.
  - Added viewport-aligned procedural infinite backgrounds (Grid, Fine Grid, Dotted, Engineering Grid, Isometric, Hexagonal), extended **`15%–500%`** zoom with unconstrained panning, **Fit to Content** (`F`), toggleable interactive **Minimap** (`M`), and bounding-box vector PDF export.
- **Milestone 14 — Pure-Dart Offline LaTeX Equations & Study Tape:**
  - **Offline LaTeX Equations (`EquationPageObject`, shortcut `Q`):** Added a zero-dependency pure-Dart LaTeX parser and layout renderer (`latex_engine.dart` + `latex_painter.dart`) with a live-preview `EquationEditorDialog`, clickable STEM quick-insert chips, unified per-page Undo/Redo, and crisp vector PDF export.
  - **Study Tape (`TapePageObject`, shortcut `K`):** Added active-recall opaque covering bands with 5-color palette, single-tap **tap-to-reveal** working in both Edit and **Read-Only** modes, and a reactive per-page **Show All / Hide All Study Tape** toolbar toggle.

### Changed

- **Documentation (`README.md`):** Updated positioning to explicitly highlight the Windows-first offline-first target, clarified OS-level vs. `PointerDeviceKind` palm rejection behavior, added real `tool/benchmark_incremental_outline.dart` ink engine benchmarks, and documented current **Known Limitations**.

## [0.4.0] - 2026-12-05

### Added

- **Milestone 10 — Library Polish, STEM Templates & Context-Aware Shortcuts:**
  - **Library Grid & List Views (`LibraryViewMode`):** Added a persistent Grid / List view toggle in `LibraryAppBar` backed by atomic `library_preferences.json` storage (`LibraryPreferencesStore`), with a compact desktop/tablet `LibraryListView` mirroring filters, sorting, breadcrumbs, and context menus.
  - **Pinned Notes & Keep Folders on Top:** Upgraded Drift SQLite schema additively (`schemaVersion` `2 → 3`) with `notebooks.isPinned` (`default false`), added Pin / Unpin quick & context actions, visible pin badges, pinned-first sorting across all sort criteria, and a persistent **Keep Folders on Top** toggle.
  - **Page Size Presets & Orientation:** Enhanced `CreateNotebookDialog` and `LibraryRepository.createNotebook` with `A4` (`595 × 842 pt`), `A5` (`420 × 595 pt`), `US Letter` (`612 × 792 pt`), and `16:9` (`960 × 540 pt`, auto-Landscape) presets plus **Portrait** / **Landscape** orientation switching.
  - **Procedural STEM Vector Templates (Canvas & Vector PDF Export):** Added **Engineering Grid 5×5** (major/minor grid lines + computation-pad frame), **Isometric** (30°/150°/90° triangular mesh), and **Cornell Notes** (header band, 30% cue column, ruled notes, summary band), calibrated across White, Cream, and Dark paper and rendered 1:1 in vector PDF exports and miniature template previews.
  - **Context-Aware Desktop Shortcuts & `?` Help Dialog:** Added single-key tool shortcuts (`1`/`2`/`3`, `H`, `E`, `L`, `S`, `T`), navigation/zoom shortcuts (`Ctrl+F`, `Ctrl+0`, `Ctrl++`/`=`, `Ctrl+-`), Zen toolbar mode (`F11`), and a grouped `?` Keyboard Shortcuts help dialog — all strictly guarded so shortcuts pause automatically whenever any `EditableText` (text boxes, sticky notes, search bar, dialogs) has focus.
- **Documentation, Governance & Developer Experience:**
  - Added architectural and format documentation ([docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/FILE_FORMAT.md](docs/FILE_FORMAT.md), [docs/RELEASING.md](docs/RELEASING.md)), GitHub community health files (`SECURITY.md`, `CODE_OF_CONDUCT.md`, Issue Forms, `PULL_REQUEST_TEMPLATE.md`, `dependabot.yml`), `.editorconfig`, `.vscode/` launch/extension configs, and unified verification scripts (`tool/verify.ps1` / `tool/verify.sh`).
  - Added CI coverage reporting, a Windows verification job on pull requests/schedule, and automated changelog release-note extraction.

### Changed

- **Modular Editor UI & Zero Hot-Path `setState()`:** Decomposed `page_objects_layer.dart`, `editor_toolbar.dart`, and `editor_screen.dart` into focused sub-widgets (`page_objects/`, `toolbar/`, `FloatingZoomPill`, `DiagnosticsBar`, `PageTemplateDialog`), reducing `setState()` calls in `editor_screen.dart` from 21 to 0 via `ValueNotifier` and targeted Riverpod `.select(...)` scopes.
- **State & Facade Hygiene:** Decomposed `NotebookEditorController` into dedicated coordinators (`state/notebook/`) and slimmed `CanvasController` below 400 LOC (`CanvasGestureRouter` + `CanvasDiagnosticsTracker`) while preserving exact notification semantics.
- **Dependencies & Static Analysis:** Removed redundant EOL direct dependency `sqlite3_flutter_libs` (SQLite native libraries are managed by `sqlite3` 3.x build hooks via `drift_flutter`), tightened safe Dart lints in `analysis_options.yaml`, and replaced silent `catch (_)` blocks with `kDebugMode`-guarded `debugPrint` diagnostics.

### Fixed

- **Cursive Handwriting Fidelity (`"C"` & `"a"`):**
  - Replaced independent 1D One-Euro filters with an isotropic 2D One-Euro filter with coherent-curvature angular-rate boost and raw-space distance gating (`zeroLagMinDistance = 0.45 px`), plus curvature-sign-aware spatial pre-smoothing — eliminating tight cursive `"C"` vertical/horizontal squashing.
  - Fixed stationary `PointerUp` coordinate snapping when `streamline > 0`, eliminated pre-latch retroactive hardware-pressure flips on stylus strokes, and prevented cusp normal smearing and inner-corner swallowtail bowties around sharp reversals like cursive `"a"`, guarded by the new `handwriting_cursive_fidelity_test.dart` suite (`maskMismatch = 0`).
- **Windows Release Packaging & GPLv3 Compliance:** Bundled the verbatim `LICENSE` file in both the Windows Inno Setup installer and portable ZIP archive, stripped debug symbols (`.pdb`/`.lib`/`.exp`), and hardened BOM-free UTF-8 `SHA256SUMS.txt` generation.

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

[Unreleased]: https://github.com/paoloojs/inknotes/compare/v1.0.5...HEAD
[1.0.5]: https://github.com/paoloojs/inknotes/compare/v1.0.4...v1.0.5
[1.0.4]: https://github.com/paoloojs/inknotes/compare/v1.0.3...v1.0.4
[1.0.3]: https://github.com/paoloojs/inknotes/compare/v1.0.2...v1.0.3
[1.0.2]: https://github.com/paoloojs/inknotes/compare/v1.0.1...v1.0.2
[1.0.1]: https://github.com/paoloojs/inknotes/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/paoloojs/inknotes/compare/v0.9.9...v1.0.0
[0.9.9]: https://github.com/paoloojs/inknotes/compare/v0.9.8...v0.9.9
[0.9.8]: https://github.com/paoloojs/inknotes/compare/v0.9.7...v0.9.8
[0.9.7]: https://github.com/paoloojs/inknotes/compare/v0.9.6...v0.9.7
[0.9.6]: https://github.com/paoloojs/inknotes/compare/v0.9.5...v0.9.6
[0.9.5]: https://github.com/paoloojs/inknotes/compare/v0.9.4...v0.9.5
[0.9.4]: https://github.com/paoloojs/inknotes/compare/v0.9.3...v0.9.4
[0.9.3]: https://github.com/paoloojs/inknotes/compare/v0.9.2...v0.9.3
[0.9.2]: https://github.com/paoloojs/inknotes/compare/v0.9.1...v0.9.2
[0.9.1]: https://github.com/paoloojs/inknotes/compare/v0.9.0...v0.9.1
[0.9.0]: https://github.com/paoloojs/inknotes/compare/v0.8.2...v0.9.0
[0.8.2]: https://github.com/paoloojs/inknotes/compare/v0.8.1...v0.8.2
[0.8.1]: https://github.com/paoloojs/inknotes/compare/v0.8.0...v0.8.1
[0.8.0]: https://github.com/paoloojs/inknotes/compare/v0.7.2...v0.8.0
[0.7.2]: https://github.com/paoloojs/inknotes/compare/v0.7.1...v0.7.2
[0.7.1]: https://github.com/paoloojs/inknotes/compare/v0.7.0...v0.7.1
[0.7.0]: https://github.com/paoloojs/inknotes/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/paoloojs/inknotes/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/paoloojs/inknotes/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/paoloojs/inknotes/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/paoloojs/inknotes/compare/v0.2.1...v0.3.0
[0.2.1]: https://github.com/paoloojs/inknotes/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/paoloojs/inknotes/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/paoloojs/inknotes/releases/tag/v0.1.0
