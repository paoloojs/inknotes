// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/document_model/document_model.dart';
import '../../../core/ink_engine/ink_engine.dart';
import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';

/// Result of loading a page's `.ink` payload with orphan-temp recovery and
/// corrupt-file quarantine/backup restoration diagnostics.
final class PageInkLoadResult {
  const PageInkLoadResult({
    required this.strokes,
    this.recoveredFromTemp = false,
    this.quarantinedCorruptPath,
    this.restoredFromBackup = false,
    this.payloadTooLarge = false,
    this.maxAllowedBytes,
    this.unsupportedFormatVersion = false,
    this.unsupportedVersionFound,
    this.maxSupportedVersion,
  });

  final List<Stroke> strokes;
  final bool recoveredFromTemp;
  final String? quarantinedCorruptPath;
  final bool restoredFromBackup;
  final bool payloadTooLarge;
  final int? maxAllowedBytes;
  final bool unsupportedFormatVersion;
  final int? unsupportedVersionFound;
  final int? maxSupportedVersion;

  bool get wasCorrupted => quarantinedCorruptPath != null;
}

/// Atomic local storage for binary `.ink` stroke blobs (`Float32` + `ZLibCodec`),
/// page sidecar `.json` objects/metadata, imported image assets, and immutable
/// `source.pdf` copies.
final class PageStorageService {
  PageStorageService({required this._directories});

  static const Uuid _uuid = Uuid();

  final AppDirectories _directories;

  AppDirectories get directories => _directories;

  /// Computes the canonical POSIX relative path for a notebook's `manifest.json`.
  static String relativeManifestPath(String notebookId) =>
      p.posix.join('notebooks', notebookId, 'manifest.json');

  /// Returns the companion `.bak` backup file for [target].
  static File backupFileFor(File target) => File('${target.path}.bak');

  /// Returns the companion `.tmp` staging file for [target].
  static File tempFileFor(File target) => File('${target.path}.tmp');

  /// Computes the canonical POSIX relative path for a page's `.ink` file.
  static String relativeInkPath(String notebookId, String pageId) =>
      p.posix.join('notebooks', notebookId, 'pages', '$pageId.ink');

  /// Computes the canonical POSIX relative path for a page's sidecar `.json` file.
  static String relativeSidecarPath(String notebookId, String pageId) =>
      p.posix.join('notebooks', notebookId, 'pages', '$pageId.json');

  /// Computes the canonical POSIX relative path for a notebook's copied `source.pdf`.
  static String relativeSourcePdfPath(String notebookId) =>
      p.posix.join('notebooks', notebookId, 'source.pdf');

  /// Computes the canonical POSIX relative path for an imported notebook image asset.
  static String relativeImageAssetPath(String notebookId, String fileName) =>
      p.posix.join('notebooks', notebookId, 'assets', fileName);

  /// Computes the canonical POSIX relative path for a notebook's lightweight
  /// session metadata (such as `lastOpenedPageIndex`).
  static String relativeSessionMetaPath(String notebookId) =>
      p.posix.join('notebooks', notebookId, 'session.json');

  /// Atomically replaces [targetFile] with [bytes], writing and flushing to a
  /// `.tmp` staging file first, preserving a best-effort `.bak` snapshot of the
  /// previous version, and replacing via direct rename before falling back.
  Future<void> writeBytesAtomically(
    File targetFile,
    List<int> bytes, {
    bool createBackup = true,
  }) async {
    final tmpFile = tempFileFor(targetFile);
    await tmpFile.writeAsBytes(bytes, flush: true);
    if (createBackup) {
      await _createBackupIfExists(targetFile);
    }
    await _replaceFile(tmpFile, targetFile);
  }

  /// Atomically replaces [targetFile] with UTF-8 encoded [content].
  Future<void> writeStringAtomically(
    File targetFile,
    String content, {
    bool createBackup = true,
  }) => writeBytesAtomically(
    targetFile,
    utf8.encode(content),
    createBackup: createBackup,
  );

