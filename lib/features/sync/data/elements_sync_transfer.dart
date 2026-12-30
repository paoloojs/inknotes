// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../core/document_model/document_model.dart';
import '../../../core/ink_engine/ink_engine.dart';
import '../../../core/logging/local_log_service.dart';
import '../../elements/data/elements_repository.dart';
import '../../elements/domain/reusable_element.dart';
import '../domain/sync_remote_provider.dart';
import 'elements_sync_manifest.dart';
import 'elements_sync_state_store.dart';
import 'manifest_sync/manifest_sync_models.dart';
import 'sync_state_store.dart';

/// Local reusable element paired with its canonical manifest entry and exact
/// serialized payload bytes ready for upload or comparison.
final class LocalElementSnapshot {
  const LocalElementSnapshot({
    required this.element,
    required this.entry,
    required this.inkBytes,
    required this.objectsBytes,
  });

  final ReusableElement element;
  final ElementsManifestEntry entry;
  final Uint8List? inkBytes;
  final Uint8List? objectsBytes;
}

/// Transport and local-I/O helper for [ElementsSyncEngine]: scans local
/// elements, downloads/validates/quarantines remote `elements/manifest.json`,
/// and transfers SHA-256-verified `.ink`/`.objects.json` payloads.
final class ElementsSyncTransfer {
  const ElementsSyncTransfer({
    required this._elementsRepository,
    required this._stateStore,
    required this._logger,
  });

  static const String _logSource = 'ElementsSyncTransfer';
  static const String _elementsScopeId = 'elements';

  final ElementsRepository _elementsRepository;
  final ElementsSyncStateStore _stateStore;
  final LocalLogService _logger;

  /// Loads local base state and tombstones, recording quarantine warnings into
  /// [warnings] when either file was corrupt.
  Future<
    ({
      Map<String, ElementsManifestEntry> baseEntries,
      Map<String, ElementTombstone> localTombstones,
    })
  >
  loadLocalBaselineAndTombstones(List<SyncWarning> warnings) async {
    final stateLoad = await _stateStore.loadWithReport();
    if (stateLoad.wasCorrupted) {
      warnings.add(
        SyncWarning(
          kind: SyncWarningKind.corruptSyncState,
          notebookId: _elementsScopeId,
          message:
              stateLoad.corruptionReason ?? 'Corrupt sync_elements_state.json.',
          detailPath: stateLoad.quarantinedFilePath,
          corruptionReason: stateLoad.corruptionReasonCode,
          skippedEntriesCount: stateLoad.skippedEntriesCount,
        ),
      );
    }
    final tombstoneLoad = await _elementsRepository.tombstoneStore
        .loadAllWithReport();
    if (tombstoneLoad.wasCorrupted) {
      warnings.add(
        SyncWarning(
          kind: SyncWarningKind.corruptSyncState,
          notebookId: _elementsScopeId,
          message:
              tombstoneLoad.corruptionReason ??
              'Corrupt sync_elements_tombstones.json.',
          detailPath: tombstoneLoad.quarantinedFilePath,
          corruptionReason: tombstoneLoad.skippedEntriesCount > 0
              ? SyncStateCorruptionReason.partialEntryCorruption
              : SyncStateCorruptionReason.invalidJson,
          skippedEntriesCount: tombstoneLoad.skippedEntriesCount,
        ),
      );
    }
    return (
      baseEntries: stateLoad.entries,
      localTombstones: tombstoneLoad.tombstones,
    );
  }

  Future<Map<String, LocalElementSnapshot>> scanLocalElements() async {
    final elements = await _elementsRepository.listElements();
    final dir = await _elementsRepository.elementsDir();
    final snapshots = <String, LocalElementSnapshot>{};
    for (final element in elements) {
      snapshots[element.id] = await buildLocalSnapshot(element, dir);
    }
    return snapshots;
  }

  Future<LocalElementSnapshot> saveAndBuildSnapshot(
    ReusableElement element,
  ) async {
    final saved = await _elementsRepository.saveElement(
      element,
      clearTombstone: false,
    );
    final dir = await _elementsRepository.elementsDir();
    return buildLocalSnapshot(saved, dir);
  }

  Future<LocalElementSnapshot> buildLocalSnapshot(
    ReusableElement element,
    Directory dir,
  ) async {
    Uint8List? existingInkBytes;
    if (element.strokes.isNotEmpty) {
      final inkFile = File(p.join(dir.path, '${element.id}.ink'));
      if (await inkFile.exists()) {
        existingInkBytes = await inkFile.readAsBytes();
      }
    }
    return buildInMemorySnapshot(element, existingInkBytes: existingInkBytes);
  }

