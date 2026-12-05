import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../../../shared/platform/app_directories.dart';
import '../../editor/domain/page_objects.dart';

/// Atomic local storage for binary `.ink` stroke blobs (`Float32` + `ZLibCodec`),
/// page sidecar `.json` objects/metadata, imported image assets, and immutable
/// `source.pdf` copies.
final class PageStorageService {
  PageStorageService({required this._directories});

  static const Uuid _uuid = Uuid();

  final AppDirectories _directories;
  final ZLibCodec _zlib = ZLibCodec(level: 6);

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

  /// Persists the last opened page index for [notebookId] atomically.
  Future<void> saveLastOpenedPageIndex(String notebookId, int pageIndex) async {
    final nbDir = await _directories.notebookDir(notebookId);
    final targetFile = File(p.join(nbDir.path, 'session.json'));
    final tmpFile = File('${targetFile.path}.tmp');
    final payload = jsonEncode(<String, Object?>{
      'lastOpenedPageIndex': pageIndex < 0 ? 0 : pageIndex,
    });
    await tmpFile.writeAsString(payload, flush: true);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await tmpFile.rename(targetFile.path);
  }

  /// Reads the persisted `lastOpenedPageIndex` for [notebookId], defaulting to 0.
  Future<int> loadLastOpenedPageIndex(String notebookId) async {
    final file = await _directories.resolveRelativeFile(
      relativeSessionMetaPath(notebookId),
    );
    if (!await file.exists()) return 0;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, Object?>) {
        final idx = (decoded['lastOpenedPageIndex'] as num?)?.toInt();
        if (idx != null && idx >= 0) return idx;
      }
    } catch (e, st) {
      // Corrupt or unreadable session metadata safely falls back to page 0.
      if (kDebugMode) {
        debugPrint(
          'PageStorageService.loadLastOpenedPageIndex($notebookId) failed: $e\n$st',
        );
      }
    }
    return 0;
  }

  /// Encodes [strokes] into `INK1` v3 binary format, compresses with `ZLibCodec`,
  /// and writes atomically (`.tmp` + rename) to disk.
  Future<String> savePageStrokes({
    required String notebookId,
    required String pageId,
    required List<Stroke> strokes,
  }) async {
    final pagesDir = await _directories.notebookPagesDir(notebookId);
    final relPath = relativeInkPath(notebookId, pageId);
    final targetFile = File(p.join(pagesDir.path, '$pageId.ink'));
    final tmpFile = File('${targetFile.path}.tmp');

    final raw = InkBinaryCodec.encode(strokes);
    final compressed = Uint8List.fromList(_zlib.encode(raw));

    await tmpFile.writeAsBytes(compressed, flush: true);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await tmpFile.rename(targetFile.path);
    return relPath;
  }

  /// Reads and decodes a compressed `.ink` file. Returns an empty list if the
  /// file does not exist yet (e.g. a newly created blank page).
  Future<List<Stroke>> loadPageStrokes(String relPath) async {
    final file = await _directories.resolveRelativeFile(relPath);
    if (!await file.exists()) {
      return const <Stroke>[];
    }
    final compressed = await file.readAsBytes();
    if (compressed.isEmpty) {
      return const <Stroke>[];
    }
    final raw = Uint8List.fromList(_zlib.decode(compressed));
    return InkBinaryCodec.decode(raw);
  }

  /// Copies an external PDF file into `<root>/notebooks/<notebookId>/source.pdf`
  /// so the notebook stays completely self-contained and offline-safe.
  Future<String> copySourcePdf({
    required String notebookId,
    required String sourceFilePath,
  }) async {
    final nbDir = await _directories.notebookDir(notebookId);
    final targetFile = File(p.join(nbDir.path, 'source.pdf'));
    final tmpFile = File('${targetFile.path}.tmp');
    final source = File(sourceFilePath);

    await source.copy(tmpFile.path);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await tmpFile.rename(targetFile.path);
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
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      return;
    }
    final tmpFile = File('${targetFile.path}.tmp');
    await tmpFile.writeAsString(data.encodeJson(), flush: true);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await tmpFile.rename(targetFile.path);
  }

  /// Loads a page's sidecar JSON if present; returns [PageSidecarData.empty]
  /// otherwise.
  Future<PageSidecarData> loadPageSidecar({
    required String notebookId,
    required String pageId,
  }) async {
    final relPath = relativeSidecarPath(notebookId, pageId);
    final file = await _directories.resolveRelativeFile(relPath);
    if (!await file.exists()) return PageSidecarData.empty;
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return PageSidecarData.empty;
      return PageSidecarData.decodeJson(raw);
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint(
          'PageStorageService.loadPageSidecar($notebookId/$pageId) failed: $e\n$st',
        );
      }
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
  /// persisted relative asset path first, then its optional [ImagePageObject.fallbackAbsPath].
  Future<File?> resolveImageFile(ImagePageObject img) async {
    if (img.imageRelPath.isNotEmpty) {
      final file = await resolveFile(img.imageRelPath);
      if (await file.exists()) return file;
    }
    final abs = img.fallbackAbsPath;
    if (abs != null && abs.isNotEmpty) {
      final file = File(abs);
      if (await file.exists()) return file;
    }
    return null;
  }

  /// Permanently removes a single `.ink` file (and sibling `.json` sidecar)
  /// when a page is purged from Trash.
  Future<void> deletePageFile(String relPath) async {
    final file = await _directories.resolveRelativeFile(relPath);
    if (await file.exists()) {
      await file.delete();
    }
    if (relPath.endsWith('.ink')) {
      final sidecarRel = '${relPath.substring(0, relPath.length - 4)}.json';
      final sidecar = await _directories.resolveRelativeFile(sidecarRel);
      if (await sidecar.exists()) {
        await sidecar.delete();
      }
    }
  }

  /// Permanently removes a notebook directory (`source.pdf` + `pages/*.ink`).
  Future<void> deleteNotebookFiles(String notebookId) async {
    final base = await _directories.notebooksDir();
    final dir = Directory(p.join(base.path, notebookId));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }
}
