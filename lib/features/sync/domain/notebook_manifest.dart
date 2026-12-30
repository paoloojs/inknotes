// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../shared/platform/app_directories.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/page_storage_service.dart';
import '../../library/domain/notebook.dart';
import 'manifest_page_entry.dart';
import 'notebook_tombstone.dart';
import 'sync_blob_paths.dart';

export 'manifest_page_entry.dart' show ManifestPageEntry, computeSha256Hex;
export 'notebook_tombstone.dart' show HlcTimestamp;

/// Self-contained per-notebook manifest (`notebooks/<id>/manifest.json`) used
/// for offline-first 3-way sync without ever syncing `library.sqlite`.
final class NotebookManifest {
  static const int currentSchemaVersion = 1;
  static const int currentReaderVersion = 1;

  const NotebookManifest({
    this.schemaVersion = currentSchemaVersion,
    this.minReaderVersion,
    required this.notebookId,
    required this.title,
    this.folderPath = const <String>[],
    this.notebookType = 'notebook',
    this.coverColorArgb = 0xFF1E293B,
    this.defaultTemplate = 'dotted',
    this.defaultBackground = 'white',
    this.sourcePdfSha256,
    this.isFavorite = false,
    this.isPinned = false,
    required this.createdAt,
    required this.updatedAt,
    this.hlc,
    this.revision,
    this.pageOrder,
    this.pageOrderHlc,
    this.pages = const <ManifestPageEntry>[],
    this.assetHashes = const <String, String>{},
  });

  final int schemaVersion;

  /// Optional minimum reader capability version required to safely interpret
  /// and merge this manifest (additive v1 field, omitted from JSON when `null`).
  ///
  /// When present and greater than [currentReaderVersion], older clients skip
  /// mutating this notebook and prompt the user to update InkNotes.
  final int? minReaderVersion;

  final String notebookId;
  final String title;
  final List<String> folderPath;
  final String notebookType;
  final int coverColorArgb;
  final String defaultTemplate;
  final String defaultBackground;
  final String? sourcePdfSha256;
  final bool isFavorite;
  final bool isPinned;
  final DateTime createdAt;
  final DateTime updatedAt;
  final HlcTimestamp? hlc;
  final int? revision;

  /// Optional explicit ordered list of active page IDs (additive v1 field).
  ///
  /// When absent in legacy `v0.9.4`/`v0.9.5` manifests, [effectivePageOrder]
  /// derives the exact order deterministically from [pages] sorted by
  /// `(pageIndex, id)`.
  final List<String>? pageOrder;

  /// Optional dedicated Hybrid Logical Clock tracking ONLY page-order changes
  /// (additive v1 field) so unrelated metadata or stroke edits never override
  /// an intentional page reorder.
  final HlcTimestamp? pageOrderHlc;

  final List<ManifestPageEntry> pages;
  final Map<String, String> assetHashes;

  /// Deterministic page-entry comparator (`pageIndex` ascending, tie-broken
  /// lexicographically by `id`).
  static int comparePageEntries(ManifestPageEntry a, ManifestPageEntry b) {
    final idxCmp = a.pageIndex.compareTo(b.pageIndex);
    return idxCmp != 0 ? idxCmp : a.id.compareTo(b.id);
  }

  /// Canonical ordered list of active page IDs in [pages].
  ///
  /// Honors explicit [pageOrder] when present (filtering to IDs actually in
  /// [pages] and deduplicating), appending any unlisted pages in deterministic
  /// `(pageIndex, id)` order. Falls back smoothly to `(pageIndex, id)` order
  /// for legacy manifests that omit `pageOrder`.
  List<String> get effectivePageOrder {
    if (pages.isEmpty) return const <String>[];
    final byId = <String, ManifestPageEntry>{
      for (final entry in pages) entry.id: entry,
    };
    final result = <String>[];
    final seen = <String>{};
    final explicit = pageOrder;
    if (explicit != null) {
      for (final id in explicit) {
        if (byId.containsKey(id) && seen.add(id)) {
          result.add(id);
        }
      }
    }
    if (result.length < byId.length) {
      final remaining = <ManifestPageEntry>[
        for (final entry in pages)
          if (!seen.contains(entry.id)) entry,
      ]..sort(comparePageEntries);
      for (final entry in remaining) {
        if (seen.add(entry.id)) {
          result.add(entry.id);
        }
      }
    }
    return List<String>.unmodifiable(result);
  }

