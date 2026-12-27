// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../../../core/document_model/document_model.dart';
import '../../../core/ink_engine/ink_engine.dart';
import '../../elements/data/elements_repository.dart';
import '../../elements/domain/reusable_element.dart';
import '../domain/inkpack_import_models.dart';
import 'elements_sync_manifest.dart';
import 'inkpack/inkpack_models.dart';
import 'inkpack/inkpack_security.dart';
import 'inkpack/inkpack_streaming_io.dart';

/// Outcome of non-destructively merging staged `.inkpack` elements into the
/// local [ElementsRepository].
final class ElementsInkpackCommitResult {
  const ElementsInkpackCommitResult({
    this.importedCount = 0,
    this.skippedCount = 0,
    this.updatedCount = 0,
    this.conflictCopiesCount = 0,
  });

  final int importedCount;
  final int skippedCount;
  final int updatedCount;
  final int conflictCopiesCount;

  bool get mutatedLocalLibrary =>
      importedCount > 0 || updatedCount > 0 || conflictCopiesCount > 0;
}

/// Pure-Dart `.inkpack` codec for the reusable Elements library (`elements/`):
/// - Main-isolate export collection from [ElementsRepository]
/// - Background-isolate ZIP encoding of `elements/manifest.json` + payloads
/// - Background-isolate validation with strict SHA-256, `INK1`, and path checks
/// - Non-destructive, idempotent main-isolate merge on restore
abstract final class ElementsInkpackCodec {
  /// Collects isolate-safe DTOs for all local reusable elements.
  ///
  /// Returns an empty list when no local elements exist so archives carry zero
  /// superfluous `elements/` entries.
  static Future<List<InkpackExportElementDto>> collectExportDtos(
    ElementsRepository elementsRepository,
  ) async {
    final elements = await elementsRepository.listElements();
    if (elements.isEmpty) return const <InkpackExportElementDto>[];

    final dir = await elementsRepository.elementsDir();
    final sorted = List<ReusableElement>.of(elements)
      ..sort((a, b) => a.id.compareTo(b.id));
    final dtos = <InkpackExportElementDto>[];

    for (final element in sorted) {
      ElementsManifestSecurity.validateElementId(element.id);
      final inkFile = File(p.join(dir.path, '${element.id}.ink'));
      final objectsFile = File(p.join(dir.path, '${element.id}.objects.json'));

      dtos.add(
        InkpackExportElementDto(
          id: element.id,
          title: element.title,
          category: element.category,
          tags: element.tags,
          createdAtIso: element.createdAt.toUtc().toIso8601String(),
          updatedAtIso: element.updatedAt.toUtc().toIso8601String(),
          width: element.width,
          height: element.height,
          strokeCount: element.strokeCount,
          objectCount: element.objectCount,
          inkDiskPath: element.strokes.isNotEmpty && await inkFile.exists()
              ? inkFile.path
              : null,
          objectsDiskPath:
              element.objects.isNotEmpty && await objectsFile.exists()
              ? objectsFile.path
              : null,
        ),
      );
    }

    return dtos;
  }

  /// Writes `elements/<id>.ink`, `elements/<id>.objects.json`, and
  /// `elements/manifest.json` into [encoder]. No-op when [elements] is empty.
  static int encodeToZip(
    ZipEncoder encoder,
    List<InkpackExportElementDto> elements, {
    required String exportedAtIso,
  }) {
    if (elements.isEmpty) return 0;

    final sorted = List<InkpackExportElementDto>.of(elements)
      ..sort((a, b) => a.id.compareTo(b.id));
    final entries = <ElementsManifestEntry>[];

    for (final dto in sorted) {
      ElementsManifestSecurity.validateElementId(dto.id);

      String? inkPath;
      String? inkSha256;
      if (dto.inkDiskPath != null) {
        final inkFile = File(dto.inkDiskPath!);
        if (inkFile.existsSync() && inkFile.lengthSync() > 0) {
          inkPath = ElementsManifestSecurity.canonicalInkRelPath(dto.id);
          inkSha256 = InkpackFileIo.sha256FileSync(inkFile);
          InkpackFileIo.addDiskFileEntry(encoder, inkFile, inkPath);
        }
      }

      String? objectsPath;
      String? objectsSha256;
      if (dto.objectsDiskPath != null) {
        final objFile = File(dto.objectsDiskPath!);
        if (objFile.existsSync() && objFile.lengthSync() > 0) {
          final rawBytes = objFile.readAsBytesSync();
          final parsedObjects =
              ElementsManifestSecurity.decodeAndValidateObjectsBytes(rawBytes);
          if (parsedObjects.isNotEmpty) {
            final sanitizedBytes =
                ElementsManifestSecurity.encodeSanitizedObjectsBytes(
                  parsedObjects,
                );
            objectsPath = ElementsManifestSecurity.canonicalObjectsRelPath(
              dto.id,
            );
            objectsSha256 = InkpackSecurity.sha256Hex(sanitizedBytes);
            InkpackFileIo.addBytesEntry(encoder, objectsPath, sanitizedBytes);
          }
        }
      }

      final createdAt = InkpackSecurity.parseTimestamp(
        dto.createdAtIso,
        'elements[${dto.id}].createdAt',
        ElementsManifestSecurity.manifestRelPath,
      );
      final updatedAt = InkpackSecurity.parseTimestamp(
        dto.updatedAtIso,
        'elements[${dto.id}].updatedAt',
        ElementsManifestSecurity.manifestRelPath,
      );

      entries.add(
        ElementsManifestEntry(
          id: dto.id,
          title: dto.title,
          category: dto.category,
          tags: dto.tags,
          createdAt: createdAt,
          updatedAt: updatedAt,
          width: dto.width,
          height: dto.height,
          strokeCount: inkPath == null ? 0 : dto.strokeCount,
          objectCount: objectsPath == null ? 0 : dto.objectCount,
          inkPath: inkPath,
          inkSha256: inkSha256,
          objectsPath: objectsPath,
          objectsSha256: objectsSha256,
        ),
      );
    }

    final exportedAt = InkpackSecurity.parseTimestamp(
      exportedAtIso,
      'exportedAt',
      ElementsManifestSecurity.manifestRelPath,
    );
    final manifest = ElementsManifest(updatedAt: exportedAt, elements: entries);
    InkpackFileIo.addUtf8Entry(
      encoder,
      ElementsManifestSecurity.manifestRelPath,
      manifest.encodeJson(),
    );
    return entries.length;
  }

