# Releasing InkNotes

This guide documents the end-to-end maintainer workflow for cutting, verifying, and publishing a new **InkNotes** release.

InkNotes follows [Semantic Versioning 2.0.0](https://semver.org/) and [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/), and distributes binaries under **MPL-2.0** via [`.github/workflows/release.yml`](../.github/workflows/release.yml).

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

Update the version consistently across all version-bearing files (incrementing the integer build number monotonically in `pubspec.yaml`):

1. **[`pubspec.yaml`](../pubspec.yaml):**
   ```yaml
   version: 0.9.2+16
   ```
2. **[`lib/features/updates/data/update_checker_service.dart`](../lib/features/updates/data/update_checker_service.dart):**
   Update `const String kFallbackAppVersion = '0.9.2';` (fallback version when platform package info is unavailable).
3. **[`packaging/windows/inknotes.iss`](../packaging/windows/inknotes.iss):**
   Update `#define MyAppVersion "0.9.2"` (default Inno Setup installer version).
4. **[`packaging/fdroid/io.github.paoloojs.inknotes.yml`](../packaging/fdroid/io.github.paoloojs.inknotes.yml)** *(when updating the F-Droid metadata template)*:
   Update `CurrentVersion`, `CurrentVersionCode`, and the latest `Builds` entry (`versionName`, `versionCode`, `commit`).

- For pre-releases, append a SemVer pre-release tag (for example `0.9.3-rc.1+17`).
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

Pushing a `v*` tag automatically triggers [`.github/workflows/release.yml`](../.github/workflows/release.yml), which builds all four target platforms and aggregates their artifacts into a **Draft** GitHub Release (`draft: true`):

1. **Version resolution & verification:** Validates the SemVer version (marking tags containing `-`, such as `v0.9.3-rc.1`, as GitHub **Pre-releases** and passing the numeric `X.Y.Z` prefix to Inno Setup `VersionInfoVersion`), checks `lib/l10n/` freshness, runs `flutter analyze --no-pub`, and executes the full test suite plus ink regression tests (`T0`–`T5`).
2. **Windows x64 (`build-windows` on `windows-latest`):** Builds `flutter build windows --release`, packages the portable archive `InkNotes-X.Y.Z-windows-x64.zip` (excluding `*.pdb`/`*.lib`/`*.exp` and bundling the verbatim MPL-2.0 `LICENSE` and `NOTICE`), and compiles the Inno Setup installer `InkNotes-X.Y.Z-windows-setup.exe` using [`packaging/windows/inknotes.iss`](../packaging/windows/inknotes.iss).
3. **Android `arm64-v8a` (`build-android` on `ubuntu-latest`):** Configures release signing from GitHub secrets (failing fast if missing on tagged releases), runs `flutter build apk --release --target-platform android-arm64` with R8 code & resource shrinking enabled (`android/app/proguard-rules.pro`), and stages `InkNotes-X.Y.Z-android-arm64.apk`.
4. **Linux x64 (`build-linux` on `ubuntu-latest`):** Builds `flutter build linux --release` and packages both `InkNotes-X.Y.Z-linux-x64.tar.gz` and `InkNotes-X.Y.Z-linux-x64.AppImage` (with desktop integration metadata and the verbatim MPL-2.0 `LICENSE` and `NOTICE`).
5. **macOS (`build-macos` on `macos-latest`):** Builds `flutter build macos --release` and packages `InkNotes-X.Y.Z-macos.dmg` containing `InkNotes.app` and the verbatim MPL-2.0 `LICENSE` and `NOTICE`.
6. **Unified checksums & Draft Release:** Extracts the matching release notes from `CHANGELOG.md`, aggregates every platform artifact's SHA-256 digest into a single UTF-8 (no BOM), LF-terminated `SHA256SUMS.txt` using relative filenames, and attaches all packages plus `SHA256SUMS.txt` to the **Draft** GitHub Release.

> **Dry-run / manual trigger:** You can also trigger the workflow manually from **Actions → Release → Run workflow** (`workflow_dispatch`), optionally specifying a version without a leading `v`.

---

## 4. Verify Draft Release Artifacts & Publish

Open the newly created **Draft** release on GitHub (**Releases** tab) and download all attached artifacts into a temporary directory before publishing:

- **Windows x64 (`build-windows`):**
  - `InkNotes-X.Y.Z-windows-setup.exe` (Inno Setup per-user/system installer)
  - `InkNotes-X.Y.Z-windows-x64.zip` (portable archive)
- **Android `arm64-v8a` (`build-android`):**
  - `InkNotes-X.Y.Z-android-arm64.apk` (`arm64-v8a` R8-minified release APK; guarded against accidental debug signing)
- **Linux x64 (`build-linux`):**
  - `InkNotes-X.Y.Z-linux-x64.AppImage` (portable AppImage bundle)
  - `InkNotes-X.Y.Z-linux-x64.tar.gz` (portable tarball)
- **macOS (`build-macos`):**
  - `InkNotes-X.Y.Z-macos.dmg` (macOS disk image containing `InkNotes.app`)
- **Unified verification checksums:**
  - `SHA256SUMS.txt` (SHA-256 verification hashes covering Windows, Android, Linux, and macOS artifacts)

### 4.1 Verify SHA-256 checksums locally

Verify the unified `SHA256SUMS.txt` in the directory containing all downloaded release artifacts:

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
  *(On macOS without GNU coreutils, run `shasum -a 256 -c SHA256SUMS.txt`.)*

### 4.2 Smoke-test the Windows packages

- [ ] **Installer (`.exe`):** Run `InkNotes-X.Y.Z-windows-setup.exe`, confirm the MPL-2.0 license prompt, version metadata (Properties → Details), installed `LICENSE` and `NOTICE` files in `{app}`, Start Menu shortcut, clean launch, ink writing, and PDF export.
- [ ] **Portable archive (`.zip`):** Extract `InkNotes-X.Y.Z-windows-x64.zip` to a fresh folder, verify `LICENSE` and `NOTICE` are present and no `*.pdb` files exist, and launch `ink_notes.exe`.
- [ ] **Release notes:** Review the extracted changelog text, download links, SmartScreen/Gatekeeper notices, and unified `SHA256SUMS.txt` in the GitHub Draft Release.

Once verified, click **Publish release** on GitHub.

---

## 5. Android `arm64-v8a` Release APK

InkNotes targets 64-bit Android tablets and phones (`arm64-v8a`) and automates APK packaging in the `build-android` job of [`.github/workflows/release.yml`](../.github/workflows/release.yml).

### 5.1 R8 Minification & Resource Shrinking

Release builds enable R8 code shrinking and resource shrinking in [`android/app/build.gradle.kts`](../android/app/build.gradle.kts) (`isMinifyEnabled = true`, `isShrinkResources = true`) using conservative keep rules in [`android/app/proguard-rules.pro`](../android/app/proguard-rules.pro).

The ProGuard rules explicitly preserve:
- Flutter embedding and generated plugin registration (`io.flutter.**`)
- InkNotes Kotlin classes and the `inknotes/android_intents` MethodChannel bridge (`io.github.paoloojs.inknotes.**`)
- Native JNI/FFI bindings for Drift/SQLite (`sqlite3_flutter_libs`, `org.sqlite.**`), `pdfrx`/PDFium (`jp.espresso3389.pdfrx.**`, `com.shockwave.pdfium.**`), and Dart JNI (`com.github.dart_lang.jni.**`)
- Platform plugin entry points (`file_picker`, `wakelock_plus`, `url_launcher`, `package_info_plus`, `path_provider`) and Kotlin metadata/JNI native method names

Whenever adding a new Android plugin or native JNI bridge, verify release APK startup, PDF rendering, database access, and intent sharing on a device/emulator and update `android/app/proguard-rules.pro` if needed.

### 5.2 Generate a release keystore

Create a private JKS upload keystore once and back it up securely outside the repository:

```bash
keytool -genkey -v -keystore upload-keystore.jks \
  -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 \
  -alias upload
```

### 5.3 Configure local signing (`android/key.properties`)

Create `android/key.properties` with your keystore credentials and path:

```properties
storePassword=<YOUR_STORE_PASSWORD>
keyPassword=<YOUR_KEY_PASSWORD>
keyAlias=upload
storeFile=/path/to/upload-keystore.jks
```

> **Security notice:** `android/key.properties` and `*.jks` files are gitignored and **must never be committed** to version control.

### 5.4 Signing Guard & Building the Release APK Locally

[`android/app/build.gradle.kts`](../android/app/build.gradle.kts) enforces a **release signing guard**:

- If `android/key.properties` is present and complete, Gradle signs release builds with the configured `release` keystore.
- If `android/key.properties` is missing or incomplete, **release packaging tasks fail fast** with a `GradleException` rather than silently falling back to the Android debug key.
- Non-release tasks (`.\gradlew.bat :app:testDebugUnitTest`, `flutter build apk --debug`, IDE Gradle sync) continue to succeed without `android/key.properties`.

Build a properly signed release APK locally (requires `android/key.properties`):

```bash
flutter build apk --release --target-platform android-arm64
```

For local verification or F-Droid builds without a release keystore, you must **explicitly opt in** to debug signing via `-PallowDebugSigning=true` (Gradle) or `ORG_GRADLE_PROJECT_allowDebugSigning=true` (Flutter CLI):

```bash
# Linux / macOS
ORG_GRADLE_PROJECT_allowDebugSigning=true flutter build apk --release --target-platform android-arm64
```

```powershell
# Windows (PowerShell)
$env:ORG_GRADLE_PROJECT_allowDebugSigning = "true"
flutter build apk --release --target-platform android-arm64
Remove-Item Env:ORG_GRADLE_PROJECT_allowDebugSigning
```

The resulting APK is written to `build/app/outputs/flutter-apk/app-release.apk`.

### 5.5 GitHub Actions Release Secrets (Android Signing & Optional Google Drive OAuth)

Configure the following repository secrets under **Settings → Secrets and variables → Actions** for [`.github/workflows/release.yml`](../.github/workflows/release.yml):

| Secret | Required on Tagged Release? | Description |
| :--- | :---: | :--- |
| `ANDROID_KEYSTORE_BASE64` | **Yes** | Base64-encoded contents of `upload-keystore.jks` (single line, e.g. `base64 -w 0 upload-keystore.jks` on Linux or `[Convert]::ToBase64String([IO.File]::ReadAllBytes("upload-keystore.jks"))` in PowerShell) |
| `ANDROID_KEYSTORE_PASSWORD` | **Yes** | Keystore password (`storePassword`) |
| `ANDROID_KEY_ALIAS` | **Yes** | Key alias inside the keystore (`keyAlias`, e.g. `upload`) |
| `ANDROID_KEY_PASSWORD` | **Yes** | Key password (`keyPassword`) |
| `INKNOTES_GDRIVE_CLIENT_ID` | Optional | Google OAuth 2.0 Desktop Client ID passed via `--dart-define=INKNOTES_GDRIVE_CLIENT_ID=...` into official release builds |
| `INKNOTES_GDRIVE_CLIENT_SECRET` | Optional | Google OAuth 2.0 Desktop Client Secret passed via `--dart-define=INKNOTES_GDRIVE_CLIENT_SECRET=...` alongside the Client ID (required by Google for Desktop OAuth clients even with PKCE) |

- **Double signing protection (CI + Gradle):** On tagged `v*` releases, `build-android` fails fast if any of the four Android keystore secrets are missing, and `android/app/build.gradle.kts` independently blocks unsigned/debug-signed release builds unless `allowDebugSigning=true` is explicitly provided. When secrets are configured, CI decodes the keystore to `android/app/upload-keystore.jks`, writes a temporary `android/key.properties`, and removes both files in an `if: always()` cleanup step.
- **Google Drive OAuth defines:** If `INKNOTES_GDRIVE_CLIENT_ID` / `INKNOTES_GDRIVE_CLIENT_SECRET` are unset, release builds still succeed cleanly (empty defaults), and users can optionally supply their own OAuth credentials inside *Sync & Portable Backup*.

---

## 6. Linux Releases (`.AppImage` & `.tar.gz`)

The `build-linux` job in [`.github/workflows/release.yml`](../.github/workflows/release.yml) produces two x86_64 packages on `ubuntu-latest`, both bundled with the verbatim MPL-2.0 `LICENSE` and `NOTICE`:

- `InkNotes-X.Y.Z-linux-x64.AppImage` — self-contained AppImage for desktop Linux distributions.
- `InkNotes-X.Y.Z-linux-x64.tar.gz` — portable tarball containing the Flutter bundle, desktop metadata, and `LICENSE`.

### Linux Smoke-Test Checklist

- [ ] Verify both files against `SHA256SUMS.txt` (`sha256sum -c SHA256SUMS.txt`).
- [ ] **AppImage:** Run `chmod +x InkNotes-X.Y.Z-linux-x64.AppImage && ./InkNotes-X.Y.Z-linux-x64.AppImage` (or pass `--appimage-extract-and-run` on systems without FUSE2), and verify clean launch, icon/window title, ink writing, and PDF import/export.
- [ ] **Portable tarball (`.tar.gz`):** Extract `tar -xzf InkNotes-X.Y.Z-linux-x64.tar.gz` into a clean directory, verify `LICENSE` is included, launch `./ink_notes`, and confirm database creation, ink persistence, and PDF export.

---

## 7. macOS Releases (`.dmg`)

The `build-macos` job in [`.github/workflows/release.yml`](../.github/workflows/release.yml) builds `InkNotes.app` on `macos-latest` and packages it into `InkNotes-X.Y.Z-macos.dmg` alongside the MPL-2.0 `LICENSE` and `NOTICE`.

### macOS Smoke-Test Checklist

- [ ] Verify `InkNotes-X.Y.Z-macos.dmg` against `SHA256SUMS.txt` (`shasum -a 256 -c SHA256SUMS.txt`).
- [ ] Mount the `.dmg`, confirm `InkNotes.app` and `LICENSE` are present, drag `InkNotes.app` to `/Applications`, and verify clean launch, ink writing, and PDF import/export.

### Gatekeeper Unsigned Notice & Future Notarization

Because InkNotes is a community-maintained MPL-2.0 project without a commercial Apple Developer ID certificate yet, `InkNotes-X.Y.Z-macos.dmg` is distributed **unsigned / unnotarized**. On first launch, macOS Gatekeeper may display *"InkNotes cannot be opened because the developer cannot be verified"* or *"cannot be opened because it is from an unidentified developer"*.

Users can verify the download against `SHA256SUMS.txt` and then open the app via:
- **Right-click (or Control-click) `InkNotes.app` → Open → Open**, or
- **System Settings → Privacy & Security → Open Anyway**, or
- Clearing the quarantine attribute in Terminal after installing to `/Applications`:
  ```bash
  xattr -dr com.apple.quarantine /Applications/InkNotes.app
  ```

> **Future notarization path:** Once Apple Developer ID Application signing and App Store Connect API credentials are provisioned as GitHub Actions secrets, `build-macos` can be extended with `codesign --deep --options runtime` and `xcrun notarytool submit --wait` + `xcrun stapler staple` without changing the `.dmg` layout.

---

## 8. F-Droid Submission

InkNotes maintains a clean-room, 100% FOSS (`MPL-2.0`) F-Droid metadata recipe at [`packaging/fdroid/io.github.paoloojs.inknotes.yml`](../packaging/fdroid/io.github.paoloojs.inknotes.yml).

### Key Properties of the F-Droid Build

- **100% FOSS & Offline-First:** Zero telemetry, zero proprietary SDKs, and **no Google Drive OAuth secrets** (`INKNOTES_GDRIVE_CLIENT_ID` / `INKNOTES_GDRIVE_CLIENT_SECRET`) baked into the APK. Users can still use Syncthing, WebDAV, portable `.inkpack` archives, or supply their own OAuth credentials locally.
- **Reproducible Flutter Toolchain:** Uses F-Droid `srclibs` (`flutter@3.50.1`), disables Flutter analytics (`flutter config --no-analytics`), runs `flutter pub get` and `flutter gen-l10n` in `prebuild`, and builds the `arm64-v8a` release APK with R8 enabled.
- **F-Droid Signing Handoff:** The `build:` command sets `ORG_GRADLE_PROJECT_allowDebugSigning=true` so `flutter build apk --release --no-pub --target-platform android-arm64` produces `build/app/outputs/flutter-apk/app-release.apk`, which `fdroidserver` strips and re-signs with F-Droid's official release key.
- **Automatic Update Tracking:** Configured with `UpdateCheckMode: Tags` and `AutoUpdateMode: Version`.

### Submitting / Updating in `fdroid/fdroiddata`

1. Fork [`https://gitlab.com/fdroid/fdroiddata`](https://gitlab.com/fdroid/fdroiddata) and copy [`packaging/fdroid/io.github.paoloojs.inknotes.yml`](../packaging/fdroid/io.github.paoloojs.inknotes.yml) to `metadata/io.github.paoloojs.inknotes.yml`.
2. Validate the recipe locally with `fdroidserver`:
   ```bash
   fdroid lint io.github.paoloojs.inknotes
   fdroid readmeta
   fdroid build -v -l io.github.paoloojs.inknotes
   ```
3. Open a Merge Request against `fdroid/fdroiddata` referencing the tagged GitHub release (`vX.Y.Z`).

---

## 9. Post-Release Housekeeping

- [ ] Confirm `CHANGELOG.md` retains an empty `## [Unreleased]` section at the top and that its `[Unreleased]` link points to `compare/vX.Y.Z...HEAD`.
- [ ] Update milestone statuses in [`ROADMAP.md`](../ROADMAP.md) if any milestone completed in this release.
- [ ] Confirm the latest CI run on `main` (and the next nightly `windows-verify` run) is green.

### Post-Release: Winget Update

Once the GitHub Release is published and the installer URL is live, submit the updated manifest to `microsoft/winget-pkgs` using `wingetcreate`:

```powershell
wingetcreate update paoloojs.InkNotes -v <VERSION> -u <SETUP_EXE_URL> -s
```
