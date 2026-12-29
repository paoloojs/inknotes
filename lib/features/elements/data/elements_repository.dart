// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../core/document_model/document_model.dart';
import '../../../core/ink_engine/ink_engine.dart';
import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../../shared/platform/atomic_file_io.dart';
import '../domain/reusable_element.dart';
import 'elements_tombstone_store.dart';

/// Offline-first, atomic local storage repository for [ReusableElement]s under
/// `<rootDir>/elements/`.
///
/// Storage layout:
/// - `index.json` (plus `index.json.bak` backup on atomic update)
/// - `<id>.ink` (`INK1` binary strokes payload; omitted/deleted when empty)
/// - `<id>.objects.json` (`PageObject` JSON payload; omitted/deleted when empty)
final class ElementsRepository {
  ElementsRepository({
    required this._directories,
    ElementsTombstoneStore? tombstoneStore,
    this.onAfterListElementsForTesting,
  }) : _tombstoneStore =
           tombstoneStore ?? ElementsTombstoneStore(directories: _directories);

  static const int indexFormatVersion = 1;
  static const String _elementsFolderName = 'elements';
  static const String _indexFileName = 'index.json';
  static const List<int> _inkMagic = <int>[0x49, 0x4E, 0x4B, 0x31]; // "INK1"

  final AppDirectories _directories;
  final ElementsTombstoneStore _tombstoneStore;
  final Future<void> Function()? onAfterListElementsForTesting;
  Future<void>? _writeLock;

  /// Local deletion tombstone store synchronized with `deleteElement` /
  /// `saveElement`.
  ElementsTombstoneStore get tombstoneStore => _tombstoneStore;

  /// Returns `true` when [id] is a safe single-segment filename identifier
  /// free of path traversal, Windows-illegal characters, reserved device names,
  /// trailing dots/spaces, or `.sqlite` substrings.
  static bool isValidElementId(String id) =>
      ElementTombstone.isValidElementTombstoneId(id);

