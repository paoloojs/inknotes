# Contributing to InkNotes

Thank you for your interest in contributing to **InkNotes**! This project is open source under the **GNU General Public License v3.0 (GPLv3)** and follows a clean-room, offline-first, lightweight design philosophy.

Please review our [Code of Conduct](CODE_OF_CONDUCT.md) before participating. To report a security issue privately, see [SECURITY.md](SECURITY.md).

---

## Before You Start

- Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) to understand the pure-Dart ink engine, canvas layer stack, and state boundaries.
- Read [docs/FILE_FORMAT.md](docs/FILE_FORMAT.md) before touching `.ink` serialization, `.json` sidecars, `preferences.json`, or SQLite schemas.
- Read [ROADMAP.md](ROADMAP.md) to see which milestones are completed (M1–M9) and what is planned next.
- Read [AGENTS.md](AGENTS.md) for strict non-regression invariants (especially around `lib/core/ink_engine/pipeline/` and 120 Hz canvas rendering).
- **Dependency policy:** Keep dependencies minimal and GPLv3-compatible (MIT, BSD, Apache-2.0, MPL-2.0, GPLv3). Avoid heavyweight native runtimes, embedded WebViews, cloud SDKs, or telemetry. Every core workflow must stay 100% functional offline.
- **Clean-room rule:** Never copy proprietary code, decompiled code, or copyrighted assets from third-party applications.

---

## Good First Issues / Where to Start

Not sure where to dive in? Here is a map of the codebase organized by ramp-up complexity:

| Level | Area | Key Paths | Great First Contributions |
| :--- | :--- | :--- | :--- |
| **Beginner** | Translations & Localization | `lib/l10n/app_en.arb`, `lib/l10n/app_it.arb` | Fix phrasing, add a new language, add l10n test coverage |
| **Beginner** | Paper Templates & Presets | `lib/features/editor/rendering/paper_template_painter.dart`, `lib/features/library/data/pdf_export_service.dart` | Add vector ruling presets (e.g. Engineering 5×5, Isometric, Cornell) with PDF export parity |
| **Beginner** | Library UI & Dialogs | `lib/features/library/presentation/` | Library view polish, sorting/filter toggles, accessibility labels, widget tests |
| **Beginner** | Docs & Tests | `docs/`, `test/features/` | Clarify guides, add deterministic widget/unit tests |
| **Intermediate** | Editor Toolbar, Popovers & Shortcuts | `lib/features/editor/presentation/widgets/toolbar/`, `editor_screen.dart` | New toolbar controls, keyboard shortcuts, settings popovers |
| **Intermediate** | Page Objects & Export Parity | `lib/features/editor/domain/page_objects.dart`, `presentation/widgets/page_objects/`, `notebook_export_helper.dart` | Extend shapes/objects while preserving `.json` sidecar compatibility and vector PDF export |
| **Intermediate** | Gesture Sessions & Tool Controllers | `lib/features/editor/state/sessions/`, `lib/features/editor/state/tools/` | Implement a new tool as a focused `GestureSession` communicating via `CanvasHost` |
| **Intermediate** | Storage & SQLite Queries | `lib/features/library/data/` | Additive Drift migrations, query optimizations, backup/trash improvements |
| **Advanced** | Viewport, Input Routing & Palm Rejection | `lib/features/editor/state/viewport_controller.dart`, `rendering/input_router.dart` | Multi-finger gestures, stylus side-button latch, zero-`setState` camera work |
| **Advanced** | Pure-Dart Ink Pipeline | `lib/core/ink_engine/pipeline/` | **Locked by default** — requires explicit maintainer alignment and passing T0/T1/T2/T3/T5 invariant tests |
| **Advanced** | Native Packaging & Platform Integration | `windows/`, `linux/`, `macos/`, `android/`, `docs/RELEASING.md` | Android intents/stylus support, Linux/macOS desktop polish |

---

## Development Workflow

1. **Fork and branch** from `main`:
   ```bash
   git checkout -b feat/your-feature-name
   ```
2. **Install dependencies and generate localizations** (requires Flutter `3.50+` / Dart `3.14+`):
   ```bash
   flutter pub get
   flutter gen-l10n
   ```
