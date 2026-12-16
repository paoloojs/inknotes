import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../../../core/logging/local_log_service.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/page_storage_service.dart';
import '../../library/data/pdf_password_store.dart';
import '../../library/domain/notebook.dart';
import '../domain/advanced_lasso.dart';
import '../domain/editor_tool_state.dart';
import '../domain/notebook_navigation.dart';
import '../domain/page_model.dart';
import '../domain/page_objects.dart';
import '../rendering/page_cache_budget.dart';
import 'notebook/notebook_autosave_coordinator.dart';
import 'notebook/notebook_hydration_coordinator.dart';
import 'notebook/notebook_page_operations.dart';
import 'notebook/notebook_pdf_coordinator.dart';
import 'tools/lasso_selection_controller.dart';

export 'notebook/notebook_autosave_coordinator.dart' show NotebookSaveStatus;
export 'notebook/notebook_hydration_coordinator.dart' show PageCorruptionNotice;

/// Manages all pages of the currently open notebook, active page navigation,
/// per-page [PageStyle], page objects (shapes/text/images/sticky notes),
/// rotation, bookmarks, PDF document lifecycle (`pdfrx`), and silent
/// background `.ink` + `.json` sidecar + Drift persistence.
final class NotebookEditorController extends ChangeNotifier {
  NotebookEditorController({
    this.notebookId,
    this.title = 'Quaderno senza titolo',
    this._notebookType = NotebookType.notebook,
    PageStyle initialStyle = const PageStyle(),
    PaperTemplate? initialTemplate,
    double initialPageWidth = 595.0,
    double initialPageHeight = 842.0,
    LibraryRepository? repository,
    PdfPasswordStore? pdfPasswordStore,
    this._autosaveDebounce = const Duration(milliseconds: 1200),
    PageCacheBudget? cacheBudget,
  }) : _repository = repository,
       _pdfPasswordStore = pdfPasswordStore ?? repository?.pdfPasswordStore,
       _hydration = NotebookHydrationCoordinator(
         cacheBudget: cacheBudget ?? PageCacheBudget.shared,
       ),
       _defaultStyle = initialTemplate != null
           ? initialStyle.copyWith(template: initialTemplate)
           : initialStyle,
       _defaultPageWidth = initialPageWidth.isFinite && initialPageWidth > 0
           ? initialPageWidth
           : 595.0,
       _defaultPageHeight = initialPageHeight.isFinite && initialPageHeight > 0
           ? initialPageHeight
           : 842.0 {
    _autosave = NotebookAutosaveCoordinator(
      notebookId: notebookId,
      repository: _repository,
      debounce: _autosaveDebounce,
      saveStatus: saveStatus,
      isDisposed: () => _isDisposed,
      getPages: () => _pages,
      getCurrentPageIndex: () => _currentPageIndex,
      isPageHydrating: _hydration.isHydrating,
      ensurePageLoaded: ensurePageLoaded,
    );

    if (!isPersistent) {
      _attachPage(
        EditorPageSession(
          id: _uuid.v4(),
          width: _defaultPageWidth,
          height: _defaultPageHeight,
          style: _defaultStyle,
          isWhiteboard: isWhiteboard,
          cacheBudget: _hydration.cacheBudget,
        ),
      );
    }
  }

  static const Uuid _uuid = Uuid();

  /// Number of adjacent pages on each side of the active page to pre-hydrate
  /// lazily (`±2` window).
  static const int lazyHydrationRadius = 2;

  /// Maximum depth of the internal-link navigation back-stack.
  static const int maxNavigationHistoryLength = 50;

  final String? notebookId;
  final LibraryRepository? _repository;
  final PdfPasswordStore? _pdfPasswordStore;
  final Duration _autosaveDebounce;

  final NotebookHydrationCoordinator _hydration;
  final NotebookPdfCoordinator _pdf = NotebookPdfCoordinator();
  final NotebookLassoClipboard _clipboard = NotebookLassoClipboard();
  late final NotebookAutosaveCoordinator _autosave;

  NotebookType _notebookType;
  PageStyle _defaultStyle;
  double _defaultPageWidth;
  double _defaultPageHeight;
  final List<EditorPageSession> _pages = <EditorPageSession>[];
  final List<NavigationHistoryEntry> _navigationHistory =
      <NavigationHistoryEntry>[];

  String title;
  int _currentPageIndex = 0;
  bool _isLoading = false;
  bool _isImportingPdf = false;
  bool _pdfUnlockCancelled = false;
  bool _isDisposed = false;
  int _templateRevision = 0;
  int _navigationRevision = 0;

  /// Dedicated save-state notifier so the toolbar's discreet save indicator
  /// updates during debounce & disk flush with zero canvas widget rebuilds.
  final ValueNotifier<NotebookSaveStatus> saveStatus =
      ValueNotifier<NotebookSaveStatus>(NotebookSaveStatus.idle);