  /// Returns [pages] ordered according to [effectivePageOrder] with dense
  /// `0..N-1` [ManifestPageEntry.pageIndex] values so legacy `v0.9.4`/`v0.9.5`
  /// readers always observe the exact same sequence as [pageOrder].
  List<ManifestPageEntry> get normalizedOrderedPages {
    if (pages.isEmpty) return const <ManifestPageEntry>[];
    final byId = <String, ManifestPageEntry>{
      for (final entry in pages) entry.id: entry,
    };
    final order = effectivePageOrder;
    return List<ManifestPageEntry>.unmodifiable(<ManifestPageEntry>[
      for (var i = 0; i < order.length; i++)
        byId[order[i]]!.pageIndex == i
            ? byId[order[i]]!
            : byId[order[i]]!.copyWith(pageIndex: i),
    ]);
  }

  /// Deterministic SHA-256 fingerprint of this notebook's canonical page order
  /// used to detect pure page-reorder operations during 3-way merge.
  String get pageOrderHash {
    final order = effectivePageOrder;
    final encoded = <String>[
      for (var i = 0; i < order.length; i++) '$i:${order[i]}',
    ].join('|');
    return computeSha256Hex(utf8.encode(encoded));
  }

  /// Latest UTC millisecond timestamp across notebook [updatedAt] and all
  /// page [ManifestPageEntry.updatedAt] entries (legacy wall-clock fallback).
  int get latestTimestampUtcMs {
    var latest = updatedAt.toUtc().millisecondsSinceEpoch;
    for (final page in pages) {
      final pageMs = page.updatedAt.toUtc().millisecondsSinceEpoch;
      if (pageMs > latest) {
        latest = pageMs;
      }
    }
    return latest;
  }

  /// Maximum physical UTC millisecond timestamp claimed by this manifest across
  /// [latestTimestampUtcMs], optional [hlc], and optional [pageOrderHlc].
  int get maxPhysicalUtcMs {
    var maxMs = latestTimestampUtcMs;
    final hlcMs = hlc?.physicalMs;
    if (hlcMs != null && hlcMs > maxMs) {
      maxMs = hlcMs;
    }
    final orderHlcMs = pageOrderHlc?.physicalMs;
    if (orderHlcMs != null && orderHlcMs > maxMs) {
      maxMs = orderHlcMs;
    }
    return maxMs;
  }

  /// Deterministic ordering between two manifests:
  /// 1. When both carry [hlc], compares via [HlcTimestamp.compareTo]
  ///    (`physicalMs` -> `logical` -> `nodeId`).
  /// 2. If tied, compares monotonic [revision] when both are present.
  /// 3. Falls back cleanly to [latestTimestampUtcMs] for legacy payloads.
  static int compareOrder(NotebookManifest a, NotebookManifest b) {
    final hlcCmp = HlcTimestamp.compareOptional(
      a: a.hlc,
      fallbackMsA: a.latestTimestampUtcMs,
      b: b.hlc,
      fallbackMsB: b.latestTimestampUtcMs,
    );
    if (hlcCmp != 0) return hlcCmp;
    if (a.revision != null && b.revision != null) {
      final revCmp = a.revision!.compareTo(b.revision!);
      if (revCmp != 0) return revCmp;
    }
    return a.latestTimestampUtcMs.compareTo(b.latestTimestampUtcMs);
  }

  /// Deterministic ordering between a [NotebookManifest] and a
  /// [NotebookTombstone], using HLC metadata when available and falling back
  /// smoothly to [latestTimestampUtcMs] vs [NotebookTombstone.deletedAtUtcMs]
  /// for legacy payloads.
  static int compareManifestToTombstone(
    NotebookManifest manifest,
    NotebookTombstone tombstone,
  ) => HlcTimestamp.compareOptional(
    a: manifest.hlc,
    fallbackMsA: manifest.latestTimestampUtcMs,
    b: tombstone.hlc,
    fallbackMsB: tombstone.deletedAtUtcMs,
  );