3. **Make focused, well-tested changes**:
   - Add unit or widget tests under `test/` for new behavior or bug fixes.
   - Keep widget tests locale-independent by resolving strings through `AppLocalizations.of(...)` or using explicit widget `Key`s.
   - Keep `CanvasController` a thin facade: ephemeral pointer-gesture state belongs in a `GestureSession` under `lib/features/editor/state/sessions/`, and persistent page-scoped tool state belongs under `lib/features/editor/state/tools/`.
   - Do not modify `lib/core/ink_engine/pipeline/` unless your issue/PR specifically targets the ink pipeline and has explicit maintainer alignment.
4. **Run code generation and verification checks** (see below). All checks must pass with **0 errors and 0 warnings**.
5. **Open a Pull Request** targeting `main` using the [Pull Request Template](.github/PULL_REQUEST_TEMPLATE.md) with a clear summary of motivation, changes, and verification results.

---

## Code Generation, Benchmarks & Local Verification

### Localizations (`flutter gen-l10n`)

Run whenever `lib/l10n/app_en.arb` or `lib/l10n/app_it.arb` changes:

```bash
flutter gen-l10n
```

### Drift SQLite Code Generation (`build_runner`)

Run whenever table definitions or schema migrations in `lib/features/library/data/local_database.dart` change (regenerates `local_database.g.dart`):

```bash
dart run build_runner build --delete-conflicting-outputs
```

### Ink Outline Micro-Benchmark

InkNotes includes a standalone pure-Dart micro-benchmark (`tool/benchmark_incremental_outline.dart`) comparing legacy sublist baking against `IncrementalStrokeOutlineBuilder` across 60 Hz / 120 Hz cadences (T4) and 5000-point `finish()` latency (T6):

```bash
dart run tool/benchmark_incremental_outline.dart
```

### Local Verification Scripts

Use the repository verification scripts to run localization generation, static analysis, and tests in one command:

```powershell
# Windows (PowerShell)
.\tool\verify.ps1
```

```bash
# Linux / macOS
./tool/verify.sh
```

Or run the verification gates manually:

```bash
# Fast Gate (pure-Dart, UI, docs, l10n)
flutter gen-l10n
flutter analyze
flutter test

# Full Gate (add Windows debug build when touching I/O, PDF, plugins, pubspec.yaml, or platform dirs)
flutter build windows --debug
```

Whenever touching ink serialization, rendering, or stroke commit paths, also run the ink pipeline invariant suite:

```bash
flutter test \
  test/core/ink_engine_invariants_test.dart \
  test/core/incremental_outline_equivalence_test.dart \
  test/core/incremental_outline_prefix_stability_test.dart \
  test/core/incremental_outline_no_side_effects_test.dart \
  test/features/live_vs_committed_test.dart
```

---

## Managing Translations (`.arb`)

InkNotes uses Flutter's official `flutter_localizations` + `intl` stack configured via `l10n.yaml`:

- **Template / fallback locale**: `lib/l10n/app_en.arb` (English)
- **Additional locales**: `lib/l10n/app_it.arb` (Italian)

### Adding or Updating UI Strings

1. Never hardcode user-visible strings directly in widgets.
2. Add the key and English text to `lib/l10n/app_en.arb` (with `@key` placeholder metadata if parameterized).
3. Add the matching key to `lib/l10n/app_it.arb` (and any other existing `.arb` files).
4. Regenerate `lib/l10n/app_localizations*.dart`:
   ```bash
   flutter gen-l10n
   ```

### Adding a New Language

1. Copy `lib/l10n/app_en.arb` to `lib/l10n/app_<locale>.arb` and update `"@@locale"`.
2. Run `flutter gen-l10n`.
3. Add the new option to `AppLanguage`, `localeForAppLanguage`, and `SettingsDialog`, then add a test case in `test/features/l10n_and_language_preference_test.dart`.

---

## Licensing

By contributing to InkNotes, you agree that your contributions will be licensed under the **GNU General Public License v3.0 (GPLv3)** as described in [LICENSE](LICENSE).
