# AGENTS.md — Guidelines for AI Coding Agents & Contributors

This repository contains **InkNotes**, a lightweight, offline-first Flutter note-taking and PDF annotation app tailored for engineering and STEM workflows, licensed under **GPLv3** and targeting **Windows, Android, Linux, and macOS**.

## 1. Repository Layout

```text
lib/
├── app/                     # MaterialApp root, l10n delegates, theme wiring
├── core/
│   ├── ink_engine/          # Pure-Dart vector ink engine (zero Flutter UI deps)
│   │   ├── pipeline/        # InputFilter, PressureMapper, StrokeSmoother, OutlineBuilder, RDP
│   │   ├── models/          # StrokePoint, StrokeStyle, Stroke, PageInkDocument, Geometry
│   │   ├── spatial/         # SpatialIndex & QuadTree for O(log N) hit-testing
│   │   ├── tools/           # EraserEngine, LassoEngine, ScribbleDetector, HoldToShapeRecognizer
│   │   ├── history/         # InkCommandStack (unified per-page Undo/Redo)
│   │   └── serialization/   # InkBinaryCodec (INK1 v1/v2/v3 ZLib binary format, 128 MB cap)
│   └── widgets/             # Shared UI primitives (CustomColorPickerDialog)
├── features/
│   ├── editor/              # Multi-page canvas, TwoPageSpreadView, ZoomboxOverlay/Panel, PageStrokeCache,
│   │   │                    # ViewportController, InputRouter, toolbar, popovers, page objects, preferences.json
│   │   └── state/           # CanvasController (facade <= 400 LOC), CanvasHost, PageObjectsBridge,
│   │       │                # ZoomboxController, PageSpreadLayout (page_layout_mode.dart)
│   │       ├── sessions/    # Ephemeral GestureSession impls (stroke, eraser, lasso, shape, laser, space_cut)
│   │       └── tools/       # Persistent page-scoped tool controllers (LaserTrail, EraserHover, LassoSelectionController, GeometryTool)
│   ├── library/             # Nested folders, Speed-Dial FAB, notebooks, Drift SQLite DB, atomic .ink/.json storage,
│   │                        # PDF import (pdfrx), vector PDF export (pdf), Trash, rotating backups
│   ├── sync/                # .inkpack ZIP archives, SyncRemoteProvider (Syncthing, WebDAV, Google Drive PKCE),
│   │                        # ManifestSyncEngine (3-way merge + NotebookTombstoneStore)
│   └── updates/             # Strictly manual on-demand GitHub Releases UpdateCheckerService
├── l10n/                    # app_en.arb (template), app_it.arb, generated app_localizations*.dart
└── shared/                  # AppDirectories (POSIX path resolution) & Light/Dark AppTheme
```

## 2. Strict Non-Regression Invariants

1. **Ink Pipeline Lock (`lib/core/ink_engine/pipeline/`):**
   - **DO NOT** modify `input_filter.dart`, `pressure_mapper.dart`, `stroke_smoother.dart`, or `outline_builder.dart` unless the user explicitly asks to tune the ink pipeline. Beyond this policy rule, the lock is automatically guarded by **T0** (`test/core/incremental_outline_equivalence_test.dart`, vertex-by-vertex `1e-9` equivalence against the frozen legacy snapshot under `test/legacy/`), **T1** (`test/core/incremental_outline_prefix_stability_test.dart`, causal prefix-stability), and **T5** (`test/core/incremental_outline_no_side_effects_test.dart`, zero side effects and idempotence of `tail()`/`finish()`).
   - Keep the zero-lag default (`streamline = 0.0`, calibrated `minDistance = 0.5` promoted to `zeroLagMinDistance = 0.45` when `streamline = 0.0`, `[0.2, 0.6, 0.2]` interior spatial pass) and gentle One-Euro cutoff ramp for `streamline > 0`.
   - Never reintroduce destructive RDP decimation on `PointerUp` in `stroke_session.dart`. `IncrementalStrokeOutlineBuilder` maintains **a single unified implementation of all outline stages** (`_advance({required bool endOfStream})`) shared by causal streaming (`add()`), live `tail()`, and committed `finish()` via checkpoint/rollback — never duplicate stage formulas across separate paths. Live-to-committed visual parity is enforced by **prefix-stability (T1)** (causal pressure latch `kPressureLatchPoints = 12`, start-taper gate `totalLen >= max(0.35, 5 * baseWidth * taperStartFactor)`, end-taper gate `currentTotalLen - cumLen[i] >= baseWidth * taperEndFactor`, and binomial radius/normal lookahead), **no-side-effects rollback (T5)**, and **T2/T3** pixel-mask parity (`test/features/live_vs_committed_test.dart`: `maskMismatch == 0` and AA-diff `<= 0.1%`).
   - Run `test/core/ink_engine_invariants_test.dart`, `test/core/incremental_outline_equivalence_test.dart`, `test/core/incremental_outline_prefix_stability_test.dart`, `test/core/incremental_outline_no_side_effects_test.dart`, and `test/features/live_vs_committed_test.dart` whenever touching ink serialization, rendering, or stroke commit paths.