  NotebookManifest copyWith({
    int? schemaVersion,
    int? minReaderVersion,
    bool clearMinReaderVersion = false,
    String? notebookId,
    String? title,
    List<String>? folderPath,
    String? notebookType,
    int? coverColorArgb,
    String? defaultTemplate,
    String? defaultBackground,
    String? sourcePdfSha256,
    bool clearSourcePdfSha256 = false,
    bool? isFavorite,
    bool? isPinned,
    DateTime? createdAt,
    DateTime? updatedAt,
    HlcTimestamp? hlc,
    bool clearHlc = false,
    int? revision,
    bool clearRevision = false,
    List<String>? pageOrder,
    bool clearPageOrder = false,
    HlcTimestamp? pageOrderHlc,
    bool clearPageOrderHlc = false,
    List<ManifestPageEntry>? pages,
    Map<String, String>? assetHashes,
  }) => NotebookManifest(
    schemaVersion: schemaVersion ?? this.schemaVersion,
    minReaderVersion: clearMinReaderVersion
        ? null
        : (minReaderVersion ?? this.minReaderVersion),
    notebookId: notebookId ?? this.notebookId,
    title: title ?? this.title,
    folderPath: folderPath ?? this.folderPath,
    notebookType: notebookType ?? this.notebookType,
    coverColorArgb: coverColorArgb ?? this.coverColorArgb,
    defaultTemplate: defaultTemplate ?? this.defaultTemplate,
    defaultBackground: defaultBackground ?? this.defaultBackground,
    sourcePdfSha256: clearSourcePdfSha256
        ? null
        : (sourcePdfSha256 ?? this.sourcePdfSha256),
    isFavorite: isFavorite ?? this.isFavorite,
    isPinned: isPinned ?? this.isPinned,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    hlc: clearHlc ? null : (hlc ?? this.hlc),
    revision: clearRevision ? null : (revision ?? this.revision),
    pageOrder: clearPageOrder ? null : (pageOrder ?? this.pageOrder),
    pageOrderHlc: clearPageOrderHlc
        ? null
        : (pageOrderHlc ?? this.pageOrderHlc),
    pages: pages ?? this.pages,
    assetHashes: assetHashes ?? this.assetHashes,
  );

  Map<String, Object?> toJson() {
    final sortedAssetKeys = assetHashes.keys.toList()..sort();
    final orderedPages = normalizedOrderedPages;
    final effectiveOrder = <String>[for (final page in orderedPages) page.id];
    return <String, Object?>{
      'schemaVersion': schemaVersion,
      if (minReaderVersion != null) 'minReaderVersion': minReaderVersion,
      'notebookId': notebookId,
      'title': title,
      'folderPath': folderPath,
      'notebookType': notebookType,
      'coverColorArgb': coverColorArgb,
      'defaultTemplate': defaultTemplate,
      'defaultBackground': defaultBackground,
      if (sourcePdfSha256 != null) 'sourcePdfSha256': sourcePdfSha256,
      'isFavorite': isFavorite,
      'isPinned': isPinned,
      'createdAt': createdAt.toUtc().toIso8601String(),
      'updatedAt': updatedAt.toUtc().toIso8601String(),
      if (hlc != null) 'hlc': hlc!.toJson(),
      if (revision != null) 'revision': revision,
      if (pageOrder != null || effectiveOrder.isNotEmpty)
        'pageOrder': effectiveOrder,
      if (pageOrderHlc != null) 'pageOrderHlc': pageOrderHlc!.toJson(),
      'pages': <Map<String, Object?>>[
        for (final page in orderedPages) page.toJson(),
      ],
      'assetHashes': <String, String>{
        for (final key in sortedAssetKeys) key: assetHashes[key]!,
      },
    };
  }

