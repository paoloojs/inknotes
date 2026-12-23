// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../core/logging/local_log_service.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../../library/data/pdf_password_store.dart';
import '../../../library/domain/notebook.dart';
import '../../../library/domain/page_record.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/page_cache_budget.dart';
import '../../rendering/page_ink_cache.dart';
import 'notebook_pdf_coordinator.dart';

/// Notice emitted when a persisted page `.ink` payload was found corrupt
/// (and either restored from backup or quarantined) or exceeded the safety
/// decompression cap (left untouched on disk) during lazy hydration.
final class PageCorruptionNotice {
  const PageCorruptionNotice({
    required this.pageId,
    required this.pageIndex,
    required this.restoredFromBackup,
    this.quarantinedPath,
    this.payloadTooLarge = false,
    this.maxAllowedBytes,
    this.unsupportedFormatVersion = false,
    this.foundFormatVersion,
    this.maxSupportedFormatVersion,
  });

  final String pageId;
  final int pageIndex;
  final bool restoredFromBackup;
  final String? quarantinedPath;
  final bool payloadTooLarge;
  final int? maxAllowedBytes;
  final bool unsupportedFormatVersion;
  final int? foundFormatVersion;
  final int? maxSupportedFormatVersion;
}

/// Result of loading persisted notebook metadata and lightweight page stubs.
final class LoadedNotebookStubs {
  const LoadedNotebookStubs({
    required this.title,
    required this.defaultStyle,
    required this.sessions,
    required this.savedPageIndex,
    this.notebookType,
    this.pdfUnlockCancelled = false,
  });

  final String? title;
  final PageStyle? defaultStyle;
  final List<EditorPageSession> sessions;
  final int savedPageIndex;
  final NotebookType? notebookType;
  final bool pdfUnlockCancelled;
}

/// Manages lazy `.ink` / `.json` sidecar hydration, deduplicated in-flight
/// loads, and active-window pinning inside [PageCacheBudget].
final class NotebookHydrationCoordinator {
  NotebookHydrationCoordinator({required this.cacheBudget});

  final PageCacheBudget cacheBudget;
  final Map<String, PageRecord> _pageRecordsById = <String, PageRecord>{};
  final Map<String, Future<void>> _inFlightHydrations =
      <String, Future<void>>{};
  final Set<String> _hydratingPageIds = <String>{};
  final Set<String> _metadataLoadedPageIds = <String>{};
  Future<void>? _inFlightMetadataLoad;
  bool _isCoordinatorDisposed = false;

  bool isHydrating(String pageId) => _hydratingPageIds.contains(pageId);

  bool _isStaleOrDisposed(
    EditorPageSession page,
    List<EditorPageSession> pages,
    bool Function() isDisposed,
  ) =>
      _isCoordinatorDisposed ||
      isDisposed() ||
      !pages.any((pg) => identical(pg, page));

  T runWhileHydrating<T>(String pageId, T Function() action) {
    _hydratingPageIds.add(pageId);
    try {
      return action();
    } finally {
      _hydratingPageIds.remove(pageId);
    }
  }

