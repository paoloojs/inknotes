import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfPasswordException;
import 'package:uuid/uuid.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/platform/desktop_shortcut_platform.dart';
import '../../../shared/platform/screen_wakelock_service.dart';
import '../../library/data/pdf_export_service.dart';
import '../../library/domain/notebook.dart';
import '../../library/presentation/widgets/export_pdf_dialog.dart';
import '../../library/state/library_providers.dart';
import '../domain/editor_tool_state.dart';
import '../domain/notebook_navigation.dart';
import '../domain/page_model.dart';
import '../domain/page_objects.dart';
import '../rendering/lasso_screenshot_service.dart';
import '../rendering/latex_painter.dart';
import '../state/editor_providers.dart';
import '../state/notebook_editor_controller.dart';
import '../state/page_layout_mode.dart';
import '../state/tools/stylus_side_button_controller.dart';
import '../state/viewport_controller.dart';
import '../state/zoombox_controller.dart';
import 'widgets/diagnostics_bar.dart';
import 'widgets/editor_keyboard_shortcuts.dart';
import 'widgets/editor_toolbar.dart';
import 'widgets/equation_editor_dialog.dart';
import 'widgets/floating_zoom_pill.dart';
import 'widgets/jump_to_page_dialog.dart';
import 'widgets/notebook_search_bar.dart';
import 'widgets/page_canvas_view.dart';
import 'widgets/page_template_dialog.dart';
import 'widgets/page_thumbnails_drawer.dart';
import 'widgets/shortcuts_help_dialog.dart';
import 'widgets/sidebar_outline_view.dart';
import 'widgets/stylus_latch_badge.dart';
import 'widgets/toolbar_action_buttons.dart';
import 'widgets/two_page_spread_view.dart';
import 'widgets/whiteboard_minimap.dart';
import 'widgets/zoombox_overlay.dart';
import 'widgets/zoombox_panel.dart';