  String encodeJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory NotebookManifest.fromJson(Map<String, Object?> json) {
    final rawNotebookId = json['notebookId'];
    if (rawNotebookId is! String || rawNotebookId.trim().isEmpty) {
      throw const FormatException(
        'NotebookManifest missing valid "notebookId".',
      );
    }
    final normalizedId = AppDirectories.normalizeRelativePath(
      rawNotebookId.trim(),
    );
    if (normalizedId.isEmpty ||
        normalizedId.contains('/') ||
        rawNotebookId.contains('/') ||
        rawNotebookId.contains(r'\') ||
        normalizedId.toLowerCase().contains('.sqlite')) {
      throw FormatException(
        'Invalid NotebookManifest notebookId: "$rawNotebookId"',
      );
    }

    final rawFolderPath = json['folderPath'];
    final folderPath = <String>[];
    if (rawFolderPath is List<Object?>) {
      for (final item in rawFolderPath) {
        if (item is String && item.trim().isNotEmpty) {
          folderPath.add(item.trim());
        }
      }
    }

    final rawPages = json['pages'];
    final pages = <ManifestPageEntry>[];
    if (rawPages is List<Object?>) {
      for (final item in rawPages) {
        if (item is Map<String, Object?>) {
          final entry = ManifestPageEntry.fromJson(item);
          if (entry.inkBlobPath != null) {
            SyncBlobPaths.validatePageBlobPath(
              entry.inkBlobPath!,
              notebookId: normalizedId,
              pageId: entry.id,
              expectedSuffix: '.ink',
            );
          }
          if (entry.sidecarBlobPath != null) {
            SyncBlobPaths.validatePageBlobPath(
              entry.sidecarBlobPath!,
              notebookId: normalizedId,
              pageId: entry.id,
              expectedSuffix: '.json',
            );
          }
          pages.add(entry);
        }
      }
    }

    final rawAssets = json['assetHashes'];
    final assetHashes = <String, String>{};
    if (rawAssets is Map<String, Object?>) {
      for (final entry in rawAssets.entries) {
        final value = entry.value;
        if (value is String && value.isNotEmpty) {
          assetHashes[entry.key] = value;
        }
      }
    }

    final rawPdfHash = json['sourcePdfSha256'] as String?;

    List<String>? pageOrder;
    final rawPageOrder = json['pageOrder'];
    if (rawPageOrder is List<Object?>) {
      final parsedOrder = <String>[];
      final seenOrderIds = <String>{};
      for (final item in rawPageOrder) {
        if (item is! String || item.trim().isEmpty) continue;
        try {
          final normalizedPageId = AppDirectories.normalizeRelativePath(
            item.trim(),
          );
          if (normalizedPageId.isEmpty ||
              normalizedPageId.contains('/') ||
              item.contains('/') ||
              item.contains(r'\') ||
              normalizedPageId.toLowerCase().contains('.sqlite')) {
            continue;
          }
          if (seenOrderIds.add(normalizedPageId)) {
            parsedOrder.add(normalizedPageId);
          }
        } on FormatException {
          // Ignore malformed pageOrder entries rather than breaking decode.
        }
      }
      pageOrder = List<String>.unmodifiable(parsedOrder);
    }

    return NotebookManifest(
      schemaVersion:
          (json['schemaVersion'] as num?)?.toInt() ?? currentSchemaVersion,
      minReaderVersion: _parseOptionalPositiveInt(json['minReaderVersion']),
      notebookId: normalizedId,
      title: (json['title'] as String?) ?? '',
      folderPath: folderPath,
      notebookType: (json['notebookType'] as String?) ?? 'notebook',
      coverColorArgb: (json['coverColorArgb'] as num?)?.toInt() ?? 0xFF1E293B,
      defaultTemplate: (json['defaultTemplate'] as String?) ?? 'dotted',
      defaultBackground: (json['defaultBackground'] as String?) ?? 'white',
      sourcePdfSha256: (rawPdfHash != null && rawPdfHash.isNotEmpty)
          ? rawPdfHash
          : null,
      isFavorite: (json['isFavorite'] as bool?) ?? false,
      isPinned: (json['isPinned'] as bool?) ?? false,
      createdAt: _parseIsoDateTime(json['createdAt']),
      updatedAt: _parseIsoDateTime(json['updatedAt']),
      hlc: HlcTimestamp.tryFromJson(json['hlc']),
      revision: _parseOptionalNonNegativeInt(json['revision']),
      pageOrder: pageOrder,
      pageOrderHlc: HlcTimestamp.tryFromJson(json['pageOrderHlc']),
      pages: pages,
      assetHashes: assetHashes,
    );
  }

  static NotebookManifest decodeJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException(
        'NotebookManifest JSON root must be an object.',
      );
    }
    return NotebookManifest.fromJson(decoded);
  }

