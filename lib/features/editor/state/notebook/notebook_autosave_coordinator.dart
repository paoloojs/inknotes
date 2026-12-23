// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../core/logging/local_log_service.dart';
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

  /// One or more pages failed to flush to disk; edits remain queued for retry.
  error,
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
  final Map<String, int> _lastObservedDocRevisionByPageId = <String, int>{};
  final Set<String> _dirtyInkPageIds = <String>{};
  final Set<String> _dirtySidecarPageIds = <String>{};
  final Map<String, int> _latestEnqueuedInkGeneration = <String, int>{};
  final Map<String, int> _latestEnqueuedSidecarGeneration = <String, int>{};

  Timer? _autosaveTimer;
  Future<void> _saveChain = Future<void>.value();
  int _lastSavedPageIndex = -1;
  int _pendingSaveBatches = 0;
  bool _isSaving = false;
  String? _lastSaveError;

  bool get isPersistent => notebookId != null && repository != null;
  bool get isSaving => _isSaving;
  String? get lastSaveError => _lastSaveError;
  bool get hasDirtyPages =>
      _dirtyInkPageIds.isNotEmpty || _dirtySidecarPageIds.isNotEmpty;

  void setLastSavedPageIndex(int index) {
    _lastSavedPageIndex = index;
  }

  /// Appends an async persistence step onto the notebook's serialized save
  /// chain so structural updates (duplication, reorder) never race with
  /// debounced ink/sidecar flushes.
  Future<void> enqueue(Future<void> Function() task) {
    _saveChain = _saveChain.then((_) async {
      try {
        await task();
      } catch (e, st) {
        LocalLogService.instance.recordError(
          e,
          st,
          context: 'NotebookAutosaveCoordinator.enqueue',
        );
      }
    });
    return _saveChain;
  }

  void attachPageListeners(EditorPageSession page) {
    if (!isPersistent) return;

    _lastObservedDocRevisionByPageId[page.id] =
        page.canvasController.document.revision;
    void inkListener() => _scheduleInkAutosave(page);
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
    _lastObservedDocRevisionByPageId.remove(page.id);
    _dirtyInkPageIds.remove(page.id);
    _dirtySidecarPageIds.remove(page.id);
  }

  void _scheduleInkAutosave(EditorPageSession page) {
    if (!isPersistent || _isDisposed()) {
      return;
    }
    final currentRevision = page.canvasController.document.revision;
    if (_isPageHydrating(page.id)) {
      _lastObservedDocRevisionByPageId[page.id] = currentRevision;
      return;
    }
    if (_lastObservedDocRevisionByPageId[page.id] == currentRevision) {
      return;
    }
    _lastObservedDocRevisionByPageId[page.id] = currentRevision;
    _dirtyInkPageIds.add(page.id);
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
      } catch (e, st) {
        LocalLogService.instance.recordError(
          e,
          st,
          context: 'NotebookAutosaveCoordinator.saveLastOpenedPageIndex',
        );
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

  /// Clears the last save error and immediately retries flushing all dirty
  /// pages to disk.
  Future<void> retryPendingSaves() {
    _lastSaveError = null;
    if (!hasDirtyPages && saveStatus.value == NotebookSaveStatus.error) {
      _setSaveStatus(NotebookSaveStatus.saved);
    }
    return flushPendingSaves();
  }

  // `PageInkDocument.strokes` is already an immutable unmodifiable snapshot
  // replaced atomically on every document mutation, so holding the reference
  // is an O(1) snapshot safe across concurrent edits.
  static List<Stroke> _snapshotStrokes(EditorPageSession page) =>
      page.canvasController.document.strokes;

  static PageSidecarData _snapshotSidecar(EditorPageSession page) {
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

  int _nextGeneration(Map<String, int> generations, String pageId) {
    final next = (generations[pageId] ?? 0) + 1;
    generations[pageId] = next;
    return next;
  }

  /// Flushes all modified pages silently to disk (`.ink` + `.json` sidecar +
  /// SQLite), ensuring any dirty unhydrated page hydrates before writing so
  /// existing annotations are never overwritten.
  ///
  /// Immutable snapshots of all dirty hydrated pages are captured synchronously
  /// before any `await` so ongoing main-isolate drawing never races with
  /// isolate-backed encoding. Enqueued generations coalesce superseded
  /// snapshots while preserving strict per-page write ordering on [_saveChain].
  ///
  /// Each page is saved inside an isolated error boundary so a single failing
  /// page re-queues itself for retry without aborting remaining pages or
  /// poisoning [_saveChain].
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

    // Snapshot already-hydrated pages immediately with immutable copies;
    // record unhydrated dirty page IDs so we hydrate-then-merge before saving.
    final inkSnapshots = <String, ({int generation, List<Stroke> strokes})>{};
    final sidecarSnapshots =
        <String, ({int generation, PageSidecarData data})>{};
    final unhydratedDirtyIds = <String>{};
    final unhydratedInkGenerations = <String, int>{};
    final unhydratedSidecarGenerations = <String, int>{};
    for (final page in pages) {
      final isDirtyInk = pendingInkIds.contains(page.id);
      final isDirtySidecar = pendingSidecarIds.contains(page.id);
      if (!isDirtyInk && !isDirtySidecar) continue;
      if (!page.isHydrated) {
        unhydratedDirtyIds.add(page.id);
        if (isDirtyInk) {
          unhydratedInkGenerations[page.id] = _nextGeneration(
            _latestEnqueuedInkGeneration,
            page.id,
          );
        }
        if (isDirtySidecar) {
          unhydratedSidecarGenerations[page.id] = _nextGeneration(
            _latestEnqueuedSidecarGeneration,
            page.id,
          );
        }
        continue;
      }
      if (isDirtyInk && !page.isInkWriteProtected) {
        inkSnapshots[page.id] = (
          generation: _nextGeneration(_latestEnqueuedInkGeneration, page.id),
          strokes: _snapshotStrokes(page),
        );
      } else if (isDirtyInk && page.isInkWriteProtected) {
        LocalLogService.instance.log(
          'Skipped ink autosave for write-protected page ${page.id} to '
          'preserve newer or oversized on-disk .ink payload.',
          level: LogLevel.warn,
          source: 'NotebookAutosaveCoordinator',
        );
      }
      if (isDirtySidecar) {
        sidecarSnapshots[page.id] = (
          generation: _nextGeneration(
            _latestEnqueuedSidecarGeneration,
            page.id,
          ),
          data: _snapshotSidecar(page),
        );
      }
    }

    if (inkSnapshots.isEmpty &&
        sidecarSnapshots.isEmpty &&
        unhydratedDirtyIds.isEmpty) {
      persistLastOpenedPageIndexIfChanged();
      if (_pendingSaveBatches == 0 &&
          !_isDisposed() &&
          !hasDirtyPages &&
          _autosaveTimer == null &&
          saveStatus.value == NotebookSaveStatus.saving) {
        _setSaveStatus(NotebookSaveStatus.saved);
      }
      return _saveChain;
    }

    _pendingSaveBatches++;
    _isSaving = true;
    _setSaveStatus(NotebookSaveStatus.saving);

    _saveChain = _saveChain.then((_) async {
      _setSaveStatus(NotebookSaveStatus.saving);
      var hadFailure = false;
      try {
        for (final id in unhydratedDirtyIds) {
          if (_isDisposed()) break;
          final currentPages = _getPages();
          final idx = currentPages.indexWhere((pg) => pg.id == id);
          if (idx == -1) continue;
          try {
            await _ensurePageLoaded(idx);
            if (_isDisposed()) break;
            final refreshedPages = _getPages();
            final refreshedIdx = refreshedPages.indexWhere((pg) => pg.id == id);
            if (refreshedIdx == -1) continue;
            final page = refreshedPages[refreshedIdx];
            final inkGen = unhydratedInkGenerations[id];
            if (inkGen != null && !page.isInkWriteProtected) {
              inkSnapshots[id] = (
                generation: inkGen,
                strokes: _snapshotStrokes(page),
              );
            } else if (inkGen != null && page.isInkWriteProtected) {
              LocalLogService.instance.log(
                'Skipped post-hydration ink autosave for write-protected page '
                '$id to preserve newer or oversized on-disk .ink payload.',
                level: LogLevel.warn,
                source: 'NotebookAutosaveCoordinator',
              );
            }
            final sidecarGen = unhydratedSidecarGenerations[id];
            if (sidecarGen != null) {
              sidecarSnapshots[id] = (
                generation: sidecarGen,
                data: _snapshotSidecar(page),
              );
            }
          } catch (e) {
            final inkGen = unhydratedInkGenerations[id];
            if (inkGen != null &&
                (_latestEnqueuedInkGeneration[id] ?? 0) == inkGen) {
              _dirtyInkPageIds.add(id);
            }
            final sidecarGen = unhydratedSidecarGenerations[id];
            if (sidecarGen != null &&
                (_latestEnqueuedSidecarGeneration[id] ?? 0) == sidecarGen) {
              _dirtySidecarPageIds.add(id);
            }
            hadFailure = true;
            _lastSaveError = '$e';
            LocalLogService.instance.log(
              'Silent autosave hydration error ($id): $e',
              level: LogLevel.error,
              source: 'NotebookAutosaveCoordinator',
            );
          }
        }
        for (final entry in inkSnapshots.entries) {
          final pageId = entry.key;
          final snapshot = entry.value;
          if ((_latestEnqueuedInkGeneration[pageId] ?? 0) >
              snapshot.generation) {
            continue;
          }
          try {
            await repo.savePageInk(
              notebookId: nbId,
              pageId: pageId,
              strokes: snapshot.strokes,
            );
          } catch (e) {
            if ((_latestEnqueuedInkGeneration[pageId] ?? 0) ==
                snapshot.generation) {
              _dirtyInkPageIds.add(pageId);
            }
            hadFailure = true;
            _lastSaveError = '$e';
            LocalLogService.instance.log(
              'Silent autosave ink error ($pageId): $e',
              level: LogLevel.error,
              source: 'NotebookAutosaveCoordinator',
            );
          }
        }
        for (final entry in sidecarSnapshots.entries) {
          final pageId = entry.key;
          final snapshot = entry.value;
          if ((_latestEnqueuedSidecarGeneration[pageId] ?? 0) >
              snapshot.generation) {
            continue;
          }
          try {
            await repo.savePageSidecar(
              notebookId: nbId,
              pageId: pageId,
              data: snapshot.data,
            );
          } catch (e) {
            if ((_latestEnqueuedSidecarGeneration[pageId] ?? 0) ==
                snapshot.generation) {
              _dirtySidecarPageIds.add(pageId);
            }
            hadFailure = true;
            _lastSaveError = '$e';
            LocalLogService.instance.log(
              'Silent autosave sidecar error ($pageId): $e',
              level: LogLevel.error,
              source: 'NotebookAutosaveCoordinator',
            );
          }
        }
        if (!_isDisposed() && _getCurrentPageIndex() != _lastSavedPageIndex) {
          final targetIndex = _getCurrentPageIndex();
          try {
            await repo.storage.saveLastOpenedPageIndex(nbId, targetIndex);
            _lastSavedPageIndex = targetIndex;
          } catch (e) {
            LocalLogService.instance.log(
              'Session index save warning: $e',
              level: LogLevel.warn,
              source: 'NotebookAutosaveCoordinator',
            );
          }
        }
      } catch (e) {
        hadFailure = true;
        _lastSaveError = '$e';
        LocalLogService.instance.log(
          'Silent autosave warning: $e',
          level: LogLevel.error,
          source: 'NotebookAutosaveCoordinator',
        );
      } finally {
        _pendingSaveBatches--;
        _isSaving = _pendingSaveBatches > 0;
        if (hadFailure) {
          _setSaveStatus(NotebookSaveStatus.error);
        } else if (_pendingSaveBatches == 0 && !_isDisposed()) {
          if (!hasDirtyPages && _autosaveTimer == null) {
            _lastSaveError = null;
            _setSaveStatus(NotebookSaveStatus.saved);
          } else if (_lastSaveError != null && _autosaveTimer == null) {
            _setSaveStatus(NotebookSaveStatus.error);
          }
        }
      }
    });

    return _saveChain;
  }
}