  /// Builds a [LocalElementSnapshot] purely in memory (without writing to
  /// local disk) using immutable content-addressed remote payload paths.
  LocalElementSnapshot buildInMemorySnapshot(
    ReusableElement element, {
    Uint8List? existingInkBytes,
  }) {
    Uint8List? inkBytes;
    String? inkPath;
    String? inkSha256;
    if (element.strokes.isNotEmpty) {
      inkBytes = existingInkBytes ?? InkBinaryCodec.encode(element.strokes);
      inkSha256 = ElementsManifestSecurity.sha256Hex(inkBytes);
      inkPath = ElementsManifestSecurity.contentAddressedInkRelPath(
        element.id,
        inkSha256,
      );
    }

    Uint8List? objectsBytes;
    String? objectsPath;
    String? objectsSha256;
    if (element.objects.isNotEmpty) {
      objectsBytes = ElementsManifestSecurity.encodeSanitizedObjectsBytes(
        element.objects,
      );
      objectsSha256 = ElementsManifestSecurity.sha256Hex(objectsBytes);
      objectsPath = ElementsManifestSecurity.contentAddressedObjectsRelPath(
        element.id,
        objectsSha256,
      );
    }

    final entry = ElementsManifestEntry(
      id: element.id,
      title: element.title,
      category: element.category,
      tags: element.tags,
      createdAt: element.createdAt,
      updatedAt: element.updatedAt,
      width: element.width,
      height: element.height,
      strokeCount: inkPath == null ? 0 : element.strokeCount,
      objectCount: objectsPath == null ? 0 : element.objectCount,
      inkPath: inkPath,
      inkSha256: inkSha256,
      objectsPath: objectsPath,
      objectsSha256: objectsSha256,
    );
    return LocalElementSnapshot(
      element: element,
      entry: entry,
      inkBytes: inkBytes,
      objectsBytes: objectsBytes,
    );
  }

  Future<({ElementsManifest? manifest, String? etag, bool abortSync})>
  loadRemoteManifest({
    required SyncRemoteProvider provider,
    required List<SyncWarning> warnings,
    required List<String> errors,
  }) async {
    Uint8List? bytes;
    String? etag;
    try {
      if (provider case final ConditionalSyncRemoteProvider conditional) {
        final obj = await conditional.downloadFileWithEtag(
          ElementsManifestSecurity.manifestRelPath,
        );
        bytes = obj?.bytes;
        etag = obj?.etag;
      } else {
        bytes = await provider.downloadFile(
          ElementsManifestSecurity.manifestRelPath,
        );
      }
    } on Object catch (e, st) {
      _logger.recordError(e, st, context: '$_logSource.downloadRemoteManifest');
      errors.add('Failed to download remote elements/manifest.json: $e');
      return (manifest: null, etag: null, abortSync: true);
    }

    if (bytes == null) {
      return (manifest: null, etag: null, abortSync: false);
    }

    try {
      final manifest = ElementsManifest.decodeJson(utf8.decode(bytes));
      return (manifest: manifest, etag: etag, abortSync: false);
    } on UnsupportedFormatVersionException catch (e) {
      warnings.add(
        SyncWarning(
          kind: SyncWarningKind.unsupportedFormatVersion,
          notebookId: _elementsScopeId,
          message: e.toString(),
          foundFormatVersion: e.foundVersion,
          maxSupportedFormatVersion: e.maxSupportedVersion,
        ),
      );
      return (manifest: null, etag: null, abortSync: true);
    } on Object catch (e, st) {
      _logger.recordError(e, st, context: '$_logSource.parseRemoteManifest');
      final quarantined = await _stateStore.quarantineCorruptManifestBytes(
        bytes,
        reason: '$e',
      );
      warnings.add(
        SyncWarning(
          kind: SyncWarningKind.corruptSyncState,
          notebookId: _elementsScopeId,
          message: 'Corrupt remote elements/manifest.json quarantined: $e',
          detailPath: quarantined,
          corruptionReason: SyncStateCorruptionReason.invalidJson,
        ),
      );
      errors.add('Corrupt remote elements/manifest.json quarantined: $e');
      return (manifest: null, etag: null, abortSync: true);
    }
  }

