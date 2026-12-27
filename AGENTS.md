# AGENTS.md — Guidelines for AI Coding Agents & Contributors

This repository contains **InkNotes**, a lightweight, offline-first Flutter note-taking and PDF annotation app tailored for engineering and STEM workflows, licensed under **MPL-2.0** and targeting **Windows, Android, Linux, and macOS**.

## 1. Repository Layout

```text
lib/
├── app/                     # MaterialApp root, l10n delegates, theme wiring
├── core/
│   ├── ink_engine/          # Pure-Dart vector ink engine (zero Flutter UI deps)
│   │   ├── pipeline/        # InputFilter, PressureMapper, StrokeSmoother, OutlineBuilder, RDP
│   │   ├── models/          # StrokePoint, StrokeStyle, Stroke, PageInkDocument, Geometry
│   │   ├── spatial/         # SpatialIndex & QuadTree for O(log N) hit-testing
│   │   ├── tools/           # EraserEngine, LassoEngine, ScribbleDetector, HoldToShapeRecognizer, RulerEngine
│   │   ├── history/         # InkCommandStack (unified per-page Undo/Redo)
│   │   └── serialization/   # InkBinaryCodec (INK1 v1–v4 ZLib binary format with timestamps, 128 MB cap)
│   ├── logging/             # LocalLogService (local diagnostic logs with path redaction)
│   ├── platform/            # AndroidIntentService (native intent channel bridge)
│   └── widgets/             # Shared UI primitives (CustomColorPickerDialog)
├── features/
│   ├── editor/              # Multi-page canvas, TwoPageSpreadView, ZoomboxOverlay/Panel, PageStrokeCache,
│   │   │                    # ViewportController, InputRouter, toolbar, popovers, page objects, preferences.json
│   │   └── state/           # CanvasController (facade <= 400 LOC), CanvasHost, PageObjectsBridge,
│   │       │                # ZoomboxController, PageSpreadLayout (page_layout_mode.dart)
│   │       ├── sessions/    # Ephemeral GestureSession impls (stroke, eraser, lasso, shape, laser, space_cut)
│   │       └── tools/       # Persistent page-scoped tool controllers (LaserTrail, EraserHover, LassoSelectionController, GeometryTool)
│   ├── elements/            # Reusable elements library (domain, repository, providers)
│   ├── library/             # Nested folders, Speed-Dial FAB, notebooks, Drift SQLite DB, atomic .ink/.json storage,
│   │                        # PDF import (pdfrx), vector PDF export (pdf), Trash, rotating backups, integrity checks
│   ├── sync/                # .inkpack ZIP archives, SyncRemoteProvider (Syncthing, WebDAV, Google Drive PKCE),
│   │                        # ManifestSyncEngine (3-way merge + NotebookTombstoneStore), SecureCredentialStore
│   └── updates/             # Strictly manual on-demand GitHub Releases UpdateCheckerService
├── l10n/                    # app_en.arb (template), app_it.arb, generated app_localizations*.dart
└── shared/                  # AppDirectories (POSIX path resolution), platform helpers & Light/Dark AppTheme
```

## 2. Strict Non-Regression Invariants

1. **Ink Pipeline Lock (`lib/core/ink_engine/pipeline/`):**
   - **DO NOT** modify `input_filter.dart`, `pressure_mapper.dart`, `stroke_smoother.dart`, or `outline_builder.dart` unless the user explicitly asks to tune the ink pipeline. Beyond this policy rule, the lock is automatically guarded by **T0** (`test/core/incremental_outline_equivalence_test.dart`, vertex-by-vertex `1e-9` equivalence against the frozen legacy snapshot under `test/legacy/`), **T1** (`test/core/incremental_outline_prefix_stability_test.dart`, causal prefix-stability), and **T5** (`test/core/incremental_outline_no_side_effects_test.dart`, zero side effects and idempotence of `tail()`/`finish()`).
   - Keep the zero-lag default (`streamline = 0.0`, calibrated `minDistance = 0.5` promoted to `zeroLagMinDistance = 0.45` when `streamline = 0.0`, `[0.2, 0.6, 0.2]` interior spatial pass) and gentle One-Euro cutoff ramp for `streamline > 0`.
   - Never reintroduce destructive RDP decimation on `PointerUp` in `stroke_session.dart`. `IncrementalStrokeOutlineBuilder` maintains **a single unified implementation of all outline stages** (`_advance({required bool endOfStream})`) shared by causal streaming (`add()`), live `tail()`, and committed `finish()` via checkpoint/rollback — never duplicate stage formulas across separate paths. Live-to-committed visual parity is enforced by **prefix-stability (T1)** (causal pressure latch `kPressureLatchPoints = 12`, start-taper gate `totalLen >= max(0.35, 5 * baseWidth * taperStartFactor)`, end-taper gate `currentTotalLen - cumLen[i] >= baseWidth * taperEndFactor`, and binomial radius/normal lookahead), **no-side-effects rollback (T5)**, and **T2/T3** pixel-mask parity (`test/features/live_vs_committed_test.dart`: `maskMismatch == 0` and AA-diff `<= 0.1%`).
   - Run `test/core/ink_engine_invariants_test.dart`, `test/core/incremental_outline_equivalence_test.dart`, `test/core/incremental_outline_prefix_stability_test.dart`, `test/core/incremental_outline_no_side_effects_test.dart`, and `test/features/live_vs_committed_test.dart` whenever touching ink serialization, rendering, or stroke commit paths.
