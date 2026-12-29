// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../library/data/library_repository.dart';
import '../../../library/data/pdf_password_store.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../notebook/notebook_autosave_coordinator.dart';
import '../notebook/notebook_hydration_coordinator.dart';
import '../notebook/notebook_pdf_coordinator.dart';
import 'notebook_editor_state.dart';

/// Coordinates persisted notebook loading, zero-hydration search sidecar reads,
/// lazy hydration delegation, and PDF import orchestration.
final class NotebookLifecycleCoordinator {
  NotebookLifecycleCoordinator({
    required this._state,
    required this._notebookId,
    required this._repository,
    required this._pdfPasswordStore,
    required this._hydration,
    required this._pdf,
    required this._autosave,
    required this._uuid,
    required this._attachPage,
    required this._onNotify,
    required this._onPageCorrupted,
  });

  final NotebookEditorState _state;
  final String? _notebookId;
  final LibraryRepository? _repository;
  final PdfPasswordStore? _pdfPasswordStore;
  final NotebookHydrationCoordinator _hydration;
  final NotebookPdfCoordinator _pdf;
  final NotebookAutosaveCoordinator _autosave;
  final Uuid _uuid;
  final void Function(EditorPageSession page, {int? insertAt}) _attachPage;
  final VoidCallback _onNotify;
  final void Function(PageCorruptionNotice notice) _onPageCorrupted;

  bool get _isPersistent => _notebookId != null && _repository != null;

  void _onHydrationMetadataChanged() {
    _state.templateRevision++;
    _onNotify();
  }

  /// Loads persisted notebook metadata, local `source.pdf`, and lightweight page
  /// stubs instantly; hydrates `.ink` and `.json` sidecars lazily ONLY for the
  /// active page and its adjacent `±2` window, restoring `lastOpenedPageIndex`
  /// (or landing directly on [initialPageId] / [initialPageIndex] when supplied).
  Future<void> loadPersistedNotebook({
    required int lazyHydrationRadius,
    String? initialPageId,
    int? initialPageIndex,
  }) async {
    final repo = _repository;
    final nbId = _notebookId;
    if (repo == null || nbId == null) return;

    _state.isLoading = true;
    _state.pdfUnlockCancelled = false;
    _onNotify();

    try {
      final loaded = await _hydration.loadPersistedStubs(
        repository: repo,
        notebookId: nbId,
        fallbackDefaultStyle: _state.defaultStyle,
        pdfCoordinator: _pdf,
        isDisposed: () => _state.isDisposed,
        onOutlineLoaded: _onNotify,
        passwordStore: _pdfPasswordStore,
      );
      if (_state.isDisposed) {
        for (final session in loaded.sessions) {
          session.dispose();
        }
        return;
      }
      _state.pdfUnlockCancelled = loaded.pdfUnlockCancelled;
      if (loaded.title != null) _state.title = loaded.title!;
      if (loaded.defaultStyle != null) {
        _state.defaultStyle = loaded.defaultStyle!;
      }
      if (loaded.notebookType != null) {
        _state.notebookType = loaded.notebookType!;
      }

      for (final session in loaded.sessions) {
        _attachPage(session);
      }
      if (_state.pages.isNotEmpty) {
        final first = _state.pages.first;
        _state.defaultPageWidth = NotebookEditorPolicies.sanitizePageDimension(
          first.width,
          _state.defaultPageWidth,
        );
        _state.defaultPageHeight = NotebookEditorPolicies.sanitizePageDimension(
          first.height,
          _state.defaultPageHeight,
        );
      }

      _state.currentPageIndex = NotebookEditorPolicies.resolveInitialPageIndex(
        pages: _state.pages,
        savedPageIndex: loaded.savedPageIndex,
        initialPageId: initialPageId,
        initialPageIndex: initialPageIndex,
      );
      _autosave.setLastSavedPageIndex(_state.currentPageIndex);

      // Hydrate active page + adjacent ±2 pages before presenting the editor.
      await ensureWindowLoaded(
        _state.currentPageIndex,
        radius: lazyHydrationRadius,
      );
    } finally {
      _state.isLoading = false;
      if (!_state.isDisposed) _onNotify();
    }
  }

  Future<void> ensurePageLoaded(int index) => _hydration.ensurePageLoaded(
    index: index,
    pages: _state.pages,
    notebookId: _notebookId,
    repository: _repository,
    isDisposed: () => _state.isDisposed,
    onMetadataChanged: _onHydrationMetadataChanged,
    onPageCorrupted: _onPageCorrupted,
  );

  Future<void> ensureWindowLoaded(int centerIndex, {required int radius}) =>
      _hydration.ensureWindowLoaded(
        centerIndex: centerIndex,
        radius: radius,
        pages: _state.pages,
        notebookId: _notebookId,
        repository: _repository,
        isDisposed: () => _state.isDisposed,
        onMetadataChanged: _onHydrationMetadataChanged,
        onPageCorrupted: _onPageCorrupted,
      );

  Future<void> ensureAllPageMetadataLoaded() =>
      _hydration.ensureAllPageMetadataLoaded(
        pages: _state.pages,
        notebookId: _notebookId,
        repository: _repository,
        isDisposed: () => _state.isDisposed,
        onMetadataChanged: _onHydrationMetadataChanged,
      );