  /// Latest corruption recovery notice emitted during lazy page hydration so
  /// the editor screen can surface a non-blocking snackbar without rebuilding
  /// the canvas.
  final ValueNotifier<PageCorruptionNotice?> lastCorruptionNotice =
      ValueNotifier<PageCorruptionNotice?>(null);

  bool get isPersistent => notebookId != null && _repository != null;
  NotebookType get notebookType => _notebookType;
  bool get isWhiteboard => _notebookType == NotebookType.whiteboard;
  List<EditorPageSession> get pages =>
      List<EditorPageSession>.unmodifiable(_pages);
  int get pageCount => _pages.length;
  int get currentPageIndex => _currentPageIndex;
  EditorPageSession get currentPage => _pages[_currentPageIndex];
  bool get hasPages => _pages.isNotEmpty;
  bool get isLoading => _isLoading;
  bool get canGoPrevious => _currentPageIndex > 0;
  bool get canGoNext => _currentPageIndex < _pages.length - 1;
  bool get isImportingPdf => _isImportingPdf;
  bool get pdfUnlockCancelled => _pdfUnlockCancelled;
  bool get isSaving => _autosave.isSaving;
  String? get lastSaveError => _autosave.lastSaveError;
  bool get hasDirtyPages => _autosave.hasDirtyPages;
  int get templateRevision => _templateRevision;
  int get navigationRevision => _navigationRevision;
  int get bookmarkedCount => _pages.where((pg) => pg.isBookmarked).length;
  int get hydratedPageCount => _pages.where((pg) => pg.isHydrated).length;
  bool get hasAnyPdfPages => _pages.any((pg) => pg.hasPdf);
  List<NavigationHistoryEntry> get navigationHistory =>
      List<NavigationHistoryEntry>.unmodifiable(_navigationHistory);
  bool get canNavigateBack => _navigationHistory.isNotEmpty;
  NavigationHistoryEntry? get lastNavigationEntry =>
      _navigationHistory.isEmpty ? null : _navigationHistory.last;

  /// Computes the tight union bounds of all strokes and objects on the active
  /// page (or `null` when empty or no pages exist).
  Rect2D? computeCurrentPageContentBounds() =>
      hasPages ? currentPage.computeContentBounds() : null;

  /// Manual outline headings defined by the user on individual pages, in
  /// current notebook page order.
  List<NotebookOutlineItem> get manualOutlineItems =>
      _pdf.buildManualOutlineItems(_pages);

  /// Embedded PDF Table of Contents entries resolved dynamically to current
  /// notebook page indices (survives page reordering and insertions).
  List<NotebookOutlineItem> get pdfOutlineItems =>
      _pdf.buildPdfOutlineItems(_pages);

  @visibleForTesting
  void setPdfOutlineEntriesForTesting(List<PdfOutlineEntry> entries) {
    _pdf.setPdfOutlineEntriesForTesting(entries);
    notifyListeners();
  }

  LassoClipboardData? get lassoClipboard => _clipboard.data;
  bool get hasLassoClipboard => _clipboard.hasData;

  /// Copies the current page's active Lasso selection into the notebook-wide
  /// clipboard so it can be pasted onto the same page or any other page.
  bool copyCurrentPageLasso() {
    if (!hasPages || !_clipboard.copyFrom(currentPage)) return false;
    notifyListeners();
    return true;
  }

  /// Cuts the current page's active Lasso selection (strokes + unlocked
  /// objects) into the notebook-wide clipboard in a single atomic Undo step.
  bool cutCurrentPageLasso() {
    if (!hasPages || !_clipboard.cutFrom(currentPage)) return false;
    notifyListeners();
    return true;
  }

  /// Pastes the notebook-wide Lasso clipboard onto the currently active page
  /// as a single atomic Undo/Redo step.
  bool pasteLassoToCurrentPage() {
    if (!hasPages || !_clipboard.pasteTo(currentPage)) return false;
    notifyListeners();
    return true;
  }