2. **Storage & Schema Backwards Compatibility:**
   - `InkBinaryCodec` (`INK1` v1–v4, currently `currentVersion = 4` with per-point `timestampMicros`) must always decode older `.ink` files losslessly; bump `currentVersion` only for additive fields while keeping legacy readers intact.
   - `PageSidecarData` (`.json`) and `LocalDatabase` (`Drift`, currently `schemaVersion = 4`) migrations must be strictly additive and non-destructive.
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
  - Never hardcode user-visible strings in widgets (or in `data/`/`domain/` — see Section 7.2). Add keys with `@key` descriptions to `lib/l10n/app_en.arb` (template) and matching translations to `lib/l10n/app_it.arb`, then run `flutter gen-l10n`.
  - Keep widget tests locale-independent by resolving strings through `AppLocalizations.of(...)` or using explicit widget `Key`s.

## 4. Clean-Room, Dependencies, Privacy & Git Rules

- **Clean-Room Only:** Never copy source code, proprietary logic, or copyrighted assets from third-party apps or repositories.
- **Dependency Policy:**
  - Only add dependencies with **MPL-2.0-compatible** licenses (prefer MIT, BSD, Apache-2.0, MPL-2.0; **no GPL/AGPL** dependencies; flag any **LGPL** dependency for explicit static-linking review).
  - Strongly prefer lightweight **pure-Dart** packages over platform-specific native wrappers when feasible.
  - **Prohibited:** heavyweight telemetry/analytics SDKs, cloud-sync vendor SDKs, embedded WebViews, and non-essential ML runtimes. Every core workflow must remain 100% functional offline.
- **Privacy & Secrets:**
  - Never commit local machine paths (e.g. `C:\Users\...`), private analysis notes (`ANALYSIS_*.md`, `RESEARCH_*.md`), SQLite databases (`*.sqlite`), `.tmp` files, or Android signing secrets (`*.jks`, `key.properties`).
  - **Credential Storage:** Persist OAuth tokens and WebDAV passwords exclusively via `SecureCredentialStore` (OS keystore, with in-memory fallback). Never serialize tokens or passwords into `sync_preferences.json` or write them to logs.
- **Git Hygiene:**
  - Commit locally only when changes are clean, analyzed, and tested, always using **DCO 1.1 sign-off** (`git commit -s` so every commit includes a valid `Signed-off-by:` trailer required by CI).
  - Never use `git add .` or `git add -A`; stage tracked changes (`git add -u`) and new files explicitly.
  - **NEVER** run `git push` or GitHub write commands (`gh pr create`, `gh pr merge`, etc.) unless the user explicitly asks for them (see Section 7.7).
  - **NEVER** run `git push --force`.

## 5. Testing & State Conventions

- **State Boundaries:** Keep Riverpod (`editorToolProvider`, `libraryRepositoryProvider`, `themeModeProvider`, `syncPreferencesProvider`) for low-frequency UI and repository state; keep high-frequency canvas state (active strokes, viewport matrix, live baking, zoombox target frame, spread camera) in dedicated `ChangeNotifier` / `ValueNotifier` controllers (`CanvasController`, `ViewportController`, `ZoomboxController`).
- **CanvasController Facade & Session Rule (`lib/features/editor/state/`):**
  - **One new gesture = one `GestureSession`:** Ephemeral pointer-gesture state (active points, timers, live transforms, transient erase maps) belongs in a dedicated `GestureSession` under `state/sessions/` communicating with the page exclusively via `CanvasHost`, and cancelling all owned timers/resources in `cancel()`.
  - **Persistent tool & layout state outside `CanvasController`:** Page-scoped tool state (`LaserTrail`, `EraserHover`, `LassoSelectionController`, `GeometryToolController`) lives in `state/tools/`; editor-level layout & writing-window state (`ZoomboxController`, `PageSpreadLayout` / `TwoPageSpreadView`) lives in dedicated controllers/widgets, never on `CanvasController`.
  - **Thin facade & file-size limits:** `CanvasController` must remain a pure facade/router with zero tool state (`<= 400` lines). All other new or refactored files follow the `<= 450` lines rule in Section 7. Preserve exact listenable notification counts guarded by `test/features/canvas_controller_characterization_test.dart`.