  /// Uploads local element payloads to immutable content-addressed keys,
  /// reusing any unchanged remote payload path from [previousRemote] without
  /// overwriting or deleting existing remote blobs.
  Future<ElementsManifestEntry> uploadLocalPayloads(
    SyncRemoteProvider provider,
    LocalElementSnapshot snapshot, {
    ElementsManifestEntry? previousRemote,
  }) async {
    var effectiveInkPath = snapshot.entry.inkPath;
    if (snapshot.entry.inkPath != null && snapshot.inkBytes != null) {
      if (previousRemote != null &&
          previousRemote.inkPath != null &&
          previousRemote.inkSha256 == snapshot.entry.inkSha256) {
        effectiveInkPath = previousRemote.inkPath;
      } else {
        await provider.uploadFile(snapshot.entry.inkPath!, snapshot.inkBytes!);
      }
    }

    var effectiveObjectsPath = snapshot.entry.objectsPath;
    if (snapshot.entry.objectsPath != null && snapshot.objectsBytes != null) {
      if (previousRemote != null &&
          previousRemote.objectsPath != null &&
          previousRemote.objectsSha256 == snapshot.entry.objectsSha256) {
        effectiveObjectsPath = previousRemote.objectsPath;
      } else {
        await provider.uploadFile(
          snapshot.entry.objectsPath!,
          snapshot.objectsBytes!,
        );
      }
    }

    if (effectiveInkPath == snapshot.entry.inkPath &&
        effectiveObjectsPath == snapshot.entry.objectsPath) {
      return snapshot.entry;
    }
    return ElementsManifestEntry(
      id: snapshot.entry.id,
      title: snapshot.entry.title,
      category: snapshot.entry.category,
      tags: snapshot.entry.tags,
      createdAt: snapshot.entry.createdAt,
      updatedAt: snapshot.entry.updatedAt,
      width: snapshot.entry.width,
      height: snapshot.entry.height,
      strokeCount: snapshot.entry.strokeCount,
      objectCount: snapshot.entry.objectCount,
      inkPath: effectiveInkPath,
      inkSha256: snapshot.entry.inkSha256,
      objectsPath: effectiveObjectsPath,
      objectsSha256: snapshot.entry.objectsSha256,
      contentSha256: snapshot.entry.contentSha256,
    );
  }

  Future<bool> uploadRemoteManifest({
    required SyncRemoteProvider provider,
    required Uint8List bytes,
    required bool remoteExisted,
    required String? remoteEtag,
  }) async {
    if (provider case final ConditionalSyncRemoteProvider conditional) {
      if (!remoteExisted) {
        return conditional.uploadFileIfMatch(
          ElementsManifestSecurity.manifestRelPath,
          bytes,
          ifNoneMatch: true,
        );
      }
      if (remoteEtag != null) {
        return conditional.uploadFileIfMatch(
          ElementsManifestSecurity.manifestRelPath,
          bytes,
          ifMatchEtag: remoteEtag,
        );
      }
    }
    await provider.uploadFile(ElementsManifestSecurity.manifestRelPath, bytes);
    return true;
  }

  Future<LocalElementSnapshot?> downloadAndSaveRemoteElement(
    SyncRemoteProvider provider,
    ElementsManifestEntry entry,
    List<String> errors,
  ) async {
    final downloaded = await downloadVerifiedRemoteElement(
      provider,
      entry,
      errors,
    );
    if (downloaded == null) return null;
    return saveAndBuildSnapshot(downloaded);
  }

  Future<ReusableElement?> downloadVerifiedRemoteElement(
    SyncRemoteProvider provider,
    ElementsManifestEntry entry,
    List<String> errors,
  ) async {
    try {
      var strokes = const <Stroke>[];
      if (entry.inkPath != null) {
        final inkBytes = await provider.downloadFile(entry.inkPath!);
        if (inkBytes == null) {
          throw FormatException(
            'Missing remote ink payload "${entry.inkPath}".',
          );
        }
        final actualSha = ElementsManifestSecurity.sha256Hex(inkBytes);
        if (actualSha != entry.inkSha256) {
          throw FormatException(
            'SHA-256 mismatch for "${entry.inkPath}" '
            '(expected ${entry.inkSha256}, got $actualSha).',
          );
        }
        strokes = ElementsManifestSecurity.decodeAndValidateInkBytes(inkBytes);
      }

      var objects = const <PageObject>[];
      if (entry.objectsPath != null) {
        final objBytes = await provider.downloadFile(entry.objectsPath!);
        if (objBytes == null) {
          throw FormatException(
            'Missing remote objects payload "${entry.objectsPath}".',
          );
        }
        final actualSha = ElementsManifestSecurity.sha256Hex(objBytes);
        if (actualSha != entry.objectsSha256) {
          throw FormatException(
            'SHA-256 mismatch for "${entry.objectsPath}" '
            '(expected ${entry.objectsSha256}, got $actualSha).',
          );
        }
        objects = ElementsManifestSecurity.decodeAndValidateObjectsBytes(
          objBytes,
        );
      }

      return ReusableElement(
        id: entry.id,
        title: entry.title,
        category: entry.category,
        tags: entry.tags,
        createdAt: entry.createdAt,
        updatedAt: entry.updatedAt,
        width: entry.width,
        height: entry.height,
        strokes: strokes,
        objects: objects,
      );
    } on Object catch (e, st) {
      _logger.recordError(
        e,
        st,
        context: '$_logSource.downloadElement(${entry.id})',
      );
      errors.add('Failed to download remote element "${entry.id}": $e');
      return null;
    }
  }
}
