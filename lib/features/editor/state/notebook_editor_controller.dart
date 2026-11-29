import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/page_storage_service.dart';
import '../../library/domain/page_record.dart';
import '../domain/advanced_lasso.dart';
import '../domain/editor_tool_state.dart';
import '../domain/notebook_navigation.dart';
import '../domain/page_model.dart';
import '../domain/page_objects.dart';
import '../rendering/page_cache_budget.dart';
import '../rendering/page_ink_cache.dart';

/// Discrete background autosave status exposed without rebuilding the canvas.
enum NotebookSaveStatus {
  /// No save has occurred yet in this session (or notebook is in-memory only).
  idle,

  /// Edits are queued in the debounce window or actively writing to disk.
  saving,

  /// All pending ink and sidecar edits have been flushed safely to disk.
  saved,
}

/// Manages all pages of the currently open notebook, active page navigation,
/// per-page [PageStyle], page objects (shapes/text/images/sticky notes),
/// rotation, bookmarks, PDF document lifecycle (`pdfrx`), and silent
/// background `.ink` + `.json` sidecar + Drift persistence.
final class NotebookEditorController extends ChangeNotifier {
  NotebookEditorController({
    this.notebookId,
    this.title = 'Quaderno senza titolo',
    PageStyle initialStyle = const PageStyle(),
    PaperTemplate? initialTemplate,
    this._repository,
    this._autosaveDebounce = const Duration(milliseconds: 350),
    PageCacheBudget? cacheBudget,
  })  : _cacheBudget = cacheBudget ?? PageCacheBudget.shared,
        _defaultStyle = initialTemplate != null
            ? initialStyle.copyWith(template: initialTemplate)
            : initialStyle {
    if (!isPersistent) {
      _attachPage(
        EditorPageSession(
          id: _uuid.v4(),
          style: _defaultStyle,
          cacheBudget: _cacheBudget,
        ),
      );
    }
  }

  static const Uuid _uuid = Uuid();

  /// Number of adjacent pages on each side of the active page to pre-hydrate
  /// lazily (`±2` window).
  static const int lazyHydrationRadius = 2;

  final String? notebookId;
  final LibraryRepository? _repository;
  final Duration _autosaveDebounce;
  final PageCacheBudget _cacheBudget;

  PageStyle _defaultStyle;

  final List<EditorPageSession> _pages = <EditorPageSession>[];
  final List<PdfDocument> _ownedPdfDocuments = <PdfDocument>[];
  final Map<PdfDocument, List<PdfOutlineEntry>> _pdfOutlines =
      <PdfDocument, List<PdfOutlineEntry>>{};
  List<PdfOutlineEntry> _testPdfOutline = const <PdfOutlineEntry>[];
  final Map<String, PageRecord> _pageRecordsById = <String, PageRecord>{};
  final Map<String, Future<void>> _inFlightHydrations =
      <String, Future<void>>{};
  final Set<String> _hydratingPageIds = <String>{};
  final Map<String, VoidCallback> _pageInkListeners = <String, VoidCallback>{};
  final Map<String, VoidCallback> _pageSidecarListeners =
      <String, VoidCallback>{};
  final Set<String> _dirtyInkPageIds = <String>{};
  final Set<String> _dirtySidecarPageIds = <String>{};

  Timer? _autosaveTimer;
  Future<void> _saveChain = Future<void>.value();
  int _lastSavedPageIndex = -1;

  String title;
  int _currentPageIndex = 0;
  bool _isLoading = false;
  bool _isImportingPdf = false;
  bool _isSaving = false;
  bool _isDisposed = false;
  int _templateRevision = 0;
  int _navigationRevision = 0;
  LassoClipboardData? _lassoClipboard;
  String? _lassoClipboardSourcePageId;

  /// Dedicated save-state notifier so the toolbar's discreet save indicator
  /// updates during debounce & disk flush with zero canvas widget rebuilds.
  final ValueNotifier<NotebookSaveStatus> saveStatus =
      ValueNotifier<NotebookSaveStatus>(NotebookSaveStatus.idle);