  Future<void> _createBackupIfExists(File targetFile) async {
    if (!await targetFile.exists()) return;
    final bakFile = backupFileFor(targetFile);
    final bakTmp = File('${bakFile.path}.tmp');
    try {
      await targetFile.copy(bakTmp.path);
      await _replaceFile(bakTmp, bakFile);
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'PageStorageService._createBackupIfExists(${targetFile.path})',
      );
      try {
        if (await bakTmp.exists()) {
          await bakTmp.delete();
        }
      } catch (cleanupErr) {
        LocalLogService.instance.log(
          'Failed to clean up page backup temp file: $cleanupErr',
          level: LogLevel.warn,
          source: 'PageStorageService',
        );
      }
    }
  }

  Future<void> _replaceFile(File tmpFile, File targetFile) async {
    try {
      await tmpFile.rename(targetFile.path);
    } on FileSystemException {
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      try {
        await tmpFile.rename(targetFile.path);
      } on FileSystemException {
        await tmpFile.copy(targetFile.path);
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      }
    }
  }

  /// Recovers a valid orphan `.tmp` file if [target] is missing (e.g. after an
  /// interrupted write), validating its contents before promotion.
  ///
  /// For `.ink` targets, bytes are validated strictly with
  /// [InkBinaryCodec.decodeZlib]. For `.json` targets, bytes are validated as
  /// UTF-8 JSON objects/arrays. Empty, truncated, or otherwise corrupt `.tmp`
  /// files are quarantined to `<target>.corrupt.<timestamp>` while preserving
  /// any existing [target] and `.bak` files untouched.
  ///
  /// Returns `true` if a valid `.tmp` file was promoted to [target].
  Future<bool> recoverOrphanTempFile(
    File target, {
    bool Function(Uint8List bytes)? validator,
    int maxInkDecompressedBytes = InkBinaryCodec.maxDecompressedBytes,
  }) async {
    final result = await _recoverOrphanTempFileDetailed(
      target,
      validator: validator,
      maxInkDecompressedBytes: maxInkDecompressedBytes,
    );
    return result.recovered;
  }

  Future<({bool recovered, String? quarantinedPath})>
  _recoverOrphanTempFileDetailed(
    File target, {
    bool Function(Uint8List bytes)? validator,
    int maxInkDecompressedBytes = InkBinaryCodec.maxDecompressedBytes,
  }) async {
    final tmp = tempFileFor(target);
    if (!await tmp.exists()) {
      return (recovered: false, quarantinedPath: null);
    }

    final validation = await _validateTempFile(
      tmp,
      target: target,
      validator: validator,
      maxInkDecompressedBytes: maxInkDecompressedBytes,
    );

    if (validation == _TempValidationResult.payloadTooLarge ||
        validation == _TempValidationResult.unsupportedFormatVersion) {
      // Never quarantine or promote oversized or newer-format payloads; leave untouched.
      return (recovered: false, quarantinedPath: null);
    }

    if (validation == _TempValidationResult.invalid) {
      final quarantinedPath = await _moveToQuarantine(tmp, target: target);
      LocalLogService.instance.log(
        'PageStorageService.recoverOrphanTempFile(${target.path}) '
        'quarantined corrupt temp file to $quarantinedPath',
        level: LogLevel.warn,
        source: 'PageStorageService',
      );
      return (recovered: false, quarantinedPath: quarantinedPath);
    }

    // Valid .tmp file: promote only when the primary target is missing so an
    // existing primary file is never silently overwritten.
    if (await target.exists()) {
      return (recovered: false, quarantinedPath: null);
    }

    await _replaceFile(tmp, target);
    return (recovered: true, quarantinedPath: null);
  }

  Future<_TempValidationResult> _validateTempFile(
    File tmp, {
    required File target,
    bool Function(Uint8List bytes)? validator,
    int maxInkDecompressedBytes = InkBinaryCodec.maxDecompressedBytes,
  }) async {
    final Uint8List bytes;
    try {
      bytes = await tmp.readAsBytes();
    } on FileSystemException {
      return _TempValidationResult.invalid;
    }

    if (bytes.isEmpty) {
      return _TempValidationResult.invalid;
    }

    if (validator != null) {
      try {
        return validator(bytes)
            ? _TempValidationResult.valid
            : _TempValidationResult.invalid;
      } on InkPayloadTooLargeException {
        return _TempValidationResult.payloadTooLarge;
      } on UnsupportedFormatVersionException {
        return _TempValidationResult.unsupportedFormatVersion;
      } on FormatException {
        return _TempValidationResult.invalid;
      } on RangeError {
        return _TempValidationResult.invalid;
      }
    }

    final ext = p.extension(target.path).toLowerCase();
    if (ext == '.ink') {
      try {
        await _runValidateInkZlib(bytes, maxBytes: maxInkDecompressedBytes);
        return _TempValidationResult.valid;
      } on InkPayloadTooLargeException {
        return _TempValidationResult.payloadTooLarge;
      } on UnsupportedFormatVersionException {
        return _TempValidationResult.unsupportedFormatVersion;
      } on FormatException {
        return _TempValidationResult.invalid;
      } on RangeError {
        return _TempValidationResult.invalid;
      }
    }

    if (ext == '.json') {
      try {
        final raw = utf8.decode(bytes);
        if (raw.trim().isEmpty) {
          return _TempValidationResult.invalid;
        }
        final decoded = jsonDecode(raw);
        if (decoded is Map || decoded is List) {
          return _TempValidationResult.valid;
        }
        return _TempValidationResult.invalid;
      } on FormatException {
        return _TempValidationResult.invalid;
      }
    }

    return _TempValidationResult.valid;
  }

  Future<String> _moveToQuarantine(File source, {required File target}) async {
    final ts = DateTime.now().millisecondsSinceEpoch;
    var candidate = '${target.path}.corrupt.$ts';
    var suffix = 1;
    while (await File(candidate).exists()) {
      candidate = '${target.path}.corrupt.$ts.$suffix';
      suffix++;
    }
    await source.rename(candidate);
    return candidate;
  }

  /// Quarantines a corrupt [target] file to `<target>.corrupt.<timestamp>`
  /// and restores from `<target>.bak` when a valid non-empty backup exists.
  Future<({String? quarantinedPath, bool restoredFromBackup})>
  quarantineCorruptFile(
    File target, {
    FutureOr<bool> Function(List<int> bytes)? backupValidator,
  }) async {
    String? qPath;
    if (await target.exists()) {
      qPath = await _moveToQuarantine(target, target: target);
    }

    final bak = backupFileFor(target);
    if (await bak.exists() && await bak.length() > 0) {
      try {
        final bakBytes = await bak.readAsBytes();
        if (backupValidator == null || await backupValidator(bakBytes)) {
          await bak.copy(target.path);
          return (quarantinedPath: qPath, restoredFromBackup: true);
        }
      } catch (e, st) {
        LocalLogService.instance.recordError(
          e,
          st,
          context: 'PageStorageService.quarantineCorruptFile(${target.path})',
        );
      }
    }

    return (quarantinedPath: qPath, restoredFromBackup: false);
  }

  /// Persists the last opened page index for [notebookId] atomically.
  Future<void> saveLastOpenedPageIndex(String notebookId, int pageIndex) async {
    final nbDir = await _directories.notebookDir(notebookId);
    final targetFile = File(p.join(nbDir.path, 'session.json'));
    final payload = jsonEncode(<String, Object?>{
      'lastOpenedPageIndex': pageIndex < 0 ? 0 : pageIndex,
    });
    await writeStringAtomically(targetFile, payload);
  }

  /// Reads the persisted `lastOpenedPageIndex` for [notebookId], defaulting to 0.
  Future<int> loadLastOpenedPageIndex(String notebookId) async {
    final file = await _directories.resolveRelativeFile(
      relativeSessionMetaPath(notebookId),
    );
    await recoverOrphanTempFile(file);
    if (!await file.exists()) return 0;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, Object?>) {
        final idx = (decoded['lastOpenedPageIndex'] as num?)?.toInt();
        if (idx != null && idx >= 0) return idx;
      }
    } catch (e, st) {
      // Corrupt or unreadable session metadata safely falls back to page 0.
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'PageStorageService.loadLastOpenedPageIndex($notebookId)',
      );
    }
    return 0;
  }

  /// Encodes [strokes] into `INK1` v3 binary format, transfers the flat byte
  /// buffer in O(1) via [TransferableTypedData] for ZLib compression on a
  /// background isolate, and writes atomically (`.tmp` + `.bak` + rename)
  /// to disk.
  Future<String> savePageStrokes({
    required String notebookId,
    required String pageId,
    required List<Stroke> strokes,
  }) async {
    // Encode strokes into a flat `INK1` v3 byte buffer synchronously before
    // any `await` so concurrent edits on the main isolate never race with
    // background ZLib compression, and transfer via `TransferableTypedData`
    // in O(1) instead of copying a large Stroke/StrokePoint object graph
    // across the isolate boundary.
    final rawBytes = InkBinaryCodec.encode(strokes);
    final rawTransferable = TransferableTypedData.fromList(<Uint8List>[
      rawBytes,
    ]);
    final pagesDir = await _directories.notebookPagesDir(notebookId);
    final relPath = relativeInkPath(notebookId, pageId);
    final targetFile = File(p.join(pagesDir.path, '$pageId.ink'));

    final compressed = await _runCompressInkZlib(rawTransferable);

    await writeBytesAtomically(targetFile, compressed);
    return relPath;
  }

  /// Reads and decodes a compressed `.ink` file with orphan-temp recovery,
  /// bounded ZLib decompression, and corrupt-file quarantine/backup fallback.
  ///
  /// When a file exceeds [maxDecompressedBytes], it throws no quarantine or
  /// `.bak` overwrite; instead the file is left untouched on disk and
  /// [PageInkLoadResult.payloadTooLarge] is set to `true`.
  Future<PageInkLoadResult> loadPageStrokesWithRecovery(
    String relPath, {
    int maxDecompressedBytes = InkBinaryCodec.maxDecompressedBytes,
  }) async {
    final file = await _directories.resolveRelativeFile(relPath);
    final tempRecovery = await _recoverOrphanTempFileDetailed(
      file,
      maxInkDecompressedBytes: maxDecompressedBytes,
    );
    final recoveredFromTemp = tempRecovery.recovered;
    if (!await file.exists()) {
      final bak = backupFileFor(file);
      if (await bak.exists() && await bak.length() > 0) {
        try {
          final bakBytes = await bak.readAsBytes();
          final restored = await _runDecodeStrokesZlib(
            bakBytes,
            maxBytes: maxDecompressedBytes,
          );
          await bak.copy(file.path);
          return PageInkLoadResult(
            strokes: restored,
            recoveredFromTemp: false,
            quarantinedCorruptPath: tempRecovery.quarantinedPath,
            restoredFromBackup: true,
          );
        } on InkPayloadTooLargeException catch (e) {
          LocalLogService.instance.log(
            'PageStorageService.loadPageStrokesWithRecovery($relPath) '
            'backup exceeded maxDecompressedBytes (${e.maxBytes}): leaving '
            'backup untouched on disk.',
            level: LogLevel.warn,
            source: 'PageStorageService',
          );
          return PageInkLoadResult(
            strokes: const <Stroke>[],
            recoveredFromTemp: false,
            quarantinedCorruptPath: tempRecovery.quarantinedPath,
            payloadTooLarge: true,
            maxAllowedBytes: e.maxBytes,
          );
        } on UnsupportedFormatVersionException catch (e) {
          LocalLogService.instance.log(
            'PageStorageService.loadPageStrokesWithRecovery($relPath) '
            'backup uses newer format v${e.foundVersion} (max supported '
            'v${e.maxSupportedVersion}): leaving backup untouched on disk.',
            level: LogLevel.warn,
            source: 'PageStorageService',
          );
          return PageInkLoadResult(
            strokes: const <Stroke>[],
            recoveredFromTemp: false,
            quarantinedCorruptPath: tempRecovery.quarantinedPath,
            unsupportedFormatVersion: true,
            unsupportedVersionFound: e.foundVersion,
            maxSupportedVersion: e.maxSupportedVersion,
          );
        } catch (e, st) {
          LocalLogService.instance.recordError(
            e,
            st,
            context:
                'PageStorageService.loadPageStrokesWithRecovery.backup($relPath)',
          );
        }
      }
      return PageInkLoadResult(
        strokes: const <Stroke>[],
        recoveredFromTemp: false,
        quarantinedCorruptPath: tempRecovery.quarantinedPath,
        restoredFromBackup: false,
      );
    }
    try {
      final compressed = await file.readAsBytes();
      if (compressed.isEmpty) {
        return PageInkLoadResult(
          strokes: const <Stroke>[],
          recoveredFromTemp: recoveredFromTemp,
        );
      }
      final strokes = await _runDecodeStrokesZlib(
        compressed,
        maxBytes: maxDecompressedBytes,
      );
      return PageInkLoadResult(
        strokes: strokes,
        recoveredFromTemp: recoveredFromTemp,
      );
    } on InkPayloadTooLargeException catch (e) {
      LocalLogService.instance.log(
        'PageStorageService.loadPageStrokesWithRecovery($relPath) '
        'exceeded maxDecompressedBytes (${e.maxBytes}): leaving file '
        'untouched on disk.',
        level: LogLevel.warn,
        source: 'PageStorageService',
      );
      return PageInkLoadResult(
        strokes: const <Stroke>[],
        recoveredFromTemp: recoveredFromTemp,
        payloadTooLarge: true,
        maxAllowedBytes: e.maxBytes,
      );
    } on UnsupportedFormatVersionException catch (e) {
      LocalLogService.instance.log(
        'PageStorageService.loadPageStrokesWithRecovery($relPath) '
        'uses newer format v${e.foundVersion} (max supported '
        'v${e.maxSupportedVersion}): leaving file untouched on disk.',
        level: LogLevel.warn,
        source: 'PageStorageService',
      );
      return PageInkLoadResult(
        strokes: const <Stroke>[],
        recoveredFromTemp: recoveredFromTemp,
        unsupportedFormatVersion: true,
        unsupportedVersionFound: e.foundVersion,
        maxSupportedVersion: e.maxSupportedVersion,
      );
    } on Object catch (e, st) {
      if (e is! FormatException &&
          e is! FileSystemException &&
          e is! RangeError) {
        rethrow;
      }
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'PageStorageService.loadPageStrokesWithRecovery($relPath)',
      );
      List<Stroke>? restoredFromBackupStrokes;
      final q = await quarantineCorruptFile(
        file,
        backupValidator: (b) async {
          try {
            final bakBytes = b is Uint8List ? b : Uint8List.fromList(b);
            restoredFromBackupStrokes = await _runDecodeStrokesZlib(
              bakBytes,
              maxBytes: maxDecompressedBytes,
            );
            return true;
          } catch (bakErr) {
            LocalLogService.instance.log(
              'Backup validation failed for $relPath: $bakErr',
              level: LogLevel.warn,
              source: 'PageStorageService',
            );
            return false;
          }
        },
      );
      if (q.restoredFromBackup) {
        final restored =
            restoredFromBackupStrokes ??
            await _runDecodeStrokesZlib(
              await file.readAsBytes(),
              maxBytes: maxDecompressedBytes,
            );
        return PageInkLoadResult(
          strokes: restored,
          recoveredFromTemp: recoveredFromTemp,
          quarantinedCorruptPath: q.quarantinedPath,
          restoredFromBackup: true,
        );
      }
      return PageInkLoadResult(
        strokes: const <Stroke>[],
        recoveredFromTemp: recoveredFromTemp,
        quarantinedCorruptPath: q.quarantinedPath,
        restoredFromBackup: false,
      );
    }
  }

  /// Reads and decodes a compressed `.ink` file. Returns an empty list if the
  /// file does not exist yet (e.g. a newly created blank page).
  Future<List<Stroke>> loadPageStrokes(String relPath) async =>
      (await loadPageStrokesWithRecovery(relPath)).strokes;

  /// Copies an external PDF file into `<root>/notebooks/<notebookId>/source.pdf`
  /// so the notebook stays completely self-contained and offline-safe.
  Future<String> copySourcePdf({
    required String notebookId,
    required String sourceFilePath,
  }) async {
    final nbDir = await _directories.notebookDir(notebookId);
    final targetFile = File(p.join(nbDir.path, 'source.pdf'));
    final tmpFile = tempFileFor(targetFile);
    final source = File(sourceFilePath);

    await source.copy(tmpFile.path);
    await _createBackupIfExists(targetFile);
    await _replaceFile(tmpFile, targetFile);
    return relativeSourcePdfPath(notebookId);
  }

  /// Atomically saves a page's sidecar JSON (shapes, text boxes, images,
  /// sticky notes, rotation, bookmark).
  Future<void> savePageSidecar({
    required String notebookId,
    required String pageId,
    required PageSidecarData data,
  }) async {
    final pagesDir = await _directories.notebookPagesDir(notebookId);
    final targetFile = File(p.join(pagesDir.path, '$pageId.json'));
    if (data.isEmpty) {
      await _deleteWithCompanions(targetFile);
      return;
    }
    await writeStringAtomically(targetFile, data.encodeJson());
  }

  /// Loads a page's sidecar JSON if present; returns [PageSidecarData.empty]
  /// otherwise.
  Future<PageSidecarData> loadPageSidecar({
    required String notebookId,
    required String pageId,
  }) async {
    final relPath = relativeSidecarPath(notebookId, pageId);
    final file = await _directories.resolveRelativeFile(relPath);
    await recoverOrphanTempFile(file);
    if (!await file.exists()) return PageSidecarData.empty;
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return PageSidecarData.empty;
      return PageSidecarData.decodeJson(raw);
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'PageStorageService.loadPageSidecar($notebookId/$pageId)',
      );
      return PageSidecarData.empty;
    }
  }

  /// Copies an external image into `<root>/notebooks/<notebookId>/assets/`
  /// so imported photos remain self-contained and offline-safe.
  Future<String> copyImageAsset({
    required String notebookId,
    required String sourceFilePath,
  }) async {
    final assetsDir = await _directories.notebookAssetsDir(notebookId);
    final ext = p.extension(sourceFilePath).toLowerCase();
    final safeExt = ext.isEmpty ? '.png' : ext;
    final fileName = '${_uuid.v4()}$safeExt';
    final targetFile = File(p.join(assetsDir.path, fileName));
    await File(sourceFilePath).copy(targetFile.path);
    return relativeImageAssetPath(notebookId, fileName);
  }

  /// Resolves a stored relative path into an absolute [File].
  Future<File> resolveFile(String relPath) =>
      _directories.resolveRelativeFile(relPath);

  /// Resolves an [ImagePageObject] to an existing local [File] by checking its
  /// persisted relative asset path first, then its optional
  /// [ImagePageObject.fallbackAbsPath] only if inside the storage root or
  /// explicitly opted in via [allowExternalFallback].
  Future<File?> resolveImageFile(
    ImagePageObject img, {
    bool allowExternalFallback = false,
  }) async {
    if (img.imageRelPath.isNotEmpty) {
      try {
        final file = await resolveFile(img.imageRelPath);
        if (await file.exists()) return file;
      } on FormatException catch (e) {
        LocalLogService.instance.log(
          'PageStorageService.resolveImageFile rejected invalid '
          'imageRelPath "${img.imageRelPath}": $e',
          level: LogLevel.warn,
          source: 'PageStorageService',
        );
        return null;
      }
    }
    final abs = img.fallbackAbsPath;
    if (abs != null && abs.isNotEmpty && !abs.contains('\u0000')) {
      final rootPath = (await _directories.rootDir()).path;
      final allowed =
          allowExternalFallback ||
          p.isWithin(p.canonicalize(rootPath), p.canonicalize(abs));
      if (!allowed) {
        return null;
      }
      final file = File(abs);
      if (await file.exists()) return file;
    }
    return null;
  }

  Future<void> _deleteWithCompanions(File target) async {
    for (final candidate in <File>[
      target,
      backupFileFor(target),
      tempFileFor(target),
    ]) {
      if (await candidate.exists()) {
        await candidate.delete();
      }
    }
    final parent = target.parent;
    if (!await parent.exists()) return;
    final corruptPrefix = '${p.basename(target.path)}.corrupt.';
    await for (final entity in parent.list(followLinks: false)) {
      if (entity is File && p.basename(entity.path).startsWith(corruptPrefix)) {
        try {
          await entity.delete();
        } catch (e) {
          LocalLogService.instance.log(
            'PageStorageService._deleteWithCompanions(${entity.path}) '
            'failed: $e',
            level: LogLevel.warn,
            source: 'PageStorageService',
          );
        }
      }
    }
  }

  /// Permanently removes a single `.ink` file (and sibling `.json` sidecar,
  /// plus any `.bak`, `.tmp`, and `.corrupt.*` companions) when a page is
  /// purged from Trash.
  Future<void> deletePageFile(String relPath) async {
    final file = await _directories.resolveRelativeFile(relPath);
    await _deleteWithCompanions(file);
    if (relPath.endsWith('.ink')) {
      final sidecarRel = '${relPath.substring(0, relPath.length - 4)}.json';
      final sidecar = await _directories.resolveRelativeFile(sidecarRel);
      await _deleteWithCompanions(sidecar);
    }
  }

  /// Permanently removes a notebook directory (`source.pdf` + `pages/*.ink`).
  Future<void> deleteNotebookFiles(String notebookId) async {
    final normalizedId = AppDirectories.normalizeRelativePath(notebookId);
    if (normalizedId.isEmpty ||
        normalizedId.contains('/') ||
        notebookId.contains('/') ||
        notebookId.contains(r'\')) {
      throw FormatException('Invalid notebookId: "$notebookId"');
    }
    final base = await _directories.notebooksDir();
    final candidatePath = p.join(base.path, normalizedId);
    if (!p.isWithin(p.canonicalize(base.path), p.canonicalize(candidatePath))) {
      throw FormatException(
        'Resolved notebook directory escapes notebooks root: "$notebookId"',
      );
    }
    final dir = Directory(candidatePath);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }
}