  /// Validates optional `elements/` entries from a staged `.inkpack` archive.
  ///
  /// Returns an empty list for legacy archives that contain no `elements/`
  /// entries. Rejects missing manifests, unverified stray files under
  /// `elements/`, SHA-256 mismatches, invalid `INK1` payloads, or unsafe paths.
  static List<InkpackStagedElement> validateStagedElements(
    Map<String, InkpackStagedArchiveEntry> stagedByPath,
  ) {
    final elementsEntries = <String>[
      for (final path in stagedByPath.keys)
        if (path == ElementsManifestSecurity.manifestRelPath ||
            path.startsWith('${ElementsManifestSecurity.elementsPrefix}/'))
          path,
    ];

    if (elementsEntries.isEmpty) {
      return const <InkpackStagedElement>[];
    }

    final manifestEntry =
        stagedByPath[ElementsManifestSecurity.manifestRelPath];
    if (manifestEntry == null) {
      throw const InkpackException(
        'Archive contains elements/ payloads without elements/manifest.json.',
      );
    }

    final ElementsManifest manifest;
    try {
      final rawManifest = utf8.decode(
        File(manifestEntry.diskPath).readAsBytesSync(),
      );
      manifest = ElementsManifest.decodeJson(rawManifest);
    } on UnsupportedFormatVersionException {
      rethrow;
    } on Object catch (e) {
      throw InkpackException('Invalid elements/manifest.json: $e');
    }

    final declaredPaths = <String>{ElementsManifestSecurity.manifestRelPath};
    final staged = <InkpackStagedElement>[];
    for (final entry in manifest.elements) {
      final stagedInkPath = _validateStagedInk(
        entry,
        stagedByPath,
        declaredPaths,
      );
      final objects = _validateStagedObjects(
        entry,
        stagedByPath,
        declaredPaths,
      );
      staged.add(
        InkpackStagedElement(
          id: entry.id,
          title: entry.title,
          category: entry.category,
          tags: entry.tags,
          createdAt: entry.createdAt,
          updatedAt: entry.updatedAt,
          width: entry.width,
          height: entry.height,
          strokeCount: entry.strokeCount,
          objectCount: entry.objectCount,
          contentSha256: entry.contentSha256,
          stagedInkPath: stagedInkPath,
          objects: objects,
        ),
      );
    }

    for (final path in elementsEntries) {
      if (!declaredPaths.contains(path)) {
        throw InkpackException(
          'Archive contains unverified element entry "$path" not declared in '
          'elements/manifest.json.',
        );
      }
    }

    return staged;
  }

  static String? _validateStagedInk(
    ElementsManifestEntry entry,
    Map<String, InkpackStagedArchiveEntry> stagedByPath,
    Set<String> declaredPaths,
  ) {
    final path = entry.inkPath;
    if (path == null) return null;
    declaredPaths.add(path);
    final staged = stagedByPath[path];
    if (staged == null) {
      throw InkpackException(
        'Missing element ink payload "$path" declared in elements/manifest.json.',
      );
    }
    InkpackSecurity.verifySha256Digest(
      staged.sha256Hex,
      entry.inkSha256!,
      path,
    );
    try {
      ElementsManifestSecurity.decodeAndValidateInkBytes(
        File(staged.diskPath).readAsBytesSync(),
      );
    } on UnsupportedFormatVersionException {
      rethrow;
    } on Object catch (e) {
      throw InkpackException(
        'Corrupt or invalid INK1 element payload "$path": $e',
      );
    }
    return staged.diskPath;
  }

