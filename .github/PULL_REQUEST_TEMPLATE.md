## Summary

<!-- Briefly describe what this PR changes and why. -->

## Related Issue

<!-- Link any related issue, discussion, or roadmap milestone (e.g. Closes #123). -->

- Closes #

## Type of Change

- [ ] Bug fix (non-breaking change that fixes an issue)
- [ ] New feature (non-breaking change that adds functionality)
- [ ] Refactor / Performance improvement
- [ ] Localization (`.arb` translations)
- [ ] Documentation / CI / Tooling

## Testing & Verification

<!-- Describe how you verified these changes (platform, input device, tests added/updated). -->

### Screenshots / Recordings

<!-- Required for UI/UX changes. Attach before/after screenshots or short GIFs if applicable. -->

## Contributor Checklist

Please verify all applicable items before requesting review (see [CONTRIBUTING.md](https://github.com/paoloojs/inknotes/blob/main/CONTRIBUTING.md) and [AGENTS.md](https://github.com/paoloojs/inknotes/blob/main/AGENTS.md)):

### Code Quality & Localization
- [ ] Zero hardcoded user-visible strings; if `.arb` files changed, both `lib/l10n/app_en.arb` and `lib/l10n/app_it.arb` are updated and `flutter gen-l10n` was run.
- [ ] `flutter analyze` passes with **0 errors and 0 warnings**.
- [ ] `flutter test` passes (and new unit/widget tests are added for new behavior or bug fixes, keeping widget tests locale-independent).
- [ ] **Full Gate (if applicable):** `flutter build windows --debug` succeeds for changes touching file/DB I/O, PDF import/export, native plugins, `pubspec.yaml`, or platform directories (`windows/`, `linux/`, `macos/`, `android/`).

### Ink Engine & Storage Invariants
- [ ] Verified `git diff --name-only` contains **zero unintended modifications** under `lib/core/ink_engine/` (especially `lib/core/ink_engine/pipeline/`).
- [ ] If intentionally touching ink serialization, rendering, or commit paths, ran the ink regression suite (`ink_engine_invariants_test.dart`, `incremental_outline_equivalence_test.dart`, `incremental_outline_prefix_stability_test.dart`, `incremental_outline_no_side_effects_test.dart`, `live_vs_committed_test.dart`).
- [ ] Any storage/schema changes (`INK1` codec, `.json` sidecars, Drift SQLite, relative POSIX paths) are strictly additive and backwards-compatible.

### Licensing, Privacy & UI
- [ ] Clean-room implementation: no proprietary code, decompiled logic, or copyrighted assets from third-party apps.
- [ ] Offline-first & MPL-2.0 compliance: any new dependency uses an MPL-2.0-compatible license (no GPL/AGPL dependencies; any LGPL dependency flagged for static-linking review) and introduces no telemetry, cloud-sync SDKs, embedded WebViews, or non-essential ML runtimes.
- [ ] All commits include a valid DCO `Signed-off-by` trailer via `git commit -s`.
- [ ] Screenshots or GIFs attached for UI/UX changes (or N/A).
