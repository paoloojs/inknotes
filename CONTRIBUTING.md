# Contributing to InkNotes

Thank you for your interest in contributing to **InkNotes**! This project is open source under the **GNU General Public License v3.0 (GPLv3)** and follows a clean-room, offline-first, lightweight design philosophy.

---

## Before You Start

- Read [ROADMAP.md](ROADMAP.md) to see which milestones are completed and what is planned next.
- Read [AGENTS.md](AGENTS.md) for critical architecture invariants (especially around `lib/core/ink_engine/` and 120Hz canvas rendering).
- Keep dependencies minimal: avoid heavyweight native runtimes, WebViews, cloud SDKs, or telemetry.
- **Clean-room rule**: Never copy proprietary code, decompiled code, or copyrighted assets from third-party applications.

---

## Development Workflow

1. **Fork and branch** from `main`:
   ```bash
   git checkout -b feat/your-feature-name
   ```
2. **Install dependencies and generate localizations**:
   ```bash
   flutter pub get
   flutter gen-l10n
   ```
3. **Make focused, well-tested changes**:
   - Add unit or widget tests under `test/` for new behavior or bug fixes.
   - Keep widget tests locale-independent by reading labels from `AppLocalizations` or using widget `Key`s.
   - Do not modify `lib/core/ink_engine/pipeline/` unless your issue/PR specifically targets the ink pipeline and has explicit maintainer alignment.
4. **Run all verification checks before opening a PR**:
   ```bash
   flutter gen-l10n
   flutter analyze
   flutter test
   ```
   All checks must pass with **0 errors and 0 warnings**.
5. **Open a Pull Request** targeting `main` with a clear description of the motivation, changes, and how you tested them.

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