  /// Ensures `<rootDir>/elements/` exists and returns it.
  Future<Directory> elementsDir() async {
    final root = await _directories.rootDir();
    final dir = Directory(p.join(root.path, _elementsFolderName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Lists persisted elements sorted by `updatedAt` descending, optionally
  /// filtered by [query] and/or [category].
  Future<List<ReusableElement>> listElements({
    String query = '',
    String? category,
  }) async {
    final result = await _synchronized(() async {
      final dir = await elementsDir();
      final entries = await _readIndexEntries(dir);
      if (entries.isEmpty) return const <ReusableElement>[];

      final loaded = <ReusableElement>[];
      for (final meta in entries) {
        if (!isValidElementId(meta.id)) continue;
        final element = await _loadElementFromMetadata(dir, meta);
        if (element != null) {
          loaded.add(element);
        }
      }

      _sortElements(loaded);
      return filterElements(loaded, query: query, category: category);
    });
    await onAfterListElementsForTesting?.call();
    return result;
  }

  /// Loads a single element by [id], or `null` if not found or unreadable.
  ///
  /// Throws [FormatException] if [id] contains invalid path characters.
  Future<ReusableElement?> getElement(String id) {
    _validateElementId(id);
    return _synchronized(() async {
      final dir = await elementsDir();
      final entries = await _readIndexEntries(dir);
      for (final meta in entries) {
        if (meta.id == id) {
          return _loadElementFromMetadata(dir, meta);
        }
      }
      return null;
    });
  }

  /// Atomically persists [element] (strokes, objects, and index metadata).
  ///
  /// When [clearTombstone] is `true` (default), clears any local deletion
  /// tombstone for `element.id` after the atomic write succeeds.
  ///
  /// Throws [FormatException] if `element.id` is invalid.
  Future<ReusableElement> saveElement(
    ReusableElement element, {
    bool clearTombstone = true,
  }) {
    _validateElementId(element.id);
    return _synchronized(() async {
      final dir = await elementsDir();
      final normalized = element.copyWith(
        title: ReusableElement.normalizeTitle(element.title),
        category: ReusableElement.normalizeCategory(element.category),
        tags: ReusableElement.normalizeTags(element.tags),
        createdAt: element.createdAt.toUtc(),
        updatedAt: element.updatedAt.toUtc(),
      );

      final inkFile = _resolveElementFile(dir, normalized.id, '.ink');
      if (normalized.strokes.isNotEmpty) {
        final encodedInk = InkBinaryCodec.encode(normalized.strokes);
        await _writeBytesAtomically(inkFile, encodedInk);
      } else {
        await _deleteFileAndSidecars(inkFile);
      }

      final objectsFile = _resolveElementFile(
        dir,
        normalized.id,
        '.objects.json',
      );
      if (normalized.objects.isNotEmpty) {
        final encodedObjects = jsonEncode(normalized.objectsToJson());
        await _writeStringAtomically(objectsFile, encodedObjects);
      } else {
        await _deleteFileAndSidecars(objectsFile);
      }

      final entries = await _readIndexEntries(dir);
      entries.removeWhere((m) => m.id == normalized.id);
      entries.add(normalized.metadata);
      _sortMetadata(entries);
      await _writeIndexEntries(dir, entries);

      if (clearTombstone) {
        await _tombstoneStore.removeTombstone(normalized.id);
      }

      return normalized;
    });
  }

  /// Updates the [title], and optionally [category] and [tags], of an existing
  /// element while preserving its persisted vector strokes and objects.
  ///
  /// Returns `null` if no element with [id] exists.
  Future<ReusableElement?> renameElement(
    String id, {
    required String title,
    String? category,
    List<String>? tags,
  }) {
    _validateElementId(id);
    return _synchronized(() async {
      final dir = await elementsDir();
      final entries = await _readIndexEntries(dir);
      final idx = entries.indexWhere((m) => m.id == id);
      if (idx < 0) return null;

      final existingMeta = entries[idx];
      final existing = await _loadElementFromMetadata(dir, existingMeta);
      if (existing == null) return null;

      final nextTitle = title.trim().isEmpty
          ? existing.title
          : ReusableElement.normalizeTitle(title);
      final nextCategory = category != null
          ? ReusableElement.normalizeCategory(category)
          : existing.category;
      final nextTags = tags != null
          ? ReusableElement.normalizeTags(tags)
          : existing.tags;

      final now = DateTime.now().toUtc();
      final nextUpdatedAt = now.isBefore(existing.updatedAt)
          ? existing.updatedAt
          : now;

      final updated = existing.copyWith(
        title: nextTitle,
        category: nextCategory,
        tags: nextTags,
        updatedAt: nextUpdatedAt,
      );

      entries[idx] = updated.metadata;
      _sortMetadata(entries);
      await _writeIndexEntries(dir, entries);

      return updated;
    });
  }

  /// Removes [id] from `index.json` and deletes its `.ink` and `.objects.json`
  /// payload files from disk. Returns `true` if the element existed.
  ///
  /// When [recordTombstone] is `true` (default), records a local deletion
  /// tombstone so cross-device sync propagates the deletion cleanly.
  Future<bool> deleteElement(
    String id, {
    bool recordTombstone = true,
    DateTime? deletedAt,
  }) {
    _validateElementId(id);
    return _synchronized(() async {
      final dir = await elementsDir();
      final entries = await _readIndexEntries(dir);
      final beforeCount = entries.length;
      entries.removeWhere((m) => m.id == id);
      final removedFromIndex = entries.length != beforeCount;

      if (removedFromIndex) {
        _sortMetadata(entries);
        await _writeIndexEntries(dir, entries);
      }

      final inkFile = _resolveElementFile(dir, id, '.ink');
      final objectsFile = _resolveElementFile(dir, id, '.objects.json');
      final deletedInk = await _deleteFileAndSidecars(inkFile);
      final deletedObjects = await _deleteFileAndSidecars(objectsFile);

      final deletedAny = removedFromIndex || deletedInk || deletedObjects;
      if (deletedAny && recordTombstone) {
        await _tombstoneStore.recordDeletion(id, deletedAt: deletedAt);
      }

      return deletedAny;
    });
  }

  /// Returns distinct sorted categories across all readable elements.
  Future<List<String>> listCategories() async {
    final elements = await listElements();
    return extractCategories(elements);
  }

  /// Extracts distinct categories from [elements], deduplicated
  /// case-insensitively and sorted alphabetically.
  static List<String> extractCategories(Iterable<ReusableElement> elements) {
    final seenLower = <String>{};
    final categories = <String>[];
    for (final element in elements) {
      final cat = element.category.trim();
      if (cat.isEmpty) continue;
      if (seenLower.add(cat.toLowerCase())) {
        categories.add(cat);
      }
    }
    categories.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return categories;
  }

  /// Filters [elements] by optional exact case-insensitive [category] and
  /// case-insensitive substring [query] matching title, category, or tags.
  static List<ReusableElement> filterElements(
    List<ReusableElement> elements, {
    String query = '',
    String? category,
  }) {
    final normalizedCategory = (category?.trim() ?? '').toLowerCase();
    final normalizedQuery = query.trim().toLowerCase();

    if (normalizedCategory.isEmpty && normalizedQuery.isEmpty) {
      return List<ReusableElement>.of(elements);
    }

    final result = <ReusableElement>[];
    for (final element in elements) {
      if (normalizedCategory.isNotEmpty &&
          element.category.toLowerCase() != normalizedCategory) {
        continue;
      }
      if (normalizedQuery.isNotEmpty) {
        final matchesTitle = element.title.toLowerCase().contains(
          normalizedQuery,
        );
        final matchesCategory = element.category.toLowerCase().contains(
          normalizedQuery,
        );
        final matchesTag = element.tags.any(
          (tag) => tag.toLowerCase().contains(normalizedQuery),
        );
        if (!matchesTitle && !matchesCategory && !matchesTag) {
          continue;
        }
      }
      result.add(element);
    }
    return result;
  }

  Future<T> _synchronized<T>(Future<T> Function() action) async {
    final prev = _writeLock;
    final completer = Completer<void>();
    _writeLock = completer.future;
    if (prev != null) {
      await prev.catchError((_) {});
    }
    try {
      return await action();
    } finally {
      completer.complete();
    }
  }

  static void _validateElementId(String id) {
    if (!isValidElementId(id)) {
      throw FormatException('Invalid reusable element id: "$id"');
    }
  }

  File _resolveElementFile(Directory dir, String id, String suffix) {
    _validateElementId(id);
    final candidatePath = p.join(dir.path, '$id$suffix');
    if (!p.isWithin(p.canonicalize(dir.path), p.canonicalize(candidatePath))) {
      throw FormatException(
        'Resolved element path escapes elements root: "$id"',
      );
    }
    return File(candidatePath);
  }

  File _indexFile(Directory dir) => File(p.join(dir.path, _indexFileName));

  File _backupFileFor(File target) => File('${target.path}.bak');

  File _tempFileFor(File target) => File('${target.path}.tmp');

  Future<List<ReusableElementMetadata>> _readIndexEntries(Directory dir) async {
    final indexFile = _indexFile(dir);
    final primary = await _tryParseIndexFile(indexFile);
    if (primary != null) return primary;

    final backupFile = _backupFileFor(indexFile);
    final backup = await _tryParseIndexFile(backupFile);
    if (backup != null) return backup;

    return <ReusableElementMetadata>[];
  }

  Future<List<ReusableElementMetadata>?> _tryParseIndexFile(File file) async {
    if (!await file.exists()) return null;
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return null;
      final rawElements = decoded['elements'];
      if (rawElements is! List<Object?>) return null;

      final entries = <ReusableElementMetadata>[];
      final seenIds = <String>{};
      for (final item in rawElements) {
        if (item is! Map<String, Object?>) continue;
        try {
          final meta = ReusableElement.fromIndexJson(item);
          if (meta == null || !isValidElementId(meta.id)) continue;
          if (seenIds.add(meta.id)) {
            entries.add(meta);
          }
        } catch (e, st) {
          LocalLogService.instance.recordError(
            e,
            st,
            context:
                'ElementsRepository._tryParseIndexFile.entry(${file.path})',
          );
        }
      }
      return entries;
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'ElementsRepository._tryParseIndexFile(${file.path})',
      );
      return null;
    }
  }

  Future<void> _writeIndexEntries(
    Directory dir,
    List<ReusableElementMetadata> entries,
  ) async {
    final payload = jsonEncode(<String, Object?>{
      'version': indexFormatVersion,
      'elements': <Map<String, Object?>>[
        for (final meta in entries) meta.toJson(),
      ],
    });
    await _writeStringAtomically(_indexFile(dir), payload, createBackup: true);
  }

  Future<ReusableElement?> _loadElementFromMetadata(
    Directory dir,
    ReusableElementMetadata meta,
  ) async {
    var strokes = const <Stroke>[];
    var objects = const <PageObject>[];

    final inkFile = _resolveElementFile(dir, meta.id, '.ink');
    if (await inkFile.exists()) {
      try {
        final bytes = await inkFile.readAsBytes();
        strokes = _decodeInkBytes(bytes);
      } catch (e, st) {
        LocalLogService.instance.recordError(
          e,
          st,
          context: 'ElementsRepository.loadInk(${meta.id})',
        );
      }
    }

    final objectsFile = _resolveElementFile(dir, meta.id, '.objects.json');
    if (await objectsFile.exists()) {
      try {
        final raw = await objectsFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is! Map<String, Object?>) {
          throw const FormatException(
            'Objects payload root must be a JSON map.',
          );
        }
        objects = ReusableElement.objectsFromJson(decoded);
      } catch (e, st) {
        LocalLogService.instance.recordError(
          e,
          st,
          context: 'ElementsRepository.loadObjects(${meta.id})',
        );
      }
    }

    // If missing or corrupt payload files wiped out all expected vector content,
    // skip the entry rather than surfacing an empty ghost element.
    final expectedContent = meta.strokeCount > 0 || meta.objectCount > 0;
    if (expectedContent && strokes.isEmpty && objects.isEmpty) {
      return null;
    }

    return ReusableElement(
      id: meta.id,
      title: meta.title,
      category: meta.category,
      tags: meta.tags,
      createdAt: meta.createdAt,
      updatedAt: meta.updatedAt,
      width: meta.width,
      height: meta.height,
      strokes: strokes,
      objects: objects,
    );
  }

