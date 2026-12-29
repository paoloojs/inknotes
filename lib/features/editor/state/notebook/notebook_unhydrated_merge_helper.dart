// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../core/logging/local_log_service.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';

/// Immutable pre-dispose snapshot of an unhydrated dirty page's in-memory
/// edits, captured synchronously before `NotebookEditorController.dispose()`
/// clears `_state.pages`.
final class UnhydratedDirtyPageSnapshot {
  const UnhydratedDirtyPageSnapshot({
    required this.pageId,
    required this.inkRelPath,
    required this.isInkWriteProtected,
    required this.inkGeneration,
    required this.sidecarGeneration,
    required this.inMemoryStrokes,
    required this.inMemorySidecar,
  });

  factory UnhydratedDirtyPageSnapshot.capture({
    required EditorPageSession page,
    required String notebookId,
    required int? inkGeneration,
    required int? sidecarGeneration,
  }) {
    final rawSidecar = sidecarGeneration != null ? page.toSidecarData() : null;
    return UnhydratedDirtyPageSnapshot(
      pageId: page.id,
      inkRelPath:
          page.inkFileRelPath ??
          PageStorageService.relativeInkPath(notebookId, page.id),
      isInkWriteProtected: page.isInkWriteProtected,
      inkGeneration: inkGeneration,
      sidecarGeneration: sidecarGeneration,
      inMemoryStrokes: inkGeneration != null
          ? page.canvasController.document.strokes
          : const <Stroke>[],
      inMemorySidecar: rawSidecar == null
          ? null
          : PageSidecarData(
              objects: List<PageObject>.unmodifiable(rawSidecar.objects),
              rotationQuarterTurns: rawSidecar.rotationQuarterTurns,
              isBookmarked: rawSidecar.isBookmarked,
              outlineTitle: rawSidecar.outlineTitle,
              isConflictCopy: rawSidecar.isConflictCopy,
              conflictSourcePageIndex: rawSidecar.conflictSourcePageIndex,
            ),
    );
  }

  final String pageId;
  final String inkRelPath;
  final bool isInkWriteProtected;
  final int? inkGeneration;
  final int? sidecarGeneration;
  final List<Stroke> inMemoryStrokes;
  final PageSidecarData? inMemorySidecar;
}

/// Pure disk-merge helper allowing `NotebookAutosaveCoordinator` to flush
/// dirty unhydrated pages safely after `dispose()` without referencing
/// disposed `EditorPageSession` instances or losing existing on-disk payloads.
abstract final class NotebookUnhydratedMergeHelper {
  /// Captures an immutable unmodifiable [PageSidecarData] snapshot from [page].
  static PageSidecarData snapshotSidecar(EditorPageSession page) {
    final raw = page.toSidecarData();
    return PageSidecarData(
      objects: List<PageObject>.unmodifiable(raw.objects),
      rotationQuarterTurns: raw.rotationQuarterTurns,
      isBookmarked: raw.isBookmarked,
      outlineTitle: raw.outlineTitle,
      isConflictCopy: raw.isConflictCopy,
      conflictSourcePageIndex: raw.conflictSourcePageIndex,
    );
  }