2. **Storage & Schema Backwards Compatibility:**
   - `InkBinaryCodec` (`INK1` v1/v2/v3) must always decode older `.ink` files losslessly; bump `currentVersion` only for additive fields while keeping legacy readers intact.
   - `PageSidecarData` (`.json`) and `LocalDatabase` (`Drift` `schemaVersion`) migrations must be strictly additive and non-destructive.
   - Always persist relative asset/page paths using POSIX `/` separators (`path.posix.join`); keep `\` normalization on read in `AppDirectories.resolveRelativeFile` for legacy Windows records.
   - Keep Library and Editor PDF exports aligned via `NotebookExportHelper` and `ExportablePageData`.

## 3. Flutter, Canvas & Localization Rules

- **Layer Isolation:**
  - Keep `RepaintBoundary` around heavy canvas layers (PDF/template, committed ink, page objects, active overlay).
  - Render live highlighter strokes beneath committed pen ink (no lift-off jump) and render `ImagePageObject` rasters beneath ink so users can annotate over diagrams and screenshots.
- **Zero Hot-Path Rebuilds:**
  - Never call `setState()` during pan, wheel scroll, or pinch-to-zoom; drive camera transforms solely through `ViewportController`, `TwoPageSpreadView`'s `ValueNotifier<Matrix4>`, and `ZoomboxController`.
  - Never trigger widget rebuilds on high-frequency `PointerMove` / `updatePointer` events; throttle diagnostics updates (`>= 100ms`) only when actively observed.
  - Keep `PageInkCache` memory bounded via `PageCacheBudget` LRU eviction, keep `PageStrokeCache` offscreen `ui.Image` dimensions capped at `<= 2048px` with debounced post-zoom sharpening, and hydrate multi-page notebooks lazily via `ensurePageLoaded`.
- **Zero Background Network Traffic:**
  - All network features (WebDAV sync, Google Drive OAuth/sync, GitHub Releases manual update check) must remain strictly opt-in and triggered only by explicit user action — never on app startup or background timers. Keep `NotebookTombstoneStore` (`sync_tombstones.json`) and `library.sqlite` strictly local.
- **UI Packages & Localization:**
  - InkNotes uses `package:material_ui/material_ui.dart` and `package:cupertino_ui/cupertino_ui.dart`. Keep `GlobalMaterialLocalizations.delegate` from `material_ui` and `GlobalCupertinoLocalizations.delegate` from `cupertino_ui` in `MaterialApp`.
  - Never hardcode user-visible strings in widgets. Add keys to **both** `lib/l10n/app_en.arb` (English fallback) and `lib/l10n/app_it.arb` (Italian), then run `flutter gen-l10n`.
  - Keep widget tests locale-independent by resolving strings through `AppLocalizations.of(...)` or using explicit widget `Key`s.

## 4. Clean-Room, Dependencies, Privacy & Git Rules

- **Clean-Room Only:** Never copy source code, proprietary logic, or copyrighted assets from third-party apps or repositories.
- **Dependency Policy:**
  - Only add dependencies with **GPLv3-compatible** licenses (e.g., MIT, BSD, Apache-2.0, MPL-2.0, GPLv3).
  - Strongly prefer lightweight **pure-Dart** packages over platform-specific native wrappers when feasible.
  - **Prohibited:** heavyweight telemetry/analytics SDKs, cloud-sync vendor SDKs, embedded WebViews, and non-essential ML runtimes. Every core workflow must remain 100% functional offline.
- **Privacy & Secrets:** Never commit local machine paths (e.g. `C:\Users\...`), private analysis notes (`ANALYSIS_*.md`, `RESEARCH_*.md`), SQLite databases (`*.sqlite`), `.tmp` files, or Android signing secrets (`*.jks`, `key.properties`).
- **Git Hygiene:**
  - Commit locally only when changes are clean, analyzed, and tested.
  - **NEVER** run `git push` unless the user explicitly confirms the build works or explicitly asks to push.
  - **NEVER** run `git push --force`.

## 5. Testing & State Conventions

- **State Boundaries:** Keep Riverpod (`editorToolProvider`, `libraryRepositoryProvider`, `themeModeProvider`, `syncPreferencesProvider`) for low-frequency UI and repository state; keep high-frequency canvas state (active strokes, viewport matrix, live baking, zoombox target frame, spread camera) in dedicated `ChangeNotifier` / `ValueNotifier` controllers (`CanvasController`, `ViewportController`, `ZoomboxController`).
- **CanvasController Facade & Session Rule (`lib/features/editor/state/`):**
  - **One new gesture = one `GestureSession`:** Ephemeral pointer-gesture state (active points, timers, live transforms, transient erase maps) belongs in a dedicated `GestureSession` under `state/sessions/` communicating with the page exclusively via `CanvasHost`, and cancelling all owned timers/resources in `cancel()`.
  - **Persistent tool & layout state outside `CanvasController`:** Page-scoped tool state (`LaserTrail`, `EraserHover`, `LassoSelectionController`, `GeometryToolController`) lives in `state/tools/`; editor-level layout & writing-window state (`ZoomboxController`, `PageSpreadLayout` / `TwoPageSpreadView`) lives in dedicated controllers/widgets, never on `CanvasController`.
  - **Thin facade & file-size limits:** `CanvasController` must remain a pure facade/router with zero tool state (`<= 400` lines — currently **383 LOC** as of `v0.9.1`; new session/tool files should stay under `~400` lines, with motivated exceptions only for cohesive command suites). Preserve exact listenable notification counts guarded by `test/features/canvas_controller_characterization_test.dart`.
- **Test Baseline (`v0.9.4`):** Maintain the full automated suite (**575 Dart + 23 Kotlin tests** as of `v0.9.4`, including 11 Windows-canonical golden tests under `test/golden/`) green at all times, including `ink_binary_codec_v4_test.dart`, `secure_credential_store_test.dart`, `google_drive_sync_provider_retry_test.dart`, `m20_elements_library_test.dart`, `m20_internal_links_test.dart`, `m20_elements_and_links_ui_test.dart`, `m19_zoombox_and_two_page_test.dart`, `ux_and_tombstone_sync_test.dart`, `zoom_cache_and_library_ux_test.dart`, `m18_offline_sync_test.dart`, `m18_5_drive_and_updates_test.dart`, and `m17_5_hardening_test.dart`.
- **Deterministic Widget Tests:** Override `appDirectoriesProvider` with a temporary directory, override `autoBackupTriggerProvider` when mounting `LibraryScreen`, and flush disk I/O inside `tester.runAsync(...)` so tests never lock temp files on Windows or race with `FakeAsync`.
- **Platform Parity:** **Windows** is the locally verified primary target. **Linux**, **macOS**, and **Android** portability is safeguarded by keeping core logic pure-Dart and persisting all relative asset/page paths with POSIX `/` separators (`path.posix.join`, with `\` normalization on read in `AppDirectories.resolveRelativeFile`). Avoid Windows-only path or shell assumptions in shared Dart code.

## 6. Two-Tier Verification Gates

Run the appropriate verification gate before considering a task complete:

### Fast Gate (Pure-Dart, UI, Docs & L10n changes)

```bash
flutter gen-l10n          # required whenever lib/l10n/*.arb changes
flutter analyze
flutter test              # or `flutter test <path>` during iteration, full suite before commit
```

### Full Gate (I/O, PDF, Native Plugins, Build Config or Platform code)

Mandatory whenever changes touch file/DB I/O, PDF import/export, native plugins, `pubspec.yaml`, or platform directories (`windows/`, `linux/`, `macos/`, `android/`):

```bash
flutter gen-l10n
flutter analyze
flutter test
flutter build windows --debug
```

- Ensure `git diff --name-only` contains zero unintended modifications under `lib/core/ink_engine/`.
- Run `flutter test test/core/ink_engine_invariants_test.dart test/core/incremental_outline_equivalence_test.dart test/core/incremental_outline_prefix_stability_test.dart test/core/incremental_outline_no_side_effects_test.dart test/features/live_vs_committed_test.dart` to verify ink pipeline, prefix-stability, zero side effects (T5), live-vs-committed parity, and `INK1` codec regression invariants.
- For milestone details, release history, and pull request conventions, see [ROADMAP.md](ROADMAP.md), [CHANGELOG.md](CHANGELOG.md), and [CONTRIBUTING.md](CONTRIBUTING.md).
