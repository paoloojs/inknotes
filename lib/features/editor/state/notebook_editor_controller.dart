// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../../library/data/library_repository.dart';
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
import 'notebook_editor/notebook_cross_page_lasso_transfer.dart';
import 'notebook_editor/notebook_editor_state.dart';
import 'notebook_editor/notebook_lifecycle_coordinator.dart';
import 'notebook_editor/notebook_navigation_coordinator.dart';
import 'notebook_editor/notebook_page_mutation_coordinator.dart';

export 'notebook/notebook_autosave_coordinator.dart' show NotebookSaveStatus;
export 'notebook/notebook_hydration_coordinator.dart' show PageCorruptionNotice;

/// Manages all pages of the currently open notebook, active page navigation,
/// per-page [PageStyle], page objects, rotation, bookmarks, PDF lifecycle, and
/// background `.ink` + `.json` sidecar + Drift persistence.
///
/// Thin [ChangeNotifier] facade coordinating collaborators under
/// `state/notebook/` and `state/notebook_editor/`.
final class NotebookEditorController extends ChangeNotifier {
  NotebookEditorController({
    this.notebookId,
    String title = 'Quaderno senza titolo',
    NotebookType notebookType = NotebookType.notebook,
    PageStyle initialStyle = const PageStyle(),
    PaperTemplate? initialTemplate,
    double initialPageWidth = NotebookEditorPolicies.defaultA4Width,
    double initialPageHeight = NotebookEditorPolicies.defaultA4Height,
    LibraryRepository? repository,
    PdfPasswordStore? pdfPasswordStore,
    Duration autosaveDebounce = const Duration(milliseconds: 1200),
    PageCacheBudget? cacheBudget,
  }) : _repository = repository,
       _hydration = NotebookHydrationCoordinator(
         cacheBudget: cacheBudget ?? PageCacheBudget.shared,
       ),
       _state = NotebookEditorState(
         title: title,
         notebookType: notebookType,
         defaultStyle: initialTemplate != null
             ? initialStyle.copyWith(template: initialTemplate)
             : initialStyle,
         defaultPageWidth: initialPageWidth,
         defaultPageHeight: initialPageHeight,
       ) {
    final resolvedPasswordStore =
        pdfPasswordStore ?? repository?.pdfPasswordStore;

    _autosave = NotebookAutosaveCoordinator(
      notebookId: notebookId,
      repository: _repository,
      debounce: autosaveDebounce,
      saveStatus: saveStatus,
      isDisposed: () => _state.isDisposed,
      getPages: () => _state.pages,
      getCurrentPageIndex: () => _state.currentPageIndex,
      isPageHydrating: _hydration.isHydrating,
      ensurePageLoaded: ensurePageLoaded,
    );
    _lifecycle = NotebookLifecycleCoordinator(
      state: _state,
      notebookId: notebookId,
      repository: _repository,
      pdfPasswordStore: resolvedPasswordStore,
      hydration: _hydration,
      pdf: _pdf,
      autosave: _autosave,
      uuid: _uuid,
      attachPage: _attachPage,
      onNotify: notifyListeners,
      onPageCorrupted: _handlePageCorrupted,
    );
    _navigation = NotebookNavigationCoordinator(
      state: _state,
      notebookId: notebookId,
      repository: _repository,
      autosave: _autosave,
      ensureWindowLoaded: ensureWindowLoaded,
      flushPendingSaves: flushPendingSaves,
      onNotify: notifyListeners,
      maxHistoryLength: maxNavigationHistoryLength,
    );
    _mutations = NotebookPageMutationCoordinator(
      state: _state,
      notebookId: notebookId,
      repository: _repository,
      autosave: _autosave,
      hydration: _hydration,
      uuid: _uuid,
      attachPage: _attachPage,
      ensurePageLoaded: ensurePageLoaded,
      onNotify: notifyListeners,
    );

    if (!isPersistent) {
      _attachPage(
        EditorPageSession(
          id: _uuid.v4(),
          width: _state.defaultPageWidth,
          height: _state.defaultPageHeight,
          style: _state.defaultStyle,
          isWhiteboard: isWhiteboard,
          cacheBudget: _hydration.cacheBudget,
        ),
      );
    }
  }

  static const Uuid _uuid = Uuid();

  /// Number of adjacent pages on each side of the active page to pre-hydrate.
  static const int lazyHydrationRadius = 2;

  /// Maximum depth of the internal-link navigation back-stack.
  static const int maxNavigationHistoryLength =
      NotebookNavigationCoordinator.defaultMaxNavigationHistoryLength;

  final String? notebookId;
  final LibraryRepository? _repository;
  final NotebookHydrationCoordinator _hydration;
  final NotebookPdfCoordinator _pdf = NotebookPdfCoordinator();
  final NotebookLassoClipboard _clipboard = NotebookLassoClipboard();
  final NotebookEditorState _state;