  /// Merges [snapshot]'s pre-hydration ink strokes and/or sidecar deltas on top
  /// of the persisted payloads on disk and populates [inkSnapshots] /
  /// [sidecarSnapshots] for the standard save pipeline.
  static Future<void> mergeWithDiskIntoSnapshots({
    required LibraryRepository repository,
    required String notebookId,
    required UnhydratedDirtyPageSnapshot snapshot,
    required Map<String, ({int generation, List<Stroke> strokes})> inkSnapshots,
    required Map<String, ({int generation, PageSidecarData data})>
    sidecarSnapshots,
  }) async {
    final inkGen = snapshot.inkGeneration;
    if (inkGen != null && !snapshot.isInkWriteProtected) {
      final loadResult = await repository.storage.loadPageStrokesWithRecovery(
        snapshot.inkRelPath,
      );
      if (loadResult.unsupportedFormatVersion || loadResult.payloadTooLarge) {
        LocalLogService.instance.log(
          'Skipped post-dispose ink merge for write-protected page '
          '${snapshot.pageId} to preserve newer or oversized on-disk payload.',
          level: LogLevel.warn,
          source: 'NotebookAutosaveCoordinator',
        );
      } else {
        final mergedStrokes = _mergeStrokes(
          diskStrokes: loadResult.strokes,
          inMemoryStrokes: snapshot.inMemoryStrokes,
        );
        inkSnapshots[snapshot.pageId] = (
          generation: inkGen,
          strokes: mergedStrokes,
        );
      }
    }

    final sidecarGen = snapshot.sidecarGeneration;
    final memSidecar = snapshot.inMemorySidecar;
    if (sidecarGen != null && memSidecar != null) {
      final diskSidecar = await repository.loadPageSidecar(
        notebookId: notebookId,
        pageId: snapshot.pageId,
      );
      sidecarSnapshots[snapshot.pageId] = (
        generation: sidecarGen,
        data: mergeSidecars(inMemory: memSidecar, disk: diskSidecar),
      );
    }
  }

  static List<Stroke> _mergeStrokes({
    required List<Stroke> diskStrokes,
    required List<Stroke> inMemoryStrokes,
  }) {
    if (inMemoryStrokes.isEmpty) return diskStrokes;
    if (diskStrokes.isEmpty) return inMemoryStrokes;
    final inMemoryIds = <String>{for (final s in inMemoryStrokes) s.id};
    var maxDiskZ = -1;
    final merged = <Stroke>[];
    for (final s in diskStrokes) {
      if (inMemoryIds.contains(s.id)) continue;
      if (s.zIndex > maxDiskZ) maxDiskZ = s.zIndex;
      merged.add(s);
    }
    var nextZ = maxDiskZ + 1;
    for (final s in inMemoryStrokes) {
      final adjusted = s.zIndex <= maxDiskZ ? s.copyWith(zIndex: nextZ++) : s;
      if (adjusted.zIndex >= nextZ) nextZ = adjusted.zIndex + 1;
      merged.add(adjusted);
    }
    merged.sort((a, b) => a.zIndex.compareTo(b.zIndex));
    return merged;
  }

  /// Combines pre-hydration [inMemory] sidecar deltas with [disk] without
  /// discarding already-persisted objects or metadata.
  static PageSidecarData mergeSidecars({
    required PageSidecarData inMemory,
    required PageSidecarData disk,
  }) {
    final mergedOutline = inMemory.hasOutlineTitle
        ? inMemory.outlineTitle!.trim()
        : disk.outlineTitle;
    final mergedIsConflict = inMemory.isConflictCopy || disk.isConflictCopy;
    final mergedConflictSourceIndex =
        inMemory.conflictSourcePageIndex ?? disk.conflictSourcePageIndex;
    final mergedRotation = inMemory.rotationQuarterTurns != 0
        ? inMemory.rotationQuarterTurns % 4
        : disk.rotationQuarterTurns;
    final mergedBookmarked = inMemory.isBookmarked || disk.isBookmarked;

    if (inMemory.objects.isEmpty) {
      return PageSidecarData(
        objects: disk.objects,
        rotationQuarterTurns: mergedRotation,
        isBookmarked: mergedBookmarked,
        outlineTitle: mergedOutline,
        isConflictCopy: mergedIsConflict,
        conflictSourcePageIndex: mergedConflictSourceIndex,
      );
    }

    final mergedObjects = <PageObject>[...inMemory.objects];
    for (final obj in disk.objects) {
      if (mergedObjects.every((existing) => existing.id != obj.id)) {
        mergedObjects.add(obj);
      }
    }
    mergedObjects.sort((a, b) => a.zIndex.compareTo(b.zIndex));
    return PageSidecarData(
      objects: mergedObjects,
      rotationQuarterTurns: mergedRotation,
      isBookmarked: mergedBookmarked,
      outlineTitle: mergedOutline,
      isConflictCopy: mergedIsConflict,
      conflictSourcePageIndex: mergedConflictSourceIndex,
    );
  }
}
