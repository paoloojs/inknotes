// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../library/data/library_repository.dart';
import '../../domain/notebook_navigation.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../notebook/notebook_autosave_coordinator.dart';
import 'notebook_editor_state.dart';

/// Coordinates active-page selection, continuous-scroll page sync, internal
/// hyperlink resolution, and the bounded navigation back-stack.
final class NotebookNavigationCoordinator {
  NotebookNavigationCoordinator({
    required this._state,
    required this._notebookId,
    required this._repository,
    required this._autosave,
    required this._ensureWindowLoaded,
    required this._flushPendingSaves,
    required this._onNotify,
    this.maxHistoryLength = defaultMaxNavigationHistoryLength,
  });

  /// Default maximum depth of the internal-link navigation back-stack.
  static const int defaultMaxNavigationHistoryLength = 50;

  final NotebookEditorState _state;
  final String? _notebookId;
  final LibraryRepository? _repository;
  final NotebookAutosaveCoordinator _autosave;
  final Future<void> Function(int centerIndex) _ensureWindowLoaded;
  final Future<void> Function() _flushPendingSaves;
  final VoidCallback _onNotify;
  final int maxHistoryLength;

  final List<NavigationHistoryEntry> _navigationHistory =
      <NavigationHistoryEntry>[];

  List<NavigationHistoryEntry> get navigationHistory =>
      List<NavigationHistoryEntry>.unmodifiable(_navigationHistory);

  bool get canNavigateBack => _navigationHistory.isNotEmpty;

  NavigationHistoryEntry? get lastNavigationEntry =>
      _navigationHistory.isEmpty ? null : _navigationHistory.last;

  bool get _isPersistent => _notebookId != null && _repository != null;

  /// Resolves a single [NavigationHistoryEntry] against [pages], returning the
  /// target page index if the page is active (non-deleted) or `null` otherwise.
  static int? resolveHistoryEntryIndex(
    NavigationHistoryEntry entry,
    List<EditorPageSession> pages,
  ) {
    if (entry.pageId.isNotEmpty) {
      final idx = pages.indexWhere(
        (pg) => pg.id == entry.pageId && pg.deletedAt == null,
      );
      return idx != -1 ? idx : null;
    }
    if (entry.pageIndex >= 0 &&
        entry.pageIndex < pages.length &&
        pages[entry.pageIndex].deletedAt == null) {
      return entry.pageIndex;
    }
    return null;
  }

  /// Selects the page at [index], flushing dirty edits on the previous page,
  /// clearing its Lasso selection, bumping [NotebookEditorState.navigationRevision],
  /// persisting `lastOpenedPageIndex`, and triggering window hydration.
  void selectPage(int index) {
    if (index < 0 || index >= _state.pages.length) return;
    if (index == _state.currentPageIndex) {
      _state.navigationRevision++;
      unawaited(_ensureWindowLoaded(index));
      _onNotify();
      return;
    }
    _autosave.flushIfDirty();
    _state.currentPage.canvasController.clearLassoSelection();
    _state.currentPageIndex = index;
    _state.navigationRevision++;
    _autosave.persistLastOpenedPageIndexIfChanged();
    unawaited(_ensureWindowLoaded(index));
    _onNotify();
  }

  /// Updates the active page index smoothly during continuous scroll or when
  /// touching another visible page, WITHOUT bumping `navigationRevision` or
  /// triggering a camera scroll jump.
  void setCurrentPageIndexFromScroll(int index) {
    if (index < 0 ||
        index >= _state.pages.length ||
        index == _state.currentPageIndex) {
      return;
    }
    _autosave.flushIfDirty();
    _state.currentPage.canvasController.clearLassoSelection();
    _state.currentPageIndex = index;
    _autosave.persistLastOpenedPageIndexIfChanged();
    unawaited(_ensureWindowLoaded(index));
    _onNotify();
  }