  /// Loads notebook metadata, optional `source.pdf`, active page records, and
  /// `lastOpenedPageIndex`, building lightweight unhydrated [EditorPageSession]
  /// stubs ready to attach to the controller.
  Future<LoadedNotebookStubs> loadPersistedStubs({
    required LibraryRepository repository,
    required String notebookId,
    required PageStyle fallbackDefaultStyle,
    required NotebookPdfCoordinator pdfCoordinator,
    required bool Function() isDisposed,
    required VoidCallback onOutlineLoaded,
    PdfPasswordStore? passwordStore,
  }) async {
    final notebook = await repository.getNotebook(notebookId);
    final effectiveDefaultStyle =
        notebook?.defaultPageStyle ?? fallbackDefaultStyle;

    PdfDocument? sourcePdfDoc;
    var pdfUnlockCancelled = false;
    if (notebook?.sourcePdfRelPath != null) {
      try {
        sourcePdfDoc = await pdfCoordinator.openSourcePdfIfExists(
          repository: repository,
          sourcePdfRelPath: notebook!.sourcePdfRelPath!,
          isDisposed: isDisposed,
          onOutlineLoaded: onOutlineLoaded,
          passwordStore: passwordStore ?? repository.pdfPasswordStore,
          documentTitle: notebook.title,
        );
      } on PdfPasswordException {
        pdfUnlockCancelled = true;
      }
    }

    var records = await repository.getActivePages(notebookId);
    if (records.isEmpty) {
      final starter = await repository.insertPage(
        notebookId: notebookId,
        pageIndex: 0,
        style: effectiveDefaultStyle,
      );
      records = [starter];
    }

    final isWhiteboard = notebook?.notebookType == NotebookType.whiteboard;
    _pageRecordsById.clear();
    final sessions = <EditorPageSession>[];
    for (final record in records) {
      _pageRecordsById[record.id] = record;
      sessions.add(
        EditorPageSession(
          id: record.id,
          width: record.widthPt,
          height: record.heightPt,
          style: record.style,
          pdfDocument: record.hasPdfPage ? sourcePdfDoc : null,
          pdfPageNumber: record.pdfPageNumber,
          inkFileRelPath: record.inkFileRelPath,
          isHydrated: false,
          isWhiteboard: isWhiteboard,
          cacheBudget: cacheBudget,
        ),
      );
    }

    final savedPageIndex = await repository.storage.loadLastOpenedPageIndex(
      notebookId,
    );

    return LoadedNotebookStubs(
      title: notebook?.title,
      defaultStyle: notebook?.defaultPageStyle,
      sessions: sessions,
      savedPageIndex: savedPageIndex,
      notebookType: notebook?.notebookType,
      pdfUnlockCancelled: pdfUnlockCancelled,
    );
  }