- **Test Baseline:** Keep the entire automated suite (all Dart unit/widget/characterization tests, Windows-canonical golden tests under `test/golden/`, and Android Kotlin JUnit tests under `android/app/src/test/`) green at all times — verify with `./tool/verify.ps1` (Windows) or `./tool/verify.sh` (Linux/macOS), plus `cd android && ./gradlew testDebugUnitTest` when touching Kotlin code. Do not hardcode test counts in this file.
- **Deterministic Widget Tests:** Override `appDirectoriesProvider` with a temporary directory, override `autoBackupTriggerProvider` when mounting `LibraryScreen`, and flush disk I/O inside `tester.runAsync(...)` so tests never lock temp files on Windows or race with `FakeAsync`.
- **Platform Parity:** **Windows** is the locally verified primary target. **Linux**, **macOS**, and **Android** portability is safeguarded by keeping core logic pure-Dart and persisting all relative asset/page paths with POSIX `/` separators (`path.posix.join`, with `\` normalization on read in `AppDirectories.resolveRelativeFile`). Avoid Windows-only path or shell assumptions in shared Dart code.

## 6. Two-Tier Verification Gates

Run the appropriate verification gate (or invoke the `ink-quality-gate` skill) before considering a task complete:

### Fast Gate (Pure-Dart, UI, Docs & L10n changes)

```bash
flutter gen-l10n          # required whenever lib/l10n/*.arb changes
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze --fatal-infos --fatal-warnings
flutter test              # targeted during iteration; full suite via ./tool/verify.ps1 or ./tool/verify.sh before commit
```

### Full Gate (I/O, PDF, Native Plugins, Build Config or Platform code)

Mandatory whenever changes touch file/DB I/O, PDF import/export, native plugins, `pubspec.yaml`, or platform directories (`windows/`, `linux/`, `macos/`, `android/`):

```bash
flutter gen-l10n
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze --fatal-infos --fatal-warnings
./tool/verify.ps1         # or ./tool/verify.sh on Linux/macOS
flutter build windows --debug
# If android/app/src/main/kotlin/ changed:
# (cd android && ./gradlew testDebugUnitTest)
```

- Ensure `git diff --name-only` contains zero unintended modifications under `lib/core/ink_engine/`.
- Run `flutter test test/core/ink_engine_invariants_test.dart test/core/incremental_outline_equivalence_test.dart test/core/incremental_outline_prefix_stability_test.dart test/core/incremental_outline_no_side_effects_test.dart test/features/live_vs_committed_test.dart` to verify ink pipeline, prefix-stability, zero side effects (T5), live-vs-committed parity, and `INK1` codec regression invariants.
- For milestone details, release history, and pull request conventions, see [ROADMAP.md](ROADMAP.md), [CHANGELOG.md](CHANGELOG.md), and [CONTRIBUTING.md](CONTRIBUTING.md).

## 7. Engineering Guardrails & Agent Discipline (v0.9.5+)

These rules are mandatory for all human and AI-assisted changes (including Google Antigravity agents).

### 7.1 Module Size & Architectural Boundaries

- **Line budget:** Every **new** or **refactored** Dart file under `lib/` MUST stay ≤ 450 lines (`CanvasController` remains strictly ≤ 400 lines).
- **God-file freeze:** Do NOT add new features or non-trivial logic to any existing file > 700 lines (`manifest_sync_engine.dart`, `inkpack_service.dart`, `latex_engine.dart`, `latex_painter.dart`, `page_objects.dart`, `settings_dialog.dart`, etc.). Extract a focused sub-module first using the `safe-module-split` skill.
- **No cross-feature cycles:** `features/library` and `features/sync` MUST NOT introduce new imports from `features/editor`. Shared document/page models belong in a neutral core package (e.g. `lib/core/document_model/`).
- **Single source of truth for UI widgets:** Never duplicate shared dialogs/components across features (e.g. color pickers belong in `lib/core/widgets/`).

### 7.2 Error Handling, Logging & Localization Purity

- **No silent catches:** Never introduce bare `catch (_)` blocks that swallow errors without logging or an explicit, documented fallback reason.
- **Structured logging only:** Never use `debugPrint` or `print` in `data/` or `state/` layers for persistence, sync, or I/O failures. Route all operational warnings/errors through `LocalLogService` (which enforces path redaction).
- **No user-facing strings in data/domain:** Never hardcode English/Italian labels (`[Conflict]`, `(Imported)`, `Page N`, etc.) in `data/` or `domain/`. Store structured metadata (enums/booleans/indices) and format localized strings exclusively in the presentation/export UI layer via `AppLocalizations`.
- **ARB parity & translator context:** Every new key added to `lib/l10n/app_en.arb` MUST include a `@key` description and a matching entry in `lib/l10n/app_it.arb` in the same diff.

### 7.3 Memory, Sync & Data-Integrity Invariants

- **No full-notebook hydration for search/indexing:** Search and metadata scans MUST read lightweight indices/sidecars; never invoke `ensureAllPagesLoaded()` for search.
- **Streaming over RAM buffering:** For sync transfers, `.inkpack` archives, and PDF payloads > 5 MB, prefer file-backed streaming over in-memory `Uint8List` buffers.
- **Never-lose-data sync rule:** Never soft-delete or trash a local page if its remote payload still exists; never silently reset corrupted sync state without quarantining (`.corrupt.<timestamp>`), logging, and notifying the user.
- **Mandatory regression test:** Every bugfix in `core/ink_engine`, `library/data`, or `sync/data` MUST include a test that fails before the fix and passes after.

### 7.4 Documentation-in-the-Same-Diff Rule

Whenever a PR changes any of the following, the corresponding docs MUST be updated in the **same PR** (no follow-up TODOs):

- `pubspec.yaml` version → `README.md`, `CHANGELOG.md`, `ROADMAP.md`
- `InkBinaryCodec` `currentVersion` or Drift `schemaVersion` → `docs/FILE_FORMAT.md`
- Credential storage, OAuth scopes, network calls, or logging → `PRIVACY.md`, `SECURITY.md`
- Folder layout, state management, or feature boundaries → `docs/ARCHITECTURE.md`

### 7.5 Formatting & Static Analysis

- `dart format --output=none --set-exit-if-changed lib test tool` MUST pass before commit.
- `flutter analyze` MUST pass with zero warnings and zero infos.
- If a formatting or lint pass touches locked ink-engine files, run the full T0–T5 equivalence/invariance suite and golden tests to prove zero behavioral drift.

### 7.6 Antigravity Execution Protocol

- **Worktree isolation:** Run every refactor, multi-file feature, or sync/storage fix in a dedicated Git worktree outside the main repo directory (never work on overlapping tasks in the same checkout).
- **Plan before coding:** For any task touching > 3 files, sync concurrency, cryptography, or `ink_engine`, run `/grill-me` → save spec → `/plan` → stop for human review after each step.
- **Small atomic diffs:** Prefer 1 focused PR per extracted module or bugfix. Always invoke the `ink-quality-gate` skill before declaring a task complete.

### 7.7 Two-Phase PR & GitHub CLI Workflow

- **Phase A (Implement & Verify — default):**
  1. Start from a clean, up-to-date `main` on a dedicated feature branch (never commit directly to `main`).
  2. Implement changes respecting all invariants, SPDX `MPL-2.0` headers on new files, and `<= 450` LOC budgets.
  3. Run verification gates (`git diff --name-only`, `dart run tool/check_spdx_headers.dart`, `dart run tool/check_docs_sync.dart`, `dart format --output=none --set-exit-if-changed lib test tool integration_test`, `flutter analyze --fatal-infos --fatal-warnings --no-pub`, `flutter test --no-pub -j 2`).
  4. **Stop without committing, pushing, or running GitHub write commands** and present the concise report, unless the user explicitly requested an end-to-end run including Phase B.
- **Phase B (Commit, Push, PR & Auto-Merge — explicit user approval only):**
  1. Confirm the active branch is the intended feature branch (never `main`) and inspect `git status --short` for stray files.
  2. Stage explicitly (`git add -u` plus named new files; never `git add .` or `git add -A`), commit with DCO sign-off (`git commit -s -m "<conventional title>"`), and push (`git push -u origin <branch>`; never `--force`).
  3. As **separate shell commands** (never chained with `git` via `&&`), use the GitHub CLI plugin launcher (`gh`) to open the PR against `main` (`gh pr create --base main --head <branch> --title "..." --body "..."`) and enable squash auto-merge (`gh pr merge <number> --squash --delete-branch --auto`).
  4. Report the PR URL, auto-merge status, and `git log -1 --stat` back to the user.