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
import '../../../shared/platform/atomic_file_io.dart';
import 'page_storage_recovery.dart';

export 'page_storage_recovery.dart' show PageInkLoadResult;

/// Atomic local storage for binary `.ink` stroke blobs (`Float32` + `ZLibCodec`),
/// page sidecar `.json` objects/metadata, imported image assets, and immutable
/// `source.pdf` copies.
final class PageStorageService {
  PageStorageService({required this._directories});

  static const Uuid _uuid = Uuid();
  static const String _logSource = 'PageStorageService';
  static final RegExp _safeAssetExtension = RegExp(r'^\.[a-z0-9]{1,10}$');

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

  /// Atomically replaces [targetFile] with [bytes], serialized per canonical
  /// path via [AtomicFileIo.runSynchronized] using a unique staging file,
  /// preserving a best-effort `.bak` snapshot of the previous version.
  Future<void> writeBytesAtomically(
    File targetFile,
    List<int> bytes, {
    bool createBackup = true,
  }) => AtomicFileIo.runSynchronized(
    targetFile,
    () => AtomicFileIo.writeBytesAtomicallyUnlocked(
      targetFile,
      bytes,
      createBackup: createBackup,
      logSource: _logSource,
    ),
  );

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
  }) => AtomicFileIo.runSynchronized(target, () async {
    final result = await PageStorageRecovery.recoverOrphanTempFileUnlocked(
      target,
      validator: validator,
      maxInkDecompressedBytes: maxInkDecompressedBytes,
    );
    return result.recovered;
  });

  /// Quarantines a corrupt [target] file to `<target>.corrupt.<timestamp>`
  /// and restores from `<target>.bak` when a valid non-empty backup exists.
  Future<({String? quarantinedPath, bool restoredFromBackup})>
  quarantineCorruptFile(
    File target, {
    FutureOr<bool> Function(List<int> bytes)? backupValidator,
  }) => AtomicFileIo.runSynchronized(
    target,
    () => PageStorageRecovery.quarantineCorruptFileUnlocked(
      target,
      backupValidator: backupValidator,
    ),
  );

  /// Persists the last opened page index for [notebookId] atomically.
  Future<void> saveLastOpenedPageIndex(String notebookId, int pageIndex) async {
    final safeNotebookId = AppDirectories.validateSingleSegment(
      notebookId,
      label: 'notebookId',
    );
    await _directories.notebookDir(safeNotebookId);
    final targetFile = await _directories.resolveRelativeFile(
      relativeSessionMetaPath(safeNotebookId),
    );
    final payload = jsonEncode(<String, Object?>{
      'lastOpenedPageIndex': pageIndex < 0 ? 0 : pageIndex,
    });
    await writeStringAtomically(targetFile, payload);
  }

  /// Reads the persisted `lastOpenedPageIndex` for [notebookId], defaulting to 0.
  Future<int> loadLastOpenedPageIndex(String notebookId) async {
    final safeNotebookId = AppDirectories.validateSingleSegment(
      notebookId,
      label: 'notebookId',
    );
    final file = await _directories.resolveRelativeFile(
      relativeSessionMetaPath(safeNotebookId),
    );
    await AtomicFileIo.waitForPendingLock(file);
    if ((await AtomicFileIo.listOrphanTempFiles(file)).isNotEmpty) {
      await recoverOrphanTempFile(file);
    }
    if (!await file.exists()) return 0;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, Object?>) {
        final rawIdx = decoded['lastOpenedPageIndex'];
        if (rawIdx is num && rawIdx.isFinite) {
          final idx = rawIdx.toInt();
          if (idx >= 0) return idx;
        }
      }
    } catch (e, st) {
      // Corrupt or unreadable session metadata safely falls back to page 0.
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'PageStorageService.loadLastOpenedPageIndex($safeNotebookId)',
      );
    }
    return 0;
  }

  /// Encodes [strokes] into `INK1` binary format, transfers the flat byte
  /// buffer in O(1) via [TransferableTypedData] for ZLib compression on a
  /// background isolate, and writes atomically (unique `.tmp` + `.bak` +
  /// rename) to disk.
  Future<String> savePageStrokes({
    required String notebookId,
    required String pageId,
    required List<Stroke> strokes,
  }) async {
    final safeNotebookId = AppDirectories.validateSingleSegment(
      notebookId,
      label: 'notebookId',
    );
    final safePageId = AppDirectories.validateSingleSegment(
      pageId,
      label: 'pageId',
    );
    // Encode strokes into a flat `INK1` byte buffer synchronously before any
    // `await` so concurrent edits on the main isolate never race with
    // background ZLib compression, and transfer via `TransferableTypedData`
    // in O(1) instead of copying a large Stroke/StrokePoint object graph
    // across the isolate boundary.
    final rawBytes = InkBinaryCodec.encode(strokes);
    final rawTransferable = TransferableTypedData.fromList(<Uint8List>[
      rawBytes,
    ]);
    await _directories.notebookPagesDir(safeNotebookId);
    final relPath = relativeInkPath(safeNotebookId, safePageId);
    final targetFile = await _directories.resolveRelativeFile(relPath);

    final compressed = await PageStorageRecovery.compressInkZlib(
      rawTransferable,
    );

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
    await AtomicFileIo.waitForPendingLock(file);

    // Fast path for clean concurrent reads: only escalate to the exclusive
    // per-path mutex when orphan `.tmp` files, missing-primary `.bak` recovery,
    // or corrupt-file quarantine is actually needed.
    final hasTemps = (await AtomicFileIo.listOrphanTempFiles(file)).isNotEmpty;
    if (!hasTemps) {
      if (!await file.exists()) {
        final bak = backupFileFor(file);
        if (!await bak.exists() || await bak.length() == 0) {
          return const PageInkLoadResult(strokes: <Stroke>[]);
        }
      } else {
        try {
          final compressed = await file.readAsBytes();
          if (compressed.isNotEmpty) {
            final strokes = await PageStorageRecovery.decodeStrokesZlib(
              compressed,
              maxBytes: maxDecompressedBytes,
            );
            return PageInkLoadResult(strokes: strokes);
          }
        } on InkPayloadTooLargeException catch (e) {
          LocalLogService.instance.log(
            'PageStorageService.loadPageStrokesWithRecovery($relPath) '
            'exceeded maxDecompressedBytes (${e.maxBytes}): leaving file '
            'untouched on disk.',
            level: LogLevel.warn,
            source: _logSource,
          );
          return PageInkLoadResult(
            strokes: const <Stroke>[],
            payloadTooLarge: true,
            maxAllowedBytes: e.maxBytes,
          );
        } on UnsupportedFormatVersionException catch (e) {
          LocalLogService.instance.log(
            'PageStorageService.loadPageStrokesWithRecovery($relPath) '
            'uses newer format v${e.foundVersion} (max supported '
            'v${e.maxSupportedVersion}): leaving file untouched on disk.',
            level: LogLevel.warn,
            source: _logSource,
          );
          return PageInkLoadResult(
            strokes: const <Stroke>[],
            unsupportedFormatVersion: true,
            unsupportedVersionFound: e.foundVersion,
            maxSupportedVersion: e.maxSupportedVersion,
          );
        } on Object catch (e) {
          if (e is! FormatException &&
              e is! FileSystemException &&
              e is! RangeError) {
            rethrow;
          }
          // Fall through to exclusive recovery/quarantine path.
        }
      }
    }

    return AtomicFileIo.runSynchronized(file, () async {
      final tempRecovery =
          await PageStorageRecovery.recoverOrphanTempFileUnlocked(
            file,
            maxInkDecompressedBytes: maxDecompressedBytes,
          );
      final recoveredFromTemp = tempRecovery.recovered;
      if (!await file.exists()) {
        final bak = backupFileFor(file);
        if (await bak.exists() && await bak.length() > 0) {
          try {
            final bakBytes = await bak.readAsBytes();
            final restored = await PageStorageRecovery.decodeStrokesZlib(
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
              source: _logSource,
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
              source: _logSource,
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
          throw const FormatException('Empty .ink file (0 bytes)');
        }
        final strokes = await PageStorageRecovery.decodeStrokesZlib(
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
          source: _logSource,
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
          source: _logSource,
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
        final q = await PageStorageRecovery.quarantineCorruptFileUnlocked(
          file,
          backupValidator: (b) async {
            try {
              final bakBytes = b is Uint8List ? b : Uint8List.fromList(b);
              restoredFromBackupStrokes =
                  await PageStorageRecovery.decodeStrokesZlib(
                    bakBytes,
                    maxBytes: maxDecompressedBytes,
                  );
              return true;
            } catch (bakErr) {
              LocalLogService.instance.log(
                'Backup validation failed for $relPath: $bakErr',
                level: LogLevel.warn,
                source: _logSource,
              );
              return false;
            }
          },
        );
        if (q.restoredFromBackup) {
          final restored =
              restoredFromBackupStrokes ??
              await PageStorageRecovery.decodeStrokesZlib(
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
    });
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
    final safeNotebookId = AppDirectories.validateSingleSegment(
      notebookId,
      label: 'notebookId',
    );
    await _directories.notebookDir(safeNotebookId);
    final relPath = relativeSourcePdfPath(safeNotebookId);
    final targetFile = await _directories.resolveRelativeFile(relPath);
    final source = File(sourceFilePath);

    await AtomicFileIo.runSynchronized(targetFile, () async {
      final tmpFile = AtomicFileIo.createUniqueTempFile(targetFile);
      try {
        await source.copy(tmpFile.path);
        await AtomicFileIo.createBackupIfExistsUnlocked(
          targetFile,
          logSource: _logSource,
        );
        await AtomicFileIo.replaceFile(tmpFile, targetFile);
      } finally {
        await AtomicFileIo.deleteBestEffort(tmpFile, logSource: _logSource);
      }
    });
    return relPath;
  }

  /// Atomically saves a page's sidecar JSON (shapes, text boxes, images,
  /// sticky notes, rotation, bookmark).
  Future<void> savePageSidecar({
    required String notebookId,
    required String pageId,
    required PageSidecarData data,
  }) async {
    final safeNotebookId = AppDirectories.validateSingleSegment(
      notebookId,
      label: 'notebookId',
    );
    final safePageId = AppDirectories.validateSingleSegment(
      pageId,
      label: 'pageId',
    );
    await _directories.notebookPagesDir(safeNotebookId);
    final relPath = relativeSidecarPath(safeNotebookId, safePageId);
    final targetFile = await _directories.resolveRelativeFile(relPath);
    await AtomicFileIo.runSynchronized(targetFile, () async {
      if (data.isEmpty) {
        await _deleteWithCompanionsUnlocked(targetFile);
        return;
      }
      await AtomicFileIo.writeStringAtomicallyUnlocked(
        targetFile,
        data.encodeJson(),
        createBackup: true,
        logSource: _logSource,
      );
    });
  }

  static PageSidecarData _decodeStrictSidecarJson(String raw) {
    if (raw.trim().isEmpty) {
      throw const FormatException('Empty sidecar JSON file.');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Sidecar JSON root must be a JSON object.');
    }
    return PageSidecarData.decodeJson(raw);
  }

  /// Loads a page's sidecar JSON with orphan-temp recovery, corrupt-file
  /// quarantine, and automatic `.json.bak` restoration.
  Future<PageSidecarData> loadPageSidecar({
    required String notebookId,
    required String pageId,
  }) async {
    final safeNotebookId = AppDirectories.validateSingleSegment(
      notebookId,
      label: 'notebookId',
    );
    final safePageId = AppDirectories.validateSingleSegment(
      pageId,
      label: 'pageId',
    );
    final relPath = relativeSidecarPath(safeNotebookId, safePageId);
    final file = await _directories.resolveRelativeFile(relPath);
    await AtomicFileIo.waitForPendingLock(file);

    // Fast path for clean concurrent reads: only escalate to the exclusive
    // per-path mutex when orphan `.tmp` files, missing-primary `.bak` recovery,
    // or corrupt-file quarantine is actually needed.
    final hasTemps = (await AtomicFileIo.listOrphanTempFiles(file)).isNotEmpty;
    if (!hasTemps) {
      if (!await file.exists()) {
        final bak = backupFileFor(file);
        if (!await bak.exists() || await bak.length() == 0) {
          return PageSidecarData.empty;
        }
      } else {
        try {
          final raw = await file.readAsString();
          return _decodeStrictSidecarJson(raw);
        } catch (_) {
          // Intentional: fall through to exclusive quarantine/backup recovery.
        }
      }
    }

    return AtomicFileIo.runSynchronized(file, () async {
      await PageStorageRecovery.recoverOrphanTempFileUnlocked(file);
      if (!await file.exists()) {
        final bak = backupFileFor(file);
        if (await bak.exists() && await bak.length() > 0) {
          try {
            final rawBak = await bak.readAsString();
            final restored = _decodeStrictSidecarJson(rawBak);
            await bak.copy(file.path);
            return restored;
          } catch (e, st) {
            LocalLogService.instance.recordError(
              e,
              st,
              context:
                  'PageStorageService.loadPageSidecar.backup($safeNotebookId/$safePageId)',
            );
          }
        }
        return PageSidecarData.empty;
      }
      try {
        final raw = await file.readAsString();
        return _decodeStrictSidecarJson(raw);
      } catch (e, st) {
        LocalLogService.instance.recordError(
          e,
          st,
          context:
              'PageStorageService.loadPageSidecar($safeNotebookId/$safePageId)',
        );
        PageSidecarData? restoredSidecar;
        final q = await PageStorageRecovery.quarantineCorruptFileUnlocked(
          file,
          backupValidator: (bytes) {
            try {
              restoredSidecar = _decodeStrictSidecarJson(utf8.decode(bytes));
              return true;
            } catch (bakErr) {
              LocalLogService.instance.log(
                'Sidecar backup validation failed for $relPath: $bakErr',
                level: LogLevel.warn,
                source: _logSource,
              );
              return false;
            }
          },
        );
        if (q.restoredFromBackup && restoredSidecar != null) {
          return restoredSidecar!;
        }
        return PageSidecarData.empty;
      }
    });
  }

  /// Copies an external image into `<root>/notebooks/<notebookId>/assets/`
  /// so imported photos remain self-contained and offline-safe.
  Future<String> copyImageAsset({
    required String notebookId,
    required String sourceFilePath,
  }) async {
    final safeNotebookId = AppDirectories.validateSingleSegment(
      notebookId,
      label: 'notebookId',
    );
    await _directories.notebookAssetsDir(safeNotebookId);
    final ext = p.extension(sourceFilePath).toLowerCase();
    final safeExt = _safeAssetExtension.hasMatch(ext) ? ext : '.png';
    final fileName = AppDirectories.validateSingleSegment(
      '${_uuid.v4()}$safeExt',
      label: 'asset fileName',
    );
    final relPath = relativeImageAssetPath(safeNotebookId, fileName);
    final targetFile = await _directories.resolveRelativeFile(relPath);
    await File(sourceFilePath).copy(targetFile.path);
    return relPath;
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

  Future<void> _deleteWithCompanionsUnlocked(File target) async {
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
    final targetName = p.basename(target.path);
    final corruptPrefix = '$targetName.corrupt.';
    await for (final entity in parent.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name.startsWith(corruptPrefix) ||
          AtomicFileIo.isTempFileForTarget(name, targetName)) {
        try {
          await entity.delete();
        } catch (e) {
          LocalLogService.instance.log(
            'PageStorageService._deleteWithCompanions(${entity.path}) '
            'failed: $e',
            level: LogLevel.warn,
            source: _logSource,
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
    await AtomicFileIo.runSynchronized(
      file,
      () => _deleteWithCompanionsUnlocked(file),
    );
    if (relPath.endsWith('.ink')) {
      final sidecarRel = '${relPath.substring(0, relPath.length - 4)}.json';
      final sidecar = await _directories.resolveRelativeFile(sidecarRel);
      await AtomicFileIo.runSynchronized(
        sidecar,
        () => _deleteWithCompanionsUnlocked(sidecar),
      );
    }
  }

  /// Permanently removes a notebook directory (`source.pdf` + `pages/*.ink`).
  Future<void> deleteNotebookFiles(String notebookId) async {
    final normalizedId = AppDirectories.validateSingleSegment(
      notebookId,
      label: 'notebookId',
    );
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