  late final NotebookAutosaveCoordinator _autosave;
  late final NotebookLifecycleCoordinator _lifecycle;
  late final NotebookNavigationCoordinator _navigation;
  late final NotebookPageMutationCoordinator _mutations;

  /// Save-state notifier for the toolbar indicator without canvas rebuilds.
  final ValueNotifier<NotebookSaveStatus> saveStatus =
      ValueNotifier<NotebookSaveStatus>(NotebookSaveStatus.idle);

  /// Latest corruption recovery notice emitted during lazy page hydration.
  final ValueNotifier<PageCorruptionNotice?> lastCorruptionNotice =
      ValueNotifier<PageCorruptionNotice?>(null);

  String get title => _state.title;
  set title(String value) => _state.title = value;

  bool get isPersistent => notebookId != null && _repository != null;
  NotebookType get notebookType => _state.notebookType;
  bool get isWhiteboard => _state.isWhiteboard;
  List<EditorPageSession> get pages =>
      List<EditorPageSession>.unmodifiable(_state.pages);
  int get pageCount => _state.pageCount;
  int get currentPageIndex => _state.currentPageIndex;
  EditorPageSession get currentPage => _state.currentPage;
  bool get hasPages => _state.hasPages;
  bool get isLoading => _state.isLoading;
  bool get canGoPrevious => _state.canGoPrevious;
  bool get canGoNext => _state.canGoNext;
  bool get isImportingPdf => _state.isImportingPdf;
  bool get pdfUnlockCancelled => _state.pdfUnlockCancelled;
  bool get isSaving => _autosave.isSaving;
  String? get lastSaveError => _autosave.lastSaveError;
  bool get hasDirtyPages => _autosave.hasDirtyPages;
  int get templateRevision => _state.templateRevision;
  int get navigationRevision => _state.navigationRevision;
  int get bookmarkedCount => _state.bookmarkedCount;
  int get hydratedPageCount => _state.hydratedPageCount;
  bool get hasAnyPdfPages => _state.hasAnyPdfPages;
  List<NavigationHistoryEntry> get navigationHistory =>
      _navigation.navigationHistory;
  bool get canNavigateBack => _navigation.canNavigateBack;
  NavigationHistoryEntry? get lastNavigationEntry =>
      _navigation.lastNavigationEntry;

  /// Tight union bounds of all strokes and objects on the active page.
  Rect2D? computeCurrentPageContentBounds() =>
      _state.computeCurrentPageContentBounds();

  /// Manual outline headings defined by the user in current page order.
  List<NotebookOutlineItem> get manualOutlineItems =>
      _pdf.buildManualOutlineItems(_state.pages);

  /// Embedded PDF outline entries resolved to current notebook page indices.
  List<NotebookOutlineItem> get pdfOutlineItems =>
      _pdf.buildPdfOutlineItems(_state.pages);

  @visibleForTesting
  void setPdfOutlineEntriesForTesting(List<PdfOutlineEntry> entries) {
    _pdf.setPdfOutlineEntriesForTesting(entries);
    notifyListeners();
  }

  LassoClipboardData? get lassoClipboard => _clipboard.data;
  bool get hasLassoClipboard => _clipboard.hasData;

  bool copyCurrentPageLasso() {
    if (!hasPages || !_clipboard.copyFrom(currentPage)) return false;
    notifyListeners();
    return true;
  }

  bool cutCurrentPageLasso() {
    if (!hasPages || !_clipboard.cutFrom(currentPage)) return false;
    notifyListeners();
    return true;
  }

  bool pasteLassoToCurrentPage() {
    if (!hasPages || !_clipboard.pasteTo(currentPage)) return false;
    notifyListeners();
    return true;
  }

  /// Atomically transfers the active Lasso selection across pages.
  bool transferLassoSelectionAcrossPages({
    required int sourcePageIndex,
    required int targetPageIndex,
    Transform2D? sourceToTargetTransform,
    Vec2 targetOffset = Vec2.zero,
    List<Stroke>? originalStrokesOverride,
    List<PageObject>? originalObjectsOverride,
  }) {
    final transferred = NotebookCrossPageLassoTransfer.transfer(
      pages: _state.pages,
      sourcePageIndex: sourcePageIndex,
      targetPageIndex: targetPageIndex,
      uuid: _uuid,
      ensurePageLoaded: ensurePageLoaded,
      sourceToTargetTransform: sourceToTargetTransform,
      targetOffset: targetOffset,
      originalStrokesOverride: originalStrokesOverride,
      originalObjectsOverride: originalObjectsOverride,
    );
    if (!transferred) return false;
    _navigation.activatePageAfterLassoTransfer(targetPageIndex);
    return true;
  }