  /// Smoothly activates [targetPageIndex] after a cross-page Lasso transfer
  /// without triggering a camera scroll jump or flushing newly dirtied pages
  /// prematurely.
  void activatePageAfterLassoTransfer(int targetPageIndex) {
    if (_state.currentPageIndex != targetPageIndex) {
      _state.currentPageIndex = targetPageIndex;
      _autosave.persistLastOpenedPageIndexIfChanged();
      unawaited(_ensureWindowLoaded(targetPageIndex));
    }
    _onNotify();
  }

  void nextPage() {
    if (_state.canGoNext) selectPage(_state.currentPageIndex + 1);
  }

  void previousPage() {
    if (_state.canGoPrevious) selectPage(_state.currentPageIndex - 1);
  }

  /// Jumps to a 1-based page number (`1..pageCount`). Returns `false` if out
  /// of range without mutating the current page.
  bool jumpToPageNumber(int oneBasedPageNumber) {
    if (oneBasedPageNumber < 1 || oneBasedPageNumber > _state.pages.length) {
      return false;
    }
    selectPage(oneBasedPageNumber - 1);
    return true;
  }

  /// Clears the internal-link navigation back-stack.
  void clearNavigationHistory() {
    if (_navigationHistory.isEmpty) return;
    _navigationHistory.clear();
    _onNotify();
  }

  /// Pushes [entry] onto the back-stack while enforcing [maxHistoryLength].
  void pushNavigationHistory(NavigationHistoryEntry entry) {
    _navigationHistory.add(entry);
    if (_navigationHistory.length > maxHistoryLength) {
      _navigationHistory.removeRange(
        0,
        _navigationHistory.length - maxHistoryLength,
      );
    }
  }

  /// Navigates back to the most recent valid page stored in
  /// [navigationHistory] without pushing onto the back-stack.
  ///
  /// Skips entries whose target page was deleted and returns `false` if no
  /// valid history target remains.
  bool navigateBack() {
    if (_navigationHistory.isEmpty) return false;
    var poppedAny = false;
    while (_navigationHistory.isNotEmpty) {
      final entry = _navigationHistory.removeLast();
      poppedAny = true;

      final resolvedIndex = resolveHistoryEntryIndex(entry, _state.pages);
      if (resolvedIndex != null) {
        selectPage(resolvedIndex);
        return true;
      }
    }

    if (poppedAny) {
      _onNotify();
    }
    return false;
  }

  /// Resolves and follows an [InternalLinkPageObject].
  ///
  /// For same-notebook targets, pushes the current page onto
  /// [navigationHistory] and selects the destination page. For cross-notebook
  /// targets, flushes pending saves and returns [InternalLinkCrossNotebookJump]
  /// so the caller can open the target notebook. Broken targets return
  /// [InternalLinkBroken] without mutating state.
  Future<InternalLinkResolutionResult> followInternalLink(
    InternalLinkPageObject link,
  ) async {
    final result = await InternalLinkResolver.resolve(
      link: link,
      currentNotebookId: _notebookId,
      currentPages: _state.pages,
      repository: _repository,
    );
    if (_state.isDisposed) return result;

    switch (result) {
      case InternalLinkSameNotebookJump(:final targetPageIndex):
        if (_state.hasPages &&
            targetPageIndex >= 0 &&
            targetPageIndex < _state.pages.length &&
            targetPageIndex != _state.currentPageIndex) {
          pushNavigationHistory(
            NavigationHistoryEntry(
              pageId: _state.currentPage.id,
              pageIndex: _state.currentPageIndex,
              notebookId: _notebookId,
              label: _state.currentPage.outlineTitle,
            ),
          );
          selectPage(targetPageIndex);
        }
        return result;
      case InternalLinkCrossNotebookJump():
        if (_isPersistent) {
          await _flushPendingSaves();
        }
        return result;
      case InternalLinkBroken():
        return result;
    }
  }

  void dispose() {
    _navigationHistory.clear();
  }
}