  bool get isPersistent => notebookId != null && _repository != null;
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
  bool get isSaving => _isSaving;
  int get templateRevision => _templateRevision;
  int get navigationRevision => _navigationRevision;
  int get bookmarkedCount => _pages.where((pg) => pg.isBookmarked).length;
  int get hydratedPageCount => _pages.where((pg) => pg.isHydrated).length;
  bool get hasAnyPdfPages => _pages.any((pg) => pg.hasPdf);

  /// Manual outline headings defined by the user on individual pages, in
  /// current notebook page order.
  List<NotebookOutlineItem> get manualOutlineItems => <NotebookOutlineItem>[
        for (var i = 0; i < _pages.length; i++)
          if (_pages[i].hasOutlineTitle)
            NotebookOutlineItem(
              title: _pages[i].outlineTitle!.trim(),
              pageIndex: i,
              source: OutlineItemSource.manual,
              pageId: _pages[i].id,
            ),
      ];

  /// Embedded PDF Table of Contents entries resolved dynamically to current
  /// notebook page indices (survives page reordering and insertions).
  List<NotebookOutlineItem> get pdfOutlineItems {
    final items = <NotebookOutlineItem>[];

    for (final entry in _pdfOutlines.entries) {
      final doc = entry.key;
      final nodes = entry.value;
      if (nodes.isEmpty) continue;
      final pdfPageToIndex = <int, int>{};
      for (var i = 0; i < _pages.length; i++) {
        final pg = _pages[i];
        if (pg.pdfDocument == doc && pg.pdfPageNumber != null) {
          pdfPageToIndex.putIfAbsent(pg.pdfPageNumber!, () => i);
        }
      }
      for (final node in nodes) {
        final nbIdx = pdfPageToIndex[node.pdfPageNumber];
        if (nbIdx != null) {
          items.add(
            NotebookOutlineItem(
              title: node.title,
              pageIndex: nbIdx,
              depth: node.depth,
              source: OutlineItemSource.pdf,
              pageId: _pages[nbIdx].id,
            ),
          );
        }
      }
    }

    if (_testPdfOutline.isNotEmpty) {
      for (final node in _testPdfOutline) {
        var nbIdx = _pages.indexWhere(
          (pg) => pg.pdfPageNumber == node.pdfPageNumber,
        );
        if (nbIdx == -1 &&
            node.pdfPageNumber >= 1 &&
            node.pdfPageNumber <= _pages.length) {
          nbIdx = node.pdfPageNumber - 1;
        }
        if (nbIdx >= 0 && nbIdx < _pages.length) {
          items.add(
            NotebookOutlineItem(
              title: node.title,
              pageIndex: nbIdx,
              depth: node.depth,
              source: OutlineItemSource.pdf,
              pageId: _pages[nbIdx].id,
            ),
          );
        }
      }
    }

    return items;
  }

  @visibleForTesting
  void setPdfOutlineEntriesForTesting(List<PdfOutlineEntry> entries) {
    _testPdfOutline = List<PdfOutlineEntry>.unmodifiable(entries);
    notifyListeners();
  }

  Future<void> _loadPdfOutlineForDocument(PdfDocument pdfDoc) async {
    try {
      final nodes = await pdfDoc.loadOutline();
      if (_isDisposed) return;
      final flattened = PdfOutlineEntry.flattenNodes(nodes);
      _pdfOutlines[pdfDoc] = flattened;
      if (flattened.isNotEmpty) {
        notifyListeners();
      }
    } catch (e) {
      debugPrint('PDF outline load warning: $e');
    }
  }
  LassoClipboardData? get lassoClipboard => _lassoClipboard;
  bool get hasLassoClipboard =>
      _lassoClipboard != null && _lassoClipboard!.isNotEmpty;

