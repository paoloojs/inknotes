// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/logging/local_log_service.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../notebook/notebook_autosave_coordinator.dart';
import '../notebook/notebook_hydration_coordinator.dart';
import '../notebook/notebook_page_operations.dart';
import 'notebook_editor_state.dart';

/// Coordinates structural page mutations (insert, duplicate, delete, reorder),
/// per-page metadata & style updates, and image-asset import/resolution.
final class NotebookPageMutationCoordinator {
  NotebookPageMutationCoordinator({
    required this._state,
    required this._notebookId,
    required this._repository,
    required this._autosave,
    required this._hydration,
    required this._uuid,
    required this._attachPage,
    required this._ensurePageLoaded,
    required this._onNotify,
  });

  final NotebookEditorState _state;
  final String? _notebookId;
  final LibraryRepository? _repository;
  final NotebookAutosaveCoordinator _autosave;
  final NotebookHydrationCoordinator _hydration;
  final Uuid _uuid;
  final void Function(EditorPageSession page, {int? insertAt}) _attachPage;
  final Future<void> Function(int index) _ensurePageLoaded;
  final VoidCallback _onNotify;

  bool get _isPersistent => _notebookId != null && _repository != null;

  /// Inserts a new vector page at an explicit [insertIndex] (or relative to
  /// current page when [insertIndex] is omitted) and activates it.
  EditorPageSession addBlankPage({
    PaperTemplate? template,
    PageStyle? style,
    bool afterCurrent = true,
    int? insertIndex,
    double? width,
    double? height,
  }) {
    if (_state.pages.isNotEmpty) {
      _state.currentPage.canvasController.clearLassoSelection();
    }

    final created = NotebookPageOperations.buildBlankPage(
      pages: _state.pages,
      currentPageIndex: _state.currentPageIndex,
      defaultStyle: _state.defaultStyle,
      defaultWidth: _state.defaultPageWidth,
      defaultHeight: _state.defaultPageHeight,
      notebookId: _notebookId,
      cacheBudget: _hydration.cacheBudget,
      uuid: _uuid,
      template: template,
      style: style,
      afterCurrent: afterCurrent,
      insertIndex: insertIndex,
      width: width,
      height: height,
    );

    _attachPage(created.session, insertAt: created.targetIndex);
    _state.currentPageIndex = created.targetIndex;
    _state.navigationRevision++;
    _onNotify();

    if (_isPersistent) {
      final repo = _repository!;
      final nbId = _notebookId!;
      unawaited(
        _autosave.enqueue(
          () => repo.insertPage(
            notebookId: nbId,
            pageId: created.session.id,
            pageIndex: created.targetIndex,
            widthPt: created.width,
            heightPt: created.height,
            style: created.style,
          ),
        ),
      );
    }

    return created.session;
  }

  EditorPageSession addPageBefore(int index) =>
      addBlankPage(insertIndex: index.clamp(0, _state.pages.length));

  EditorPageSession addPageAfter(int index) =>
      addBlankPage(insertIndex: (index + 1).clamp(0, _state.pages.length));

  /// Async duplication helper that forces [ensurePageLoaded] on unhydrated
  /// pages before cloning strokes, objects, rotation, and bookmark state.
  Future<EditorPageSession?> duplicatePageAsync(int index) async {
    if (index < 0 || index >= _state.pages.length) return null;
    final targetId = _state.pages[index].id;
    await _ensurePageLoaded(index);
    if (_state.isDisposed) return null;
    final resolvedIndex = _state.pages.indexWhere((pg) => pg.id == targetId);
    if (resolvedIndex == -1) return null;
    return duplicatePage(resolvedIndex);
  }

  /// Duplicates the page at [index] (strokes, objects, style, rotation,
  /// bookmark, and PDF page reference) right after it. If the source page is
  /// not yet hydrated from disk, forces hydration and backfills the clone.
  EditorPageSession? duplicatePage(int index) {
    if (index < 0 || index >= _state.pages.length) return null;
    final src = _state.pages[index];
    _state.currentPage.canvasController.clearLassoSelection();

    final cloned = NotebookPageOperations.clonePageSession(
      source: src,
      sourceIndex: index,
      isPersistent: _isPersistent,
      notebookId: _notebookId,
      cacheBudget: _hydration.cacheBudget,
      uuid: _uuid,
    );

    _attachPage(cloned.copy, insertAt: cloned.insertIndex);
    _state.currentPageIndex = cloned.insertIndex;
    _state.navigationRevision++;
    _autosave.persistLastOpenedPageIndexIfChanged();
    _onNotify();

    if (_isPersistent) {
      final repo = _repository!;
      final nbId = _notebookId!;
      unawaited(
        _autosave.enqueue(
          () => NotebookPageOperations.persistDuplicatedPage(
            repository: repo,
            notebookId: nbId,
            source: src,
            copy: cloned.copy,
            copiedStrokes: cloned.copiedStrokes,
            wasUnhydrated: cloned.wasUnhydrated,
            insertIndex: cloned.insertIndex,
            getPages: () => _state.pages,
            ensurePageLoaded: _ensurePageLoaded,
            hydration: _hydration,
            uuid: _uuid,
            isDisposed: () => _state.isDisposed,
          ),
        ),
      );
    }

    return cloned.copy;
  }

  /// Rotates the page at [index] clockwise by 90 degrees and schedules sidecar
  /// persistence.
  void rotatePage90(int index) {
    if (index < 0 || index >= _state.pages.length) return;
    final page = _state.pages[index];
    page.rotationQuarterTurns = NotebookEditorPolicies.nextRotationQuarterTurns(
      page.rotationQuarterTurns,
    );
    page.sidecarRevision.value++;
    _state.templateRevision++;
    _onNotify();
  }