  static List<Stroke> _decodeInkBytes(Uint8List bytes) {
    if (bytes.isEmpty) {
      throw const FormatException('Empty .ink element payload.');
    }
    if (bytes.length > InkBinaryCodec.maxDecompressedBytes) {
      throw InkPayloadTooLargeException(
        maxBytes: InkBinaryCodec.maxDecompressedBytes,
        observedBytes: bytes.length,
      );
    }
    final hasRawMagic =
        bytes.length >= 4 &&
        bytes[0] == _inkMagic[0] &&
        bytes[1] == _inkMagic[1] &&
        bytes[2] == _inkMagic[2] &&
        bytes[3] == _inkMagic[3];
    if (hasRawMagic) {
      return InkBinaryCodec.decode(bytes);
    }
    return InkBinaryCodec.decodeZlib(bytes);
  }

  static void _sortMetadata(List<ReusableElementMetadata> entries) {
    entries.sort((a, b) {
      final byUpdated = b.updatedAt.compareTo(a.updatedAt);
      if (byUpdated != 0) return byUpdated;
      final byCreated = b.createdAt.compareTo(a.createdAt);
      if (byCreated != 0) return byCreated;
      return a.id.compareTo(b.id);
    });
  }

  static void _sortElements(List<ReusableElement> elements) {
    elements.sort((a, b) {
      final byUpdated = b.updatedAt.compareTo(a.updatedAt);
      if (byUpdated != 0) return byUpdated;
      final byCreated = b.createdAt.compareTo(a.createdAt);
      if (byCreated != 0) return byCreated;
      return a.id.compareTo(b.id);
    });
  }

