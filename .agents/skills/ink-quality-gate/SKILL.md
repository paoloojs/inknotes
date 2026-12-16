---
name: ink-quality-gate
description: Runs the full InkNotes pre-commit and pre-PR quality gate (formatting, strict analyze, l10n parity, anti-pattern diff scan, ink-engine invariants T0-T5, doc-sync check, and test suite). Invoke before finishing any coding task or opening a PR.
---

# InkNotes Quality Gate

Execute every check below in order and report a concise Pass/Fail summary table at the end. Do NOT declare a task complete if any blocking gate fails.

## Step 1: Inspect Diff & Enforce Static Guardrails
Run `git status --short` and `git diff --stat`. Then inspect the diff for policy violations from `AGENTS.md`:
1. **File size check:** Flag any newly created or refactored file in `lib/` exceeding 450 lines (`CanvasController` must stay <= 400 lines).
2. **Forbidden patterns in added lines (`git diff -U0`):**
   - Bare `catch (_)` without logging or explicit justification comment.
   - `debugPrint(` or `print(` added inside `lib/features/*/data/` or `lib/features/*/state/`.
   - Hardcoded user-facing strings (`[Conflict]`, `(Imported)`, etc.) added in `data/` or `domain/`.
   - New imports from `features/editor/` added inside `features/library/` or `features/sync/`.
3. **Documentation-in-the-same-diff check:**
   - If `pubspec.yaml`, `ink_binary_codec.dart`, `local_database.dart`, `secure_credential_store.dart`, or OAuth/sync networking changed, verify that `README.md`, `docs/FILE_FORMAT.md`, `PRIVACY.md`, `SECURITY.md`, or `ROADMAP.md` were updated accordingly.

## Step 2: Codegen & Localization Parity
1. Run `flutter gen-l10n` (and `dart run build_runner build --delete-conflicting-outputs` ONLY if Drift/annotated files were modified).
2. Verify `lib/l10n/app_en.arb` and `lib/l10n/app_it.arb` have identical non-metadata keys and that any new key in `app_en.arb` includes a `@key` description.
3. Verify `git diff` does not leave unexpected drift in generated files.

## Step 3: Formatting & Static Analysis
1. Run: `dart format --output=none --set-exit-if-changed lib test tool` (during Phase 0 prior to the repo-wide format PR, run this at minimum on all modified files).
2. Run: `flutter analyze --fatal-infos --fatal-warnings`.

## Step 4: Targeted & Invariant Tests
1. **If any file under `lib/core/ink_engine/` or `lib/features/editor/rendering/` changed:** run all ink-engine invariant tests (T0–T5 equivalence, prefix stability, no side effects, live-vs-committed) and characterization tests:
   - `flutter test test/core/ test/features/live_vs_committed_test.dart test/features/canvas_controller_characterization_test.dart`
2. **Always run** the tests matching the modified feature(s).
3. **Before PR / merge:** run the full verification script (`./tool/verify.ps1` on Windows or `./tool/verify.sh` on Linux/macOS) and, if `android/app/src/main/kotlin/` changed, run Android unit tests (`cd android && ./gradlew testDebugUnitTest`).

## Step 5: Output Report
Always conclude with this Markdown table:

| Gate | Status | Notes |
| :--- | :---: | :--- |
| Diff Guardrails (size, catch, l10n, imports) | PASS / FAIL | ... |
| Docs Sync | PASS / FAIL / N/A | ... |
| `dart format` | PASS / FAIL | ... |
| `flutter analyze` | PASS / FAIL | ... |
| Tests & Invariants | PASS / FAIL | Exact command + pass count |

If any gate is FAIL, list the exact failing files/lines and fix them before handing back control.