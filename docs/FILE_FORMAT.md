# InkNotes File Format & Local Storage Specification

InkNotes stores all notebooks, strokes, page objects, preferences, and backups locally in open, documented formats with zero proprietary cloud wrappers. This specification reflects the exact on-disk layout implemented by `InkBinaryCodec`, `PageSidecarData`, `PageStorageService`, `EditorPreferencesStore`, `LocalDatabase`, `DatabaseBackupService`, and `AppDirectories`.

---

## 1. Storage Root & Directory Layout

By default, InkNotes stores data under `<ApplicationSupportDir>/ink_notes/` (resolved via `path_provider`'s `getApplicationSupportDirectory()` in `lib/shared/platform/app_directories.dart`):

```text
<ApplicationSupportDir>/ink_notes/
├── library.sqlite                             # Drift SQLite database (strictly local, never synced)
├── preferences.json                           # Editor tool & UI preferences (version 1)
├── settings.json                              # App theme mode (dark / light / system)
├── sync_preferences.json                      # Opt-in sync provider config (no secrets; stored in SecureCredentialStore)
├── sync_state.json                            # Last-synced base manifests for 3-way merge (local)
├── sync_tombstones.json                       # Local persistent notebook deletion tombstones (local)
├── sync_elements_state.json                   # Last-synced Elements 3-way baseline (local)
├── sync_elements_tombstones.json              # Local persistent Elements deletion tombstones (local)
├── elements/                                  # Reusable vector Elements library (synced via elements/manifest.json)
│   ├── index.json                             # Atomic local catalog index (+ index.json.bak)
│   ├── <elementId>.ink                        # Optional INK1 binary strokes payload
│   └── <elementId>.objects.json               # Optional PageObject JSON payload
├── logs/
│   ├── inknotes.log                           # Active local diagnostic log (max 1 MiB, paths redacted on export)
│   └── inknotes.log.1                         # Previous rotated diagnostic log (max 1 MiB)
├── backups/
│   └── library_backup_<utcEpochMs>.sqlite     # Rotating online SQLite backups (max 5)
├── certs/
│   └── webdav_custom_ca.pem                   # Optional validated user-imported WebDAV root CA (public PEM, max 256 KiB)
└── notebooks/
    └── <notebookId>/                          # UUID v4
        ├── manifest.json                      # Atomic per-notebook sync manifest (SHA-256 hashes)
        ├── source.pdf                         # Optional local copy of imported PDF
        ├── session.json                       # Last opened page index
        ├── assets/
        │   └── <assetUuid>.<ext>              # Local copies of imported images
        └── pages/
            ├── <pageId>.ink                   # ZLib-compressed INK1 binary strokes
            └── <pageId>.json                  # Optional PageSidecarData JSON
```

### Cross-Platform Path Policy

- **Canonical POSIX separators:** All relative paths persisted in SQLite (`ink_file_rel_path`, `source_pdf_rel_path`) and sidecar JSON (`imageRelPath`) are written with POSIX `/` separators via `path.posix.join` (for example, `notebooks/<notebookId>/pages/<pageId>.ink`).
- **Legacy Windows read compatibility:** `AppDirectories.normalizeRelativePath` splits incoming paths on `[/\\]+` and re-joins with `/` before resolving against the host OS path separator, so legacy Windows `\` records open cleanly on Linux, macOS, and Android.

### Atomic Write Strategy & Recovery Companion Files

To prevent truncated files on crash or power loss, persistent writes in `PageStorageService` follow an atomic temp-file swap with rolling backups:

1. Write and flush (`flush: true`) the complete payload to `<target>.tmp`.
2. Preserve the previous known-good `<target>` as a rolling `<target>.bak` copy (when enabled).
3. Replace `<target>` via direct atomic `rename` (with safe delete+rename / copy fallback on Windows when overwriting an existing file).

#### Companion Recovery & Quarantine Files

| Suffix | Lifecycle & Purpose |
| :--- | :--- |
| `<file>.tmp` | Staging file written before atomic swap. If `<target>` is missing on read and a non-empty `<target>.tmp` exists, `PageStorageService.recoverOrphanTempFile` automatically promotes it to `<target>`. |
| `<file>.bak` | Rolling snapshot of the last known-good version of `<target>`. Used to automatically restore a corrupt `.ink` file when the backup validates cleanly through `InkBinaryCodec.decodeZlib`. |
| `<file>.corrupt.<timestamp>` | Quarantine copy created only when a `.ink` payload fails structural/codec decoding (`FormatException` / `RangeError`). Oversized files exceeding `128 MB` throw `InkPayloadTooLargeException` and newer-format files (`version > currentVersion`) throw `UnsupportedFormatVersionException`; both are **never** quarantined or overwritten from `.bak` (and editor autosave write-protects the page). |

Permanent page purge (`PageStorageService.deletePageFile`) removes `.ink`, `.json`, and all companion `.bak`, `.tmp`, and `.corrupt.*` files for that page.

### Android Application ID & Storage Isolation

Starting from **M17.5**, the canonical Android package / `applicationId` is **`io.github.paoloojs.inknotes`** (with `android:allowBackup="false"` and `android:hasFragileUserData="true"` in `AndroidManifest.xml`), ensuring local SQLite and notebook directories are never silently backed up or overwritten in an inconsistent state by OS cloud backup.

---

## 2. Open `INK1` Binary Stroke Format (`.ink`)

Implemented in `lib/core/ink_engine/serialization/ink_binary_codec.dart` and wrapped with ZLib compression by `lib/features/library/data/page_storage_service.dart`.

### 2.1 Compression & Byte Order

- **On-disk wrapper:** Standard RFC 1950 ZLib stream (`ZLibCodec(level: 6)`).
- **Empty / missing files:** A missing or 0-byte `.ink` file decodes to an empty stroke list (`[]`).
- **Endianness:** All multi-byte integers (`uint16`, `uint32`, `int32`, `int64`) and IEEE-754 floating-point values (`float32`) inside the uncompressed `INK1` payload are **little-endian**.

### 2.2 Payload Header (10 bytes)

| Offset | Size | Type | Field | Description |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 4 | `uint8[4]` | `magic` | ASCII `"INK1"` (`0x49 0x4E 0x4B 0x31`) |
| `4` | 2 | `uint16` | `version` | Schema version: `1`, `2`, `3`, or `4` (`currentVersion = 4`) |
| `6` | 4 | `uint32` | `strokeCount` | Number of stroke records that follow |

### 2.3 Stroke Record (repeated `strokeCount` times)

Each stroke record consists of a variable-length UTF-8 ID, fixed-size style/metadata fields (30 bytes in v1, 31 bytes in v2, 35 bytes in v3/v4), a packed array of `ptCount` points, and (in v4+) an optional compact timestamp section.

| Order | Size | Type | Field | Version | Description |
| :---: | :---: | :--- | :--- | :---: | :--- |
| 1 | 2 | `uint16` | `idLen` | v1+ | Byte length of UTF-8 `id` |
| 2 | `idLen` | `uint8[]` | `id` | v1+ | UTF-8 stroke ID (UUID v4) |
| 3 | 1 | `uint8` | `toolType` | v1+ | `InkToolType` enum ordinal (see table below) |
| 4 | 4 | `uint32` | `colorArgb` | v1+ | 32-bit ARGB color (`0xAARRGGBB`) |
| 5 | 4 | `float32` | `baseWidth` | v1+ | Base stroke width in logical page points |
| 6 | 4 | `float32` | `opacity` | v1+ | Stroke opacity (`0.0..1.0`) |
| 7 | 4 | `float32` | `smoothing` | v1+ | Curve smoothing intensity (`0.0..1.0`) |
| 8 | 4 | `float32` | `streamline` | v1+ | Input stabilization (`0.0..1.0`) |
| 9 | 4 | `float32` | `pressureSensitivity` | **v3+** | Pressure/velocity width sensitivity (`0.0..1.0`; defaults to `0.70` when reading v1/v2) |
| 10 | 1 | `uint8` | `flags` | v1+ | Bitfield (see table below) |
| 11 | 1 | `uint8` | `lineType` | **v2+** | `StrokeLineType` ordinal (`0 = solid`, `1 = dashed`, `2 = dotted`; defaults to `solid` in v1) |
| 12 | 4 | `int32` | `zIndex` | v1+ | Signed rendering order index |
| 13 | 4 | `uint32` | `ptCount` | v1+ | Number of `StrokePoint` entries that follow |
| 14 | `20 * ptCount` | `Point[]` | `points` | v1+ | Packed point records (20 bytes each) |
| 15 | variable (`0` if unset) | `bytes` | `timestamps` | **v4+** | Optional compact `timestampMicros` block present only when `_flagHasTimestamps` (bit 3) is set and `ptCount > 0` |

#### `toolType` Enum Ordinals (Append-Only)

| Value | Enum Member | Notes |
| :---: | :--- | :--- |
| `0` | `ballpoint` | Uniform, crisp width |
| `1` | `fountainPen` | Pressure + velocity variation with tapered tips |
| `2` | `brushPen` | Wide dynamic calligraphic range |
| `3` | `highlighter` | Constant-width translucent marker |
| `4` | `pencil` | Semi-transparent graphite nib (added in v3) |

Unknown out-of-range ordinals are clamped to `[0, InkToolType.values.length - 1]` on decode. New tool types must always be appended at the end of `InkToolType`.

#### `flags` Bitfield (`uint8`)

| Bit | Mask | Name | Version | Meaning when set |
| :---: | :---: | :--- | :---: | :--- |
| 0 | `0x01` | `simulatePressure` | v1+ | Derive pressure from velocity when hardware pressure is absent |
| 1 | `0x02` | `colorFollowsTheme` | v2+ | Render adaptive dark ink on light paper and light ink on dark paper (`false` in v1) |
| 2 | `0x04` | `isUniformShape` | v3+ | Hold-to-Shape constant-width primitive with round caps/joins and no tapering (`false` in v1/v2) |
| 3 | `0x08` | `hasTimestamps` (`_flagHasTimestamps`) | **v4+** | Stroke carries the optional trailing per-point `timestampMicros` section (`false` in v1–v3, or when all points have `timestampMicros == 0` / `ptCount == 0`) |
| 4–5 | `0x30` | `highlighterTip` (`(flags >>> 4) & 0x03`) | **v4+** | Additive 2-bit nib profile for `InkToolType.highlighter` strokes only: `0` = `round` (default), `1` = `chisel` (22°), `2` = `rectangle`, `3` = reserved (decodes as `round`). Written as `0` for all non-highlighter strokes and `round` highlighters so byte layout and `v0.9.9` compatibility stay 100% intact (older v4 readers mask bits 0–3 and gracefully render as `round`). |
| 6–7 | `0xC0` | *reserved* | — | Written as `0` |

### 2.4 Point Record (`20` bytes per point)

Points are stored as raw little-endian `float32` 5-tuples without delta encoding (relying on ZLib for stream compression):

| Relative Offset | Size | Type | Field | Description |
| :---: | :---: | :--- | :--- | :--- |
| `+0` | 4 | `float32` | `x` | X coordinate in logical page units (PDF points; default A4 = `595.0 × 842.0`) |
| `+4` | 4 | `float32` | `y` | Y coordinate in logical page units |
| `+8` | 4 | `float32` | `pressure` | Normalized pressure (`0.0..1.0`) |
| `+12` | 4 | `float32` | `tiltX` | Stylus tilt component (`PointerEvent.tilt`) |
| `+16` | 4 | `float32` | `tiltY` | Stylus orientation/tilt component (`PointerEvent.orientation`) |

#### Optional `v4` Timestamp Section (`_flagHasTimestamps = 1 << 3`)

When `version >= 4`, `_flagHasTimestamps` (`0x08`) is set in `flags`, and `ptCount > 0`, a compact per-point `timestampMicros` block immediately follows the `20 * ptCount` point float payload:

1. **`baseTimestamp` (`int64`, 8 bytes LE):** `points[0].timestampMicros`.
2. **`deltas` (`ptCount - 1` entries, ZigZag + unsigned LEB128 varint):** For each point `i` in `1..ptCount-1`, `delta = points[i].timestampMicros - points[i - 1].timestampMicros` is ZigZag-encoded (`(delta << 1) ^ (delta >> 63)`) and serialized as an unsigned LEB128 64-bit varint (1–10 bytes; at bit shift 63, continuation bit `0x80` must be clear and byte value `<= 1`).

When all points in a stroke have `timestampMicros == 0` (or `ptCount == 0`), `_flagHasTimestamps` is cleared and the timestamp section is omitted with **0 bytes overhead**. Legacy v1–v3 files decode with `timestampMicros = 0`.

### 2.5 Decoder Hardening & Backwards-Compatibility Rules

- **Strict validation:** `InkBinaryCodec.decode` validates minimum header size (`>= 10` bytes), exact `"INK1"` magic bytes, supported version (`1..currentVersion`), upper bounds on `strokeCount` and `ptCount` against remaining payload bytes (including the `ptCount * 21 + 7` minimum byte bound when `hasTimestamps` is set), finite/bounded `float32` values, well-formed LEB128 timestamp varints, and per-field byte availability. Malformed, truncated, or `version == 0` payloads throw `FormatException`. Future schema versions (`version > currentVersion`) throw a dedicated `UnsupportedFormatVersionException` (intentionally distinct from `FormatException`) so storage, integrity checks, editor hydration/autosave, and sync never quarantine or overwrite newer-app files. `InkBinaryCodec.decompressZlibBounded` enforces a `128 MB` (`maxDecompressedBytes`) safety limit and throws `InkPayloadTooLargeException` when exceeded.
- **Additive evolution & checked-in fixtures:** `InkBinaryCodec` always decodes v1, v2, v3, and v4 losslessly, guarded in CI by real binary fixtures under `test/fixtures/ink1/ink1_v{1,2,3,4}.ink`. Future schema additions must increment `currentVersion`, guard new fields behind `version >= N` checks with sensible defaults for older files, and preserve all legacy readers intact.

---

## 3. Page Sidecar JSON (`<pageId>.json`)

Implemented by `PageSidecarData` and the `PageObject` sealed hierarchy in `lib/features/editor/domain/page_objects.dart`. Sidecars store non-stroke page metadata and interactive objects without altering SQLite or `.ink` compatibility.

When a page has no objects, `rotationQuarterTurns == 0`, `isBookmarked == false`, no `outlineTitle`, and no conflict metadata (`PageSidecarData.isEmpty`), `PageStorageService.savePageSidecar` removes any existing `<pageId>.json` file instead of keeping an empty sidecar on disk.

### Top-Level Schema

```json
{
  "version": 1,
  "rotationQuarterTurns": 0,
  "isBookmarked": false,
  "outlineTitle": "Chapter 1: Kinematics",
  "isConflictCopy": false,
  "conflictSourcePageIndex": 0,
  "objects": [ ]
}
```

| Field | Type | Default / Presence | Description |
| :--- | :--- | :--- | :--- |
| `version` | `int` | `1` | Sidecar schema version |
| `rotationQuarterTurns` | `int` | `0` | Clockwise 90° increments (`0`, `1`, `2`, `3`) |
| `isBookmarked` | `bool` | `false` | Whether the page appears in the Bookmarks tab |
| `outlineTitle` | `string` | Omitted if empty | Optional user-defined manual Outline / TOC heading (clean, never prefixed with localized conflict markers) |
| `isConflictCopy` | `bool` | Omitted when `false` | Structured marker indicating a non-destructive 3-way sync conflict copy (rendered with localized badges/labels in the UI; legacy sidecars with `[Conflict] ...` prefixes remain readable) |
| `conflictSourcePageIndex` | `int` | Omitted when `null` | Optional 0-based page index of the conflicting source page when `isConflictCopy` is `true` |
| `objects` | `object[]` | `[]` | Ordered list of serialized `PageObject` records |

### `PageObject` Subtypes

Every entry in `objects` shares common geometry and state keys: `type` (`"shape" | "text" | "image" | "sticky"`), `id` (UUID), `x`, `y`, `width`, `height` (in logical page points), `zIndex` (`int`), and optional `isLocked` (written only when `true`) and `rotationRadians` (clockwise radians around `bounds.center`, written only when `!= 0.0`).

| `type` | Additional Fields | Notes |
| :--- | :--- | :--- |
| **`shape`** | `shapeKind` (`string`), `strokeColorArgb` (`int`), `strokeWidth` (`double`), `fillColorArgb` (`int?`), `colorFollowsTheme` (`bool`), optional `lineStyle` (`"solid" \| "dashed" \| "dotted"`, omitted when `solid`) | `shapeKind` supports 12 2D shapes (`line`, `arrow`, `parabola`, `square`, `roundedRect`, `circle`, `triangle`, `rightTriangle`, `diamond`, `pentagon`, `hexagon`, `cartesianAxes`) and 9 3D STEM solids (`cuboid`, `squarePyramid`, `triangularPrism`, `sphere`, `cone`, `cylinder`, `hollowCylinder`, `paraboloid`, `frustum`). Reader also accepts legacy `fillColorValue`. |
| **`text`** | `text` (`string`), `fontSize` (`double`, default `16.0`), `isBold` (`bool`), `isItalic` (`bool`), `align` (`"left" \| "center" \| "right"`), `colorArgb` (`int`), `colorFollowsTheme` (`bool`, default `true`), plus strictly additive optional rich-text fields: `isUnderline` (`bool`, omitted when `false`), `isStrikethrough` (`bool`, omitted when `false`), `highlightColorValue` (`int?`, ARGB highlight color), `backgroundColorValue` (`int?`, ARGB box fill), `borderColorValue` (`int?`, ARGB box border), `fontFamily` (`"sans" \| "serif" \| "mono"`, omitted when `"sans"`), and `spans` (`TextStyleSpan[]`, omitted when empty; each span carries `start`, `end`, and optional overrides `isBold`, `isItalic`, `isUnderline`, `isStrikethrough`, `colorValue`, `highlightColorValue`, `fontSize`, `fontFamily`) | Keyboard rich-text box rendered above committed ink. Plain `text` stays intact for zero-hydration search and legacy readers ignore unknown keys. |
| **`image`** | `imageRelPath` (`string`, POSIX path under `notebooks/<id>/assets/<uuid>.<ext>`), optional `fallbackAbsPath` (`string`) | Image raster renders beneath ink (Layer 1c); handles and borders render above ink (Layer 2.5). |
| **`sticky`** | `text` (`string`), `noteColor` (`"yellow" \| "blue" \| "pink"`), `fontSize` (`double`, default `14.0`) | Colored sticky note object. |

Unknown `type` entries are safely skipped during `PageSidecarData.decodeJson`, preserving forward compatibility.

---

## 4. Notebook Session Metadata (`session.json`)

Stored at `notebooks/<notebookId>/session.json` and managed atomically by `PageStorageService`:

```json
{
  "lastOpenedPageIndex": 0
}
```

Unreadable or corrupt files silently default to page `0`.

---

## 5. Editor Preferences (`preferences.json`) & Theme Settings (`settings.json`)

### 5.1 `preferences.json` (`EditorPreferencesStore`)

Stored at `<root>/preferences.json` (pretty-printed JSON, `version: 1`, 350 ms debounced atomic save). Missing or corrupted files silently fall back to `const EditorToolState()` defaults, and numeric values are clamped to safe ranges on load.

| Group | Keys |
| :--- | :--- |
| **Schema & Active Tool** | `version` (`1`), `activeMode`, `lastPenMode`, `lastWritingMode`, `activePenSlotIndex` (`0..2`) |
| **3 Independent Pen Slots** | `penSlots`: array of 3 objects, each containing `penMode`, `colorArgb`, `colorFollowsTheme`, `width` (`0.8..18.0`), `lineType`, `pressureSensitivity` (`0.0..1.0`), `holdToShapeEnabled`, `streamline` (`0.0..1.0`), `customColors` (up to 12 opaque ARGB ints) |
| **Active Pen & Highlighter** | `penColorArgb`, `penColorFollowsTheme`, `penLineType`, `penWidth` (`0.8..18.0`), `highlighterColorArgb`, `highlighterCustomColors` (max 12), `highlighterWidth` (`6.0..42.0`), `highlighterTip` (`round` / `chisel` / `rectangle`, optional; defaults to `round`) |
| **Ink Tuning & Gestures** | `smoothing` (`0.0..1.0`), `streamline` (`0.0..1.0`), `pressureSensitivity` (`0.0..1.0`), `simulatePressure`, `scribbleToEraseEnabled`, `scribbleEraseShapesAndHighlighters`, `holdToShapeEnabled` |
| **Eraser** | `eraserMode` (`precision` / `wholeStroke`), `eraserRadius` (`4.0..40.0`), `eraseHighlightersOnly`, `eraserAutoDeselect` |
| **Advanced Lasso** | `lassoMode` (`freehand` / `rectangular`), `lassoFullSelectionOnly`, `lassoFilterInk`, `lassoFilterShapes`, `lassoFilterText`, `lassoFilterImages`, `lassoFilterStickyNotes` |
| **Shapes, Text & Sticky Notes** | `selectedShapeKind`, `shapeColorArgb`, `shapeColorFollowsTheme`, `shapeStrokeWidth` (`1.0..14.0`), `shapeLineStyle`, `shapeFillColorArgb` (`int?`), `shapeCustomColors` (max 12), `selectedStickyColor`, `textBoxDefaults` (optional default rich-text box style object: `fontSize`, `isBold`, `isItalic`, `isUnderline`, `isStrikethrough`, `align`, `colorArgb`, `colorFollowsTheme`, `highlightColorValue`, `backgroundColorValue`, `borderColorValue`, `fontFamily`, `customColors`) |
| **Canvas, Reading & App** | `scrollDirection` (`vertical` / `horizontal`), `pageLayoutMode` (`singlePage` / `twoPageSpread`), `rejectTouchForDrawing`, `stylusSideButtonAction`, `stylusButtonBinding` (optional per-device learned stylus button object: `customButtonsMask`, `customPhysicalKeyId`, `customLogicalKeyId`, `label`; omitted when using defaults), `palmCooldownMs` (`0..1500`), `multiFingerUndoRedoEnabled`, `lockZoom`, `lockScrollAxisAtFitZoom`, `keepScreenOn`, `paperTemplate`, `pageBackground`, `pdfReadingFilter` (`original` / `night` / `sepia`), `showDiagnostics`, `language` (`system` / `en` / `it`) |

> **Transient session state:** `readOnlyMode` is intentionally **not** persisted to `preferences.json` so notebooks always open ready for editing unless toggled during the session.

### 5.2 `settings.json` (`ThemeModeNotifier`)

Stored at `<root>/settings.json` via atomic `.tmp` + rename:

```json
{
  "themeMode": "dark"
}
```

Accepted values are `"dark"` (default), `"light"`, and `"system"`.

---

## 6. Local SQLite Database (`library.sqlite`) & Rotating Backups

### 6.1 Drift Schema (`schemaVersion = 5`)

Defined in `lib/features/library/data/local_database.dart` with `PRAGMA foreign_keys = ON;` and three indexes (`idx_pages_notebook_order` on `(notebook_id, page_index)`, `idx_notebooks_folder` on `(folder_id, updated_at)`, and `idx_folders_parent` on `(parent_id)`):

| Table | Primary Key | Key Columns |
| :--- | :--- | :--- |
| **`folders`** | `id` (`TEXT`) | `parent_id` (`REFERENCES folders(id) ON DELETE SET NULL`), `name`, `color_argb`, `created_at`, `updated_at`, `deleted_at` (nullable soft-delete) |
| **`notebooks`** | `id` (`TEXT`) | `folder_id` (`REFERENCES folders(id) ON DELETE SET NULL`), `title`, `notebook_type` (`'notebook'` / `'whiteboard'`, added in v2), `cover_color_argb`, `default_template`, `default_background`, `source_pdf_rel_path`, `is_favorite`, `is_pinned` (added in v3), `is_imported_copy` (added in v5), `created_at`, `updated_at`, `deleted_at` |
| **`pages`** | `id` (`TEXT`) | `notebook_id` (`REFERENCES notebooks(id) ON DELETE CASCADE`), `page_index`, `width_pt` (default `595.0`), `height_pt` (default `842.0`), `template_type`, `background_type`, `pdf_page_number` (1-based, nullable), `ink_file_rel_path` (POSIX relative path), `created_at`, `updated_at`, `deleted_at` |

#### Migration History
- **v2:** Added `notebooks.notebook_type` (default `'notebook'`).
- **v3:** Added `notebooks.is_pinned` (default `false`).
- **v4:** Sanitized any legacy dangling references (`folders.parent_id`, `notebooks.folder_id`, orphan `pages` rows without deleting on-disk files), rebuilt `folders`, `notebooks`, and `pages` in parent-first topological order via `TableMigration` to enforce real SQLite `REFERENCES` / `ON DELETE` foreign-key constraints, added `idx_folders_parent`, and enabled post-upgrade `PRAGMA foreign_key_check` logging.
- **v5:** Added `notebooks.is_imported_copy` (default `false`) to mark `.inkpack` collision copies via structured metadata instead of appending hardcoded `(Imported)` suffixes to notebook titles.

All schema upgrades must remain strictly additive and non-destructive.

### 6.2 Automatic Rotating Backups

Managed by `DatabaseBackupService` (`lib/features/library/data/database_backup_service.dart`):

- **Location & naming:** `backups/library_backup_<utcMillisecondsSinceEpoch>.sqlite`.
- **Consistency:** Uses SQLite's online `VACUUM INTO '<tmpPath>'` (falling back to file copy if unavailable) so WAL transactions fold cleanly into a standalone snapshot without blocking the UI.
- **Validation:** Verifies the 16-byte SQLite 3 magic header (`"SQLite format 3\0"`) before atomically renaming `.tmp` into place and when listing existing snapshots.
- **Retention policy:** Runs automatically at most once every **6 hours** (`backupInterval`) and retains the **5** most recent valid snapshots (`maxBackups`).

---

## 7. Portable `.inkpack` Archives & Sync Tombstones

### 7.1 Portable `.inkpack` ZIP Format (`InkpackService`)

Implemented in `lib/features/sync/data/inkpack_service.dart`. `.inkpack` files are standard ZIP archives (registered on desktop under MIME type **`application/x-inknotes-inkpack`**, sub-class of `application/zip`, with Windows ProgID `InkNotes.InkPack` and Freedesktop Shared MIME Info glob `*.inkpack`) storing lossless snapshots of a single notebook or the entire library (excluding `library.sqlite`):

- **Contents:** Root archive manifest (`inkpack.json`, `formatVersion: 1`) listing folders, notebooks, pages, assets, and lowercase hex **SHA-256** checksums alongside `notebooks/<notebookId>/manifest.json`, `notebooks/<notebookId>/pages/<pageId>.ink`, `.json` sidecars, optional `source.pdf`, and `assets/<file>`. Full-library exports also include `elements/manifest.json` together with `elements/<elementId>.ink` and `elements/<elementId>.objects.json` whenever local reusable elements exist (omitted cleanly when empty; legacy archives without `elements/` remain 100% importable).
- **Security & transactional commit before mutation:** `InkpackService.importInkpack` validates ZIP CRCs, rejects path-traversal / zip-slip entries and `.sqlite` files, enforces a `256 MB` decompressed payload cap (`defaultMaxDecompressedBytes`), verifies every SHA-256 digest (including `elements/` payloads and `contentSha256`), and validates every `.ink` stream via `InkBinaryCodec` before committing. `InkpackImportCommitter` commits all folders, notebooks, and pages inside a single SQLite transaction with full filesystem rollback (deleting newly created directories and restoring swapped overwrite backups if any filesystem or database error occurs mid-import). On notebook ID collision, callers and UI can choose `skip`, `overwrite`, or `importAsCopy` (which preserves the original title cleanly and sets `notebooks.is_imported_copy = true` for localized UI badge rendering). Reusable elements are merged non-destructively and idempotently via `ElementsInkpackCodec` after notebook commit (new IDs are inserted, identical `contentSha256` entries are skipped with zero duplicates, strictly newer imported entries update in place, strictly newer local entries are preserved, and equal-timestamp divergent edits keep both via a deterministic `<id>_conflict_<hash8>` copy).

### 7.2 Sync Deletion Tombstones (`NotebookTombstone` / `NotebookTombstoneStore`)

Implemented in `lib/features/sync/domain/notebook_tombstone.dart` and reconciled by `ManifestSyncEngine` (`lib/features/sync/data/manifest_sync_engine.dart`).

#### Remote Tombstone File (`notebooks/<notebookId>.tombstone.json`)

Uploaded to any `SyncRemoteProvider` (Syncthing folder, WebDAV, or Google Drive) when a permanently deleted notebook is synced:

```json
{
  "schemaVersion": 1,
  "notebookId": "550e8400-e29b-41d4-a716-446655440000",
  "deletedAtUtcMs": 1796590800000,
  "deletedAt": "2026-12-06T21:00:00.000Z",
  "deviceId": "8f2b1c40-3d9a-4e21-9b0c-123456789abc"
}
```

| Field | Type | Description |
| :--- | :--- | :--- |
| `schemaVersion` | `int` | Tombstone schema version (`1`) |
| `notebookId` | `string` | Validated single-segment UUID of the permanently deleted notebook (must match the filename prefix) |
| `deletedAtUtcMs` | `int` | UTC deletion timestamp in Unix epoch milliseconds (authoritative comparison key) |
| `deletedAt` | `string` | Human-readable ISO-8601 UTC mirror of `deletedAtUtcMs` |
| `deviceId` | `string` | Locally generated random UUID v4 identifying the originating device install |

#### Local Tombstone Store (`<root>/sync_tombstones.json`)

Persisted atomically on disk alongside `sync_state.json` (never uploaded directly):

```json
{
  "schemaVersion": 1,
  "deviceId": "8f2b1c40-3d9a-4e21-9b0c-123456789abc",
  "tombstones": {
    "550e8400-e29b-41d4-a716-446655440000": {
      "schemaVersion": 1,
      "notebookId": "550e8400-e29b-41d4-a716-446655440000",
      "deletedAtUtcMs": 1796590800000,
      "deletedAt": "2026-12-06T21:00:00.000Z",
      "deviceId": "8f2b1c40-3d9a-4e21-9b0c-123456789abc"
    }
  }
}
```

- **Reconciliation rule:** If `max(manifest.updatedAt, page.updatedAt) <= tombstone.deletedAtUtcMs`, the tombstone wins (remote notebook files are deleted, tombstone is uploaded/persisted, and any older local copy is purged). If either side has a strictly newer modification (`> tombstone.deletedAtUtcMs`), the newer edit wins and clears both the local and remote tombstones.

### 7.3 Per-Notebook Sync Manifest (`notebooks/<notebookId>/manifest.json`)

Implemented in `lib/features/sync/domain/notebook_manifest.dart` and merged deterministically by `PageOrderMerger` (`lib/features/sync/domain/page_order_merger.dart`) and `ManifestSyncEngine` (`lib/features/sync/data/manifest_sync_engine.dart`).

```json
{
  "schemaVersion": 1,
  "notebookId": "550e8400-e29b-41d4-a716-446655440000",
  "title": "Linear Algebra",
  "hlc": { "physicalMs": 1796590800000, "logical": 0, "nodeId": "dev-a" },
  "revision": 3,
  "pageOrder": ["page-c", "page-a", "page-b"],
  "pageOrderHlc": { "physicalMs": 1796590750000, "logical": 0, "nodeId": "dev-a" },
  "pages": [
    { "id": "page-c", "pageIndex": 0, "...": "..." },
    { "id": "page-a", "pageIndex": 1, "...": "..." },
    { "id": "page-b", "pageIndex": 2, "...": "..." }
  ],
  "assetHashes": {}
}
```

| Field | Type | Required | Description |
| :--- | :--- | :--- | :--- |
| `schemaVersion` | `int` | Yes | Manifest schema version (`1`). Additive optional fields preserve full bidirectional compatibility with `v0.9.4`/`v0.9.5` clients. |
| `minReaderVersion` | `int` | No | Optional minimum reader capability version (`>= 1`, omitted when `null`, current client supports up to `currentReaderVersion = 1`). When present and `> currentReaderVersion`, older clients skip mutating or merging the notebook, preserve local and remote files untouched, and surface a localized warning inviting the user to update InkNotes. When omitted, compatibility falls back to `schemaVersion <= currentSchemaVersion`. |
| `pageOrder` | `string[]` | No | Optional explicit ordered list of active page IDs. When omitted by legacy `v0.9.4`/`v0.9.5` manifests, order is derived deterministically from `pages` sorted by `(pageIndex, id)`. When written, `pages[i].pageIndex` is always emitted densely (`0..N-1`) matching `pageOrder` so legacy clients observe the exact same sequence. |
| `pageOrderHlc` | `object` (`HlcTimestamp`) | No | Optional Hybrid Logical Clock (`physicalMs`, `logical`, `nodeId`) advanced **only** when the notebook's page order changes. Prevents unrelated metadata or stroke edits from overriding an intentional page reorder on concurrent or baseline-less merges, and resolves concurrent reorders commutatively. |

### 7.4 Reusable Elements Sync & Archive Manifest (`elements/manifest.json`)

Implemented in `lib/features/sync/data/elements_sync_manifest.dart`, `elements_manifest_security.dart`, `elements_inkpack_codec.dart`, `elements_sync_state_store.dart`, `elements_sync_transfer.dart`, and `elements_sync_engine.dart`. Shared verbatim between full-library `.inkpack` archives and all `SyncRemoteProvider` backends (Syncthing folder, WebDAV, and Google Drive):

```json
{
  "schemaVersion": 1,
  "updatedAt": "2026-12-27T20:00:00.000Z",
  "elements": [
    {
      "id": "550e8400-e29b-41d4-a716-446655440000",
      "title": "Wheatstone Bridge",
      "category": "Circuits",
      "tags": ["electronics", "bridge"],
      "createdAt": "2026-12-27T19:00:00.000Z",
      "updatedAt": "2026-12-27T19:30:00.000Z",
      "width": 180.0,
      "height": 120.0,
      "strokeCount": 4,
      "objectCount": 1,
      "inkPath": "elements/550e8400-e29b-41d4-a716-446655440000.ink",
      "inkSha256": "<64-char lowercase hex>",
      "objectsPath": "elements/550e8400-e29b-41d4-a716-446655440000.objects.json",
      "objectsSha256": "<64-char lowercase hex>",
      "contentSha256": "<64-char lowercase hex>"
    }
  ],
  "tombstones": {
    "deleted-element-uuid": {
      "schemaVersion": 1,
      "elementId": "deleted-element-uuid",
      "deletedAtUtcMs": 1798399200000,
      "deletedAt": "2026-12-27T19:20:00.000Z",
      "deviceId": "8f2b1c40-3d9a-4e21-9b0c-123456789abc"
    }
  }
}
```

| Field / Rule | Description |
| :--- | :--- |
| **`schemaVersion` / `minReaderVersion`** | `schemaVersion` is currently `1`; optional `minReaderVersion` (`currentReaderVersion = 1`) enables safe forward compatibility (`UnsupportedFormatVersionException` skips mutating local/remote elements and surfaces a warning). |
| **Deterministic ordering & POSIX paths** | `elements` are sorted ascending by `id` and `tombstones` by `elementId`. Payload paths MUST be canonical POSIX relative paths strictly matching `elements/<elementId>.ink` or `elements/<elementId>.objects.json`; traversal (`..`), raw backslashes (`\`), absolute/drive paths, NUL bytes, `.sqlite` names, and prefixes outside `elements/` are rejected. |
| **SHA-256 verification & `contentSha256`** | `inkSha256` and `objectsSha256` verify payload bytes before local persistence. `contentSha256` hashes canonical metadata (`title`, `category`, `tags`, normalized `width`/`height`, counts) plus `inkSha256` and `objectsSha256` so metadata-only renames/re-tags sync cleanly and identical re-imports skip without duplicates. |
| **Local 3-way state & tombstones** | Stored strictly locally in `<root>/sync_elements_state.json` and `<root>/sync_elements_tombstones.json` (never synced directly). Corrupt local state, tombstone files, or remote `elements/manifest.json` payloads are quarantined to `<file>.corrupt.<timestamp>` and logged via `LocalLogService` without ever deleting local elements. |
| **Conflicts, tombstones & legacy remotes** | Concurrent offline edits on the same element pick a deterministic winner (`updatedAt`, tie-break `contentSha256`) and preserve the losing variant under `<id>_conflict_<hash8>` so both devices converge with zero data loss. Permanent deletions propagate via tombstones while a strictly newer offline modification (`updatedAt > deletedAtUtcMs`) resurrects the element and clears the tombstone after transfer completes. Legacy remotes without `elements/manifest.json` perform a clean no-op when local elements are empty or an initial push when local elements exist. |