  static List<PageObject> _validateStagedObjects(
    ElementsManifestEntry entry,
    Map<String, InkpackStagedArchiveEntry> stagedByPath,
    Set<String> declaredPaths,
  ) {
    final path = entry.objectsPath;
    if (path == null) return const <PageObject>[];
    declaredPaths.add(path);
    final staged = stagedByPath[path];
    if (staged == null) {
      throw InkpackException(
        'Missing element objects payload "$path" declared in elements/manifest.json.',
      );
    }
    InkpackSecurity.verifySha256Digest(
      staged.sha256Hex,
      entry.objectsSha256!,
      path,
    );
    try {
      return ElementsManifestSecurity.decodeAndValidateObjectsBytes(
        File(staged.diskPath).readAsBytesSync(),
      );
    } on Object catch (e) {
      throw InkpackException('Corrupt element objects payload "$path": $e');
    }
  }

  /// Non-destructively and idempotently merges [stagedElements] into
  /// [elementsRepository]:
  /// - New element -> inserted atomically.
  /// - Existing element with identical `contentSha256` -> skipped (0 duplicates).
  /// - Existing element with different `contentSha256`:
  ///   - Incoming strictly newer -> updates `id` atomically.
  ///   - Local strictly newer -> preserves local intact without data loss.
  ///   - Equal timestamps -> preserves local intact and stores incoming under
  ///     deterministic conflict-copy ID (idempotent on re-import).
  static Future<ElementsInkpackCommitResult> commitStagedElements({
    required ElementsRepository elementsRepository,
    required List<InkpackStagedElement> stagedElements,
  }) async {
    if (stagedElements.isEmpty) {
      return const ElementsInkpackCommitResult();
    }

    final existingList = await elementsRepository.listElements();
    final existingById = <String, ReusableElement>{
      for (final e in existingList) e.id: e,
    };
    final existingHashById = <String, String>{
      for (final e in existingList)
        e.id: ElementsManifestSecurity.computeElementContentSha256(e),
    };

    var importedCount = 0;
    var skippedCount = 0;
    var updatedCount = 0;
    var conflictCopiesCount = 0;

    for (final staged in stagedElements) {
      final incomingElement = await _materializeElement(staged);
      final existing = existingById[staged.id];

      if (existing == null) {
        final saved = await elementsRepository.saveElement(incomingElement);
        existingById[saved.id] = saved;
        existingHashById[saved.id] =
            ElementsManifestSecurity.computeElementContentSha256(saved);
        importedCount++;
        continue;
      }

      final existingHash = existingHashById[staged.id]!;
      if (existingHash == staged.contentSha256) {
        skippedCount++;
        continue;
      }

      if (staged.updatedAt.isAfter(existing.updatedAt)) {
        final saved = await elementsRepository.saveElement(incomingElement);
        existingById[saved.id] = saved;
        existingHashById[saved.id] =
            ElementsManifestSecurity.computeElementContentSha256(saved);
        updatedCount++;
        continue;
      }

      if (staged.updatedAt.isBefore(existing.updatedAt)) {
        skippedCount++;
        continue;
      }

      // Equal timestamps with divergent content: preserve both without loss,
      // using a deterministic copy ID so repeated imports stay idempotent.
      final copyId = ElementsManifestSecurity.conflictCopyElementId(
        staged.id,
        staged.contentSha256,
      );
      if (existingHashById[copyId] == staged.contentSha256) {
        skippedCount++;
        continue;
      }
      final savedCopy = await elementsRepository.saveElement(
        incomingElement.copyWith(id: copyId),
      );
      existingById[savedCopy.id] = savedCopy;
      existingHashById[savedCopy.id] =
          ElementsManifestSecurity.computeElementContentSha256(savedCopy);
      conflictCopiesCount++;
    }

    return ElementsInkpackCommitResult(
      importedCount: importedCount,
      skippedCount: skippedCount,
      updatedCount: updatedCount,
      conflictCopiesCount: conflictCopiesCount,
    );
  }

  static Future<ReusableElement> _materializeElement(
    InkpackStagedElement staged,
  ) async {
    var strokes = const <Stroke>[];
    if (staged.stagedInkPath != null) {
      final bytes = await File(staged.stagedInkPath!).readAsBytes();
      strokes = ElementsManifestSecurity.decodeAndValidateInkBytes(bytes);
    }
    return ReusableElement(
      id: staged.id,
      title: staged.title,
      category: staged.category,
      tags: staged.tags,
      createdAt: staged.createdAt,
      updatedAt: staged.updatedAt,
      width: staged.width,
      height: staged.height,
      strokes: strokes,
      objects: staged.objects,
    );
  }
}