/// Multi-page notebook editor screen with vector templates, PDF background
/// import (`pdfrx` + `file_picker`), silent background `.ink` autosave,
/// vector PDF export, collapsible thumbnails panel, and isolated per-page
/// ink & Undo/Redo state.
class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({
    super.key,
    this.notebookId,
    this.initialNotebookType = NotebookType.notebook,
  });

  /// When non-null, loads and persists the notebook via [libraryRepositoryProvider].
  /// When null, runs as a standalone in-memory editor session (useful for tests).
  final String? notebookId;

  /// Initial document mode (`notebook` or `whiteboard`) used for standalone
  /// sessions and before persisted metadata loads from disk.
  final NotebookType initialNotebookType;

  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen> {
  static const Uuid _uuid = Uuid();

  late final NotebookEditorController _notebookController;
  late final ScreenWakeLockService _wakeLockService;
  late final EditorKeyboardShortcutsHandler _shortcutsHandler;
  late final AppLifecycleListener _lifecycleListener;
  final GlobalKey<PageCanvasViewState> _canvasKey =
      GlobalKey<PageCanvasViewState>();
  final GlobalKey<TwoPageSpreadViewState> _spreadKey =
      GlobalKey<TwoPageSpreadViewState>();
  final ZoomboxController _zoomboxController = ZoomboxController();
  final ValueNotifier<double> _zoomNotifier = ValueNotifier<double>(1.0);
  final ValueNotifier<bool> _isThumbnailsOpen = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isSearchOpen = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isMinimapOpen = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isZenMode = ValueNotifier<bool>(false);
  final ValueNotifier<String?> _selectedObjectId = ValueNotifier<String?>(null);
  final StylusSideButtonController _stylusSideButtonController =
      StylusSideButtonController();
  final NotebookSearchService _searchService = NotebookSearchService();

  bool _isExportingPdf = false;
  String? _lastActivePageId;

  @override
  void initState() {
    super.initState();
    _wakeLockService = ref.read(screenWakeLockServiceProvider);
    final keepOn = ref.read(editorToolProvider).keepScreenOn;
    if (keepOn) {
      unawaited(_wakeLockService.setEnabled(true));
    }
    final pdfPasswordStore = ref.read(pdfPasswordStoreProvider);
    final nbId = widget.notebookId;
    if (nbId != null) {
      _notebookController = NotebookEditorController(
        notebookId: nbId,
        notebookType: widget.initialNotebookType,
        repository: ref.read(libraryRepositoryProvider),
        pdfPasswordStore: pdfPasswordStore,
      );
    } else {
      _notebookController = NotebookEditorController(
        notebookType: widget.initialNotebookType,
        pdfPasswordStore: pdfPasswordStore,
      );
    }
    _notebookController.addListener(_onNotebookChanged);
    _notebookController.lastCorruptionNotice.addListener(
      _onPageCorruptionNotice,
    );
    _lifecycleListener = AppLifecycleListener(
      onInactive: _handleLifecycleFlush,
      onPause: _handleLifecycleFlush,
      onDetach: _handleLifecycleFlush,
      onExitRequested: _handleExitRequested,
    );
    if (nbId != null) {
      unawaited(_loadPersistedNotebook());
    } else if (_notebookController.hasPages) {
      _syncZoomboxPageSize(resetRect: true);
    }
    _shortcutsHandler = EditorKeyboardShortcutsHandler(
      getContext: () => context,
      isMounted: () => mounted,
      isReadOnly: () => _isReadOnly,
      onSelectPenSlot: (slotIndex) =>
          ref.read(editorToolProvider.notifier).selectPenSlot(slotIndex),
      onSelectToolMode: (mode) =>
          ref.read(editorToolProvider.notifier).selectMode(mode),
      onUndo: _handleUndoShortcut,
      onRedo: _handleRedoShortcut,
      onCopy: _handleCopyShortcut,
      onCut: _handleCutShortcut,
      onPaste: _handlePasteShortcut,
      onDelete: _handleDeleteShortcut,
      onEscape: _handleEscapeShortcut,
      onPreviousPage: _handlePreviousPageOrSpread,
      onNextPage: _handleNextPageOrSpread,
      onToggleSearch: _toggleSearchOverlay,
      onGoToPage: () => unawaited(_handleGoToPage()),
      onZoomIn: () => _zoomBy(1.18),
      onZoomOut: () => _zoomBy(0.85),
      onZoomReset: _resetViewport,
      onToggleZenMode: _toggleZenMode,
      onShowShortcutsHelp: () => unawaited(_handleShowShortcutsHelp()),
      onToggleGeometryTool: () {
        if (_notebookController.hasPages) {
          _notebookController.currentPage.canvasController.geometryTool
              .toggleVisible();
        }
      },
      onFitToContent: _handleFitToContent,
      onToggleMinimap: _handleToggleMinimap,
      onInsertEquation: () => unawaited(_handleInsertEquation()),
      onConfirmActiveDraft: _handleConfirmActiveDraft,
      onStylusSideButtonKeyEvent: (event) =>
          _stylusSideButtonController.handleKeyEvent(
        event,
        configuredAction: ref.read(editorToolProvider).stylusSideButtonAction,
        readOnly: _isReadOnly,
      ),
    );
    HardwareKeyboard.instance.addHandler(_shortcutsHandler.handleKeyEvent);
  }

  Future<void> _loadPersistedNotebook() async {
    await _notebookController.loadPersistedNotebook();
    if (!mounted || !_notebookController.pdfUnlockCancelled) return;
    final l10n = AppLocalizations.of(context);
    if (l10n != null) {
      _showMessage(l10n.pdfPasswordCancelledMessage);
    }
  }

  void _onNotebookChanged() {
    if (!_notebookController.hasPages) return;
    if (_notebookController.isWhiteboard && _zoomboxController.isEnabled) {
      _zoomboxController.setEnabled(false);
    }
    final page = _notebookController.currentPage;
    final pageId = page.id;
    _syncZoomboxPageSize();
    if (_lastActivePageId != pageId) {
      _lastActivePageId = pageId;
      if (_selectedObjectId.value != null) {
        _selectedObjectId.value = null;
      }
    }
  }

  void _syncZoomboxPageSize({bool resetRect = false}) {
    if (!_notebookController.hasPages || _notebookController.isWhiteboard) return;
    final page = _notebookController.currentPage;
    _zoomboxController.setPageSize(
      Size(page.width, page.height),
      resetRect: resetRect,
    );
  }

  EditorPageLayoutMode get _effectiveLayoutMode =>
      PageSpreadLayout.effectiveMode(
        preferredMode: ref.read(editorToolProvider).pageLayoutMode,
        isWhiteboard: _notebookController.isWhiteboard,
      );

  void _handlePreviousPageOrSpread() {
    if (!_notebookController.hasPages || _notebookController.isWhiteboard) return;
    if (_effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread) {
      final prevIdx = PageSpreadLayout.previousSpreadPageIndex(
        _notebookController.currentPageIndex,
        _notebookController.pageCount,
      );
      if (prevIdx != null) {
        _notebookController.selectPage(prevIdx);
      }
      return;
    }
    _notebookController.previousPage();
  }

  void _handleNextPageOrSpread() {
    if (!_notebookController.hasPages || _notebookController.isWhiteboard) return;
    if (_effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread) {
      final nextIdx = PageSpreadLayout.nextSpreadPageIndex(
        _notebookController.currentPageIndex,
        _notebookController.pageCount,
      );
      if (nextIdx != null) {
        _notebookController.selectPage(nextIdx);
      }
      return;
    }
    _notebookController.nextPage();
  }

  void _handleToggleZoombox() {
    if (_notebookController.isWhiteboard || !_notebookController.hasPages) return;
    _syncZoomboxPageSize();
    _zoomboxController.toggleEnabled();
  }

  void _handleTogglePageLayoutMode() {
    if (_notebookController.isWhiteboard) return;
    ref.read(editorToolProvider.notifier).togglePageLayoutMode();
  }

  void _zoomBy(double factor) {
    if (_effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread) {
      _spreadKey.currentState?.zoomBy(factor);
    } else {
      _canvasKey.currentState?.zoomBy(factor);
    }
  }

  void _resetViewport() {
    if (_effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread) {
      _spreadKey.currentState?.resetViewport();
    } else {
      _canvasKey.currentState?.resetViewport();
    }
  }

  void _resetZoomInPlace() {
    if (_effectiveLayoutMode == EditorPageLayoutMode.twoPageSpread) {
      _spreadKey.currentState?.resetZoomInPlace();
    } else {
      _canvasKey.currentState?.resetZoomInPlace();
    }
  }

  void _handleLifecycleFlush() {
    unawaited(_notebookController.flushPendingSaves());
  }

  Future<AppExitResponse> _handleExitRequested() async {
    try {
      await _notebookController
          .flushPendingSaves()
          .timeout(const Duration(seconds: 3), onTimeout: () {});
    } catch (e) {
      debugPrint('Exit autosave flush warning: $e');
    }
    return AppExitResponse.exit;
  }

  void _onPageCorruptionNotice() {
    final notice = _notebookController.lastCorruptionNotice.value;
    if (notice == null || !mounted) return;
    final l10n = AppLocalizations.of(context);
    if (l10n == null) return;
    if (notice.payloadTooLarge) {
      final maxBytes =
          notice.maxAllowedBytes ?? InkBinaryCodec.maxDecompressedBytes;
      final maxMb = (maxBytes / (1024 * 1024)).round().clamp(1, 1024);
      _showMessage(
        l10n.pagePayloadTooLargeMessage(notice.pageIndex + 1, maxMb),
      );
      return;
    }
    _showMessage(
      notice.restoredFromBackup
          ? l10n.pageCorruptRestoredMessage(notice.pageIndex + 1)
          : l10n.pageCorruptQuarantinedMessage(notice.pageIndex + 1),
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    HardwareKeyboard.instance.removeHandler(_shortcutsHandler.handleKeyEvent);
    if (_isZenMode.value) {
      _applySystemUiForZen(false);
    }
    unawaited(_wakeLockService.setEnabled(false));
    _notebookController.lastCorruptionNotice.removeListener(
      _onPageCorruptionNotice,
    );
    _notebookController.removeListener(_onNotebookChanged);
    _notebookController.dispose();
    _searchService.clearCache();
    _zoomboxController.dispose();
    _zoomNotifier.dispose();
    _isThumbnailsOpen.dispose();
    _isSearchOpen.dispose();
    _isMinimapOpen.dispose();
    _isZenMode.dispose();
    _selectedObjectId.dispose();
    _stylusSideButtonController.dispose();
    super.dispose();
  }

  bool _isTypingInTextField() =>
      EditorKeyboardShortcutsHandler.isEditableTextFocused(context);

  void _setZenMode(bool enabled) {
    if (_isZenMode.value == enabled) return;
    _isZenMode.value = enabled;
    _applySystemUiForZen(enabled);
  }

  void _toggleZenMode() => _setZenMode(!_isZenMode.value);

  void _applySystemUiForZen(bool enabled) {
    try {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(
          enabled ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
        ).catchError((Object _) {}),
      );
    } catch (_) {
      // Best-effort only: desktop platforms and headless tests may ignore
      // or reject SystemChrome mode changes.
    }
  }

  Future<void> _handleShowShortcutsHelp() async {
    if (!mounted) return;
    await showShortcutsHelpDialog(context);
  }

  bool get _isReadOnly => ref.read(editorToolProvider).readOnlyMode;

  void _handleDeleteShortcut() {
    if (_isReadOnly || _isTypingInTextField() || !_notebookController.hasPages) {
      return;
    }
    final activePage = _notebookController.currentPage;
    if (activePage.canvasController.hasLassoSelection) {
      activePage.canvasController.deleteLassoSelection();
      return;
    }
    final selId = _selectedObjectId.value;
    if (selId != null) {
      final obj = activePage.objectById(selId);
      if (obj != null && obj.isLocked) return;
      activePage.removeObjectUndoable(selId);
      _selectedObjectId.value = null;
    }
  }

  void _handleCopyShortcut() {
    if (_isTypingInTextField() || !_notebookController.hasPages) return;
    if (_notebookController.copyCurrentPageLasso()) {
      final l10n = AppLocalizations.of(context);
      if (l10n != null) _showMessage(l10n.lassoCopiedMessage);
    }
  }

  void _handleCutShortcut() {
    if (_isReadOnly || _isTypingInTextField() || !_notebookController.hasPages) {
      return;
    }
    if (_notebookController.cutCurrentPageLasso()) {
      final l10n = AppLocalizations.of(context);
      if (l10n != null) _showMessage(l10n.lassoCutMessage);
    }
  }

  void _handlePasteShortcut() {
    if (_isReadOnly || _isTypingInTextField() || !_notebookController.hasPages) {
      return;
    }
    _notebookController.pasteLassoToCurrentPage();
  }

  Future<void> _handleLassoScreenshot(
    EditorPageSession page,
    Rect2D bounds,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final pngBytes = await LassoScreenshotService.renderRegionPng(
        page: page,
        region: bounds,
        resolveImageFile: _notebookController.resolveImageFile,
      );
      if (!mounted) return;
      if (pngBytes == null || pngBytes.isEmpty) {
        _showMessage(l10n.lassoScreenshotErrorMessage('empty region'));
        return;
      }
      final savedUri = await FilePicker.saveFile(
        dialogTitle: l10n.lassoScreenshotDialogTitle,
        fileName: 'lasso_screenshot.png',
        bytes: pngBytes,
        mimeType: 'image/png',
      );
      if (!mounted || savedUri == null) return;
      final displayPath = savedUri.isScheme('file')
          ? savedUri.toFilePath()
          : savedUri.toString();
      _showMessage(l10n.lassoScreenshotSavedMessage(displayPath));
    } catch (e) {
      if (!mounted) return;
      _showMessage(l10n.lassoScreenshotErrorMessage('$e'));
    }
  }

  void _syncSelectionAfterHistoryChange() {
    final selId = _selectedObjectId.value;
    if (selId == null || !_notebookController.hasPages) return;
    if (_notebookController.currentPage.objectById(selId) == null) {
      _selectedObjectId.value = null;
    }
  }

  void _handleUndoShortcut() {
    if (_isReadOnly || _isTypingInTextField() || !_notebookController.hasPages) {
      return;
    }
    _notebookController.currentPage.canvasController.undo();
    _syncSelectionAfterHistoryChange();
  }

  void _handleRedoShortcut() {
    if (_isReadOnly || _isTypingInTextField() || !_notebookController.hasPages) {
      return;
    }
    _notebookController.currentPage.canvasController.redo();
    _syncSelectionAfterHistoryChange();
  }

  void _handleMultiFingerUndo() {
    if (_isReadOnly || !_notebookController.hasPages) return;
    _notebookController.currentPage.canvasController.undo();
    _syncSelectionAfterHistoryChange();
  }

  void _handleMultiFingerRedo() {
    if (_isReadOnly || !_notebookController.hasPages) return;
    _notebookController.currentPage.canvasController.redo();
    _syncSelectionAfterHistoryChange();
  }

  void _toggleSearchOverlay() {
    if (!_notebookController.hasPages) return;
    _isSearchOpen.value = !_isSearchOpen.value;
  }

  void _handleFitToContent() {
    if (!_notebookController.isWhiteboard) return;
    _canvasKey.currentState?.fitToContent();
  }

  void _handleToggleMinimap() {
    if (!_notebookController.isWhiteboard) return;
    _isMinimapOpen.value = !_isMinimapOpen.value;
  }

  Future<void> _handleGoToPage() async {
    if (!_notebookController.hasPages || _notebookController.isWhiteboard) {
      return;
    }
    await showJumpToPageDialog(
      context,
      notebookController: _notebookController,
    );
  }

  Future<void> _handleEditCurrentPageOutlineTitle() async {
    if (!_notebookController.hasPages) return;
    await showEditOutlineHeadingDialog(
      context,
      notebookController: _notebookController,
      pageIndex: _notebookController.currentPageIndex,
    );
  }

  void _handleSearchResultSelected(NotebookSearchResult result) {
    _notebookController.selectPage(result.pageIndex);
    if (result.objectId != null && !_isReadOnly) {
      _selectedObjectId.value = result.objectId;
    }
  }

  bool _handleConfirmActiveDraft() {
    if (!_notebookController.hasPages) return false;
    final draft = _notebookController.currentPage.canvasController.polylineDraft;
    if (!draft.isActive) return false;
    draft.confirm();
    return true;
  }

  void _handleEscapeShortcut() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_notebookController.hasPages) {
      final draft =
          _notebookController.currentPage.canvasController.polylineDraft;
      if (draft.isActive) {
        draft.cancel();
        return;
      }
    }
    if (_isZenMode.value) {
      _setZenMode(false);
    }
    if (_isSearchOpen.value) {
      _isSearchOpen.value = false;
    }
    if (_notebookController.hasPages) {
      _notebookController.currentPage.canvasController.clearLassoSelection();
    }
    if (_selectedObjectId.value != null) {
      _selectedObjectId.value = null;
    }
  }

  Future<void> _handleBackToLibrary() async {
    await _notebookController.flushPendingSaves();
    if (!mounted) return;
    Navigator.of(context).maybePop();
  }

  Offset _computeVisiblePageCenter(EditorPageSession page) {
    final viewport = _canvasKey.currentState?.viewportController;
    if (viewport != null &&
        viewport.viewportSize.width > 0 &&
        viewport.viewportSize.height > 0) {
      final viewportCenter = Offset(
        viewport.viewportSize.width * 0.5,
        viewport.viewportSize.height * 0.5,
      );
      final stripCenter = viewport.viewportToStrip(viewportCenter);
      if (page.isWhiteboard) {
        return stripCenter;
      }
      for (final slot in viewport.layout.slots) {
        if (slot.page.id == page.id) {
          if (slot.rect.contains(stripCenter)) {
            final pagePos = ViewportController.stripToPage(stripCenter, slot);
            return Offset(pagePos.x, pagePos.y);
          }
          break;
        }
      }
    }
    return Offset(page.width * 0.5, page.height * 0.5);
  }

  Future<void> _handleInsertEquation() async {
    if (_isReadOnly || !_notebookController.hasPages) return;
    final page = _notebookController.currentPage;
    final result = await showEquationEditorDialog(
      context,
      isDarkPaper: page.isDarkBackground,
    );
    if (!mounted || result == null) return;

    final resolvedColor = Color(
      result.colorFollowsTheme
          ? (page.isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24)
          : result.colorArgb,
    );
    final measured = LatexCanvasRenderer.measure(
      result.latex,
      fontSize: result.fontSizePt,
      color: resolvedColor,
    );
    const padX = 24.0;
    const padY = 16.0;
    final boxW = math.max(120.0, measured.width + padX);
    final boxH = math.max(48.0, measured.height + padY);
    final center = _computeVisiblePageCenter(page);

    final double x;
    final double y;
    if (page.isWhiteboard) {
      x = center.dx - boxW * 0.5;
      y = center.dy - boxH * 0.5;
    } else {
      final maxX = math.max(16.0, page.width - boxW - 16.0);
      final maxY = math.max(16.0, page.height - boxH - 16.0);
      x = (center.dx - boxW * 0.5).clamp(16.0, maxX).toDouble();
      y = (center.dy - boxH * 0.5).clamp(16.0, maxY).toDouble();
    }

    final eq = EquationPageObject(
      id: _uuid.v4(),
      x: x,
      y: y,
      width: boxW,
      height: boxH,
      zIndex: page.nextObjectZIndex(),
      latex: result.latex,
      colorArgb: result.colorArgb,
      colorFollowsTheme: result.colorFollowsTheme,
      fontSizePt: result.fontSizePt,
    );
    page.addObjectUndoable(eq);
    _selectedObjectId.value = eq.id;
  }

  Future<void> _handleEditEquation(
    EditorPageSession page,
    EquationPageObject eq,
  ) async {
    if (_isReadOnly || eq.isLocked) return;
    final result = await showEquationEditorDialog(
      context,
      initialEquation: eq,
      isDarkPaper: page.isDarkBackground,
    );
    if (!mounted || result == null) return;

    final resolvedColor = Color(
      result.colorFollowsTheme
          ? (page.isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24)
          : result.colorArgb,
    );
    final measured = LatexCanvasRenderer.measure(
      result.latex,
      fontSize: result.fontSizePt,
      color: resolvedColor,
    );
    const padX = 24.0;
    const padY = 16.0;
    final nextW = math.max(eq.width, measured.width + padX);
    final nextH = math.max(eq.height, measured.height + padY);

    page.updateObjectUndoable(
      eq.copyWith(
        latex: result.latex,
        colorArgb: result.colorArgb,
        colorFollowsTheme: result.colorFollowsTheme,
        fontSizePt: result.fontSizePt,
        width: nextW,
        height: nextH,
      ),
    );
  }

  Future<void> _handleInsertImage() async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: l10n.editorInsertImageDialogTitle,
        type: FileType.image,
      );
      if (!mounted || picked == null) return;
      final filePath = picked.path;
      if (filePath == null || filePath.isEmpty) {
        _showMessage(l10n.editorImagePathReadError);
        return;
      }
      final created =
          await _notebookController.importImageToCurrentPage(filePath);
      if (!mounted) return;
      if (created != null) {
        _selectedObjectId.value = created.id;
        _showMessage(l10n.editorImageInsertedMessage);
      }
    } catch (e) {
      if (!mounted) return;
      _showMessage(l10n.editorImageInsertError('$e'));
    }
  }

  Future<void> _handleEditPageTemplate(int pageIndex) async {
    if (pageIndex < 0 || pageIndex >= _notebookController.pageCount) return;
    final page = _notebookController.pages[pageIndex];
    final result = await showPageTemplateDialog(
      context,
      pageIndex: pageIndex,
      page: page,
    );
    if (!mounted || result == null) return;
    _notebookController.setPageStyleAt(pageIndex, result);
    if (pageIndex == _notebookController.currentPageIndex) {
      final toolNotifier = ref.read(editorToolProvider.notifier);
      toolNotifier.setPaperTemplate(result.template);
      toolNotifier.setPageBackground(result.background);
    }
  }

  Future<ExportablePageData> _buildExportablePageData(
    EditorPageSession session,
  ) =>
      ExportablePageData.fromSessionWithImages(
        session,
        resolveImageFile: _notebookController.resolveImageFile,
      );

  Future<void> _handleExportSinglePagePdf(int pageIndex) async {
    if (_isExportingPdf ||
        pageIndex < 0 ||
        pageIndex >= _notebookController.pageCount) {
      return;
    }

    final l10n = AppLocalizations.of(context)!;
    await _notebookController.flushPendingSaves();
    if (!mounted) return;

    final pageTitle = l10n.editorSinglePageExportTitle(
      _notebookController.title,
      pageIndex + 1,
    );
    final targetSession = _notebookController.pages[pageIndex];
    final options = await showDialog<PdfExportOptions>(
      context: context,
      builder: (_) => ExportPdfDialog(
        notebookTitle: pageTitle,
        pageCount: 1,
        isWhiteboard: targetSession.isWhiteboard,
        hasStudyTape: targetSession.objects.any((o) => o is TapePageObject),
      ),
    );
    if (!mounted || options == null) return;

    final safeTitle =
        pageTitle.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();

    _isExportingPdf = true;
    try {
      await _notebookController.ensurePageLoaded(pageIndex);
      final exportPage = await _buildExportablePageData(
        _notebookController.pages[pageIndex],
      );
      final pdfBytes = await ref.read(pdfExportServiceProvider).buildPdfBytes(
            title: pageTitle,
            pages: <ExportablePageData>[exportPage],
            options: options,
          );

      final savedUri = await FilePicker.saveFile(
        dialogTitle: l10n.editorExportSinglePageDialogTitle(pageIndex + 1),
        fileName: '${safeTitle.isEmpty ? 'page' : safeTitle}.pdf',
        bytes: pdfBytes,
        mimeType: 'application/pdf',
      );
      if (!mounted || savedUri == null) return;
      final displayPath =
          savedUri.isScheme('file') ? savedUri.toFilePath() : savedUri.toString();
      _showMessage(l10n.editorPageExportedMessage(pageIndex + 1, displayPath));
    } catch (e) {
      if (!mounted) return;
      _showMessage(l10n.editorPageExportError('$e'));
    } finally {
      _isExportingPdf = false;
    }
  }

  Future<void> _handleImportPdf() async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: l10n.editorImportPdfDialogTitle,
        type: FileType.custom,
        allowedExtensions: const <String>['pdf'],
      );
      if (!mounted || picked == null) return;
      final filePath = picked.path;
      if (filePath == null || filePath.isEmpty) {
        _showMessage(l10n.libraryPdfPathReadError);
        return;
      }

      final count = await _notebookController.importPdfFile(filePath);
      if (!mounted) return;

      if (count > 0) {
        _canvasKey.currentState?.resetViewport();
        _showMessage(l10n.editorPdfPagesImportedMessage(count));
      } else {
        _showMessage(l10n.editorPdfNoPagesMessage);
      }
    } on PdfPasswordException {
      if (!mounted) return;
      _showMessage(l10n.pdfPasswordCancelledMessage);
    } catch (e) {
      if (!mounted) return;
      _showMessage(l10n.editorPdfImportError('$e'));
    }
  }

  Future<void> _handleExportPdf() async {
    if (_isExportingPdf || !_notebookController.hasPages) return;

    final l10n = AppLocalizations.of(context)!;
    await _notebookController.flushPendingSaves();
    if (!mounted) return;

    final bookmarkedIndices = <int>{
      for (var i = 0; i < _notebookController.pages.length; i++)
        if (_notebookController.pages[i].isBookmarked) i,
    };
    final hasStudyTape = _notebookController.pages.any(
      (p) => p.objects.any((o) => o is TapePageObject),
    );
    final options = await showDialog<PdfExportOptions>(
      context: context,
      builder: (_) => ExportPdfDialog(
        notebookTitle: _notebookController.title,
        pageCount: _notebookController.pageCount,
        currentPageIndex: _notebookController.currentPageIndex,
        bookmarkedPageIndices: bookmarkedIndices,
        isWhiteboard: _notebookController.isWhiteboard,
        hasStudyTape: hasStudyTape,
      ),
    );
    if (!mounted || options == null) return;

    final selectedIndices = PdfPageRangeParser.resolvePageIndices(
      options: options,
      pageCount: _notebookController.pageCount,
      currentPageIndex: _notebookController.currentPageIndex,
      bookmarkedPageIndices: bookmarkedIndices,
    );
    if (selectedIndices.isEmpty) {
      _showMessage(l10n.libraryNoPagesToExport);
      return;
    }

    final safeTitle = _notebookController.title
        .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
        .trim();

    _isExportingPdf = true;
    try {
      final exportPages = <ExportablePageData>[];
      for (final idx in selectedIndices) {
        await _notebookController.ensurePageLoaded(idx);
        exportPages.add(
          await _buildExportablePageData(_notebookController.pages[idx]),
        );
      }

      final pdfBytes = await ref.read(pdfExportServiceProvider).buildPdfBytes(
            title: _notebookController.title,
            pages: exportPages,
            options: options,
          );

      final savedUri = await FilePicker.saveFile(
        dialogTitle: l10n.libraryExportPdfDialogTitle,
        fileName: '${safeTitle.isEmpty ? 'notebook' : safeTitle}.pdf',
        bytes: pdfBytes,
        mimeType: 'application/pdf',
      );
      if (!mounted || savedUri == null) return;
      final displayPath =
          savedUri.isScheme('file') ? savedUri.toFilePath() : savedUri.toString();
      _showMessage(l10n.editorVectorPdfExportedMessage(displayPath));
    } catch (e) {
      if (!mounted) return;
      _showMessage(l10n.editorVectorPdfExportError('$e'));
    } finally {
      _isExportingPdf = false;
    }
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Widget _buildThumbnailsDrawer() {
    return Consumer(
      builder: (context, ref, _) {
        final pdfReadingFilter = ref.watch(
          editorToolProvider.select((s) => s.pdfReadingFilter),
        );
        return PageThumbnailsDrawer(
          notebookController: _notebookController,
          pdfReadingFilter: pdfReadingFilter,
          resolveImageFile: _notebookController.resolveImageFile,
          onImportPdf: _handleImportPdf,
          onEditPageTemplate: _handleEditPageTemplate,
          onExportSinglePagePdf: _handleExportSinglePagePdf,
          onClose: () => _isThumbnailsOpen.value = false,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<EditorActiveMode>(
      editorToolProvider.select((s) => s.activeMode),
      (prev, next) {
        if (!next.isObjectTool && _selectedObjectId.value != null) {
          _selectedObjectId.value = null;
        }
      },
    );
    ref.listen<bool>(
      editorToolProvider.select((s) => s.keepScreenOn),
      (prev, next) {
        unawaited(_wakeLockService.setEnabled(next));
      },
    );
    ref.listen<bool>(
      editorToolProvider.select((s) => s.readOnlyMode),
      (prev, next) {
        if (next) {
          _stylusSideButtonController.clear();
          FocusManager.instance.primaryFocus?.unfocus();
          if (_notebookController.hasPages) {
            _notebookController.currentPage.canvasController
                .clearLassoSelection();
          }
          if (_selectedObjectId.value != null) {
            _selectedObjectId.value = null;
          }
        }
      },
    );
    ref.listen<StylusSideButtonAction>(
      editorToolProvider.select((s) => s.stylusSideButtonAction),
      (prev, next) {
        if (next == StylusSideButtonAction.none) {
          _stylusSideButtonController.clear();
        }
      },
    );
    final preferredLayoutMode = ref.watch(
      editorToolProvider.select((s) => s.pageLayoutMode),
    );
    final isWideScreen = MediaQuery.sizeOf(context).width >= 900;
    final canPopToLibrary = Navigator.of(context).canPop();

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          unawaited(_notebookController.flushPendingSaves());
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          child: ListenableBuilder(
            listenable: _notebookController,
            builder: (context, _) {
              if (_notebookController.isLoading ||
                  !_notebookController.hasPages) {
                final l10n = AppLocalizations.of(context)!;
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 12),
                      Text(
                        l10n.editorLoadingNotebook,
                        style: const TextStyle(color: Color(0xFF475569)),
                      ),
                    ],
                  ),
                );
              }

              final effectiveLayoutMode = PageSpreadLayout.effectiveMode(
                preferredMode: preferredLayoutMode,
                isWhiteboard: _notebookController.isWhiteboard,
              );

              final editorCanvasStack = Stack(
                children: [
                  // Full-screen continuous multi-page or two-page spread canvas
                  Positioned.fill(
                    child: ValueListenableBuilder<String?>(
                      valueListenable: _selectedObjectId,
                      builder: (context, selectedObjectId, _) {
                        if (effectiveLayoutMode ==
                            EditorPageLayoutMode.twoPageSpread) {
                          return TwoPageSpreadView(
                            key: _spreadKey,
                            notebookController: _notebookController,
                            templateRevision:
                                _notebookController.templateRevision,
                            zoomNotifier: _zoomNotifier,
                            resolveImageFile:
                                _notebookController.resolveImageFile,
                            selectedObjectId: selectedObjectId,
                            onSelectObject: (id) =>
                                _selectedObjectId.value = id,
                            onEditEquation: (page, eq) =>
                                unawaited(_handleEditEquation(page, eq)),
                            stylusSideButtonController:
                                _stylusSideButtonController,
                            onMultiFingerUndo: _handleMultiFingerUndo,
                            onMultiFingerRedo: _handleMultiFingerRedo,
                            activePageOverlayBuilder: (page, pageSize) =>
                                ZoomboxOverlay(
                              controller: _zoomboxController,
                              pageSize: pageSize,
                              zoomListenable: _zoomNotifier,
                            ),
                          );
                        }
                        return PageCanvasView(
                          key: _canvasKey,
                          notebookController: _notebookController,
                          templateRevision:
                              _notebookController.templateRevision,
                          zoomNotifier: _zoomNotifier,
                          resolveImageFile:
                              _notebookController.resolveImageFile,
                          selectedObjectId: selectedObjectId,
                          onSelectObject: (id) => _selectedObjectId.value = id,
                          onLassoScreenshot: _handleLassoScreenshot,
                          onLassoCopied: () {
                            final l10n = AppLocalizations.of(context);
                            if (l10n != null) {
                              _showMessage(l10n.lassoCopiedMessage);
                            }
                          },
                          onLassoCut: () {
                            final l10n = AppLocalizations.of(context);
                            if (l10n != null) {
                              _showMessage(l10n.lassoCutMessage);
                            }
                          },
                          onEditEquation: (page, eq) =>
                              unawaited(_handleEditEquation(page, eq)),
                          stylusSideButtonController:
                              _stylusSideButtonController,
                          onMultiFingerUndo: _handleMultiFingerUndo,
                          onMultiFingerRedo: _handleMultiFingerRedo,
                          zoomboxController: _notebookController.isWhiteboard
                              ? null
                              : _zoomboxController,
                        );
                      },
                    ),
                  ),

                  // Floating top toolbar (hidden in Zen / Fullscreen mode)
                  Positioned(
                    top: 12,
                    left: MediaQuery.sizeOf(context).width <
                            EditorToolbar.compactSplitWidthThreshold
                        ? 12
                        : 16,
                    right: MediaQuery.sizeOf(context).width <
                            EditorToolbar.compactSplitWidthThreshold
                        ? 12
                        : 16,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _isZenMode,
                      builder: (context, isZen, _) {
                        if (isZen) {
                          final l10n = AppLocalizations.of(context)!;
                          final isDark =
                              Theme.of(context).brightness == Brightness.dark;
                          final bg = (isDark
                                  ? const Color(0xFF181F2B)
                                  : Colors.white)
                              .withValues(alpha: 0.92);
                          final border = isDark
                              ? const Color(0xFF2B3548)
                              : const Color(0xFFE2E8F0);
                          final fg = isDark
                              ? const Color(0xFFF1F5F9)
                              : const Color(0xFF1E293B);
                          return Align(
                            alignment: Alignment.topRight,
                            child: Tooltip(
                              message: formatPlatformTooltip(
                                l10n.editorExitZenTooltip,
                                Theme.of(context).platform,
                              ),
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  key: const Key('editor_exit_zen_button'),
                                  onTap: () => _setZenMode(false),
                                  borderRadius: BorderRadius.circular(12),
                                  child: Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: bg,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: border),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: isDark ? 0.34 : 0.08,
                                          ),
                                          blurRadius: 12,
                                          offset: const Offset(0, 4),
                                        ),
                                      ],
                                    ),
                                    child: Icon(
                                      Icons.fullscreen_exit_rounded,
                                      size: 18,
                                      color: fg,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }
                        return Center(
                          child: ListenableBuilder(
                            listenable: Listenable.merge(<Listenable>[
                              _isThumbnailsOpen,
                              _isSearchOpen,
                              _isMinimapOpen,
                              _zoomboxController,
                            ]),
                            builder: (context, _) => EditorToolbar(
                              notebookController: _notebookController,
                              isThumbnailsOpen: !_notebookController.isWhiteboard &&
                                  _isThumbnailsOpen.value,
                              onToggleThumbnails: () {
                                if (_notebookController.isWhiteboard) return;
                                _isThumbnailsOpen.value =
                                    !_isThumbnailsOpen.value;
                              },
                              isSearchOpen: _isSearchOpen.value,
                              onToggleSearch: _toggleSearchOverlay,
                              onGoToPage: () => unawaited(_handleGoToPage()),
                              onEditCurrentPageOutlineTitle: () => unawaited(
                                _handleEditCurrentPageOutlineTitle(),
                              ),
                              onImportPdf: _handleImportPdf,
                              onInsertImage: _handleInsertImage,
                              onInsertEquation: () =>
                                  unawaited(_handleInsertEquation()),
                              onEditCurrentPageTemplate: () =>
                                  _handleEditPageTemplate(
                                _notebookController.currentPageIndex,
                              ),
                              onExportCurrentPagePdf: () =>
                                  _handleExportSinglePagePdf(
                                _notebookController.currentPageIndex,
                              ),
                              onExportPdf: _handleExportPdf,
                              onBackToLibrary:
                                  canPopToLibrary ? _handleBackToLibrary : null,
                              onResetZoom: _resetViewport,
                              onShowShortcuts: () =>
                                  unawaited(_handleShowShortcutsHelp()),
                              isMinimapVisible: _isMinimapOpen.value,
                              onFitToContent: _notebookController.isWhiteboard
                                  ? _handleFitToContent
                                  : null,
                              onToggleMinimap: _notebookController.isWhiteboard
                                  ? _handleToggleMinimap
                                  : null,
                              isZoomboxEnabled:
                                  !_notebookController.isWhiteboard &&
                                      _zoomboxController.isEnabled,
                              onToggleZoombox: _notebookController.isWhiteboard
                                  ? null
                                  : _handleToggleZoombox,
                              effectiveLayoutMode: effectiveLayoutMode,
                              onTogglePageLayoutMode:
                                  _notebookController.isWhiteboard
                                      ? null
                                      : _handleTogglePageLayoutMode,
                              onPreviousPage: _handlePreviousPageOrSpread,
                              onNextPage: _handleNextPageOrSpread,
                            ),
                          ),
                        );
                      },
                    ),
                  ),

                  // Transient stylus side-button latch indicator (zero setState)
                  Positioned(
                    top: 72,
                    left: 16,
                    right: 16,
                    child: IgnorePointer(
                      child: Center(
                        child: StylusLatchBadge(
                          activeLatch: _stylusSideButtonController.activeLatch,
                        ),
                      ),
                    ),
                  ),

                  // Floating async in-notebook search bar (Ctrl+F)
                  Positioned(
                    top: 68,
                    right: 16,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _isSearchOpen,
                      builder: (context, isOpen, _) {
                        if (!isOpen) return const SizedBox.shrink();
                        return NotebookSearchBar(
                          notebookController: _notebookController,
                          searchService: _searchService,
                          onSelectResult: _handleSearchResultSelected,
                          onClose: () => _isSearchOpen.value = false,
                        );
                      },
                    ),
                  ),

                  // Compact live diagnostics bar at bottom (opt-in, off by default)
                  Positioned(
                    bottom: isWideScreen ? 14 : 62,
                    left: 16,
                    right: isWideScreen ? 196 : 16,
                    child: Consumer(
                      builder: (context, ref, _) {
                        final showDiagnostics = ref.watch(
                          editorToolProvider.select((s) => s.showDiagnostics),
                        );
                        if (!showDiagnostics) return const SizedBox.shrink();
                        return Align(
                          alignment: isWideScreen
                              ? Alignment.bottomLeft
                              : Alignment.bottomCenter,
                          child: DiagnosticsBar(
                            notebookController: _notebookController,
                          ),
                        );
                      },
                    ),
                  ),

                  // Discreet fixed-width autosave indicator in dedicated
                  // bottom-left corner (outside toolbar row, zero reflow).
                  Positioned(
                    left: 16,
                    bottom: 14,
                    child: ValueListenableBuilder<NotebookSaveStatus>(
                      valueListenable: _notebookController.saveStatus,
                      builder: (context, status, child) => IgnorePointer(
                        ignoring: status != NotebookSaveStatus.error,
                        child: child,
                      ),
                      child: Consumer(
                        builder: (context, ref, _) {
                          final showDiagnostics = ref.watch(
                            editorToolProvider
                                .select((s) => s.showDiagnostics),
                          );
                          return Padding(
                            padding: EdgeInsets.only(
                              bottom: showDiagnostics ? 40 : 0,
                            ),
                            child: ToolbarSaveStatusBadge(
                              key: const Key('editor_save_status_indicator'),
                              saveStatus: _notebookController.saveStatus,
                              isDark: Theme.of(context).brightness ==
                                  Brightness.dark,
                              onRetry: () => unawaited(
                                _notebookController.retryPendingSaves(),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),

                  // Interactive whiteboard overview minimap (bottom-right above zoom pill)
                  if (_notebookController.isWhiteboard)
                    Positioned(
                      right: 16,
                      bottom: 62,
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _isMinimapOpen,
                        builder: (context, isMinimapOpen, _) {
                          if (!isMinimapOpen) return const SizedBox.shrink();
                          final viewport =
                              _canvasKey.currentState?.viewportController;
                          if (viewport == null || !_notebookController.hasPages) {
                            return const SizedBox.shrink();
                          }
                          return WhiteboardMinimap(
                            viewport: viewport,
                            page: _notebookController.currentPage,
                          );
                        },
                      ),
                    ),

                  // Dedicated floating Zoom mini-pill (bottom-right)
                  Positioned(
                    right: 16,
                    bottom: 14,
                    child: Consumer(
                      builder: (context, ref, _) {
                        final lockZoom = ref.watch(
                          editorToolProvider.select((s) => s.lockZoom),
                        );
                        return FloatingZoomPill(
                          zoomNotifier: _zoomNotifier,
                          isZoomLocked: lockZoom,
                          minScale: _notebookController.isWhiteboard
                              ? ViewportController.whiteboardMinScale
                              : ViewportController.minScale,
                          onToggleLockZoom: () => ref
                              .read(editorToolProvider.notifier)
                              .toggleLockZoom(),
                          onZoomOut: () => _zoomBy(0.85),
                          onZoomIn: () => _zoomBy(1.18),
                          onResetZoomInPlace: _resetZoomInPlace,
                          onFitPage: _resetViewport,
                        );
                      },
                    ),
                  ),

                  // Overlay thumbnails drawer on narrower screens (paginated notebooks only)
                  if (!isWideScreen && !_notebookController.isWhiteboard)
                    Positioned.fill(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _isThumbnailsOpen,
                        builder: (context, isOpen, _) => IgnorePointer(
                          ignoring: !isOpen,
                          child: isOpen
                              ? Stack(
                                  children: [
                                    Positioned.fill(
                                      child: GestureDetector(
                                        onTap: () =>
                                            _isThumbnailsOpen.value = false,
                                        child: Container(
                                          color: Colors.black
                                              .withValues(alpha: 0.25),
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      top: 0,
                                      bottom: 0,
                                      left: 0,
                                      child: _buildThumbnailsDrawer(),
                                    ),
                                  ],
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ),
                ],
              );

              final viewportHeight = MediaQuery.sizeOf(context).height;
              final zoomboxHeight = (viewportHeight * 0.34).clamp(200.0, 340.0);

              final editorWorkspace = Column(
                children: [
                  Expanded(child: editorCanvasStack),
                  if (!_notebookController.isWhiteboard)
                    ListenableBuilder(
                      listenable: _zoomboxController,
                      builder: (context, _) {
                        if (!_zoomboxController.isEnabled ||
                            !_notebookController.hasPages) {
                          return const SizedBox.shrink();
                        }
                        final l10n = AppLocalizations.of(context)!;
                        return SizedBox(
                          height: zoomboxHeight,
                          child: Consumer(
                            builder: (context, ref, _) {
                              final toolState = ref.watch(editorToolProvider);
                              return ZoomboxPanel(
                                controller: _zoomboxController,
                                page: _notebookController.currentPage,
                                toolState: toolState,
                                zoomNotifier: _zoomNotifier,
                                resolveImageFile:
                                    _notebookController.resolveImageFile,
                                labels: ZoomboxPanelLabels(
                                  title: l10n.zoomboxTitle,
                                  moveLeftTooltip: l10n.zoomboxMoveLeftTooltip,
                                  moveRightTooltip:
                                      l10n.zoomboxMoveRightTooltip,
                                  carriageReturnTooltip:
                                      l10n.zoomboxCarriageReturnTooltip,
                                  autoAdvanceTooltip:
                                      l10n.zoomboxAutoAdvanceTooltip,
                                  autoAdvanceLabel:
                                      l10n.zoomboxAutoAdvanceLabel,
                                  zoomOutTooltip: l10n.zoomboxZoomOutTooltip,
                                  zoomInTooltip: l10n.zoomboxZoomInTooltip,
                                  closeTooltip: l10n.zoomboxCloseTooltip,
                                ),
                                onClose: () =>
                                    _zoomboxController.setEnabled(false),
                                onEraseAutoDeselect: () => ref
                                    .read(editorToolProvider.notifier)
                                    .returnToPreviousWritingTool(),
                              );
                            },
                          ),
                        );
                      },
                    ),
                ],
              );

              // Side-by-side persistent drawer on desktop wide screens (paginated notebooks only)
              if (isWideScreen && !_notebookController.isWhiteboard) {
                return Row(
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: _isThumbnailsOpen,
                      builder: (context, isOpen, _) => isOpen
                          ? _buildThumbnailsDrawer()
                          : const SizedBox.shrink(),
                    ),
                    Expanded(child: editorWorkspace),
                  ],
                );
              }

              return editorWorkspace;
            },
          ),
        ),
      ),
    );
  }
}