  /// Atomically transfers the active Lasso selection (strokes and unlocked
  /// [PageObject]s) from [sourcePageIndex] to [targetPageIndex] using
  /// [sourceToTargetTransform] (or a pure translation [targetOffset] when
  /// omitted), clamping the landed bounds safely inside non-whiteboard target
  /// pages.
  ///
  /// Locked objects remain untouched on the source page. Both source and target
  /// pages record single atomic Undo/Redo entries, bump their ink/sidecar
  /// revisions for autosave, and [targetPageIndex] becomes active with the
  /// transferred elements immediately selected (without triggering a jarring
  /// scroll jump).
  bool transferLassoSelectionAcrossPages({
    required int sourcePageIndex,
    required int targetPageIndex,
    Transform2D? sourceToTargetTransform,
    Vec2 targetOffset = Vec2.zero,
    List<Stroke>? originalStrokesOverride,
    List<PageObject>? originalObjectsOverride,
  }) {
    if (sourcePageIndex < 0 ||
        sourcePageIndex >= _pages.length ||
        targetPageIndex < 0 ||
        targetPageIndex >= _pages.length ||
        sourcePageIndex == targetPageIndex) {
      return false;
    }

    final sourcePage = _pages[sourcePageIndex];
    final targetPage = _pages[targetPageIndex];
    final sourceCc = sourcePage.canvasController;
    final targetCc = targetPage.canvasController;
    final sourceDoc = sourceCc.document;
    final targetDoc = targetCc.document;

    final origStrokes = <Stroke>[];
    if (originalStrokesOverride != null) {
      for (final s in originalStrokesOverride) {
        if (sourceDoc.strokeById(s.id) != null) {
          origStrokes.add(s);
        }
      }
    } else {
      for (final id in sourceCc.advancedLassoSelection.strokeIds) {
        final s = sourceDoc.strokeById(id);
        if (s != null) origStrokes.add(s);
      }
    }

    final origObjects = <PageObject>[];
    if (originalObjectsOverride != null) {
      for (final o in originalObjectsOverride) {
        if (!o.isLocked && sourcePage.objectById(o.id) != null) {
          origObjects.add(o);
        }
      }
    } else {
      for (final id in sourceCc.advancedLassoSelection.objectIds) {
        final o = sourcePage.objectById(id);
        if (o != null && !o.isLocked) origObjects.add(o);
      }
    }

    if (origStrokes.isEmpty && origObjects.isEmpty) return false;

    origStrokes.sort((a, b) => a.zIndex.compareTo(b.zIndex));
    origObjects.sort((a, b) => a.zIndex.compareTo(b.zIndex));

    final baseTransform =
        sourceToTargetTransform ??
        Transform2D.translation(targetOffset.x, targetOffset.y);

    var landedBounds = Rect2D.empty;
    for (final s in origStrokes) {
      landedBounds = landedBounds.union(s.transformed(baseTransform).bounds);
    }
    for (final o in origObjects) {
      landedBounds = landedBounds.union(
        AdvancedLassoEngine.transformPageObject(o, baseTransform).rotatedBounds,
      );
    }

    var finalTransform = baseTransform;
    if (!targetPage.isWhiteboard && !landedBounds.isEmpty) {
      final clampFix = CrossPageLassoGeometry.clampBoundsDeltaInsidePage(
        bounds: landedBounds,
        pageWidth: targetPage.width,
        pageHeight: targetPage.height,
      );
      if (clampFix != Vec2.zero) {
        finalTransform = baseTransform.compose(
          Transform2D.translation(clampFix.x, clampFix.y),
        );
      }
    }

    if (!targetPage.isHydrated) {
      unawaited(ensurePageLoaded(targetPageIndex));
    }

    final transferredStrokes = <Stroke>[
      for (final s in origStrokes)
        s
            .transformed(finalTransform)
            .copyWith(
              id: targetDoc.strokeById(s.id) == null ? s.id : _uuid.v4(),
              zIndex: targetDoc.allocateZIndex(),
            ),
    ];

    var nextObjZ = targetPage.nextObjectZIndex();
    final transferredObjects = <PageObject>[
      for (final o in origObjects)
        _copyPageObjectWithIdAndZIndex(
          AdvancedLassoEngine.transformPageObject(
            o.copyWithLocked(false),
            finalTransform,
          ),
          id: targetPage.objectById(o.id) == null ? o.id : _uuid.v4(),
          zIndex: nextObjZ++,
        ),
    ];

    final sourceStrokeIds = <String>[for (final s in origStrokes) s.id];
    final sourceObjectIds = <String>[for (final o in origObjects) o.id];
    final targetStrokeIds = <String>[for (final s in transferredStrokes) s.id];
    final targetObjectIds = <String>[for (final o in transferredObjects) o.id];

    // 1. Clear source selection and remove strokes + unlocked objects in ONE
    //    atomic Undo/Redo step (reverting restores exact pre-drag snapshots).
    sourceCc.clearLassoSelection();
    if (origObjects.isEmpty) {
      sourceDoc.removeStrokes(sourceStrokeIds);
    } else {
      final restoredSourceObjects = List<PageObject>.unmodifiable(origObjects);
      sourceDoc.removeStrokesWithCustomAction(
        strokeIds: sourceStrokeIds,
        onApply: () {
          sourcePage.removeObjectsByIds(sourceObjectIds);
        },
        onRevert: () {
          sourcePage.restoreObjects(restoredSourceObjects);
        },
      );
    }
    sourceCc.diagnostics.value = sourceCc.diagnostics.value.copyWith(
      strokeCount: sourceDoc.strokeCount,
      cacheRebuilds: sourceCc.inkCache.rebuildCount + 1,
    );
    sourceCc.bumpCommittedLayer();
    sourceCc.notifyActiveLayer();
    sourceCc.notifyToolbar();

    // 2. Insert transformed strokes + objects onto target page in ONE atomic
    //    Undo/Redo step and activate the transferred Lasso selection.
    targetDoc.executeCustomAction(
      onApply: () {
        if (transferredStrokes.isNotEmpty) {
          targetDoc.insertStrokesInternal(transferredStrokes);
        }
        if (transferredObjects.isNotEmpty) {
          targetPage.restoreObjects(transferredObjects);
        }
      },
      onRevert: () {
        if (targetStrokeIds.isNotEmpty) {
          targetDoc.removeStrokeIdsInternal(targetStrokeIds);
        }
        if (targetObjectIds.isNotEmpty) {
          targetPage.removeObjectsByIds(targetObjectIds);
        }
      },
    );
    targetCc.setLassoSelection(
      strokeIds: targetStrokeIds,
      objectIds: targetObjectIds,
    );
    targetCc.diagnostics.value = targetCc.diagnostics.value.copyWith(
      strokeCount: targetDoc.strokeCount,
      cacheRebuilds: targetCc.inkCache.rebuildCount + 1,
    );
    targetCc.bumpCommittedLayer();
    targetCc.notifyToolbar();

    // 3. Switch active page smoothly without jumping the camera or flushing
    //    the newly dirtied pages prematurely.
    if (_currentPageIndex != targetPageIndex) {
      _currentPageIndex = targetPageIndex;
      _autosave.persistLastOpenedPageIndexIfChanged();
      unawaited(ensureWindowLoaded(targetPageIndex));
    }
    notifyListeners();
    return true;
  }