  /// Builds an up-to-date [NotebookManifest] from local SQLite metadata and
  /// on-disk files for [notebook].
  static Future<NotebookManifest> buildFromLocal({
    required LibraryRepository repository,
    required PageStorageService storage,
    required Notebook notebook,
  }) async {
    final breadcrumb = await repository.getFolderBreadcrumb(notebook.folderId);
    final folderPath = <String>[for (final folder in breadcrumb) folder.name];

    final activePages = await repository.getActivePages(notebook.id);
    final manifestPages = <ManifestPageEntry>[];
    for (final page in activePages) {
      final inkRelPath = page.inkFileRelPath.isNotEmpty
          ? page.inkFileRelPath
          : PageStorageService.relativeInkPath(notebook.id, page.id);
      final inkFile = await storage.resolveFile(inkRelPath);
      await storage.recoverOrphanTempFile(inkFile);
      String? inkSha256;
      if (await inkFile.exists()) {
        final inkBytes = await inkFile.readAsBytes();
        inkSha256 = computeSha256Hex(inkBytes);
      }

      final sidecarFile = await storage.resolveFile(
        PageStorageService.relativeSidecarPath(notebook.id, page.id),
      );
      await storage.recoverOrphanTempFile(sidecarFile);
      String? sidecarSha256;
      if (await sidecarFile.exists()) {
        final sidecarBytes = await sidecarFile.readAsBytes();
        sidecarSha256 = computeSha256Hex(sidecarBytes);
      }

      manifestPages.add(
        ManifestPageEntry(
          id: page.id,
          pageIndex: page.pageIndex,
          widthPt: page.widthPt,
          heightPt: page.heightPt,
          templateType: page.style.template.name,
          backgroundType: page.style.background.name,
          pdfPageNumber: page.pdfPageNumber,
          inkSha256: inkSha256,
          sidecarSha256: sidecarSha256,
          updatedAt: page.updatedAt.toUtc(),
        ),
      );
    }

    String? sourcePdfSha256;
    final pdfFile = await storage.resolveFile(
      PageStorageService.relativeSourcePdfPath(notebook.id),
    );
    await storage.recoverOrphanTempFile(pdfFile);
    if (await pdfFile.exists()) {
      sourcePdfSha256 = computeSha256Hex(await pdfFile.readAsBytes());
    }

    final assetHashes = <String, String>{};
    final notebooksRoot = await storage.directories.notebooksDir();
    final normalizedNbId = AppDirectories.normalizeRelativePath(notebook.id);
    final assetsPath = p.join(notebooksRoot.path, normalizedNbId, 'assets');
    if (p.isWithin(
      p.canonicalize(notebooksRoot.path),
      p.canonicalize(assetsPath),
    )) {
      final assetsDir = Directory(assetsPath);
      if (await assetsDir.exists()) {
        final entries = <File>[];
        await for (final entity in assetsDir.list(
          recursive: false,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (_shouldIgnoreAssetFile(name)) continue;
          entries.add(entity);
        }
        entries.sort(
          (a, b) => p.basename(a.path).compareTo(p.basename(b.path)),
        );
        for (final file in entries) {
          final name = p.basename(file.path);
          assetHashes[name] = computeSha256Hex(await file.readAsBytes());
        }
      }
    }

    return NotebookManifest(
      schemaVersion: currentSchemaVersion,
      notebookId: notebook.id,
      title: notebook.title,
      folderPath: folderPath,
      notebookType: notebook.notebookType.name,
      coverColorArgb: notebook.coverColorArgb,
      defaultTemplate: notebook.defaultTemplate.name,
      defaultBackground: notebook.defaultBackground.name,
      sourcePdfSha256: sourcePdfSha256,
      isFavorite: notebook.isFavorite,
      isPinned: notebook.isPinned,
      createdAt: notebook.createdAt.toUtc(),
      updatedAt: notebook.updatedAt.toUtc(),
      pages: manifestPages,
      assetHashes: assetHashes,
    );
  }

  /// Atomically writes `notebooks/<notebookId>/manifest.json` under [storage].
  Future<void> writeAtomicallyToLocal(PageStorageService storage) async {
    await storage.directories.notebookDir(notebookId);
    final targetFile = await storage.resolveFile(
      PageStorageService.relativeManifestPath(notebookId),
    );
    await storage.writeStringAtomically(targetFile, encodeJson());
  }

  static bool _shouldIgnoreAssetFile(String fileName) {
    final lower = fileName.toLowerCase();
    return fileName.isEmpty ||
        fileName.startsWith('.syncthing.') ||
        lower.endsWith('.tmp') ||
        lower.endsWith('.bak') ||
        lower.contains('.corrupt.') ||
        lower.contains('.sqlite');
  }
}

DateTime _parseIsoDateTime(Object? raw) {
  if (raw is String) {
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed.toUtc();
  }
  return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}

int? _parseOptionalNonNegativeInt(Object? raw) {
  if (raw is int) return raw >= 0 ? raw : null;
  if (raw is num && raw.isFinite) {
    final value = raw.toInt();
    return value >= 0 ? value : null;
  }
  return null;
}

int? _parseOptionalPositiveInt(Object? raw) {
  if (raw is int) return raw >= 1 ? raw : null;
  if (raw is num && raw.isFinite) {
    final value = raw.toInt();
    return value >= 1 ? value : null;
  }
  return null;
}
