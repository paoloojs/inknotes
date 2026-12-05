import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../library/data/library_repository.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';

/// Discrete background autosave status exposed without rebuilding the canvas.
enum NotebookSaveStatus {
  /// No save has occurred yet in this session (or notebook is in-memory only).
  idle,

  /// Edits are queued in the debounce window or actively writing to disk.
  saving,

  /// All pending ink and sidecar edits have been flushed safely to disk.
  saved,
}

/// Manages debounced `.ink` + `.json` sidecar autosave, serialized persistence
/// ordering (`_saveChain`), and `lastOpenedPageIndex` tracking for an open
/// notebook.
final class NotebookAutosaveCoordinator {
  NotebookAutosaveCoordinator({
    required this.notebookId,
    required this.repository,
    required this.debounce,
    required this.saveStatus,
    required this._isDisposed,
    required this._getPages,
    required this._getCurrentPageIndex,
    required this._isPageHydrating,
    required this._ensurePageLoaded,
  });

  final String? notebookId;
  final LibraryRepository? repository;
  final Duration debounce;
  final ValueNotifier<NotebookSaveStatus> saveStatus;

  final bool Function() _isDisposed;
  final List<EditorPageSession> Function() _getPages;
  final int Function() _getCurrentPageIndex;
  final bool Function(String pageId) _isPageHydrating;
  final Future<void> Function(int index) _ensurePageLoaded;

  final Map<String, VoidCallback> _pageInkListeners = <String, VoidCallback>{};
  final Map<String, VoidCallback> _pageSidecarListeners =
      <String, VoidCallback>{};
  final Set<String> _dirtyInkPageIds = <String>{};
  final Set<String> _dirtySidecarPageIds = <String>{};

  Timer? _autosaveTimer;
  Future<void> _saveChain = Future<void>.value();
  int _lastSavedPageIndex = -1;
  bool _isSaving = false;

  bool get isPersistent => notebookId != null && repository != null;
  bool get isSaving => _isSaving;
  bool get hasDirtyPages =>
      _dirtyInkPageIds.isNotEmpty || _dirtySidecarPageIds.isNotEmpty;

  void setLastSavedPageIndex(int index) {
    _lastSavedPageIndex = index;
  }

  /// Appends an async persistence step onto the notebook's serialized save
  /// chain so structural updates (duplication, reorder) never race with
  /// debounced ink/sidecar flushes.
  Future<void> enqueue(Future<void> Function() task) {
    _saveChain = _saveChain.then((_) => task());
    return _saveChain;
  }

  void attachPageListeners(EditorPageSession page) {
    if (!isPersistent) return;

    void inkListener() => _scheduleInkAutosave(page.id);
    _pageInkListeners[page.id] = inkListener;
    page.canvasController.committedLayerVersion.addListener(inkListener);

    void sidecarListener() => _scheduleSidecarAutosave(page.id);
    _pageSidecarListeners[page.id] = sidecarListener;
    page.sidecarRevision.addListener(sidecarListener);
  }

  void detachPageListeners(EditorPageSession page) {
    final inkListener = _pageInkListeners.remove(page.id);
    if (inkListener != null) {
      page.canvasController.committedLayerVersion.removeListener(inkListener);
    }
    final sidecarListener = _pageSidecarListeners.remove(page.id);
    if (sidecarListener != null) {
      page.sidecarRevision.removeListener(sidecarListener);
    }
    _dirtyInkPageIds.remove(page.id);
    _dirtySidecarPageIds.remove(page.id);
  }

  void _scheduleInkAutosave(String pageId) {
    if (!isPersistent || _isDisposed() || _isPageHydrating(pageId)) {
      return;
    }
    _dirtyInkPageIds.add(pageId);
    _setSaveStatus(NotebookSaveStatus.saving);
    _restartAutosaveTimer();
  }

  void _scheduleSidecarAutosave(String pageId) {
    if (!isPersistent || _isDisposed() || _isPageHydrating(pageId)) {
      return;
    }
    _dirtySidecarPageIds.add(pageId);
    _setSaveStatus(NotebookSaveStatus.saving);
    _restartAutosaveTimer();
  }

  void _setSaveStatus(NotebookSaveStatus next) {
    if (!_isDisposed() && saveStatus.value != next) {
      saveStatus.value = next;
    }
  }

  void _restartAutosaveTimer() {
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(debounce, () {
      unawaited(flushPendingSaves());
    });
  }

