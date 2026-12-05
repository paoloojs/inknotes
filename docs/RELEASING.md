# Releasing InkNotes

This guide documents the end-to-end maintainer workflow for cutting, verifying, and publishing a new **InkNotes** release.

InkNotes follows [Semantic Versioning 2.0.0](https://semver.org/) and [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/), and distributes binaries under **GPLv3** via [`.github/workflows/release.yml`](../.github/workflows/release.yml).

---

## 1. Pre-Flight Verification

Before bumping the version or tagging a release, make sure your local checkout of `main` is clean and passes the **Full Verification Gate**:

```bash
git checkout main
git pull --ff-only origin main
git status
```

Run the full verification script for your platform:

- **Windows (PowerShell):**
  ```powershell
  .\tool\verify.ps1 -Full
  ```
- **Linux / macOS:**
  ```bash
  ./tool/verify.sh --full
  ```

> **Manual equivalent (if running commands directly):**
> ```bash
> flutter gen-l10n
> git diff --exit-code lib/l10n/
> flutter analyze --no-pub
> flutter test
> flutter test \
>   test/core/ink_engine_invariants_test.dart \
>   test/core/incremental_outline_equivalence_test.dart \
>   test/core/incremental_outline_prefix_stability_test.dart \
>   test/core/incremental_outline_no_side_effects_test.dart \
>   test/features/live_vs_committed_test.dart
> flutter build windows --debug
> ```

Pre-flight checklist:
- [ ] `git status` is clean with no untracked temporary files, databases (`*.sqlite`), or signing secrets (`*.jks`, `key.properties`).
- [ ] `lib/l10n/` generated Dart files match `app_en.arb` and `app_it.arb` (`git diff --exit-code lib/l10n/` exits `0`).
- [ ] `git diff --name-only` has no unintended changes under the locked `lib/core/ink_engine/pipeline/` directory.
- [ ] All unit, widget, and ink regression tests (`T0`/`T1`/`T2`/`T3`/`T5`) pass with zero analyzer issues.

---

## 2. Version Bump & Changelog Update

### 2.1 Bump `pubspec.yaml`

Update `version:` in [`pubspec.yaml`](../pubspec.yaml) using `MAJOR.MINOR.PATCH+BUILD`, incrementing the integer build number monotonically:

```yaml
version: 0.4.0+5
```

- For pre-releases, append a SemVer pre-release tag (for example `0.4.0-rc.1+5`).
- The release workflow validates that the Git tag version matches `pubspec.yaml` and emits a warning if they diverge.

### 2.2 Update `CHANGELOG.md`

Move the items under `## [Unreleased]` in [`CHANGELOG.md`](../CHANGELOG.md) into a new dated release heading, and update the comparison links at the bottom of the file:

```markdown
## [Unreleased]

## [0.4.0] - YYYY-MM-DD

### Added
- ...

### Changed
- ...

### Fixed
- ...
```

```markdown
[Unreleased]: https://github.com/paoloojs/inknotes/compare/v0.4.0...HEAD
[0.4.0]: https://github.com/paoloojs/inknotes/compare/v0.3.0...v0.4.0
```

> **Automatic release notes:** `.github/workflows/release.yml` automatically extracts the body of the `## [X.Y.Z]` section from `CHANGELOG.md` into the draft GitHub Release description (falling back to a link to `CHANGELOG.md` if no matching section exists).

### 2.3 Commit the release preparation

```bash
git add pubspec.yaml CHANGELOG.md
git commit -m "Prepare release vX.Y.Z"
```

---

## 3. Tag & Trigger the Release Workflow

Create an annotated tag matching the version in `pubspec.yaml` and push both `main` and the tag:

```bash
git tag -a vX.Y.Z -m "Release vX.Y.Z"
git push origin main
git push origin vX.Y.Z
```

Pushing a `v*` tag automatically triggers [`.github/workflows/release.yml`](../.github/workflows/release.yml), which:

1. Resolves and validates the SemVer version (marking tags containing `-`, such as `v0.4.0-rc.1`, as GitHub **Pre-releases** and passing the numeric `X.Y.Z` prefix to Inno Setup `VersionInfoVersion`).
2. Verifies generated `lib/l10n/` freshness, runs `flutter analyze --no-pub`, and executes the ink engine regression suite.
3. Builds the Windows x64 Release binary (`flutter build windows --release`).
4. Packages the portable archive `InkNotes-X.Y.Z-windows-x64.zip` (excluding debug/linker files `*.pdb`/`*.lib`/`*.exp` and bundling the verbatim GPLv3 `LICENSE`).
5. Compiles the Inno Setup installer `InkNotes-X.Y.Z-windows-setup.exe` using [`packaging/windows/inknotes.iss`](../packaging/windows/inknotes.iss) (bundling `LICENSE` in `{app}` and embedding version metadata).
6. Generates and self-verifies a UTF-8 (no BOM), LF-terminated `SHA256SUMS.txt` using relative filenames for all release artifacts in `dist/`.
7. Extracts the matching release notes from `CHANGELOG.md` and creates a **Draft** GitHub Release (`draft: true`).

> **Dry-run / manual trigger:** You can also trigger the workflow manually from **Actions → Release → Run workflow** (`workflow_dispatch`), optionally specifying a version without a leading `v`.

---

## 4. Verify Draft Release Artifacts & Publish

Open the newly created **Draft** release on GitHub (**Releases** tab) and download all attached artifacts into a temporary directory before publishing:

- **Windows x64 (automated today):**
  - `InkNotes-X.Y.Z-windows-setup.exe` (Inno Setup per-user/system installer)
  - `InkNotes-X.Y.Z-windows-x64.zip` (portable archive)
  - `SHA256SUMS.txt` (SHA-256 verification checksums)
- **Linux / macOS / Android (as platform release jobs are enabled):**
  - Linux & macOS desktop debug builds can be sanity-checked anytime via **Actions → CI → Run workflow** (`workflow_dispatch`).
  - Signed Android `arm64-v8a` APK packaging is tracked under Milestone **M17** in [`ROADMAP.md`](../ROADMAP.md); once enabled, verify those artifacts and their `SHA256SUMS.txt` entries alongside Windows builds.

### 4.1 Verify SHA-256 checksums locally

- **Windows (PowerShell):**
  ```powershell
  Get-Content SHA256SUMS.txt | ForEach-Object {
    $expected, $file = $_ -split '  ', 2
    $actual = (Get-FileHash -Path $file -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $expected) {
      throw "Checksum mismatch for $file (expected $expected, got $actual)"
    }
    Write-Host "OK: $file"
  }
  ```
- **Linux / macOS / Git Bash:**
  ```bash
  sha256sum -c SHA256SUMS.txt
  ```

### 4.2 Smoke-test the Windows packages

- [ ] **Installer (`.exe`):** Run `InkNotes-X.Y.Z-windows-setup.exe`, confirm the GPLv3 license prompt, version metadata (Properties → Details), installed `LICENSE` file in `{app}`, Start Menu shortcut, clean launch, ink writing, and PDF export.
- [ ] **Portable archive (`.zip`):** Extract `InkNotes-X.Y.Z-windows-x64.zip` to a fresh folder, verify `LICENSE` is present and no `*.pdb` files exist, and launch `ink_notes.exe`.
- [ ] **Release notes:** Review the extracted changelog text, download links, and SmartScreen notice in the GitHub Draft Release.

Once verified, click **Publish release** on GitHub.

---

## 5. Post-Release Housekeeping

- [ ] Confirm `CHANGELOG.md` retains an empty `## [Unreleased]` section at the top and that its `[Unreleased]` link points to `compare/vX.Y.Z...HEAD`.
- [ ] Update milestone statuses in [`ROADMAP.md`](../ROADMAP.md) if any milestone completed in this release.
- [ ] Confirm the latest CI run on `main` (and the next nightly `windows-verify` run) is green.

### Post-Release: Winget Update

Once the GitHub Release is published and the installer URL is live, submit the updated manifest to `microsoft/winget-pkgs` using `wingetcreate`:

```powershell
wingetcreate update paoloojs.InkNotes -v <VERSION> -u <SETUP_EXE_URL> -s
```
