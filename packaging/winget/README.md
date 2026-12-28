# InkNotes Winget Packaging (`paoloojs.InkNotes`)

This directory documents the automated Winget manifest workflow for submitting official InkNotes Windows releases to [`microsoft/winget-pkgs`](https://github.com/microsoft/winget-pkgs).

## Manifest Schema & Alignment

`tool/generate_winget_manifests.dart` generates the three **Winget Manifest v1.6.0** files aligned with [`packaging/windows/inknotes.iss`](../windows/inknotes.iss):

- `paoloojs.InkNotes.yaml` — version manifest (`DefaultLocale: en-US`)
- `paoloojs.InkNotes.installer.yaml` — Inno Setup `x64` installer (`Scope: user`, `UpgradeBehavior: install`, `FileExtensions: [inkpack, pdf]`, `ProductCode: {7E8B6C41-9B1F-4C6A-8D9E-3E2A1F4B5C6D}_is1`)
- `paoloojs.InkNotes.locale.en-US.yaml` — default locale metadata (`License: MPL-2.0`, repository & release notes URLs)

## Automated CI Generation

Every run of [`.github/workflows/release.yml`](../../.github/workflows/release.yml) automatically computes the real SHA-256 of `InkNotes-<version>-windows-setup.exe` inside `build-windows`, runs `tool/generate_winget_manifests.dart`, and uploads the generated YAML bundle as the `winget-manifests` workflow artifact.

## Local Generation & Validation

1. **Generate the manifests** (or download the `winget-manifests` artifact from the release workflow run):

   ```powershell
   $version = "1.0.0"
   $sha256 = (Get-FileHash -Path "dist\InkNotes-$version-windows-setup.exe" -Algorithm SHA256).Hash
   dart run tool/generate_winget_manifests.dart `
     --version $version `
     --sha256 $sha256 `
     --output-dir "dist\winget\$version"
   ```

2. **Validate with the Windows Package Manager CLI (`winget`)**:

   ```powershell
   winget validate --manifest "dist\winget\$version"
   ```

3. **Submit to `microsoft/winget-pkgs`**:

   - Publish the draft GitHub Release first so `InstallerUrl` resolves publicly.
   - Copy the three validated YAML files into your fork of `microsoft/winget-pkgs` at:
     ```text
     manifests/p/paoloojs/InkNotes/<version>/
     ```
   - Open a pull request against `microsoft/winget-pkgs` `master` (or submit via `wingetcreate submit "dist\winget\$version"`).