  void persistLastOpenedPageIndexIfChanged() {
    if (!isPersistent || _isDisposed() || _getPages().isEmpty) return;
    final currentIdx = _getCurrentPageIndex();
    if (currentIdx == _lastSavedPageIndex) return;
    _lastSavedPageIndex = currentIdx;
    final repo = repository!;
    final nbId = notebookId!;
    _saveChain = _saveChain.then((_) async {
      try {
        await repo.storage.saveLastOpenedPageIndex(nbId, currentIdx);
      } catch (e) {
        debugPrint('Session index save warning: $e');
      }
    });
  }

  void flushIfDirty() {
    if (isPersistent && hasDirtyPages) {
      unawaited(flushPendingSaves());
    }
  }

  void flushOnDisposeIfNeeded() {
    if (isPersistent &&
        (hasDirtyPages || _getCurrentPageIndex() != _lastSavedPageIndex)) {
      unawaited(flushPendingSaves());
    }
  }

  void cancelTimer() {
    _autosaveTimer?.cancel();
    _autosaveTimer = null;
  }

  /// Flushes all modified pages silently to disk (`.ink` + `.json` sidecar +
  /// SQLite), ensuring any dirty unhydrated page hydrates before writing so
  /// existing annotations are never overwritten.
  Future<void> flushPendingSaves() {
    if (!isPersistent) return Future<void>.value();
    _autosaveTimer?.cancel();
    _autosaveTimer = null;

    if (!hasDirtyPages) {
      persistLastOpenedPageIndexIfChanged();
      return _saveChain;
    }

    final pendingInkIds = Set<String>.of(_dirtyInkPageIds);
    final pendingSidecarIds = Set<String>.of(_dirtySidecarPageIds);
    _dirtyInkPageIds.clear();
    _dirtySidecarPageIds.clear();

    final repo = repository!;
    final nbId = notebookId!;
    final pages = _getPages();

    // Snapshot already-hydrated pages immediately; record unhydrated dirty
    // page IDs so we hydrate-then-merge before persisting.
    final inkSnapshots = <String, List<Stroke>>{};
    final sidecarSnapshots = <String, PageSidecarData>{};
    final unhydratedDirtyIds = <String>{};
    for (final page in pages) {
      final isDirtyInk = pendingInkIds.contains(page.id);
      final isDirtySidecar = pendingSidecarIds.contains(page.id);
      if (!isDirtyInk && !isDirtySidecar) continue;
      if (!page.isHydrated) {
        unhydratedDirtyIds.add(page.id);
        continue;
      }
      if (isDirtyInk) {
        inkSnapshots[page.id] = List<Stroke>.of(
          page.canvasController.document.strokes,
        );
      }
      if (isDirtySidecar) {
        sidecarSnapshots[page.id] = page.toSidecarData();
      }
    }

    if (inkSnapshots.isEmpty &&
        sidecarSnapshots.isEmpty &&
        unhydratedDirtyIds.isEmpty) {
      persistLastOpenedPageIndexIfChanged();
      return _saveChain;
    }

    _saveChain = _saveChain.then((_) async {
      _isSaving = true;
      _setSaveStatus(NotebookSaveStatus.saving);
      try {
        for (final id in unhydratedDirtyIds) {
          final currentPages = _getPages();
          final idx = currentPages.indexWhere((pg) => pg.id == id);
          if (idx == -1) continue;
          await _ensurePageLoaded(idx);
          final page = currentPages[idx];
          if (pendingInkIds.contains(id)) {
            inkSnapshots[id] = List<Stroke>.of(
              page.canvasController.document.strokes,
            );
          }
          if (pendingSidecarIds.contains(id)) {
            sidecarSnapshots[id] = page.toSidecarData();
          }
        }
        for (final entry in inkSnapshots.entries) {
          await repo.savePageInk(
            notebookId: nbId,
            pageId: entry.key,
            strokes: entry.value,
          );
        }
        for (final entry in sidecarSnapshots.entries) {
          await repo.savePageSidecar(
            notebookId: nbId,
            pageId: entry.key,
            data: entry.value,
          );
        }
        if (!_isDisposed() && _getCurrentPageIndex() != _lastSavedPageIndex) {
          _lastSavedPageIndex = _getCurrentPageIndex();
          await repo.storage.saveLastOpenedPageIndex(nbId, _lastSavedPageIndex);
        }
      } catch (e) {
        debugPrint('Silent autosave warning: $e');
      } finally {
        _isSaving = false;
        if (!_isDisposed() && !hasDirtyPages && _autosaveTimer == null) {
          _setSaveStatus(NotebookSaveStatus.saved);
        }
      }
    });

    return _saveChain;
  }
}