  Future<void> ensureAllPagesLoaded() => _hydration.ensureAllPagesLoaded(
    pages: _state.pages,
    notebookId: _notebookId,
    repository: _repository,
    isDisposed: () => _state.isDisposed,
    onMetadataChanged: _onHydrationMetadataChanged,
    onPageCorrupted: _onPageCorrupted,
  );

  /// Pure merger combining unsaved pre-hydration in-memory edits on [page] with
  /// persisted [diskSidecar] without mutating [page] or flipping `isHydrated`.
  static PageSidecarData mergeUnhydratedSidecar({
    required EditorPageSession page,
    required PageSidecarData diskSidecar,
  }) {
    final mergedOutline = page.hasOutlineTitle
        ? page.outlineTitle!.trim()
        : diskSidecar.outlineTitle;
    final mergedIsConflict = page.isConflictCopy || diskSidecar.isConflictCopy;
    final mergedConflictSourceIndex =
        page.conflictSourcePageIndex ?? diskSidecar.conflictSourcePageIndex;
    final mergedRotation = page.rotationQuarterTurns != 0
        ? page.rotationQuarterTurns % 4
        : diskSidecar.rotationQuarterTurns;
    final mergedBookmarked = page.isBookmarked || diskSidecar.isBookmarked;

    if (page.objects.isEmpty) {
      return PageSidecarData(
        objects: diskSidecar.objects,
        rotationQuarterTurns: mergedRotation,
        isBookmarked: mergedBookmarked,
        outlineTitle: mergedOutline,
        isConflictCopy: mergedIsConflict,
        conflictSourcePageIndex: mergedConflictSourceIndex,
      );
    }

    final mergedObjects = <PageObject>[...page.objects];
    for (final obj in diskSidecar.objects) {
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

  /// Reads a page's sidecar metadata (outline title & page objects) for
  /// in-notebook search **without** hydrating its `.ink` strokes or altering
  /// [EditorPageSession.isHydrated] / ink cache state.
  Future<PageSidecarData> readPageSidecarForSearch(int index) async {
    if (_state.isDisposed || index < 0 || index >= _state.pages.length) {
      return PageSidecarData.empty;
    }
    final page = _state.pages[index];
    if (page.isHydrated || !_isPersistent) {
      return page.toSidecarData();
    }
    final repo = _repository;
    final nbId = _notebookId;
    if (repo == null || nbId == null) {
      return page.toSidecarData();
    }

    final diskSidecar = await repo.loadPageSidecar(
      notebookId: nbId,
      pageId: page.id,
    );
    if (_state.isDisposed) return PageSidecarData.empty;
    if (page.isHydrated) {
      return page.toSidecarData();
    }

    return mergeUnhydratedSidecar(page: page, diskSidecar: diskSidecar);
  }

  /// Imports a local PDF file via `pdfrx` (PDFium) and mounts every PDF page
  /// as an aligned background page in this notebook.
  Future<int> importPdfFile(String filePath) async {
    _state.isImportingPdf = true;
    _onNotify();

    try {
      final importedSessions = await _pdf.importPdfAsSessions(
        filePath: filePath,
        notebookId: _notebookId,
        repository: _repository,
        cacheBudget: _hydration.cacheBudget,
        uuid: _uuid,
        isDisposed: () => _state.isDisposed,
        onOutlineLoaded: _onNotify,
        passwordStore: _pdfPasswordStore,
      );
      if (_state.isDisposed) {
        for (final s in importedSessions) {
          s.dispose();
        }
        return 0;
      }
      if (importedSessions.isEmpty) return 0;

      if (_state.pages.isNotEmpty) {
        _state.currentPage.canvasController.clearLassoSelection();
      }

      String? starterIdToPurge;
      final int firstImportedIndex;
      if (_state.pages.length == 1 && _state.pages.first.isUntouchedStarter) {
        final starter = _state.pages.removeAt(0);
        _autosave.detachPageListeners(starter);
        starter.dispose();
        if (_isPersistent) {
          starterIdToPurge = starter.id;
        }
        for (final s in importedSessions) {
          _attachPage(s);
        }
        firstImportedIndex = 0;
        if (!_isPersistent) {
          _state.title = p.basenameWithoutExtension(filePath);
        }
      } else {
        firstImportedIndex = _state.pages.length;
        for (final s in importedSessions) {
          _attachPage(s);
        }
      }

      _state.currentPageIndex = firstImportedIndex;
      _state.navigationRevision++;

      if (_isPersistent) {
        final repo = _repository!;
        final nbId = _notebookId!;
        await _autosave.enqueue(() async {
          if (_state.isDisposed) return;
          if (starterIdToPurge != null) {
            await repo.purgePage(starterIdToPurge);
          }
          await _pdf.persistImportedSessions(
            repository: repo,
            notebookId: nbId,
            sessions: importedSessions,
            firstImportedIndex: firstImportedIndex,
          );
        });
        if (_state.isDisposed) return 0;
      }

      return importedSessions.length;
    } finally {
      _state.isImportingPdf = false;
      if (!_state.isDisposed) _onNotify();
    }
  }
}
