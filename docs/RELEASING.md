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

### 2.1 Bump Version Files

Update the version consistently across all 3 version-bearing files (incrementing the integer build number monotonically in `pubspec.yaml`):

1. **[`pubspec.yaml`](../pubspec.yaml):**
   ```yaml
   version: 0.8.0+11
   ```
2. **[`lib/features/updates/data/update_checker_service.dart`](../lib/features/updates/data/update_checker_service.dart):**
   Update `const String kFallbackAppVersion = '0.8.0';` (fallback version when platform package info is unavailable).
3. **[`packaging/windows/inknotes.iss`](../packaging/windows/inknotes.iss):**
   Update `#define MyAppVersion "0.8.0"` (default Inno Setup installer version).

- For pre-releases, append a SemVer pre-release tag (for example `0.9.0-rc.1+12`).
- The release workflow validates that the Git tag version matches `pubspec.yaml` and emits a warning if they diverge.

### 2.2 Update `CHANGELOG.md`

Move the items under `## [Unreleased]` in [`CHANGELOG.md`](../CHANGELOG.md) into a new dated release heading (`## [X.Y.Z] - YYYY-MM-DD`):

```markdown
## [Unreleased]

## [0.8.0] - YYYY-MM-DD

### Added
- ...

### Changed
- ...

### Fixed
- ...
```

> **Automatic release notes:** `.github/workflows/release.yml` automatically extracts the body of the `## [X.Y.Z]` section from `CHANGELOG.md` into the draft GitHub Release description (falling back to a link to `CHANGELOG.md` if no matching section exists).

### 2.3 Commit the release preparation

```bash
git add pubspec.yaml lib/features/updates/data/update_checker_service.dart packaging/windows/inknotes.iss CHANGELOG.md
git commit -m "release(vX.Y.Z): ..."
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
8. Runs the `build-android` job on `ubuntu-latest` to build the `arm64-v8a` release APK (`InkNotes-X.Y.Z-android-arm64.apk`), generate `SHA256SUMS-android.txt`, and attach both files to the draft GitHub Release.

> **Dry-run / manual trigger:** You can also trigger the workflow manually from **Actions → Release → Run workflow** (`workflow_dispatch`), optionally specifying a version without a leading `v`.

---

## 4. Verify Draft Release Artifacts & Publish

Open the newly created **Draft** release on GitHub (**Releases** tab) and download all attached artifacts into a temporary directory before publishing:

- **Windows x64 (automated via `build-windows`):**
  - `InkNotes-X.Y.Z-windows-setup.exe` (Inno Setup per-user/system installer)
  - `InkNotes-X.Y.Z-windows-x64.zip` (portable archive)
  - `SHA256SUMS.txt` (SHA-256 verification checksums for Windows packages)
- **Android `arm64-v8a` (automated via `build-android` in `.github/workflows/release.yml`):**
  - `InkNotes-X.Y.Z-android-arm64.apk` (`arm64-v8a` release APK; tagged releases fail fast if signing secrets are missing so debug-signed APKs are never published)
  - `SHA256SUMS-android.txt` (SHA-256 verification checksum for the Android APK)
- **Linux / macOS (manual CI sanity check):**
  - Linux & macOS desktop debug builds can be sanity-checked anytime via **Actions → CI → Run workflow** (`workflow_dispatch`).

### 4.1 Verify SHA-256 checksums locally

Verify `SHA256SUMS.txt` (Windows) and `SHA256SUMS-android.txt` (Android) in the directory containing the downloaded artifacts:

- **Windows (PowerShell):**
  ```powershell
  foreach ($sumsFile in @("SHA256SUMS.txt", "SHA256SUMS-android.txt")) {
    if (-not (Test-Path $sumsFile)) { continue }
    Get-Content $sumsFile | ForEach-Object {
      $expected, $file = $_ -split '  ', 2
      $actual = (Get-FileHash -Path $file -Algorithm SHA256).Hash.ToLowerInvariant()
      if ($actual -ne $expected) {
        throw "Checksum mismatch for $file (expected $expected, got $actual)"
      }
      Write-Host "OK: $file"
    }
  }
  ```
- **Linux / macOS / Git Bash:**
  ```bash
  sha256sum -c SHA256SUMS.txt
  sha256sum -c SHA256SUMS-android.txt
  ```

### 4.2 Smoke-test the Windows packages

- [ ] **Installer (`.exe`):** Run `InkNotes-X.Y.Z-windows-setup.exe`, confirm the GPLv3 license prompt, version metadata (Properties → Details), installed `LICENSE` file in `{app}`, Start Menu shortcut, clean launch, ink writing, and PDF export.
- [ ] **Portable archive (`.zip`):** Extract `InkNotes-X.Y.Z-windows-x64.zip` to a fresh folder, verify `LICENSE` is present and no `*.pdb` files exist, and launch `ink_notes.exe`.
- [ ] **Release notes:** Review the extracted changelog text, download links, and SmartScreen notice in the GitHub Draft Release.

Once verified, click **Publish release** on GitHub.

---

## 5. Android `arm64-v8a` Release APK

InkNotes targets 64-bit Android tablets and phones (`arm64-v8a`) and automates APK packaging in the `build-android` job of [`.github/workflows/release.yml`](../.github/workflows/release.yml).

### 5.1 Generate a release keystore

Create a private JKS upload keystore once and back it up securely outside the repository:

```bash
keytool -genkey -v -keystore upload-keystore.jks \
  -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 \
  -alias upload