  static PageObject _copyPageObjectWithIdAndZIndex(
    PageObject obj, {
    required String id,
    required int zIndex,
  }) => switch (obj) {
    ShapePageObject s => s.copyWith(id: id, zIndex: zIndex),
    TextPageObject t => t.copyWith(id: id, zIndex: zIndex),
    ImagePageObject img => img.copyWith(id: id, zIndex: zIndex),
    StickyNotePageObject sn => sn.copyWith(id: id, zIndex: zIndex),
    EquationPageObject eq => eq.copyWith(id: id, zIndex: zIndex),
    TapePageObject tape => tape.copyWith(id: id, zIndex: zIndex),
    InternalLinkPageObject link => link.copyWith(id: id, zIndex: zIndex),
  };

  /// Loads persisted notebook metadata, local `source.pdf`, and lightweight page
  /// stubs instantly; hydrates `.ink` and `.json` sidecars lazily ONLY for the
  /// active page and its adjacent `±2` window, restoring `lastOpenedPageIndex`
  /// (or landing directly on [initialPageId] / [initialPageIndex] when supplied).
  Future<void> loadPersistedNotebook({
    String? initialPageId,
    int? initialPageIndex,
  }) async {
    final repo = _repository;
    final nbId = notebookId;
    if (repo == null || nbId == null) return;

    _isLoading = true;
    _pdfUnlockCancelled = false;
    notifyListeners();

    try {
      final loaded = await _hydration.loadPersistedStubs(
        repository: repo,
        notebookId: nbId,
        fallbackDefaultStyle: _defaultStyle,
        pdfCoordinator: _pdf,
        isDisposed: () => _isDisposed,
        onOutlineLoaded: notifyListeners,
        passwordStore: _pdfPasswordStore,
      );
      _pdfUnlockCancelled = loaded.pdfUnlockCancelled;
      if (loaded.title != null) title = loaded.title!;
      if (loaded.defaultStyle != null) _defaultStyle = loaded.defaultStyle!;
      if (loaded.notebookType != null) _notebookType = loaded.notebookType!;

      for (final session in loaded.sessions) {
        _attachPage(session);
      }
      if (_pages.isNotEmpty) {
        final first = _pages.first;
        if (first.width.isFinite && first.width > 0) {
          _defaultPageWidth = first.width;
        }
        if (first.height.isFinite && first.height > 0) {
          _defaultPageHeight = first.height;
        }
      }

      var resolvedInitialIndex = loaded.savedPageIndex;
      final trimmedInitialPageId = initialPageId?.trim();
      if (trimmedInitialPageId != null && trimmedInitialPageId.isNotEmpty) {
        final byId = _pages.indexWhere((pg) => pg.id == trimmedInitialPageId);
        if (byId != -1) {
          resolvedInitialIndex = byId;
        } else if (initialPageIndex != null) {
          resolvedInitialIndex = initialPageIndex;
        }
      } else if (initialPageIndex != null) {
        resolvedInitialIndex = initialPageIndex;
      }

      _currentPageIndex = resolvedInitialIndex.clamp(0, _pages.length - 1);
      _autosave.setLastSavedPageIndex(_currentPageIndex);

      // Hydrate active page + adjacent ±2 pages before presenting the editor.
      await ensureWindowLoaded(_currentPageIndex);
    } finally {
      _isLoading = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  /// Lazily loads `.ink` strokes and `.json` sidecar from disk for the page at
  /// [index] if not yet hydrated. Safe to call repeatedly (deduplicates
  /// in-flight loads).
  Future<void> ensurePageLoaded(int index) => _hydration.ensurePageLoaded(
    index: index,
    pages: _pages,
    notebookId: notebookId,
    repository: _repository,
    isDisposed: () => _isDisposed,
    onMetadataChanged: _onHydrationMetadataChanged,
    onPageCorrupted: _handlePageCorrupted,
  );

  /// Hydrates the active page at [centerIndex] first, followed by adjacent
  /// pages within `[centerIndex - radius, centerIndex + radius]`, and pins the
  /// active page's ink cache inside the shared cache budget.
  Future<void> ensureWindowLoaded(
    int centerIndex, {
    int radius = lazyHydrationRadius,
  }) => _hydration.ensureWindowLoaded(
    centerIndex: centerIndex,
    radius: radius,
    pages: _pages,
    notebookId: notebookId,
    repository: _repository,
    isDisposed: () => _isDisposed,
    onMetadataChanged: _onHydrationMetadataChanged,
    onPageCorrupted: _handlePageCorrupted,
  );

  /// Loads `.json` sidecar metadata (`outlineTitle`, `isBookmarked`,
  /// `rotationQuarterTurns`, conflict flags) for all unhydrated pages without
  /// loading `.ink` strokes into RAM.
  Future<void> ensureAllPageMetadataLoaded() =>
      _hydration.ensureAllPageMetadataLoaded(
        pages: _pages,
        notebookId: notebookId,
        repository: _repository,
        isDisposed: () => _isDisposed,
        onMetadataChanged: _onHydrationMetadataChanged,
      );

  /// Forces hydration of every unhydrated page (required before full-notebook
  /// PDF export so annotations on unvisited pages are always included).
  Future<void> ensureAllPagesLoaded() => _hydration.ensureAllPagesLoaded(
    pages: _pages,
    notebookId: notebookId,
    repository: _repository,
    isDisposed: () => _isDisposed,
    onMetadataChanged: _onHydrationMetadataChanged,
    onPageCorrupted: _handlePageCorrupted,
  );

  /// Reads a page's sidecar metadata (outline title & page objects) for
  /// in-notebook search **without** hydrating its `.ink` strokes or altering
  /// [EditorPageSession.isHydrated] / ink cache state.
  ///
  /// For pages already hydrated in memory (or non-persistent notebooks),
  /// returns the live in-memory snapshot so unsaved edits are reflected
  /// immediately. For unhydrated persistent pages, reads only `<pageId>.json`
  /// from disk and merges any unsaved pre-hydration in-memory edits.
  Future<PageSidecarData> readPageSidecarForSearch(int index) async {
    if (_isDisposed || index < 0 || index >= _pages.length) {
      return PageSidecarData.empty;
    }
    final page = _pages[index];
    if (page.isHydrated || !isPersistent) {
      return page.toSidecarData();
    }
    final repo = _repository;
    final nbId = notebookId;
    if (repo == null || nbId == null) {
      return page.toSidecarData();
    }

    final diskSidecar = await repo.loadPageSidecar(
      notebookId: nbId,
      pageId: page.id,
    );
    if (_isDisposed) return PageSidecarData.empty;
    if (page.isHydrated) {
      return page.toSidecarData();
    }

    final mergedOutline = page.hasOutlineTitle
        ? page.outlineTitle!.trim()
        : diskSidecar.outlineTitle;
    final mergedIsConflict = page.isConflictCopy || diskSidecar.isConflictCopy;
    final mergedConflictSourceIndex =
        page.conflictSourcePageIndex ?? diskSidecar.conflictSourcePageIndex;
    if (page.objects.isEmpty) {
      return PageSidecarData(
        objects: diskSidecar.objects,
        rotationQuarterTurns: page.rotationQuarterTurns != 0
            ? page.rotationQuarterTurns % 4
            : diskSidecar.rotationQuarterTurns,
        isBookmarked: page.isBookmarked || diskSidecar.isBookmarked,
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
      rotationQuarterTurns: page.rotationQuarterTurns != 0
          ? page.rotationQuarterTurns % 4
          : diskSidecar.rotationQuarterTurns,
      isBookmarked: page.isBookmarked || diskSidecar.isBookmarked,
      outlineTitle: mergedOutline,
      isConflictCopy: mergedIsConflict,
      conflictSourcePageIndex: mergedConflictSourceIndex,
    );
  }

  /// Flushes all modified pages silently to disk (`.ink` + `.json` sidecar +
  /// SQLite), ensuring any dirty unhydrated page hydrates before writing so
  /// existing annotations are never overwritten.
  Future<void> flushPendingSaves() => _autosave.flushPendingSaves();

  /// Clears any prior autosave error and retries flushing all dirty pages.
  Future<void> retryPendingSaves() => _autosave.retryPendingSaves();

  void _handlePageCorrupted(PageCorruptionNotice notice) {
    if (!_isDisposed) {
      lastCorruptionNotice.value = notice;
    }
  }

  void _onHydrationMetadataChanged() {
    _templateRevision++;
    notifyListeners();
  }

  void _attachPage(EditorPageSession page, {int? insertAt}) {
    if (insertAt != null) {
      _pages.insert(insertAt, page);
    } else {
      _pages.add(page);
    }
    _autosave.attachPageListeners(page);
  }

  void selectPage(int index) {
    if (index < 0 || index >= _pages.length) return;
    if (index == _currentPageIndex) {
      _navigationRevision++;
      unawaited(ensureWindowLoaded(index));
      notifyListeners();
      return;
    }
    _autosave.flushIfDirty();
    currentPage.canvasController.clearLassoSelection();
    _currentPageIndex = index;
    _navigationRevision++;
    _autosave.persistLastOpenedPageIndexIfChanged();
    unawaited(ensureWindowLoaded(index));
    notifyListeners();
  }

  /// Updates the active page index smoothly during continuous scroll or when
  /// touching another visible page, WITHOUT triggering a camera scroll jump.
  void setCurrentPageIndexFromScroll(int index) {
    if (index < 0 || index >= _pages.length || index == _currentPageIndex) {
      return;
    }
    _autosave.flushIfDirty();
    currentPage.canvasController.clearLassoSelection();
    _currentPageIndex = index;
    _autosave.persistLastOpenedPageIndexIfChanged();
    unawaited(ensureWindowLoaded(index));
    notifyListeners();
  }

  void nextPage() {
    if (canGoNext) selectPage(_currentPageIndex + 1);
  }

  void previousPage() {
    if (canGoPrevious) selectPage(_currentPageIndex - 1);
  }

  /// Jumps to a 1-based page number (`1..pageCount`). Returns `false` if out
  /// of range without mutating the current page.
  bool jumpToPageNumber(int oneBasedPageNumber) {
    if (oneBasedPageNumber < 1 || oneBasedPageNumber > _pages.length) {
      return false;
    }
    selectPage(oneBasedPageNumber - 1);
    return true;
  }

  /// Clears the internal-link navigation back-stack.
  void clearNavigationHistory() {
    if (_navigationHistory.isEmpty) return;
    _navigationHistory.clear();
    notifyListeners();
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

      int? resolvedIndex;
      if (entry.pageId.isNotEmpty) {
        final idx = _pages.indexWhere(
          (pg) => pg.id == entry.pageId && pg.deletedAt == null,
        );
        if (idx != -1) {
          resolvedIndex = idx;
        }
      } else if (entry.pageIndex >= 0 &&
          entry.pageIndex < _pages.length &&
          _pages[entry.pageIndex].deletedAt == null) {
        resolvedIndex = entry.pageIndex;
      }

      if (resolvedIndex != null) {
        selectPage(resolvedIndex);
        return true;
      }
    }

    if (poppedAny) {
      notifyListeners();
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
      currentNotebookId: notebookId,
      currentPages: _pages,
      repository: _repository,
    );
    if (_isDisposed) return result;

    switch (result) {
      case InternalLinkSameNotebookJump(:final targetPageIndex):
        if (hasPages &&
            targetPageIndex >= 0 &&
            targetPageIndex < _pages.length &&
            targetPageIndex != _currentPageIndex) {
          _pushNavigationHistory(
            NavigationHistoryEntry(
              pageId: currentPage.id,
              pageIndex: _currentPageIndex,
              notebookId: notebookId,
              label: currentPage.outlineTitle,
            ),
          );
          selectPage(targetPageIndex);
        }
        return result;
      case InternalLinkCrossNotebookJump():
        if (isPersistent) {
          await flushPendingSaves();
        }
        return result;
      case InternalLinkBroken():
        return result;
    }
  }

  void _pushNavigationHistory(NavigationHistoryEntry entry) {
    _navigationHistory.add(entry);
    if (_navigationHistory.length > maxNavigationHistoryLength) {
      _navigationHistory.removeRange(
        0,
        _navigationHistory.length - maxNavigationHistoryLength,
      );
    }
  }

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
    if (_pages.isNotEmpty) {
      currentPage.canvasController.clearLassoSelection();
    }

    final created = NotebookPageOperations.buildBlankPage(
      pages: _pages,
      currentPageIndex: _currentPageIndex,
      defaultStyle: _defaultStyle,
      defaultWidth: _defaultPageWidth,
      defaultHeight: _defaultPageHeight,
      notebookId: notebookId,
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
    _currentPageIndex = created.targetIndex;
    _navigationRevision++;
    notifyListeners();

    if (isPersistent) {
      final repo = _repository!;
      final nbId = notebookId!;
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
      addBlankPage(insertIndex: index.clamp(0, _pages.length));

  EditorPageSession addPageAfter(int index) =>
      addBlankPage(insertIndex: (index + 1).clamp(0, _pages.length));

  /// Async duplication helper that forces [ensurePageLoaded] on unhydrated
  /// pages before cloning strokes, objects, rotation, and bookmark state.
  Future<EditorPageSession?> duplicatePageAsync(int index) async {
    if (index < 0 || index >= _pages.length) return null;
    await ensurePageLoaded(index);
    if (_isDisposed || index >= _pages.length) return null;
    return duplicatePage(index);
  }

  /// Duplicates the page at [index] (strokes, objects, style, rotation,
  /// bookmark, and PDF page reference) right after it. If the source page is
  /// not yet hydrated from disk, forces hydration and backfills the clone.
  EditorPageSession? duplicatePage(int index) {
    if (index < 0 || index >= _pages.length) return null;
    final src = _pages[index];
    currentPage.canvasController.clearLassoSelection();

    final cloned = NotebookPageOperations.clonePageSession(
      source: src,
      sourceIndex: index,
      isPersistent: isPersistent,
      notebookId: notebookId,
      cacheBudget: _hydration.cacheBudget,
      uuid: _uuid,
    );

    _attachPage(cloned.copy, insertAt: cloned.insertIndex);
    _currentPageIndex = cloned.insertIndex;
    _navigationRevision++;
    _autosave.persistLastOpenedPageIndexIfChanged();
    notifyListeners();

    if (isPersistent) {
      final repo = _repository!;
      final nbId = notebookId!;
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
            getPages: () => _pages,
            ensurePageLoaded: ensurePageLoaded,
            hydration: _hydration,
            uuid: _uuid,
          ),
        ),
      );
    }

    return cloned.copy;
  }

  /// Rotates the page at [index] clockwise by 90 degrees and persists.
  void rotatePage90(int index) {
    if (index < 0 || index >= _pages.length) return;
    final page = _pages[index];
    page.rotationQuarterTurns = (page.rotationQuarterTurns + 1) % 4;
    page.sidecarRevision.value++;
    _templateRevision++;
    notifyListeners();
  }

  /// Toggles bookmark state on the page at [index] and persists.
  void toggleBookmark(int index) {
    if (index < 0 || index >= _pages.length) return;
    final page = _pages[index];
    page.isBookmarked = !page.isBookmarked;
    page.sidecarRevision.value++;
    notifyListeners();
  }

  /// Sets or clears the manual outline / TOC heading
  /// (`PageSidecarData.outlineTitle`) on the page at [index] and schedules
  /// sidecar autosave.
  void setPageOutlineTitle(int index, String? title) {
    if (index < 0 || index >= _pages.length) return;
    final page = _pages[index];
    final normalized = title?.trim();
    final next = (normalized == null || normalized.isEmpty) ? null : normalized;
    if (page.outlineTitle == next) return;
    page.outlineTitle = next;
    page.sidecarRevision.value++;
    notifyListeners();
  }

  /// Deletes the page at [index] (soft-deleting to Trash when persistent) and
  /// disposes its ink cache. Replaces the last remaining page with a fresh page.
  void deletePage(int index) {
    if (index < 0 || index >= _pages.length) return;

    final removed = _pages.removeAt(index);
    final fallbackStyle = removed.style;
    final fallbackWidth =
        removed.visualWidth.isFinite && removed.visualWidth > 0
        ? removed.visualWidth
        : _defaultPageWidth;
    final fallbackHeight =
        removed.visualHeight.isFinite && removed.visualHeight > 0
        ? removed.visualHeight
        : _defaultPageHeight;
    _autosave.detachPageListeners(removed);
    removed.dispose();

    if (isPersistent) {
      final repo = _repository!;
      final nbId = notebookId!;
      unawaited(_autosave.enqueue(() => repo.softDeletePage(removed.id, nbId)));
    }

    if (_pages.isEmpty) {
      final replacementId = _uuid.v4();
      final replacement = EditorPageSession(
        id: replacementId,
        width: fallbackWidth,
        height: fallbackHeight,
        style: fallbackStyle,
        inkFileRelPath: notebookId != null
            ? PageStorageService.relativeInkPath(notebookId!, replacementId)
            : null,
        isWhiteboard: isWhiteboard,
        cacheBudget: _hydration.cacheBudget,
      );
      _attachPage(replacement);
      _currentPageIndex = 0;

      if (isPersistent) {
        final repo = _repository!;
        final nbId = notebookId!;
        unawaited(
          _autosave.enqueue(
            () => repo.insertPage(
              notebookId: nbId,
              pageId: replacementId,
              pageIndex: 0,
              widthPt: fallbackWidth,
              heightPt: fallbackHeight,
              style: fallbackStyle,
            ),
          ),
        );
      }
    } else if (_currentPageIndex >= _pages.length) {
      _currentPageIndex = _pages.length - 1;
    } else if (index < _currentPageIndex) {
      _currentPageIndex--;
    }

    _navigationRevision++;
    notifyListeners();
  }

  /// Moves a page from [oldIndex] to [newIndex] and persists the new order.
  void movePage(int oldIndex, int newIndex) {
    if (oldIndex < 0 ||
        oldIndex >= _pages.length ||
        newIndex < 0 ||
        newIndex >= _pages.length ||
        oldIndex == newIndex) {
      return;
    }
    final activeId = currentPage.id;
    final page = _pages.removeAt(oldIndex);
    _pages.insert(newIndex, page);
    _currentPageIndex = _pages.indexWhere((pg) => pg.id == activeId);
    _templateRevision++;
    _autosave.persistLastOpenedPageIndexIfChanged();
    notifyListeners();

    if (isPersistent) {
      final repo = _repository!;
      final nbId = notebookId!;
      final orderedIds = _pages.map((e) => e.id).toList(growable: false);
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

  /// Changes the vector background template of the currently active page.
  void setCurrentPageTemplate(PaperTemplate template) {
    setCurrentPageStyle(currentPage.style.copyWith(template: template));
  }

  /// Changes the paper background color preset of the currently active page.
  void setCurrentPageBackground(PageBackground background) {
    setCurrentPageStyle(currentPage.style.copyWith(background: background));
  }

  /// Updates the active page's [PageStyle] and persists it in Drift.
  void setCurrentPageStyle(PageStyle style) {
    setPageStyleAt(_currentPageIndex, style);
  }

  /// Updates the [PageStyle] of any page at [index] and persists it in Drift.
  void setPageStyleAt(int index, PageStyle style) {
    if (index < 0 || index >= _pages.length) return;
    final page = _pages[index];
    if (page.style == style) return;
    page.style = style;
    _templateRevision++;
    notifyListeners();

    if (isPersistent) {
      unawaited(_repository!.updatePageStyle(page.id, notebookId!, style));
    }
  }

  /// Imports a local image file, copying it into the notebook's local `assets/`
  /// folder when persistent, and inserts an [ImagePageObject] centered on the
  /// active page.
  Future<ImagePageObject?> importImageToCurrentPage(
    String sourceImagePath,
  ) async {
    if (!hasPages) return null;
    final obj = await NotebookPageOperations.importImageToPage(
      page: currentPage,
      sourceImagePath: sourceImagePath,
      notebookId: notebookId,
      repository: _repository,
      uuid: _uuid,
    );
    notifyListeners();
    return obj;
  }

  /// Resolves an [ImagePageObject] to a local [File] for display or PDF export.
  Future<File?> resolveImageFile(ImagePageObject img) =>
      NotebookPageOperations.resolveImageFile(
        image: img,
        notebookId: notebookId,
        repository: _repository,
      );

  /// Imports a local PDF file via `pdfrx` (PDFium) and mounts every PDF page
  /// as an aligned background page in this notebook.
  Future<int> importPdfFile(String filePath) async {
    _isImportingPdf = true;
    notifyListeners();

    try {
      final importedSessions = await _pdf.importPdfAsSessions(
        filePath: filePath,
        notebookId: notebookId,
        repository: _repository,
        cacheBudget: _hydration.cacheBudget,
        uuid: _uuid,
        isDisposed: () => _isDisposed,
        onOutlineLoaded: notifyListeners,
        passwordStore: _pdfPasswordStore,
      );
      if (importedSessions.isEmpty) return 0;

      if (_pages.isNotEmpty) {
        currentPage.canvasController.clearLassoSelection();
      }

      final int firstImportedIndex;
      if (_pages.length == 1 && _pages.first.isUntouchedStarter) {
        final starter = _pages.removeAt(0);
        _autosave.detachPageListeners(starter);
        starter.dispose();
        if (isPersistent) {
          await _repository!.purgePage(starter.id);
        }
        for (final s in importedSessions) {
          _attachPage(s);
        }
        firstImportedIndex = 0;
        if (!isPersistent) {
          title = p.basenameWithoutExtension(filePath);
        }
      } else {
        firstImportedIndex = _pages.length;
        for (final s in importedSessions) {
          _attachPage(s);
        }
      }

      if (isPersistent) {
        await _pdf.persistImportedSessions(
          repository: _repository!,
          notebookId: notebookId!,
          sessions: importedSessions,
          firstImportedIndex: firstImportedIndex,
        );
      }

      _currentPageIndex = firstImportedIndex;
      _navigationRevision++;
      return importedSessions.length;
    } finally {
      _isImportingPdf = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _autosave.flushOnDisposeIfNeeded();
    _isDisposed = true;
    _autosave.cancelTimer();
    _hydration.dispose();

    for (final page in _pages) {
      _autosave.detachPageListeners(page);
      page.dispose();
    }
    _pages.clear();
    _navigationHistory.clear();

    _pdf.dispose();
    saveStatus.dispose();
    lastCorruptionNotice.dispose();

    super.dispose();
  }
}