  /// Copies the current page's active Lasso selection into the notebook-wide
  /// clipboard so it can be pasted onto the same page or any other page.
  bool copyCurrentPageLasso() {
    if (!hasPages) return false;
    final data = currentPage.canvasController.copyLassoSelection();
    if (data == null || data.isEmpty) return false;
    _lassoClipboard = data;
    _lassoClipboardSourcePageId = currentPage.id;
    notifyListeners();
    return true;
  }

  /// Cuts the current page's active Lasso selection (strokes + unlocked
  /// objects) into the notebook-wide clipboard in a single atomic Undo step.
  bool cutCurrentPageLasso() {
    if (!hasPages) return false;
    final data = currentPage.canvasController.cutLassoSelection();
    if (data == null || data.isEmpty) return false;
    _lassoClipboard = data;
    _lassoClipboardSourcePageId = currentPage.id;
    notifyListeners();
    return true;
  }

  /// Pastes the notebook-wide Lasso clipboard onto the currently active page
  /// as a single atomic Undo/Redo step.
  bool pasteLassoToCurrentPage() {
    if (!hasPages || !hasLassoClipboard) return false;
    final samePage = _lassoClipboardSourcePageId == currentPage.id;
    final pasted = currentPage.canvasController.pasteLassoClipboard(
      _lassoClipboard!,
      applySamePageOffset: samePage,
    );
    if (pasted) {
      notifyListeners();
    }
    return pasted;
  }

