import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/platform/screen_wakelock_service.dart';
import '../../library/data/pdf_export_service.dart';
import '../../library/presentation/widgets/export_pdf_dialog.dart';
import '../../library/state/library_providers.dart';
import '../domain/editor_tool_state.dart';
import '../domain/notebook_navigation.dart';
import '../domain/page_model.dart';
import '../rendering/lasso_screenshot_service.dart';
import '../state/editor_providers.dart';
import '../state/notebook_editor_controller.dart';
import 'widgets/diagnostics_bar.dart';
import 'widgets/editor_toolbar.dart';
import 'widgets/floating_zoom_pill.dart';
import 'widgets/jump_to_page_dialog.dart';
import 'widgets/notebook_search_bar.dart';
import 'widgets/page_canvas_view.dart';
import 'widgets/page_template_dialog.dart';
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
  final ValueNotifier<bool> _isThumbnailsOpen = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isSearchOpen = ValueNotifier<bool>(false);
  final ValueNotifier<String?> _selectedObjectId = ValueNotifier<String?>(null);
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
      if (_selectedObjectId.value != null) {
        _selectedObjectId.value = null;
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
    _isThumbnailsOpen.dispose();
    _isSearchOpen.dispose();
    _selectedObjectId.dispose();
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

  void _openSearchOverlay() {
    if (!_notebookController.hasPages) return;
    if (!_isSearchOpen.value) {
      _isSearchOpen.value = true;
    }
  }

  void _toggleSearchOverlay() {
    if (!_notebookController.hasPages) return;
    _isSearchOpen.value = !_isSearchOpen.value;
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
    if (result.objectId != null && !_isReadOnly) {
      _selectedObjectId.value = result.objectId;
    }
  }

  void _handleEscapeShortcut() {
    FocusManager.instance.primaryFocus?.unfocus();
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

    _isExportingPdf = true;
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
                    child: ValueListenableBuilder<String?>(
                      valueListenable: _selectedObjectId,
                      builder: (context, selectedObjectId, _) => PageCanvasView(
                        key: _canvasKey,
                        notebookController: _notebookController,
                        templateRevision: _notebookController.templateRevision,
                        zoomNotifier: _zoomNotifier,
                        resolveImageFile: _notebookController.resolveImageFile,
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
                      ),
                    ),
                  ),

                  // Floating top toolbar
                  Positioned(
                    top: 12,
                    left: 16,
                    right: 16,
                    child: Center(
                      child: ListenableBuilder(
                        listenable: Listenable.merge(<Listenable>[
                          _isThumbnailsOpen,
                          _isSearchOpen,
                        ]),
                        builder: (context, _) => EditorToolbar(
                          notebookController: _notebookController,
                          isThumbnailsOpen: _isThumbnailsOpen.value,
                          onToggleThumbnails: () => _isThumbnailsOpen.value =
                              !_isThumbnailsOpen.value,
                          isSearchOpen: _isSearchOpen.value,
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
                    child: IgnorePointer(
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
                            ),
                          );
                        },
                      ),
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
                        );
                      },
                    ),
                  ),

                  // Overlay thumbnails drawer on narrower screens
                  if (!isWideScreen)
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

              // Side-by-side persistent drawer on desktop wide screens
              if (isWideScreen) {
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