  /// Lazily loads `.ink` strokes and `.json` sidecar from disk for the page at
  /// [index] if not yet hydrated. Safe to call repeatedly (deduplicates
  /// in-flight loads).
  Future<void> ensurePageLoaded({
    required int index,
    required List<EditorPageSession> pages,
    required String? notebookId,
    required LibraryRepository? repository,
    required bool Function() isDisposed,
    required VoidCallback onMetadataChanged,
    void Function(PageCorruptionNotice notice)? onPageCorrupted,
  }) {
    if (notebookId == null ||
        repository == null ||
        _isCoordinatorDisposed ||
        isDisposed() ||
        index < 0 ||
        index >= pages.length) {
      return Future<void>.value();
    }
    final page = pages[index];
    if (page.isHydrated) return Future<void>.value();

    final existing = _inFlightHydrations[page.id];
    if (existing != null) return existing;

    final record = _pageRecordsById[page.id];
    final inkRelPath =
        record?.inkFileRelPath ??
        page.inkFileRelPath ??
        PageStorageService.relativeInkPath(notebookId, page.id);

    final future = () async {
      try {
        final strokesFuture = () async {
          try {
            return await repository.storage.loadPageStrokesWithRecovery(
              inkRelPath,
            );
          } catch (e) {
            LocalLogService.instance.log(
              'Page stroke hydration error (${page.id}): $e',
              level: LogLevel.error,
              source: 'NotebookHydrationCoordinator',
            );
            return const PageInkLoadResult(strokes: <Stroke>[]);
          }
        }();
        final sidecarFuture = () async {
          try {
            return await repository.loadPageSidecar(
              notebookId: notebookId,
              pageId: page.id,
            );
          } catch (e) {
            LocalLogService.instance.log(
              'Page sidecar hydration error (${page.id}): $e',
              level: LogLevel.error,
              source: 'NotebookHydrationCoordinator',
            );
            return PageSidecarData.empty;
          }
        }();

        final loadResult = await strokesFuture;
        final sidecar = await sidecarFuture;
        if (_isStaleOrDisposed(page, pages, isDisposed) || page.isHydrated) {
          return;
        }
        final liveIndex = pages.indexWhere((pg) => identical(pg, page));
        if (liveIndex == -1) return;

        if (loadResult.unsupportedFormatVersion || loadResult.payloadTooLarge) {
          page.isInkWriteProtected = true;
        }

        final metadataChanged = runWhileHydrating(
          page.id,
          () => page.hydrateFromStorage(
            strokes: loadResult.strokes,
            sidecar: sidecar,
          ),
        );

        if ((loadResult.wasCorrupted ||
                loadResult.payloadTooLarge ||
                loadResult.unsupportedFormatVersion) &&
            !_isStaleOrDisposed(page, pages, isDisposed)) {
          onPageCorrupted?.call(
            PageCorruptionNotice(
              pageId: page.id,
              pageIndex: liveIndex,
              restoredFromBackup: loadResult.restoredFromBackup,
              quarantinedPath: loadResult.quarantinedCorruptPath,
              payloadTooLarge: loadResult.payloadTooLarge,
              maxAllowedBytes: loadResult.maxAllowedBytes,
              unsupportedFormatVersion: loadResult.unsupportedFormatVersion,
              foundFormatVersion: loadResult.unsupportedVersionFound,
              maxSupportedFormatVersion: loadResult.maxSupportedVersion,
            ),
          );
        }

        if (metadataChanged && !_isStaleOrDisposed(page, pages, isDisposed)) {
          onMetadataChanged();
        }
      } catch (e) {
        LocalLogService.instance.log(
          'Page hydration unexpected error (${page.id}): $e',
          level: LogLevel.error,
          source: 'NotebookHydrationCoordinator',
        );
        if (!_isStaleOrDisposed(page, pages, isDisposed) && !page.isHydrated) {
          runWhileHydrating(
            page.id,
            () => page.hydrateFromStorage(
              strokes: const <Stroke>[],
              sidecar: PageSidecarData.empty,
            ),
          );
        }
      } finally {
        unawaited(_inFlightHydrations.remove(page.id));
      }
    }();

    _inFlightHydrations[page.id] = future;
    return future;
  }

  /// Hydrates the active page at [centerIndex] first, followed by adjacent
  /// pages within `[centerIndex - radius, centerIndex + radius]`, and pins the
  /// active page's ink cache inside [cacheBudget].
  Future<void> ensureWindowLoaded({
    required int centerIndex,
    required int radius,
    required List<EditorPageSession> pages,
    required String? notebookId,
    required LibraryRepository? repository,
    required bool Function() isDisposed,
    required VoidCallback onMetadataChanged,
    void Function(PageCorruptionNotice notice)? onPageCorrupted,
  }) async {
    if (pages.isEmpty || _isCoordinatorDisposed || isDisposed()) return;
    final clamped = centerIndex.clamp(0, pages.length - 1);

    updatePinnedCaches(pages, clamped);

    await ensurePageLoaded(
      index: clamped,
      pages: pages,
      notebookId: notebookId,
      repository: repository,
      isDisposed: isDisposed,
      onMetadataChanged: onMetadataChanged,
      onPageCorrupted: onPageCorrupted,
    );
    if (pages.isEmpty || _isCoordinatorDisposed || isDisposed()) return;
    final currentClamped = centerIndex.clamp(0, pages.length - 1);
    final start = (currentClamped - radius).clamp(0, pages.length - 1);
    final end = (currentClamped + radius).clamp(0, pages.length - 1);
    final neighborLoads = <Future<void>>[];
    for (var i = start; i <= end; i++) {
      if (i == currentClamped) continue;
      neighborLoads.add(
        ensurePageLoaded(
          index: i,
          pages: pages,
          notebookId: notebookId,
          repository: repository,
          isDisposed: isDisposed,
          onMetadataChanged: onMetadataChanged,
          onPageCorrupted: onPageCorrupted,
        ),
      );
    }
    if (neighborLoads.isNotEmpty) {
      await Future.wait(neighborLoads);
    }
  }

