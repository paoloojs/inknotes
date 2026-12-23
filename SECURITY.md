# Security Policy

## Supported Versions

Security fixes are applied to the latest minor release series on `main`:

| Version | Supported |
| :--- | :--- |
| `0.9.x` | Yes |
| `< 0.9.0` | No |

---

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues, pull requests, or discussions.**

Instead, please report them privately using **GitHub Private Vulnerability Reporting** (Security Advisories):

1. Navigate to [**Report a vulnerability**](https://github.com/paoloojs/inknotes/security/advisories/new) on the `paoloojs/inknotes` repository (or open the **Security** tab at <https://github.com/paoloojs/inknotes/security>). If you cannot use GitHub Security Advisories, contact the repository maintainer (`paoloojs`) via the email listed on their GitHub profile.
2. Provide as much detail as possible to help reproduce and assess the issue:
   - Affected InkNotes version (e.g., `0.9.9+23`) and platform (Windows, Linux, macOS, Android).
   - Clear reproduction steps or a minimal proof-of-concept file (such as a malformed `.ink`, `.json`, or `.pdf` artifact).
   - Potential impact and any suggested remediation if known.

### What to Expect

- **Acknowledgment:** We aim to acknowledge receipt of your report within **7 days** (typically within 48–72 hours).
- **Triage & Fix:** Once validated, we will investigate the root cause, develop a fix with regression tests, and coordinate a patched release on `main`.
- **Coordinated Disclosure:** We ask that you keep vulnerability details confidential until a patched release is published (or an agreed disclosure window elapses). Reporters who wish to be credited will be acknowledged in the release notes and advisory.

---

## Code Signing Policy

Free code signing provided by [SignPath.io](https://signpath.io/), certificate by [SignPath Foundation](https://signpath.org/). *(Onboarding and integration for official Windows releases are currently in progress.)*

### Roles & Responsibilities

- **Committers / Reviewers:** [`paoloojs`](https://github.com/paoloojs) (repository maintainer).
- **Approvers:** [`paoloojs`](https://github.com/paoloojs) — mandatory manual approval is required for every release signing request.

### Build & Signing Process

- Official release binaries (Windows Installer `.exe`, Portable Archive `.zip`, and Android `arm64-v8a` `.apk`) are compiled **exclusively from public commits on the `main` branch** through the transparent, reproducible **GitHub Actions** workflow ([`.github/workflows/release.yml`](.github/workflows/release.yml)) — never from local developer machines.
- Every official release is published together with a self-verified `SHA256SUMS.txt` checksum manifest so users can independently verify binary integrity before execution.

### Privacy & Opt-In Network Policy

**InkNotes** is designed from the ground up as a **100% offline-first** application (see also [PRIVACY.md](PRIVACY.md)):

- **Zero telemetry or analytics:** InkNotes contains no analytics SDKs, crash-reporting beacons, ads, or user tracking mechanisms.
- **Zero background network traffic:** InkNotes never initiates automatic or background network requests on startup or during note editing. All notebooks, `.ink` stroke files, `.json` sidecars, imported PDFs, and `library.sqlite` remain strictly on the user's local device by default.
- **Local diagnostic logs (`LocalLogService`):** Bounded rotating logs under `<rootDir>/logs/` (`inknotes.log` and `inknotes.log.1`, max 2 × 1 MiB) stay strictly local, never record sync passwords/tokens/client secrets (all `SecureCredentialStore` and `GoogleDriveOAuthClient` warnings are sanitized), and automatically redact user-identifying filesystem paths (`<redacted>`) on read/export.
- **Android `INTERNET` permission scope:** `android.permission.INTERNET` is declared in `AndroidManifest.xml` solely to support three strictly opt-in, user-triggered actions:
  1. **Manual Update Checker** (*Settings → Check for updates*): a single anonymous HTTPS `GET` to `https://api.github.com/repos/paoloojs/inknotes/releases/latest`.
  2. **Manual WebDAV Sync** (`WebDavSyncProvider` + `WebDavTlsContext`): connects only to a user-configured HTTPS WebDAV server when *Test Connection* or *Sync Now* is explicitly tapped; passwords are persisted exclusively in `SecureCredentialStore` (OS keystore / DPAPI / Keychain / SecretService, with automatic session-only in-memory fallback) and never in `sync_preferences.json` or logs. For self-hosted servers (Nextcloud, Synology NAS, LAN), users may optionally import a public root CA certificate (`.pem`/`.crt`, capped at `256 KiB`, strictly rejecting any `PRIVATE KEY` blocks), which is stored locally under `<rootDir>/certs/webdav_custom_ca.pem` and loaded exclusively into an isolated per-client `SecurityContext(withTrustedRoots: true)` — TLS certificate-chain and hostname verification are never disabled globally.
  3. **Optional Google Drive Sync** (`GoogleDriveOAuthClient` + `GoogleDriveSyncProvider`): uses standard OAuth 2.0 PKCE with loopback redirect (`127.0.0.1`) limited strictly to `drive.appdata` or `drive.file`. OAuth access/refresh tokens and any user-provided custom client secret are stored exclusively in `SecureCredentialStore` (OS keystore with automatic session-only in-memory fallback, never serialized to plaintext JSON, automatically cleared on Drive scope switch, with one-time `SyncCredentialMigration` scrubbing legacy plaintext entries). Build-time `--dart-define=INKNOTES_GDRIVE_CLIENT_SECRET` values in official desktop binaries follow Google's OAuth 2.0 "installed application" model (where Google explicitly treats the client secret as non-confidential and security relies on PKCE + loopback redirect + user consent), while users can always configure their own custom client secret stored in `SecureCredentialStore`.

---

## Security Scope

Because InkNotes operates locally without a remote backend, security reports are especially valuable in the following areas:

- **`.ink` Binary Codec & `.inkpack` Parsing (`INK1` v1–v4 ZLib format):** Out-of-bounds reads, integer overflows, unhandled exceptions, zip-slip path traversal, or decompression bombs (`128 MB` cap on `.ink`, `256 MB` cap on `.inkpack`) when decoding untrusted or corrupted archives.
- **Sync Providers & OAuth Handling:** Credential leakage, SSRF/unvalidated redirects, or improper handling of remote manifests/tombstones in `ManifestSyncEngine`, `WebDavSyncProvider`, or `GoogleDriveSyncProvider`.
- **Sidecar & Configuration Parsing:** Malformed `PageSidecarData` (`.json`) or `preferences.json` payloads causing crashes or unsafe state handling.
- **PDF Import & Vector PDF Export:** Vulnerabilities triggered when loading, rendering, or extracting text/outlines from untrusted PDF documents via `pdfrx` (PDFium), or when exporting notebooks via the `pdf` package.
- **Local SQLite Storage (`Drift`):** Database corruption vectors, unsafe query construction, or exposure across rotating local backups and Trash recovery.
- **Filesystem & Path Handling:** Path traversal or arbitrary file read/write when resolving relative asset/page paths across platforms (including POSIX `/` vs. Windows `\` normalization in `AppDirectories.resolveRelativeFile`) and atomic file persistence.
- **Release Distribution Integrity:** Build, signing, or packaging integrity issues affecting official Windows installers (`.exe`), portable archives (`.zip`), Android `arm64-v8a` APKs (`.apk`), and `SHA256SUMS.txt` checksums published on GitHub Releases.

### Out of Scope

- **Windows SmartScreen Warnings (Pre-Signing):** Until SignPath Foundation code signing is active on official releases, Windows SmartScreen prompts on first launch are expected behavior (see [README.md](README.md#download)). Always verify downloaded binaries against the published `SHA256SUMS.txt`.
- **Upstream Runtime / OS Vulnerabilities:** Vulnerabilities residing solely in the host operating system, Flutter engine, or upstream PDFium library should also be reported upstream; however, if InkNotes needs a dependency upgrade or mitigation, feel free to notify us privately.
