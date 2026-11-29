import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_helpers.dart';
import '../../../shared/platform/screen_wakelock_service.dart';
import '../../library/data/pdf_export_service.dart';
import '../../library/presentation/widgets/export_pdf_dialog.dart';
import '../../library/state/library_providers.dart';
import '../domain/editor_tool_state.dart';
import '../domain/notebook_navigation.dart';
import '../domain/page_model.dart';
import '../rendering/lasso_screenshot_service.dart';
import '../state/canvas_controller.dart';
import '../state/editor_providers.dart';
import '../state/notebook_editor_controller.dart';
import '../state/viewport_controller.dart';
import 'widgets/editor_toolbar.dart';
import 'widgets/jump_to_page_dialog.dart';
import 'widgets/notebook_search_bar.dart';
import 'widgets/page_canvas_view.dart';
import 'widgets/page_thumbnails_drawer.dart';
import 'widgets/sidebar_outline_view.dart';
import 'widgets/toolbar_action_buttons.dart';

/// Multi-page notebook editor screen with vector templates, PDF background
/// import (`pdfrx` + `file_picker`), silent background `.ink` autosave,
/// vector PDF export, collapsible thumbnails panel, and isolated per-page
/// ink & Undo/Redo state.
class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({
    super.key,
    this.notebookId,
  });

  /// When non-null, loads and persists the notebook via [libraryRepositoryProvider].
  /// When null, runs as a standalone in-memory editor session (useful for tests).
  final String? notebookId;

  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen> {
  late final NotebookEditorController _notebookController;
  late final ScreenWakeLockService _wakeLockService;
  final GlobalKey<PageCanvasViewState> _canvasKey =
      GlobalKey<PageCanvasViewState>();
  final ValueNotifier<double> _zoomNotifier = ValueNotifier<double>(1.0);
  final NotebookSearchService _searchService = NotebookSearchService();

  bool _isThumbnailsOpen = false;
  bool _isSearchOpen = false;
  bool _isExportingPdf = false;
  String? _selectedObjectId;
  String? _lastActivePageId;

  @override
  void initState() {
    super.initState();
    _wakeLockService = ref.read(screenWakeLockServiceProvider);
    final keepOn = ref.read(editorToolProvider).keepScreenOn;
    if (keepOn) {
      unawaited(_wakeLockService.setEnabled(true));
    }
    final nbId = widget.notebookId;
    if (nbId != null) {
      _notebookController = NotebookEditorController(
        notebookId: nbId,
        repository: ref.read(libraryRepositoryProvider),
      );
      unawaited(_notebookController.loadPersistedNotebook());
    } else {
      _notebookController = NotebookEditorController();
    }
    _notebookController.addListener(_onNotebookChanged);
    HardwareKeyboard.instance.addHandler(_handleHardwareKeyEvent);
  }

  void _onNotebookChanged() {
    if (!_notebookController.hasPages) return;
    final pageId = _notebookController.currentPage.id;
    if (_lastActivePageId != pageId) {
      _lastActivePageId = pageId;
      if (_selectedObjectId != null && mounted) {
        setState(() => _selectedObjectId = null);
      }
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleHardwareKeyEvent);
    unawaited(_wakeLockService.setEnabled(false));
    _notebookController.removeListener(_onNotebookChanged);
    _notebookController.dispose();
    _searchService.clearCache();
    _zoomNotifier.dispose();
    super.dispose();
  }

  bool _isTypingInTextField() {
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return true;
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return false;
    if (focusContext.widget is EditableText) return true;
    return focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _handleHardwareKeyEvent(KeyEvent event) {
    if (!mounted) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    if (_isTypingInTextField()) return false;

    final isDown = event is KeyDownEvent;
    final isRepeat = event is KeyRepeatEvent;
    if (!isDown && !isRepeat) return false;

    final hw = HardwareKeyboard.instance;
    final isCtrlOrMeta = hw.isControlPressed || hw.isMetaPressed;
    final isShift = hw.isShiftPressed;
    final isAlt = hw.isAltPressed;
    final key = event.logicalKey;

    // Undo / Redo (allow KeyRepeatEvent for smooth multi-step undo/redo).
    if (isCtrlOrMeta && !isAlt) {
      if (key == LogicalKeyboardKey.keyZ) {
        if (_isReadOnly) return false;
        if (isShift) {
          _handleRedoShortcut();
        } else {
          _handleUndoShortcut();
        }
        return true;
      }
      if (key == LogicalKeyboardKey.keyY && !isShift) {
        if (_isReadOnly) return false;
        _handleRedoShortcut();
        return true;
      }
      if (isDown && !isShift) {
        if (key == LogicalKeyboardKey.keyF) {
          _openSearchOverlay();
          return true;
        }
        if (key == LogicalKeyboardKey.keyG) {
          unawaited(_handleGoToPage());
          return true;
        }
        if (key == LogicalKeyboardKey.keyC) {
          _handleCopyShortcut();
          return true;
        }
        if (key == LogicalKeyboardKey.keyX) {
          if (_isReadOnly) return false;
          _handleCutShortcut();
          return true;
        }
        if (key == LogicalKeyboardKey.keyV) {
          if (_isReadOnly) return false;
          _handlePasteShortcut();
          return true;
        }
      }
      return false;
    }

    if (isAlt) return false;

    // Page navigation (allow KeyRepeatEvent).
    if (!isShift && key == LogicalKeyboardKey.pageUp) {
      _notebookController.previousPage();
      return true;
    }
    if (!isShift && key == LogicalKeyboardKey.pageDown) {
      _notebookController.nextPage();
      return true;
    }

    if (!isDown) return false;

    // Quick Pen Slots 1 / 2 / 3 (top row & numpad), blocked in Read-Only mode.
    if (!isShift) {
      final int? slotIndex;
      if (key == LogicalKeyboardKey.digit1 ||
          key == LogicalKeyboardKey.numpad1) {
        slotIndex = 0;
      } else if (key == LogicalKeyboardKey.digit2 ||
          key == LogicalKeyboardKey.numpad2) {
        slotIndex = 1;
      } else if (key == LogicalKeyboardKey.digit3 ||
          key == LogicalKeyboardKey.numpad3) {
        slotIndex = 2;
      } else {
        slotIndex = null;
      }

      if (slotIndex != null) {
        if (_isReadOnly) return false;
        ref.read(editorToolProvider.notifier).selectPenSlot(slotIndex);
        return true;
      }
    }

    if (key == LogicalKeyboardKey.escape) {
      _handleEscapeShortcut();
      return true;
    }
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      if (_isReadOnly) return false;
      _handleDeleteShortcut();
      return true;
    }

    return false;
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
    final selId = _selectedObjectId;
    if (selId != null) {
      final obj = activePage.objectById(selId);
      if (obj != null && obj.isLocked) return;
      activePage.removeObjectUndoable(selId);
      setState(() => _selectedObjectId = null);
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
    final selId = _selectedObjectId;
    if (selId == null || !_notebookController.hasPages) return;
    if (_notebookController.currentPage.objectById(selId) == null && mounted) {
      setState(() => _selectedObjectId = null);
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

  void _openSearchOverlay() {
    if (!_notebookController.hasPages) return;
    if (!_isSearchOpen && mounted) {
      setState(() => _isSearchOpen = true);
    }
  }

  void _toggleSearchOverlay() {
    if (!_notebookController.hasPages) return;
    setState(() => _isSearchOpen = !_isSearchOpen);
  }

  Future<void> _handleGoToPage() async {
    if (!_notebookController.hasPages) return;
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
    if (result.objectId != null && !_isReadOnly && mounted) {
      setState(() => _selectedObjectId = result.objectId);
    }
  }

  void _handleEscapeShortcut() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_isSearchOpen && mounted) {
      setState(() => _isSearchOpen = false);
    }
    if (_notebookController.hasPages) {
      _notebookController.currentPage.canvasController.clearLassoSelection();
    }
    if (_selectedObjectId != null && mounted) {
      setState(() => _selectedObjectId = null);
    }
  }

  Future<void> _handleBackToLibrary() async {
    await _notebookController.flushPendingSaves();
    if (!mounted) return;
    Navigator.of(context).maybePop();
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
        setState(() => _selectedObjectId = created.id);
        _showMessage(l10n.editorImageInsertedMessage);
      }
    } catch (e) {
      if (!mounted) return;
      _showMessage(l10n.editorImageInsertError('$e'));
    }
  }

  Future<void> _handleEditPageTemplate(int pageIndex) async {
    if (pageIndex < 0 || pageIndex >= _notebookController.pageCount) return;
    final l10n = AppLocalizations.of(context)!;
    final page = _notebookController.pages[pageIndex];
    var selectedBg = page.background;
    var selectedTemplate = page.template;

    final result = await showDialog<PageStyle>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(l10n.editorEditPageTemplateTitle(pageIndex + 1)),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!page.hasPdf) ...[
                  Text(
                    l10n.editorPageBackgroundLabel,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final bg in PageBackground.values)
                        ChoiceChip(
                          label: Text(localizedPageBackgroundLabel(l10n, bg)),
                          avatar: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: Color(bg.colorArgb),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFF94A3B8),
                              ),
                            ),
                          ),
                          selected: selectedBg == bg,
                          onSelected: (_) =>
                              setDialogState(() => selectedBg = bg),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
                Text(
                  l10n.editorPaperRulingLabel,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in PaperTemplate.values)
                      ChoiceChip(
                        label: Text(localizedPaperTemplateLabel(l10n, t)),
                        selected: selectedTemplate == t,
                        onSelected: (_) =>
                            setDialogState(() => selectedTemplate = t),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(
                PageStyle(template: selectedTemplate, background: selectedBg),
              ),
              child: Text(l10n.commonApply),
            ),
          ],
        ),
      ),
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
    final options = await showDialog<PdfExportOptions>(
      context: context,
      builder: (_) => ExportPdfDialog(
        notebookTitle: pageTitle,
        pageCount: 1,
      ),
    );
    if (!mounted || options == null) return;

    final safeTitle =
        pageTitle.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();

    setState(() => _isExportingPdf = true);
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
      if (mounted) setState(() => _isExportingPdf = false);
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

    final options = await showDialog<PdfExportOptions>(
      context: context,
      builder: (_) => ExportPdfDialog(
        notebookTitle: _notebookController.title,
        pageCount: _notebookController.pageCount,
      ),
    );
    if (!mounted || options == null) return;

    final safeTitle = _notebookController.title
        .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
        .trim();

    setState(() => _isExportingPdf = true);
    try {
      await _notebookController.ensureAllPagesLoaded();
      final exportPages = <ExportablePageData>[];
      for (final p in _notebookController.pages) {
        exportPages.add(await _buildExportablePageData(p));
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
      if (mounted) setState(() => _isExportingPdf = false);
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

  @override
  Widget build(BuildContext context) {
    final showDiagnostics =
        ref.watch(editorToolProvider.select((s) => s.showDiagnostics));
    final lockZoom = ref.watch(editorToolProvider.select((s) => s.lockZoom));
    final pdfReadingFilter =
        ref.watch(editorToolProvider.select((s) => s.pdfReadingFilter));
    ref.listen<EditorActiveMode>(
      editorToolProvider.select((s) => s.activeMode),
      (prev, next) {
        if (!next.isObjectTool && _selectedObjectId != null) {
          setState(() => _selectedObjectId = null);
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
          FocusManager.instance.primaryFocus?.unfocus();
          if (_notebookController.hasPages) {
            _notebookController.currentPage.canvasController
                .clearLassoSelection();
          }
          if (_selectedObjectId != null && mounted) {
            setState(() => _selectedObjectId = null);
          }
        }
      },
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

                  final editorWorkspace = Stack(
                    children: [
                      // Full-screen continuous multi-page interactive canvas
                      Positioned.fill(
                        child: PageCanvasView(
                          key: _canvasKey,
                          notebookController: _notebookController,
                          templateRevision: _notebookController.templateRevision,
                          zoomNotifier: _zoomNotifier,
                          resolveImageFile: _notebookController.resolveImageFile,
                          selectedObjectId: _selectedObjectId,
                          onSelectObject: (id) =>
                              setState(() => _selectedObjectId = id),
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
                        ),
                      ),

                      // Floating top toolbar
                      Positioned(
                        top: 12,
                        left: 16,
                        right: 16,
                        child: Center(
                          child: EditorToolbar(
                            notebookController: _notebookController,
                            isThumbnailsOpen: _isThumbnailsOpen,
                            onToggleThumbnails: () => setState(
                              () => _isThumbnailsOpen = !_isThumbnailsOpen,
                            ),
                            isSearchOpen: _isSearchOpen,
                            onToggleSearch: _toggleSearchOverlay,
                            onGoToPage: () => unawaited(_handleGoToPage()),
                            onEditCurrentPageOutlineTitle: () =>
                                unawaited(_handleEditCurrentPageOutlineTitle()),
                            onImportPdf: _handleImportPdf,
                            onInsertImage: _handleInsertImage,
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
                            onResetZoom: () =>
                                _canvasKey.currentState?.resetViewport(),
                          ),
                        ),
                      ),

                      // Floating async in-notebook search bar (Ctrl+F)
                      if (_isSearchOpen)
                        Positioned(
                          top: 68,
                          right: 16,
                          child: NotebookSearchBar(
                            notebookController: _notebookController,
                            searchService: _searchService,
                            onSelectResult: _handleSearchResultSelected,
                            onClose: () =>
                                setState(() => _isSearchOpen = false),
                          ),
                        ),

                      // Compact live diagnostics bar at bottom (opt-in, off by default)
                      if (showDiagnostics)
                        Positioned(
                          bottom: isWideScreen ? 14 : 62,
                          left: 16,
                          right: isWideScreen ? 196 : 16,
                          child: Align(
                            alignment: isWideScreen
                                ? Alignment.bottomLeft
                                : Alignment.bottomCenter,
                            child: _DiagnosticsBar(
                              notebookController: _notebookController,
                            ),
                          ),
                        ),

                      // Discreet fixed-width autosave indicator in dedicated
                      // bottom-left corner (outside toolbar row, zero reflow).
                      Positioned(
                        left: 16,
                        bottom: showDiagnostics ? 54 : 14,
                        child: IgnorePointer(
                          child: ToolbarSaveStatusBadge(
                            key: const Key('editor_save_status_indicator'),
                            saveStatus: _notebookController.saveStatus,
                            isDark: Theme.of(context).brightness ==
                                Brightness.dark,
                          ),
                        ),
                      ),

                      // Dedicated floating Zoom mini-pill (bottom-right)
                      Positioned(
                        right: 16,
                        bottom: 14,
                        child: _FloatingZoomPill(
                          zoomNotifier: _zoomNotifier,
                          isZoomLocked: lockZoom,
                          onToggleLockZoom: () => ref
                              .read(editorToolProvider.notifier)
                              .toggleLockZoom(),
                          onZoomOut: () =>
                              _canvasKey.currentState?.zoomBy(0.85),
                          onZoomIn: () =>
                              _canvasKey.currentState?.zoomBy(1.18),
                          onResetZoomInPlace: () =>
                              _canvasKey.currentState?.resetZoomInPlace(),
                          onFitPage: () =>
                              _canvasKey.currentState?.resetViewport(),
                        ),
                      ),

                      // Overlay thumbnails drawer on narrower screens
                      if (_isThumbnailsOpen && !isWideScreen) ...[
                        Positioned.fill(
                          child: GestureDetector(
                            onTap: () =>
                                setState(() => _isThumbnailsOpen = false),
                            child: Container(
                              color: Colors.black.withValues(alpha: 0.25),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 0,
                          bottom: 0,
                          left: 0,
                          child: PageThumbnailsDrawer(
                            notebookController: _notebookController,
                            pdfReadingFilter: pdfReadingFilter,
                            resolveImageFile:
                                _notebookController.resolveImageFile,
                            onImportPdf: _handleImportPdf,
                            onEditPageTemplate: _handleEditPageTemplate,
                            onExportSinglePagePdf: _handleExportSinglePagePdf,
                            onClose: () =>
                                setState(() => _isThumbnailsOpen = false),
                          ),
                        ),
                      ],
                    ],
                  );

                  // Side-by-side persistent drawer on desktop wide screens
                  if (_isThumbnailsOpen && isWideScreen) {
                    return Row(
                      children: [
                        PageThumbnailsDrawer(
                          notebookController: _notebookController,
                          pdfReadingFilter: pdfReadingFilter,
                          resolveImageFile:
                              _notebookController.resolveImageFile,
                          onImportPdf: _handleImportPdf,
                          onEditPageTemplate: _handleEditPageTemplate,
                          onExportSinglePagePdf: _handleExportSinglePagePdf,
                          onClose: () =>
                              setState(() => _isThumbnailsOpen = false),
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

class _FloatingZoomPill extends StatelessWidget {
  const _FloatingZoomPill({
    required this.zoomNotifier,
    required this.isZoomLocked,
    required this.onToggleLockZoom,
    required this.onZoomOut,
    required this.onZoomIn,
    required this.onResetZoomInPlace,
    required this.onFitPage,
  });

  final ValueNotifier<double> zoomNotifier;
  final bool isZoomLocked;
  final VoidCallback onToggleLockZoom;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomIn;
  final VoidCallback onResetZoomInPlace;
  final VoidCallback onFitPage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? const Color(0xFF181F2B).withValues(alpha: 0.94)
        : Colors.white.withValues(alpha: 0.94);
    final border =
        isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0);
    final fg = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    final fgDisabled =
        isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1);
    final lockActiveColor =
        isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);

    return ValueListenableBuilder<double>(
      valueListenable: zoomNotifier,
      builder: (context, zoom, _) {
        final percent = (zoom * 100).round();
        final canZoomOut =
            !isZoomLocked && zoom > ViewportController.minScale + 0.01;
        final canZoomIn =
            !isZoomLocked && zoom < ViewportController.maxScale - 0.01;

        return Material(
          key: const Key('floating_zoom_pill'),
          color: bg,
          elevation: 6,
          shadowColor: Colors.black.withValues(alpha: isDark ? 0.36 : 0.12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ZoomPillIconButton(
                key: const Key('zoom_out_button'),
                icon: Icons.remove_rounded,
                tooltip: l10n.zoomOutTooltip,
                color: canZoomOut ? fg : fgDisabled,
                onTap: canZoomOut ? onZoomOut : null,
              ),
              Tooltip(
                message: isZoomLocked
                    ? l10n.zoomUnlockTooltip
                    : l10n.zoomResetInPlaceTooltip,
                child: InkWell(
                  key: const Key('zoom_percentage_button'),
                  onTap: isZoomLocked ? null : onResetZoomInPlace,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 7,
                    ),
                    child: Text(
                      '$percent%',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isZoomLocked ? lockActiveColor : fg,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
              _ZoomPillIconButton(
                key: const Key('zoom_in_button'),
                icon: Icons.add_rounded,
                tooltip: l10n.zoomInTooltip,
                color: canZoomIn ? fg : fgDisabled,
                onTap: canZoomIn ? onZoomIn : null,
              ),
              Container(
                width: 1,
                height: 16,
                color: border,
              ),
              _ZoomPillIconButton(
                key: const Key('zoom_lock_button'),
                icon: isZoomLocked
                    ? Icons.lock_rounded
                    : Icons.lock_open_rounded,
                tooltip: isZoomLocked
                    ? l10n.zoomUnlockTooltip
                    : l10n.zoomLockTooltip,
                color: isZoomLocked ? lockActiveColor : fg,
                onTap: onToggleLockZoom,
              ),
              _ZoomPillIconButton(
                key: const Key('zoom_fit_button'),
                icon: Icons.fit_screen_rounded,
                tooltip: l10n.zoomFitPageTooltip,
                color: fg,
                onTap: onFitPage,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ZoomPillIconButton extends StatelessWidget {
  const _ZoomPillIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: Icon(icon, size: 16, color: color),
        ),
      ),
    );
  }
}

class _DiagnosticsBar extends StatelessWidget {
  const _DiagnosticsBar({
    required this.notebookController,
  });

  final NotebookEditorController notebookController;

  static String _kindLabel(AppLocalizations l10n, PointerDeviceKind? kind) =>
      switch (kind) {
        PointerDeviceKind.stylus => l10n.diagInputStylus,
        PointerDeviceKind.invertedStylus => l10n.diagInputStylusEraser,
        PointerDeviceKind.touch => l10n.diagInputTouch,
        PointerDeviceKind.mouse => l10n.diagInputMouse,
        PointerDeviceKind.trackpad => l10n.diagInputTrackpad,
        _ => '—',
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final activePage = notebookController.currentPage;
    final controller = activePage.canvasController;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A).withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(12),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(
          color: Color(0xFFE2E8F0),
          fontSize: 12,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${l10n.diagPage(notebookController.currentPageIndex + 1, notebookController.pageCount)}'
                '${activePage.hasPdf ? ' (${l10n.commonPdf})' : ''}',
              ),
              const _DotSep(),
              ValueListenableBuilder<InputDiagnostics>(
                valueListenable: controller.diagnostics,
                builder: (context, d, _) {
                  final pressureTag = d.hasHardwarePressure ? 'HW' : 'Sim';
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(l10n.diagInput(_kindLabel(l10n, d.lastPointerKind))),
                      const _DotSep(),
                      Text(
                        l10n.diagPressure(
                          pressureTag,
                          d.lastPressure.toStringAsFixed(2),
                        ),
                      ),
                      const _DotSep(),
                      Text(l10n.diagStrokes(d.strokeCount)),
                      const _DotSep(),
                      Text(
                        l10n.diagPoints(
                          d.lastStrokeRawPoints,
                          d.lastStrokeCommittedPoints,
                        ),
                      ),
                      const _DotSep(),
                      Text(l10n.diagRejectedTouches(d.rejectedTouchEvents)),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DotSep extends StatelessWidget {
  const _DotSep();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 8),
      child: Text('·', style: TextStyle(color: Color(0xFF64748B))),
    );
  }
}
