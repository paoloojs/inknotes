# Security Policy

## Privacy & Offline-First Architecture

**InkNotes** is designed from the ground up as a **100% offline-first** application:

- **Zero telemetry or analytics:** InkNotes contains no analytics SDKs, crash-reporting beacons, or tracking mechanisms.
- **Zero cloud network transmission:** InkNotes does not require an account and makes no background network requests; all notebooks, `.ink` files, `.json` sidecars, imported PDFs, and SQLite databases are stored strictly on your local device.

---

## Supported Versions

Security fixes are applied to the latest minor release series on `main`:

| Version | Supported |
| :--- | :--- |
| `0.3.x` | Yes |
| `< 0.3.0` | No |

---

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues, pull requests, or discussions.**

Instead, please report them privately using **GitHub Private Vulnerability Reporting** (Security Advisories):

1. Navigate to [**Report a vulnerability**](https://github.com/paoloojs/inknotes/security/advisories/new) on the `paoloojs/inknotes` repository (or open the **Security** tab at <https://github.com/paoloojs/inknotes/security>).
2. Provide as much detail as possible to help reproduce and assess the issue:
   - Affected InkNotes version (e.g., `0.3.0+4`) and platform (Windows, Linux, macOS, Android).
   - Clear reproduction steps or a minimal proof-of-concept file (such as a malformed `.ink`, `.json`, or `.pdf` artifact).
   - Potential impact and any suggested remediation if known.

### What to Expect

- **Acknowledgment:** We aim to acknowledge receipt of your report within **7 days**.
- **Triage & Fix:** Once validated, we will investigate the root cause, develop a fix with regression tests, and coordinate a release on `main`.
- **Coordinated Disclosure:** We ask that you keep vulnerability details confidential until a patched release is published (or an agreed disclosure window elapses). Reporters who wish to be credited will be acknowledged in the release notes and advisory.

---

## Security Scope

Because InkNotes operates locally without a remote backend, security reports are especially valuable in the following areas:

- **`.ink` Binary Codec Parsing (`INK1` v1/v2/v3 ZLib format):** Out-of-bounds reads, integer overflows, unhandled exceptions, or excessive memory/CPU amplification (e.g., decompression bombs) when decoding untrusted or corrupted `.ink` files.
- **Sidecar & Configuration Parsing:** Malformed `PageSidecarData` (`.json`) or `preferences.json` payloads causing crashes or unsafe state handling.
- **PDF Import & Vector PDF Export:** Vulnerabilities triggered when loading, rendering, or extracting text/outlines from untrusted PDF documents via `pdfrx` (PDFium), or when exporting notebooks via the `pdf` package.
- **Local SQLite Storage (`Drift`):** Database corruption vectors, unsafe query construction, or exposure across rotating local backups and Trash recovery.
- **Filesystem & Path Handling:** Path traversal or arbitrary file read/write when resolving relative asset/page paths across platforms (including POSIX `/` vs. Windows `\` normalization in `AppDirectories.resolveRelativeFile`) and atomic file persistence.
- **Release Distribution Integrity:** Build or packaging integrity issues affecting official Windows installers (`.exe`), portable archives (`.zip`), and `SHA256SUMS.txt` checksums published on GitHub Releases.

### Out of Scope

- **Windows SmartScreen Warnings:** Open-source Windows releases are currently unsigned, so SmartScreen prompts on first launch are expected behavior (see [README.md](README.md#download)). Always verify downloaded binaries against the published `SHA256SUMS.txt`.
- **Upstream Runtime / OS Vulnerabilities:** Vulnerabilities residing solely in the host operating system, Flutter engine, or upstream PDFium library should also be reported upstream; however, if InkNotes needs a dependency upgrade or mitigation, feel free to notify us privately.