enum _TempValidationResult {
  valid,
  invalid,
  payloadTooLarge,
  unsupportedFormatVersion,
}

const int _inkZlibLevel = 6;

/// Pure-Dart isolate entrypoint: compresses a pre-encoded `INK1` v3 binary
/// buffer transferred via [TransferableTypedData] with ZLib level 6.
Uint8List _compressInkZlibIsolate(TransferableTypedData rawTransferable) {
  final raw = rawTransferable.materialize().asUint8List();
  final encoded = ZLibCodec(level: _inkZlibLevel).encode(raw);
  return encoded is Uint8List ? encoded : Uint8List.fromList(encoded);
}

/// Pure-Dart isolate entrypoint: decompresses with the bounded safety cap and
/// decodes `INK1` strokes.
List<Stroke> _decodeStrokesZlibIsolate(
  ({Uint8List compressed, int maxBytes}) args,
) {
  return InkBinaryCodec.decodeZlib(args.compressed, maxBytes: args.maxBytes);
}

/// Pure-Dart isolate entrypoint: validates a compressed `INK1` payload without
/// transferring decoded [Stroke] objects back across the isolate boundary.
void _validateInkZlibIsolate(({Uint8List compressed, int maxBytes}) args) {
  InkBinaryCodec.decodeZlib(args.compressed, maxBytes: args.maxBytes);
}

Future<Uint8List> _runCompressInkZlib(TransferableTypedData rawTransferable) {
  return Isolate.run(() => _compressInkZlibIsolate(rawTransferable));
}

Future<List<Stroke>> _runDecodeStrokesZlib(
  Uint8List compressed, {
  int maxBytes = InkBinaryCodec.maxDecompressedBytes,
}) {
  final args = (compressed: compressed, maxBytes: maxBytes);
  return Isolate.run(() => _decodeStrokesZlibIsolate(args));
}

Future<void> _runValidateInkZlib(
  Uint8List compressed, {
  int maxBytes = InkBinaryCodec.maxDecompressedBytes,
}) {
  final args = (compressed: compressed, maxBytes: maxBytes);
  return Isolate.run(() => _validateInkZlibIsolate(args));
}