  /// Toggles bookmark state on the page at [index] and schedules sidecar
  /// persistence.
  void toggleBookmark(int index) {
    if (index < 0 || index >= _state.pages.length) return;
    final page = _state.pages[index];
    page.isBookmarked = !page.isBookmarked;
    page.sidecarRevision.value++;
    _onNotify();
  }

  /// Sets or clears the manual outline / TOC heading
  /// (`PageSidecarData.outlineTitle`) on the page at [index] and schedules
  /// sidecar autosave.
  void setPageOutlineTitle(int index, String? title) {
    if (index < 0 || index >= _state.pages.length) return;
    final page = _state.pages[index];
    final next = NotebookEditorPolicies.normalizeOutlineTitle(title);
    if (page.outlineTitle == next) return;
    page.outlineTitle = next;
    page.sidecarRevision.value++;
    _onNotify();
  }

  /// Deletes the page at [index] (soft-deleting to Trash when persistent) and
  /// disposes its ink cache. Replaces the last remaining page with a fresh page.
  void deletePage(int index) {
    if (index < 0 || index >= _state.pages.length) return;

    final removed = _state.pages.removeAt(index);
    final fallbackStyle = removed.style;
    final fallbackDims = NotebookEditorPolicies.resolveReplacementDimensions(
      removed: removed,
      defaultWidth: _state.defaultPageWidth,
      defaultHeight: _state.defaultPageHeight,
    );
    _autosave.detachPageListeners(removed);
    removed.dispose();

    if (_isPersistent) {
      final repo = _repository!;
      final nbId = _notebookId!;
      unawaited(_autosave.enqueue(() => repo.softDeletePage(removed.id, nbId)));
    }

    if (_state.pages.isEmpty) {
      final replacementId = _uuid.v4();
      final replacement = EditorPageSession(
        id: replacementId,
        width: fallbackDims.width,
        height: fallbackDims.height,
        style: fallbackStyle,
        inkFileRelPath: _notebookId != null
            ? PageStorageService.relativeInkPath(_notebookId, replacementId)
            : null,
        isWhiteboard: _state.isWhiteboard,
        cacheBudget: _hydration.cacheBudget,
      );
      _attachPage(replacement);
      _state.currentPageIndex = 0;

      if (_isPersistent) {
        final repo = _repository!;
        final nbId = _notebookId!;
        unawaited(
          _autosave.enqueue(
            () => repo.insertPage(
              notebookId: nbId,
              pageId: replacementId,
              pageIndex: 0,
              widthPt: fallbackDims.width,
              heightPt: fallbackDims.height,
              style: fallbackStyle,
            ),
          ),
        );
      }
    } else {
      _state.currentPageIndex =
          NotebookEditorPolicies.computePostDeletePageIndex(
            deletedIndex: index,
            currentPageIndex: _state.currentPageIndex,
            remainingPageCount: _state.pages.length,
          );
    }

    _state.navigationRevision++;
    _onNotify();
  }

  /// Moves a page from [oldIndex] to [newIndex] and persists the new order.
  void movePage(int oldIndex, int newIndex) {
    if (oldIndex < 0 ||
        oldIndex >= _state.pages.length ||
        newIndex < 0 ||
        newIndex >= _state.pages.length ||
        oldIndex == newIndex) {
      return;
    }
    final activeId = _state.currentPage.id;
    final page = _state.pages.removeAt(oldIndex);
    _state.pages.insert(newIndex, page);
    _state.currentPageIndex = _state.pages.indexWhere(
      (pg) => pg.id == activeId,
    );
    _state.templateRevision++;
    _autosave.persistLastOpenedPageIndexIfChanged();
    _onNotify();

    if (_isPersistent) {
      final repo = _repository!;
      final nbId = _notebookId!;
      final orderedIds = _state.pages.map((e) => e.id).toList(growable: false);
      unawaited(
        _autosave.enqueue(() async {
          try {
            await repo.updatePageOrder(nbId, orderedIds);
          } catch (e, st) {
            LocalLogService.instance.recordError(
              e,
              st,
              context: 'NotebookEditorController.reorderPage',
            );
          }
        }),
      );
    }
  }

  /// Updates the [PageStyle] of any page at [index] and persists it in Drift.
  void setPageStyleAt(int index, PageStyle style) {
    if (index < 0 || index >= _state.pages.length) return;
    final page = _state.pages[index];
    if (page.style == style) return;
    page.style = style;
    _state.templateRevision++;
    _onNotify();

    if (_isPersistent) {
      final repo = _repository!;
      final nbId = _notebookId!;
      final pageId = page.id;
      unawaited(
        _autosave.enqueue(() => repo.updatePageStyle(pageId, nbId, style)),
      );
    }
  }

  /// Imports a local image file, copying it into the notebook's local `assets/`
  /// folder when persistent, and inserts an [ImagePageObject] centered on the
  /// active page.
  Future<ImagePageObject?> importImageToCurrentPage(
    String sourceImagePath,
  ) async {
    if (!_state.hasPages || _state.isDisposed) return null;
    final obj = await NotebookPageOperations.importImageToPage(
      page: _state.currentPage,
      sourceImagePath: sourceImagePath,
      notebookId: _notebookId,
      repository: _repository,
      uuid: _uuid,
      isDisposed: () => _state.isDisposed,
      getPages: () => _state.pages,
    );
    if (obj != null && !_state.isDisposed) {
      _onNotify();
    }
    return obj;
  }

  /// Resolves an [ImagePageObject] to a local [File] for display or PDF export.
  Future<File?> resolveImageFile(ImagePageObject img) =>
      NotebookPageOperations.resolveImageFile(
        image: img,
        notebookId: _notebookId,
        repository: _repository,
      );
}