  /// Loads only `.json` sidecar metadata (`outlineTitle`, `isBookmarked`,
  /// `rotationQuarterTurns`, conflict flags) for every unhydrated page without
  /// reading any `.ink` stroke payloads or flipping `isHydrated`.
  Future<void> ensureAllPageMetadataLoaded({
    required List<EditorPageSession> pages,
    required String? notebookId,
    required LibraryRepository? repository,
    required bool Function() isDisposed,
    required VoidCallback onMetadataChanged,
  }) {
    if (notebookId == null ||
        repository == null ||
        _isCoordinatorDisposed ||
        isDisposed()) {
      return Future<void>.value();
    }
    final existing = _inFlightMetadataLoad;
    if (existing != null) return existing;

    final future = () async {
      var anyChanged = false;
      try {
        for (var i = 0; i < pages.length; i++) {
          if (_isCoordinatorDisposed || isDisposed()) return;
          final page = pages[i];
          if (page.isHydrated || _metadataLoadedPageIds.contains(page.id)) {
            continue;
          }
          try {
            final sidecar = await repository.loadPageSidecar(
              notebookId: notebookId,
              pageId: page.id,
            );
            if (_isStaleOrDisposed(page, pages, isDisposed)) continue;
            _metadataLoadedPageIds.add(page.id);
            if (!page.isHydrated) {
              final changed = runWhileHydrating(
                page.id,
                () => page.applySidecarMetadataOnly(sidecar),
              );
              if (changed) anyChanged = true;
            }
          } catch (e, st) {
            LocalLogService.instance.recordError(
              e,
              st,
              context:
                  'NotebookHydrationCoordinator.ensureAllPageMetadataLoaded(${page.id})',
            );
          }
        }
        if (anyChanged && !_isCoordinatorDisposed && !isDisposed()) {
          onMetadataChanged();
        }
      } finally {
        _inFlightMetadataLoad = null;
      }
    }();

    _inFlightMetadataLoad = future;
    return future;
  }

  /// Forces hydration of every unhydrated page (required before full-notebook
  /// PDF export so annotations on unvisited pages are always included).
  Future<void> ensureAllPagesLoaded({
    required List<EditorPageSession> pages,
    required String? notebookId,
    required LibraryRepository? repository,
    required bool Function() isDisposed,
    required VoidCallback onMetadataChanged,
    void Function(PageCorruptionNotice notice)? onPageCorrupted,
  }) async {
    if (notebookId == null ||
        repository == null ||
        _isCoordinatorDisposed ||
        isDisposed()) {
      return;
    }
    for (var i = 0; i < pages.length; i++) {
      if (_isCoordinatorDisposed || isDisposed()) return;
      if (!pages[i].isHydrated) {
        await ensurePageLoaded(
          index: i,
          pages: pages,
          notebookId: notebookId,
          repository: repository,
          isDisposed: isDisposed,
          onMetadataChanged: onMetadataChanged,
          onPageCorrupted: onPageCorrupted,
        );
      }
    }
  }

  void updatePinnedCaches(List<EditorPageSession> pages, int activeIndex) {
    if (pages.isEmpty) return;
    final clamped = activeIndex.clamp(0, pages.length - 1);
    final pinned = <PageInkCache>[
      pages[clamped].canvasController.inkCache,
      if (clamped > 0) pages[clamped - 1].canvasController.inkCache,
      if (clamped + 1 < pages.length)
        pages[clamped + 1].canvasController.inkCache,
    ];
    cacheBudget.setPinnedCaches(pinned);
  }

  void dispose() {
    _isCoordinatorDisposed = true;
    _inFlightHydrations.clear();
    _metadataLoadedPageIds.clear();
    _inFlightMetadataLoad = null;
    _pageRecordsById.clear();
  }
}
