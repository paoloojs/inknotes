# InkNotes Privacy Policy

*Last updated: 2026-12-23 (InkNotes v0.9.9)*

**InkNotes** is a free, open-source (MPL-2.0), **offline-first** handwritten note-taking, infinite whiteboard, and PDF annotation application. Protecting user privacy is a core architectural invariant of the project.

---

## 1. No Telemetry, No Analytics, No Accounts

- InkNotes collects **zero telemetry**, **zero usage analytics**, **zero crash reports**, and **zero advertising or tracking identifiers**.
- InkNotes operates **no developer-owned backend servers** and does not require creating an account.
- InkNotes **never** performs automatic or background network requests at startup or while editing notes.

---

## 2. Local-First Data Storage

By default, all of your data remains strictly on your local device under the application's private storage directory:

- Notebooks, `.ink` binary stroke files, `.json` page sidecars, reusable vector elements (`elements/`), imported PDFs, images, local SQLite metadata (`library.sqlite`), rotating local backups, and preferences (`preferences.json`, `sync_preferences.json`, `sync_tombstones.json`).
- **Local diagnostic logs (`LocalLogService`):** To help diagnose unexpected errors offline without any crash-reporting service, InkNotes maintains bounded local rotating log files under `<rootDir>/logs/` (`inknotes.log` and `inknotes.log.1`, up to 2 × 1 MiB). Diagnostic logs never contain sync passwords, OAuth tokens, or client secrets, and never leave your device automatically; they are only exported when you explicitly choose to export them from *Settings → Diagnostics*, with automatic redaction of user-identifying local filesystem paths (`<redacted>`) on read/export (`readLogs`, `exportLogsBytes`, `exportLogsTo`), and can be cleared at any time.
- On Android, OS cloud auto-backup is disabled (`android:allowBackup="false"`) so your local database is never silently uploaded to third-party cloud backups in an inconsistent state.
- Exported PDFs, diagnostic log exports, and portable `.inkpack` backup archives are written solely to locations you explicitly choose.

---

## 3. Strictly Opt-In Network Features

InkNotes declares network access (including `android.permission.INTERNET` on Android) **exclusively** for the following optional features, each of which runs **only when explicitly triggered by you**:

### 3.1 Optional Google Drive Sync (`drive.appdata` / `drive.file`)
- **Disabled by default.** You must explicitly select Google Drive in *Sync & Portable Backup* and click *Connect Google Drive*.
- **Minimal OAuth scopes:** InkNotes requests **only** the single scope you select:
  - `https://www.googleapis.com/auth/drive.appdata` (default — hidden app-private folder inaccessible to other apps), **or**
  - `https://www.googleapis.com/auth/drive.file` (optional — access restricted solely to files and the `InkNotes` folder created by InkNotes itself).
- InkNotes **never** requests access to your broader Google Drive files, contacts, email, or profile data.
- **Direct device-to-Google communication:** Sync traffic goes directly from your device to Google Drive REST API v3 over HTTPS (`googleapis.com`) using OAuth 2.0 with PKCE and a local loopback callback (`127.0.0.1`). No intermediary or developer server ever sees your notes or tokens.
- **OS-native credential storage (`SecureCredentialStore`):** OAuth access and refresh tokens are stored exclusively via `SecureCredentialStore` (`flutter_secure_storage`, backed by Android Keystore, Windows DPAPI / Credential Manager, macOS Data Protection Keychain, and Linux SecretService / `libsecret`), with an automatic session-only in-memory fallback (`InMemorySecureCredentialStore`) if the OS keystore is unavailable. Tokens are **never** written to `sync_preferences.json`, never logged, cleared automatically when you switch Google Drive storage scope, and revoked on a best-effort basis when you click *Disconnect*.
- **OAuth client credentials ("installed app" model & custom overrides):** Official desktop builds may include a build-time Google Desktop OAuth Client ID and `--dart-define=INKNOTES_GDRIVE_CLIENT_SECRET`, which Google's OAuth 2.0 specification for "installed" / desktop applications explicitly treats as a non-confidential client credential (authorization security relies on PKCE, the loopback redirect, and explicit user consent). You may also supply your own custom Google Cloud Desktop OAuth Client ID and optional Client Secret in *Sync & Portable Backup*: only the non-sensitive Client ID is saved in `sync_preferences.json`, while the Client Secret is stored exclusively in `SecureCredentialStore` (never in `sync_preferences.json`; any legacy plaintext entries are automatically migrated and scrubbed by `SyncCredentialMigration`). Clearing the field removes the stored secret from `SecureCredentialStore`.
- **Google API Services User Data Policy:** InkNotes' use of information received from Google APIs adheres to the [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy), including the Limited Use requirements.

### 3.2 Optional Manual WebDAV Sync
- **Disabled by default.** Connects only to the HTTPS WebDAV endpoint you configure when you tap *Test Connection* or *Sync Now*.
- Your WebDAV password is stored exclusively in `SecureCredentialStore` (OS keystore / DPAPI / Keychain / SecretService, with automatic session-only in-memory fallback) and is **never** saved to `sync_preferences.json` or written to logs.
- **Optional self-hosted CA certificate:** If you import a custom public root CA (`.pem` / `.crt`) for a self-hosted WebDAV server, InkNotes validates it locally (rejecting private keys), stores a local copy under `<rootDir>/certs/webdav_custom_ca.pem` (referenced in `sync_preferences.json` only by relative path and filename, never your original filesystem path), and trusts it solely within an isolated WebDAV `SecurityContext` while keeping full TLS verification enabled. You can remove it at any time from *Sync & Portable Backup*.

### 3.3 Manual Update Checker
- **On-demand only.** Tapping *Check for updates* in *Settings → About & Updates* performs a single anonymous HTTPS `GET` request to `https://api.github.com/repos/paoloojs/inknotes/releases/latest` to compare the latest release tag locally and, if you choose, open the GitHub Releases page in your system browser. No device info or user identifiers are sent.

---

## 4. Data Deletion & Control

Because InkNotes stores no data on any developer server, you retain 100% ownership and control:

- Delete individual notebooks or empty Trash inside InkNotes (permanent deletions propagate via sync tombstones only if you run *Sync Now*).
- Disconnect Google Drive or clear your WebDAV password at any time from *Sync & Portable Backup* (removing stored secrets from `SecureCredentialStore`), or revoke InkNotes' access directly from your [Google Account Third-Party Access settings](https://myaccount.google.com/permissions).
- Clear local diagnostic logs at any time from *Settings → Diagnostics*.
- Uninstall InkNotes (or remove its local application support directory) to erase all local data, including logs and `sync_preferences.json`.

---

## 5. Open Source Transparency & Contact

All source code is publicly auditable at <https://github.com/paoloojs/inknotes>. For privacy or security questions, see [SECURITY.md](SECURITY.md) or open an issue on GitHub.