  Future<void> loadPersistedNotebook({
    String? initialPageId,
    int? initialPageIndex,
  }) => _lifecycle.loadPersistedNotebook(
    lazyHydrationRadius: lazyHydrationRadius,
    initialPageId: initialPageId,
    initialPageIndex: initialPageIndex,
  );

  Future<void> ensurePageLoaded(int index) =>
      _lifecycle.ensurePageLoaded(index);

  Future<void> ensureWindowLoaded(
    int centerIndex, {
    int radius = lazyHydrationRadius,
  }) => _lifecycle.ensureWindowLoaded(centerIndex, radius: radius);

  Future<void> ensureAllPageMetadataLoaded() =>
      _lifecycle.ensureAllPageMetadataLoaded();

  Future<void> ensureAllPagesLoaded() => _lifecycle.ensureAllPagesLoaded();

  Future<PageSidecarData> readPageSidecarForSearch(int index) =>
      _lifecycle.readPageSidecarForSearch(index);

  Future<void> flushPendingSaves() => _autosave.flushPendingSaves();

  @visibleForTesting
  Future<void> get pendingSaveChainForTesting => _autosave.pendingSaveChain;

  Future<void> retryPendingSaves() => _autosave.retryPendingSaves();

  void _handlePageCorrupted(PageCorruptionNotice notice) {
    if (!_state.isDisposed) {
      lastCorruptionNotice.value = notice;
    }
  }

  void _attachPage(EditorPageSession page, {int? insertAt}) {
    if (insertAt != null) {
      _state.pages.insert(insertAt, page);
    } else {
      _state.pages.add(page);
    }
    _autosave.attachPageListeners(page);
  }

  void selectPage(int index) => _navigation.selectPage(index);

  void setCurrentPageIndexFromScroll(int index) =>
      _navigation.setCurrentPageIndexFromScroll(index);

  void nextPage() => _navigation.nextPage();

  void previousPage() => _navigation.previousPage();

  bool jumpToPageNumber(int oneBasedPageNumber) =>
      _navigation.jumpToPageNumber(oneBasedPageNumber);

  void clearNavigationHistory() => _navigation.clearNavigationHistory();

  bool navigateBack() => _navigation.navigateBack();

  Future<InternalLinkResolutionResult> followInternalLink(
    InternalLinkPageObject link,
  ) => _navigation.followInternalLink(link);

  EditorPageSession addBlankPage({
    PaperTemplate? template,
    PageStyle? style,
    bool afterCurrent = true,
    int? insertIndex,
    double? width,
    double? height,
  }) => _mutations.addBlankPage(
    template: template,
    style: style,
    afterCurrent: afterCurrent,
    insertIndex: insertIndex,
    width: width,
    height: height,
  );

  EditorPageSession addPageBefore(int index) => _mutations.addPageBefore(index);

  EditorPageSession addPageAfter(int index) => _mutations.addPageAfter(index);

  Future<EditorPageSession?> duplicatePageAsync(int index) =>
      _mutations.duplicatePageAsync(index);

  EditorPageSession? duplicatePage(int index) =>
      _mutations.duplicatePage(index);

  void rotatePage90(int index) => _mutations.rotatePage90(index);

  void toggleBookmark(int index) => _mutations.toggleBookmark(index);

  void setPageOutlineTitle(int index, String? title) =>
      _mutations.setPageOutlineTitle(index, title);

  void deletePage(int index) => _mutations.deletePage(index);

  void movePage(int oldIndex, int newIndex) =>
      _mutations.movePage(oldIndex, newIndex);

  void setCurrentPageTemplate(PaperTemplate template) {
    setCurrentPageStyle(currentPage.style.copyWith(template: template));
  }

  void setCurrentPageBackground(PageBackground background) {
    setCurrentPageStyle(currentPage.style.copyWith(background: background));
  }

  void setCurrentPageStyle(PageStyle style) {
    setPageStyleAt(_state.currentPageIndex, style);
  }

  void setPageStyleAt(int index, PageStyle style) =>
      _mutations.setPageStyleAt(index, style);

  Future<ImagePageObject?> importImageToCurrentPage(String sourceImagePath) =>
      _mutations.importImageToCurrentPage(sourceImagePath);

  Future<File?> resolveImageFile(ImagePageObject img) =>
      _mutations.resolveImageFile(img);

  Future<int> importPdfFile(String filePath) =>
      _lifecycle.importPdfFile(filePath);

  @override
  void dispose() {
    _autosave.flushOnDisposeIfNeeded();
    _state.isDisposed = true;
    _autosave.cancelTimer();
    _hydration.dispose();

    for (final page in _state.pages) {
      _autosave.detachPageListeners(page);
      page.dispose();
    }
    _state.pages.clear();
    _navigation.dispose();

    _pdf.dispose();
    saveStatus.dispose();
    lastCorruptionNotice.dispose();

    super.dispose();
  }
}