  Future<bool> _deleteFileAndSidecars(File targetFile) async {
    var deletedAny = false;
    final orphanTemps = await AtomicFileIo.listOrphanTempFiles(targetFile);
    for (final candidate in <File>[
      targetFile,
      _tempFileFor(targetFile),
      _backupFileFor(targetFile),
      ...orphanTemps,
    ]) {
      if (await candidate.exists()) {
        try {
          await candidate.delete();
          if (candidate.path == targetFile.path) {
            deletedAny = true;
          }
        } catch (e, st) {
          LocalLogService.instance.recordError(
            e,
            st,
            context:
                'ElementsRepository._deleteFileAndSidecars(${candidate.path})',
          );
        }
      }
    }
    return deletedAny;
  }

  /// Atomically replaces [targetFile] with [bytes] via unique temp staging,
  /// optional `.bak` snapshot, and Windows-safe rename/copy fallback.
  Future<void> _writeBytesAtomically(
    File targetFile,
    List<int> bytes, {
    bool createBackup = false,
  }) => AtomicFileIo.writeBytesAtomicallyUnlocked(
    targetFile,
    bytes,
    createBackup: createBackup,
    logSource: 'ElementsRepository',
  );

  Future<void> _writeStringAtomically(
    File targetFile,
    String content, {
    bool createBackup = false,
  }) => AtomicFileIo.writeStringAtomicallyUnlocked(
    targetFile,
    content,
    createBackup: createBackup,
    logSource: 'ElementsRepository',
  );
}