  /// Loads persisted notebook metadata, local `source.pdf`, and lightweight page
  /// stubs instantly; hydrates `.ink` and `.json` sidecars lazily ONLY for the
  /// active page and its adjacent `±2` window, restoring `lastOpenedPageIndex`.
  Future<void> loadPersistedNotebook() async {
    final repo = _repository;
    final nbId = notebookId;
    if (repo == null || nbId == null) return;

    _isLoading = true;
    notifyListeners();

    try {
      final notebook = await repo.getNotebook(nbId);
      if (notebook != null) {
        title = notebook.title;
        _defaultStyle = notebook.defaultPageStyle;
      }

      PdfDocument? sourcePdfDoc;
      if (notebook?.sourcePdfRelPath != null) {
        final pdfFile = await repo.storage.resolveFile(
          notebook!.sourcePdfRelPath!,
        );
        if (await pdfFile.exists()) {
          await pdfrxFlutterInitialize();
          sourcePdfDoc = await PdfDocument.openFile(pdfFile.path);
          _ownedPdfDocuments.add(sourcePdfDoc);
          unawaited(_loadPdfOutlineForDocument(sourcePdfDoc));
        }
      }

      var records = await repo.getActivePages(nbId);
      if (records.isEmpty) {
        final starter = await repo.insertPage(
          notebookId: nbId,
          pageIndex: 0,
          style: _defaultStyle,
        );
        records = [starter];
      }

      _pageRecordsById.clear();
      for (final record in records) {
        _pageRecordsById[record.id] = record;
        final session = EditorPageSession(
          id: record.id,
          width: record.widthPt,
          height: record.heightPt,
          style: record.style,
          pdfDocument: record.hasPdfPage ? sourcePdfDoc : null,
          pdfPageNumber: record.pdfPageNumber,
          inkFileRelPath: record.inkFileRelPath,
          isHydrated: false,
          cacheBudget: _cacheBudget,
        );
        _attachPage(session);
      }

      final savedPageIndex = await repo.storage.loadLastOpenedPageIndex(nbId);
      _currentPageIndex = savedPageIndex.clamp(0, _pages.length - 1);
      _lastSavedPageIndex = _currentPageIndex;

      // Hydrate active page + adjacent ±2 pages before presenting the editor.
      await ensureWindowLoaded(_currentPageIndex);
    } finally {
      _isLoading = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  /// Lazily loads `.ink` strokes and `.json` sidecar from disk for the page at
  /// [index] if not yet hydrated. Safe to call repeatedly (deduplicates in-flight
  /// loads).
  Future<void> ensurePageLoaded(int index) {
    if (!isPersistent || _isDisposed || index < 0 || index >= _pages.length) {
      return Future<void>.value();
    }
    final page = _pages[index];
    if (page.isHydrated) return Future<void>.value();

    final existing = _inFlightHydrations[page.id];
    if (existing != null) return existing;

    final repo = _repository!;
    final nbId = notebookId!;
    final record = _pageRecordsById[page.id];
    final inkRelPath = record?.inkFileRelPath ??
        page.inkFileRelPath ??
        PageStorageService.relativeInkPath(nbId, page.id);

    final future = () async {
      try {
        final strokesFuture = repo.storage.loadPageStrokes(inkRelPath);
        final sidecarFuture = repo.loadPageSidecar(
          notebookId: nbId,
          pageId: page.id,
        );
        final strokes = await strokesFuture;
        final sidecar = await sidecarFuture;
        if (_isDisposed) return;

        _hydratingPageIds.add(page.id);
        bool metadataChanged = false;
        try {
          metadataChanged = page.hydrateFromStorage(
            strokes: strokes,
            sidecar: sidecar,
          );
        } finally {
          _hydratingPageIds.remove(page.id);
        }

        if (metadataChanged && !_isDisposed) {
          _templateRevision++;
          notifyListeners();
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
  /// active page's ink cache inside [_cacheBudget].
  Future<void> ensureWindowLoaded(
    int centerIndex, {
    int radius = lazyHydrationRadius,
  }) async {
    if (_pages.isEmpty || _isDisposed) return;
    final clamped = centerIndex.clamp(0, _pages.length - 1);
    final start = (clamped - radius).clamp(0, _pages.length - 1);
    final end = (clamped + radius).clamp(0, _pages.length - 1);

    _updatePinnedCaches(clamped);

    await ensurePageLoaded(clamped);
    final neighborLoads = <Future<void>>[];
    for (var i = start; i <= end; i++) {
      if (i == clamped) continue;
      neighborLoads.add(ensurePageLoaded(i));
    }
    if (neighborLoads.isNotEmpty) {
      await Future.wait(neighborLoads);
    }
  }

  /// Forces hydration of every unhydrated page (required before full-notebook
  /// PDF export so annotations on unvisited pages are always included).
  Future<void> ensureAllPagesLoaded() async {
    if (!isPersistent || _isDisposed) return;
    for (var i = 0; i < _pages.length; i++) {
      if (!_pages[i].isHydrated) {
        await ensurePageLoaded(i);
      }
    }
  }

  void _updatePinnedCaches(int activeIndex) {
    if (_pages.isEmpty) return;
    final clamped = activeIndex.clamp(0, _pages.length - 1);
    final pinned = <PageInkCache>[
      _pages[clamped].canvasController.inkCache,
      if (clamped > 0) _pages[clamped - 1].canvasController.inkCache,
      if (clamped + 1 < _pages.length)
        _pages[clamped + 1].canvasController.inkCache,
    ];
    _cacheBudget.setPinnedCaches(pinned);
  }

  void _persistLastOpenedPageIndexIfChanged() {
    if (!isPersistent || _isDisposed || _pages.isEmpty) return;
    if (_currentPageIndex == _lastSavedPageIndex) return;
    _lastSavedPageIndex = _currentPageIndex;
    final repo = _repository!;
    final nbId = notebookId!;
    final idx = _currentPageIndex;
    _saveChain = _saveChain.then((_) async {
      try {
        await repo.storage.saveLastOpenedPageIndex(nbId, idx);
      } catch (e) {
        debugPrint('Session index save warning: $e');
      }
    });
  }

  void _attachPage(EditorPageSession page, {int? insertAt}) {
    if (insertAt != null) {
      _pages.insert(insertAt, page);
    } else {
      _pages.add(page);
    }

    if (isPersistent) {
      void inkListener() => _scheduleInkAutosave(page.id);
      _pageInkListeners[page.id] = inkListener;
      page.canvasController.committedLayerVersion.addListener(inkListener);

      void sidecarListener() => _scheduleSidecarAutosave(page.id);
      _pageSidecarListeners[page.id] = sidecarListener;
      page.sidecarRevision.addListener(sidecarListener);
    }
  }

  void _detachPageListener(EditorPageSession page) {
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
    if (!isPersistent || _isDisposed || _hydratingPageIds.contains(pageId)) {
      return;
    }
    _dirtyInkPageIds.add(pageId);
    _setSaveStatus(NotebookSaveStatus.saving);
    _restartAutosaveTimer();
  }

  void _scheduleSidecarAutosave(String pageId) {
    if (!isPersistent || _isDisposed || _hydratingPageIds.contains(pageId)) {
      return;
    }
    _dirtySidecarPageIds.add(pageId);
    _setSaveStatus(NotebookSaveStatus.saving);
    _restartAutosaveTimer();
  }

  void _setSaveStatus(NotebookSaveStatus next) {
    if (!_isDisposed && saveStatus.value != next) {
      saveStatus.value = next;
    }
  }

  void _restartAutosaveTimer() {
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(_autosaveDebounce, () {
      unawaited(flushPendingSaves());
    });
  }

  /// Flushes all modified pages silently to disk (`.ink` + `.json` sidecar + SQLite),
  /// ensuring any dirty unhydrated page hydrates before writing so existing
  /// annotations are never overwritten.
  Future<void> flushPendingSaves() {
    if (!isPersistent) return Future<void>.value();
    _autosaveTimer?.cancel();
    _autosaveTimer = null;

    if (_dirtyInkPageIds.isEmpty && _dirtySidecarPageIds.isEmpty) {
      _persistLastOpenedPageIndexIfChanged();
      return _saveChain;
    }

    final pendingInkIds = Set<String>.of(_dirtyInkPageIds);
    final pendingSidecarIds = Set<String>.of(_dirtySidecarPageIds);
    _dirtyInkPageIds.clear();
    _dirtySidecarPageIds.clear();

    final repo = _repository!;
    final nbId = notebookId!;

    // Snapshot already-hydrated pages immediately; record unhydrated dirty
    // page indices so we hydrate-then-merge before persisting.
    final inkSnapshots = <String, List<Stroke>>{};
    final sidecarSnapshots = <String, PageSidecarData>{};
    final unhydratedDirtyIds = <String>{};
    for (final page in _pages) {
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
      _persistLastOpenedPageIndexIfChanged();
      return _saveChain;
    }

    _saveChain = _saveChain.then((_) async {
      _isSaving = true;
      _setSaveStatus(NotebookSaveStatus.saving);
      try {
        for (final id in unhydratedDirtyIds) {
          final idx = _pages.indexWhere((pg) => pg.id == id);
          if (idx == -1) continue;
          await ensurePageLoaded(idx);
          final page = _pages[idx];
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
        if (!_isDisposed && _currentPageIndex != _lastSavedPageIndex) {
          _lastSavedPageIndex = _currentPageIndex;
          await repo.storage.saveLastOpenedPageIndex(nbId, _currentPageIndex);
        }
      } catch (e) {
        debugPrint('Silent autosave warning: $e');
      } finally {
        _isSaving = false;
        if (!_isDisposed &&
            _dirtyInkPageIds.isEmpty &&
            _dirtySidecarPageIds.isEmpty &&
            _autosaveTimer == null) {
          _setSaveStatus(NotebookSaveStatus.saved);
        }
      }
    });

    return _saveChain;
  }

  void selectPage(int index) {
    if (index < 0 || index >= _pages.length) return;
    if (index == _currentPageIndex) {
      _navigationRevision++;
      unawaited(ensureWindowLoaded(index));
      notifyListeners();
      return;
    }
    if (isPersistent &&
        (_dirtyInkPageIds.isNotEmpty || _dirtySidecarPageIds.isNotEmpty)) {
      unawaited(flushPendingSaves());
    }
    currentPage.canvasController.clearLassoSelection();
    _currentPageIndex = index;
    _navigationRevision++;
    _persistLastOpenedPageIndexIfChanged();
    unawaited(ensureWindowLoaded(index));
    notifyListeners();
  }

  /// Updates the active page index smoothly during continuous scroll or when
  /// touching another visible page, WITHOUT triggering a camera scroll jump.
  void setCurrentPageIndexFromScroll(int index) {
    if (index < 0 || index >= _pages.length || index == _currentPageIndex) {
      return;
    }
    if (isPersistent &&
        (_dirtyInkPageIds.isNotEmpty || _dirtySidecarPageIds.isNotEmpty)) {
      unawaited(flushPendingSaves());
    }
    currentPage.canvasController.clearLassoSelection();
    _currentPageIndex = index;
    _persistLastOpenedPageIndexIfChanged();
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

    final baseStyle = style ??
        (template != null
            ? (_pages.isNotEmpty
                ? currentPage.style.copyWith(template: template)
                : _defaultStyle.copyWith(template: template))
            : (_pages.isEmpty
                ? _defaultStyle
                : (currentPage.hasPdf ? _defaultStyle : currentPage.style)));

    final pageId = _uuid.v4();
    final pageW = width ?? 595.0;
    final pageH = height ?? 842.0;
    final targetIndex = (insertIndex ??
            (_pages.isEmpty
                ? 0
                : (afterCurrent ? _currentPageIndex + 1 : _pages.length)))
        .clamp(0, _pages.length);

    final newPage = EditorPageSession(
      id: pageId,
      width: pageW,
      height: pageH,
      style: baseStyle,
      inkFileRelPath: notebookId != null
          ? PageStorageService.relativeInkPath(notebookId!, pageId)
          : null,
      cacheBudget: _cacheBudget,
    );

    _attachPage(newPage, insertAt: targetIndex);
    _currentPageIndex = targetIndex;
    _navigationRevision++;
    notifyListeners();

    if (isPersistent) {
      unawaited(
        _repository!.insertPage(
          notebookId: notebookId!,
          pageId: pageId,
          pageIndex: targetIndex,
          widthPt: pageW,
          heightPt: pageH,
          style: baseStyle,
        ),
      );
    }

    return newPage;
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
    final wasUnhydrated = !src.isHydrated && isPersistent;
    currentPage.canvasController.clearLassoSelection();

    final newId = _uuid.v4();
    final copiedStrokes = <Stroke>[
      for (final s in src.canvasController.document.strokes)
        s.copyWith(id: _uuid.v4()),
    ];
    final copiedObjects = <PageObject>[
      for (final o in src.objects) o.copyWithId(_uuid.v4()),
    ];

    final insertIndex = index + 1;
    final copy = EditorPageSession(
      id: newId,
      width: src.width,
      height: src.height,
      style: src.style,
      pdfDocument: src.pdfDocument,
      pdfPageNumber: src.pdfPageNumber,
      inkFileRelPath: notebookId != null
          ? PageStorageService.relativeInkPath(notebookId!, newId)
          : null,
      rotationQuarterTurns: src.rotationQuarterTurns,
      isBookmarked: src.isBookmarked,
      outlineTitle: src.outlineTitle,
      initialStrokes: copiedStrokes,
      initialObjects: copiedObjects,
      cacheBudget: _cacheBudget,
    );

    _attachPage(copy, insertAt: insertIndex);
    _currentPageIndex = insertIndex;
    _navigationRevision++;
    _persistLastOpenedPageIndexIfChanged();
    notifyListeners();

    if (isPersistent) {
      final repo = _repository!;
      final nbId = notebookId!;
      _saveChain = _saveChain.then((_) async {
        var finalStrokes = copiedStrokes;
        var finalSidecar = copy.toSidecarData();
        if (wasUnhydrated) {
          final srcIdx = _pages.indexOf(src);
          if (srcIdx != -1) {
            await ensurePageLoaded(srcIdx);
            finalStrokes = <Stroke>[
              for (final s in src.canvasController.document.strokes)
                s.copyWith(id: _uuid.v4()),
            ];
            final clonedObjects = <PageObject>[
              for (final o in src.objects) o.copyWithId(_uuid.v4()),
            ];
            finalSidecar = PageSidecarData(
              objects: clonedObjects,
              rotationQuarterTurns: src.rotationQuarterTurns,
              isBookmarked: src.isBookmarked,
              outlineTitle: src.outlineTitle,
            );
            _hydratingPageIds.add(newId);
            try {
              copy.isHydrated = false;
              copy.hydrateFromStorage(
                strokes: finalStrokes,
                sidecar: finalSidecar,
              );
            } finally {
              _hydratingPageIds.remove(newId);
            }
          }
        }
        await repo.insertPage(
          notebookId: nbId,
          pageId: newId,
          pageIndex: insertIndex,
          widthPt: copy.width,
          heightPt: copy.height,
          style: copy.style,
          pdfPageNumber: copy.pdfPageNumber,
        );
        if (finalStrokes.isNotEmpty) {
          await repo.savePageInk(
            notebookId: nbId,
            pageId: newId,
            strokes: finalStrokes,
          );
        }
        if (!finalSidecar.isEmpty) {
          await repo.savePageSidecar(
            notebookId: nbId,
            pageId: newId,
            data: finalSidecar,
          );
        }
      });
    }

    return copy;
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

  /// Sets or clears the manual outline / TOC heading (`PageSidecarData.outlineTitle`)
  /// on the page at [index] and schedules sidecar autosave.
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
    _detachPageListener(removed);
    removed.dispose();

    if (isPersistent) {
      unawaited(_repository!.softDeletePage(removed.id, notebookId!));
    }

    if (_pages.isEmpty) {
      final replacementId = _uuid.v4();
      final replacement = EditorPageSession(
        id: replacementId,
        style: fallbackStyle,
        inkFileRelPath: notebookId != null
            ? PageStorageService.relativeInkPath(notebookId!, replacementId)
            : null,
        cacheBudget: _cacheBudget,
      );
      _attachPage(replacement);
      _currentPageIndex = 0;

      if (isPersistent) {
        unawaited(
          _repository!.insertPage(
            notebookId: notebookId!,
            pageId: replacementId,
            pageIndex: 0,
            style: fallbackStyle,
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
    _persistLastOpenedPageIndexIfChanged();
    notifyListeners();

    if (isPersistent) {
      final repo = _repository!;
      final nbId = notebookId!;
      final orderedIds = _pages.map((e) => e.id).toList(growable: false);
      _saveChain = _saveChain.then((_) async {
        try {
          await repo.updatePageOrder(nbId, orderedIds);
        } catch (e) {
          debugPrint('Page reorder persist warning: $e');
        }
      });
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
      unawaited(
        _repository!.updatePageStyle(page.id, notebookId!, style),
      );
    }
  }

  /// Imports a local image file, copying it into the notebook's local `assets/`
  /// folder when persistent, and inserts an [ImagePageObject] centered on the
  /// active page.
  Future<ImagePageObject?> importImageToCurrentPage(
    String sourceImagePath,
  ) async {
    if (!hasPages) return null;
    final page = currentPage;

    String relPath = '';
    String? fallbackAbs;
    if (isPersistent) {
      relPath = await _repository!.copyImageForNotebook(
        notebookId: notebookId!,
        sourceImagePath: sourceImagePath,
      );
    } else {
      fallbackAbs = sourceImagePath;
    }

    const defaultW = 240.0;
    const defaultH = 180.0;
    final obj = ImagePageObject(
      id: _uuid.v4(),
      x: ((page.width - defaultW) * 0.5).clamp(16.0, page.width - 60.0),
      y: ((page.height - defaultH) * 0.35).clamp(16.0, page.height - 60.0),
      width: defaultW,
      height: defaultH,
      zIndex: page.nextObjectZIndex(),
      imageRelPath: relPath,
      fallbackAbsPath: fallbackAbs,
    );
    page.addObjectUndoable(obj);
    notifyListeners();
    return obj;
  }

  /// Resolves an [ImagePageObject] to a local [File] for display or PDF export.
  Future<File?> resolveImageFile(ImagePageObject img) async {
    if (isPersistent && img.imageRelPath.isNotEmpty) {
      final f = await _repository!.storage.resolveFile(img.imageRelPath);
      if (await f.exists()) return f;
    }
    final abs = img.fallbackAbsPath;
    if (abs != null && abs.isNotEmpty) {
      final f = File(abs);
      if (await f.exists()) return f;
    }
    return null;
  }

  /// Imports a local PDF file via `pdfrx` (PDFium) and mounts every PDF page
  /// as an aligned background page in this notebook.
  Future<int> importPdfFile(String filePath) async {
    _isImportingPdf = true;
    notifyListeners();

    try {
      await pdfrxFlutterInitialize();

      var effectivePdfPath = filePath;
      if (isPersistent) {
        final repo = _repository!;
        final relPath = await repo.copyPdfForNotebook(
          notebookId: notebookId!,
          sourcePdfPath: filePath,
        );
        effectivePdfPath = (await repo.storage.resolveFile(relPath)).path;
      }

      final pdfDoc = await PdfDocument.openFile(effectivePdfPath);
      if (pdfDoc.pages.isEmpty) {
        await pdfDoc.dispose();
        return 0;
      }

      _ownedPdfDocuments.add(pdfDoc);
      unawaited(_loadPdfOutlineForDocument(pdfDoc));
      if (_pages.isNotEmpty) {
        currentPage.canvasController.clearLassoSelection();
      }

      final importedSessions = <EditorPageSession>[
        for (var i = 0; i < pdfDoc.pages.length; i++)
          () {
            final pageId = _uuid.v4();
            return EditorPageSession(
              id: pageId,
              width: pdfDoc.pages[i].width,
              height: pdfDoc.pages[i].height,
              style: const PageStyle(
                template: PaperTemplate.blank,
                background: PageBackground.white,
              ),
              pdfDocument: pdfDoc,
              pdfPageNumber: i + 1,
              inkFileRelPath: notebookId != null
                  ? PageStorageService.relativeInkPath(notebookId!, pageId)
                  : null,
              cacheBudget: _cacheBudget,
            );
          }(),
      ];

      final int firstImportedIndex;
      if (_pages.length == 1 && _pages.first.isUntouchedStarter) {
        final starter = _pages.removeAt(0);
        _detachPageListener(starter);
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
        final repo = _repository!;
        for (var i = 0; i < importedSessions.length; i++) {
          final session = importedSessions[i];
          await repo.insertPage(
            notebookId: notebookId!,
            pageId: session.id,
            pageIndex: firstImportedIndex + i,
            widthPt: session.width,
            heightPt: session.height,
            style: session.style,
            pdfPageNumber: session.pdfPageNumber,
          );
        }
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
    if (isPersistent &&
        (_dirtyInkPageIds.isNotEmpty ||
            _dirtySidecarPageIds.isNotEmpty ||
            _currentPageIndex != _lastSavedPageIndex)) {
      unawaited(flushPendingSaves());
    }
    _isDisposed = true;
    _autosaveTimer?.cancel();
    _autosaveTimer = null;
    _inFlightHydrations.clear();
    _pageRecordsById.clear();

    for (final page in _pages) {
      _detachPageListener(page);
      page.dispose();
    }
    _pages.clear();

    for (final pdfDoc in _ownedPdfDocuments) {
      pdfDoc.dispose();
    }
    _ownedPdfDocuments.clear();
    _pdfOutlines.clear();
    _testPdfOutline = const <PdfOutlineEntry>[];
    saveStatus.dispose();

    super.dispose();
  }
}