```

### 5.2 Configure local signing (`android/key.properties`)

Create `android/key.properties` with your keystore credentials and path:

```properties
storePassword=<YOUR_STORE_PASSWORD>
keyPassword=<YOUR_KEY_PASSWORD>
keyAlias=upload
storeFile=/path/to/upload-keystore.jks
```

> **Security notice:** `android/key.properties` and `*.jks` files are gitignored and **must never be committed** to version control.

### 5.3 Build the release APK locally

```bash
flutter build apk --release --target-platform android-arm64
```

The resulting APK is written to `build/app/outputs/flutter-apk/app-release.apk`. If `android/key.properties` is not present locally, Gradle falls back to signing the release build with the Android debug key so local verification builds still succeed.

### 5.4 GitHub Actions Release Secrets (Android Signing & Optional Google Drive OAuth)

Configure the following repository secrets under **Settings → Secrets and variables → Actions** for [`.github/workflows/release.yml`](../.github/workflows/release.yml):

| Secret | Required on Tagged Release? | Description |
| :--- | :---: | :--- |
| `ANDROID_KEYSTORE_BASE64` | **Yes** | Base64-encoded contents of `upload-keystore.jks` (single line, e.g. `base64 -w 0 upload-keystore.jks` on Linux or `[Convert]::ToBase64String([IO.File]::ReadAllBytes("upload-keystore.jks"))` in PowerShell) |
| `ANDROID_KEYSTORE_PASSWORD` | **Yes** | Keystore password (`storePassword`) |
| `ANDROID_KEY_ALIAS` | **Yes** | Key alias inside the keystore (`keyAlias`, e.g. `upload`) |
| `ANDROID_KEY_PASSWORD` | **Yes** | Key password (`keyPassword`) |
| `INKNOTES_GDRIVE_CLIENT_ID` | Optional | Google OAuth 2.0 Desktop Client ID passed via `--dart-define=INKNOTES_GDRIVE_CLIENT_ID=...` into official Windows & Android release builds |
| `INKNOTES_GDRIVE_CLIENT_SECRET` | Optional | Google OAuth 2.0 Desktop Client Secret passed via `--dart-define=INKNOTES_GDRIVE_CLIENT_SECRET=...` alongside the Client ID (required by Google for Desktop OAuth clients even with PKCE) |

- **Android signing fail-fast (M17.5):** On tagged `v*` releases, `build-android` **fails fast** if any of the four Android keystore secrets are missing, guaranteeing debug-signed APKs are never published to official releases. When configured, the workflow decodes the keystore to `android/app/upload-keystore.jks`, writes a temporary `android/key.properties`, and removes both files in an `if: always()` cleanup step.
- **Google Drive OAuth defines:** If `INKNOTES_GDRIVE_CLIENT_ID` / `INKNOTES_GDRIVE_CLIENT_SECRET` are unset, release builds still succeed cleanly (empty defaults), and users can optionally supply their own OAuth credentials inside *Sync & Portable Backup*.

---

## 6. Post-Release Housekeeping

- [ ] Confirm `CHANGELOG.md` retains an empty `## [Unreleased]` section at the top and that its `[Unreleased]` link points to `compare/vX.Y.Z...HEAD`.
- [ ] Update milestone statuses in [`ROADMAP.md`](../ROADMAP.md) if any milestone completed in this release.
- [ ] Confirm the latest CI run on `main` (and the next nightly `windows-verify` run) is green.

### Post-Release: Winget Update

Once the GitHub Release is published and the installer URL is live, submit the updated manifest to `microsoft/winget-pkgs` using `wingetcreate`:

```powershell
wingetcreate update paoloojs.InkNotes -v <VERSION> -u <SETUP_EXE_URL> -s
```
