// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/platform/screen_wakelock_service.dart';
import '../../library/domain/notebook.dart';
import '../../library/state/library_providers.dart';
import '../domain/editor_tool_state.dart';
import '../domain/notebook_navigation.dart';
import '../domain/page_model.dart';
import '../domain/page_objects.dart';
import '../state/editor_providers.dart';
import '../state/notebook_editor_controller.dart';
import '../state/page_layout_mode.dart';
import '../state/tools/stylus_side_button_controller.dart';
import '../state/viewport_controller.dart';
import '../state/zoombox_controller.dart';
import 'widgets/editor_document_actions.dart';
import 'widgets/editor_keyboard_shortcuts.dart';
import 'widgets/editor_screen_overlays.dart';
import 'widgets/jump_to_page_dialog.dart';
import 'widgets/notebook_search_bar.dart';
import 'widgets/page_canvas_view.dart';
import 'widgets/page_thumbnails_drawer.dart';
import 'widgets/shortcuts_help_dialog.dart';
import 'widgets/sidebar_outline_view.dart';
import 'widgets/stylus_latch_badge.dart';
import 'widgets/toolbar/floating_undo_redo_pill.dart';
import 'widgets/two_page_spread_view.dart';
import 'widgets/zoombox_overlay.dart';

/// Multi-page notebook editor screen with vector templates, PDF background
/// import (`pdfrx` + `file_picker`), silent background `.ink` autosave,
/// vector PDF export, collapsible thumbnails panel, and isolated per-page
/// ink & Undo/Redo state.
class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({
    super.key,
    this.notebookId,
    this.initialNotebookType = NotebookType.notebook,
    this.initialPageId,
    this.initialPageIndex,
  });

  /// When non-null, loads and persists the notebook via [libraryRepositoryProvider].
  /// When null, runs as a standalone in-memory editor session (useful for tests).
  final String? notebookId;

  /// Initial document mode (`notebook` or `whiteboard`) used for standalone
  /// sessions and before persisted metadata loads from disk.
  final NotebookType initialNotebookType;

  /// Optional stable page ID to open directly on (e.g. from cross-notebook
  /// internal link navigation).
  final String? initialPageId;

  /// Optional 0-based page index fallback when opening directly on a page.
  final int? initialPageIndex;

  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen> {
  late final NotebookEditorController _notebookController;
  late final ScreenWakeLockService _wakeLockService;
  late final EditorDocumentActions _documentActions;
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
    _documentActions = EditorDocumentActions(
      getContext: () => context,
      isMounted: () => mounted,
      notebookController: _notebookController,
      ref: ref,
      selectedObjectId: _selectedObjectId,
      isReadOnly: () => _isReadOnly,
      computeVisiblePageCenter: _computeVisiblePageCenter,
      onResetViewport: () => _canvasKey.currentState?.resetViewport(),
      showMessage: _showMessage,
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
          final geometry =
              _notebookController.currentPage.canvasController.geometryTool;
          geometry.toggleVisible();
          if (geometry.isVisible) {
            ref
                .read(editorToolProvider.notifier)
                .setLastStudyHubTool(StudyHubTool.geometry);
          }
        }
      },
      onFitToContent: _handleFitToContent,
      onToggleMinimap: _handleToggleMinimap,
      onInsertEquation: () =>
          unawaited(_documentActions.handleInsertEquation()),
      onConfirmActiveDraft: _handleConfirmActiveDraft,
      onStylusSideButtonKeyEvent: (event) {
        final toolState = ref.read(editorToolProvider);
        return _stylusSideButtonController.handleKeyEvent(
          event,
          configuredAction: toolState.stylusSideButtonAction,
          binding: toolState.stylusButtonBinding,
          readOnly: _isReadOnly,
        );
      },
    );
    HardwareKeyboard.instance.addHandler(_shortcutsHandler.handleKeyEvent);
  }

  Future<void> _loadPersistedNotebook() async {
    await _notebookController.loadPersistedNotebook(
      initialPageId: widget.initialPageId,
      initialPageIndex: widget.initialPageIndex,
    );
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
        _setSelectedObjectId(null);
      }
    }
  }

  void _setSelectedObjectId(String? nextId) {
    final prevId = _selectedObjectId.value;
    if (prevId != null && prevId != nextId && _notebookController.hasPages) {
      for (final p in _notebookController.pages) {
        if (p.discardDraftTextObjectIfEmpty(prevId)) break;
      }
    }
    if (_selectedObjectId.value != nextId) {
      _selectedObjectId.value = nextId;
    }
  }

  void _syncZoomboxPageSize({bool resetRect = false}) {
    if (!_notebookController.hasPages || _notebookController.isWhiteboard) {
      return;
    }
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
    if (!_notebookController.hasPages || _notebookController.isWhiteboard) {
      return;
    }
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
    if (!_notebookController.hasPages || _notebookController.isWhiteboard) {
      return;
    }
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
    if (_notebookController.isWhiteboard || !_notebookController.hasPages) {
      return;
    }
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
      await _notebookController.flushPendingSaves().timeout(
        const Duration(seconds: 3),
        onTimeout: () {},
      );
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
    if (notice.unsupportedFormatVersion) {
      final found =
          notice.foundFormatVersion ?? (InkBinaryCodec.currentVersion + 1);
      final maxSupported =
          notice.maxSupportedFormatVersion ?? InkBinaryCodec.currentVersion;
      _showMessage(
        l10n.pageUnsupportedFormatVersionMessage(
          notice.pageIndex + 1,
          found,
          maxSupported,
        ),
      );
      return;
    }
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
    if (_isReadOnly ||
        _isTypingInTextField() ||
        !_notebookController.hasPages) {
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
    if (_isReadOnly ||
        _isTypingInTextField() ||
        !_notebookController.hasPages) {
      return;
    }
    if (_notebookController.cutCurrentPageLasso()) {
      final l10n = AppLocalizations.of(context);
      if (l10n != null) _showMessage(l10n.lassoCutMessage);
    }
  }

  void _handlePasteShortcut() {
    if (_isReadOnly ||
        _isTypingInTextField() ||
        !_notebookController.hasPages) {
      return;
    }
    _notebookController.pasteLassoToCurrentPage();
  }

  void _syncSelectionAfterHistoryChange() {
    final selId = _selectedObjectId.value;
    if (selId == null || !_notebookController.hasPages) return;
    if (_notebookController.currentPage.objectById(selId) == null) {
      _selectedObjectId.value = null;
    }
  }

  void _handleUndoShortcut() {
    if (_isReadOnly ||
        _isTypingInTextField() ||
        !_notebookController.hasPages) {
      return;
    }
    _notebookController.currentPage.canvasController.undo();
    _syncSelectionAfterHistoryChange();
  }

  void _handleRedoShortcut() {
    if (_isReadOnly ||
        _isTypingInTextField() ||
        !_notebookController.hasPages) {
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
    final draft =
        _notebookController.currentPage.canvasController.polylineDraft;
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
      _setSelectedObjectId(null);
    }
  }

  Future<void> _handleBackToLibrary() async {
    await _notebookController.flushPendingSaves();
    if (!mounted) return;
    Navigator.of(context).maybePop();
  }

  Future<void> _handleFollowInternalLink(InternalLinkPageObject link) async {
    final result = await _notebookController.followInternalLink(link);
    if (!mounted) return;
    switch (result) {
      case InternalLinkSameNotebookJump():
        // NotebookEditorController.followInternalLink already selected the
        // target page and bumped navigationRevision; viewport scrolls smoothly.
        break;
      case InternalLinkCrossNotebookJump(
        :final targetNotebookId,
        :final targetNotebookType,
        :final targetPageId,
        :final targetPageIndex,
      ):
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => EditorScreen(
              notebookId: targetNotebookId,
              initialNotebookType: targetNotebookType,
              initialPageId: targetPageId,
              initialPageIndex: targetPageIndex,
            ),
          ),
        );
      case InternalLinkBroken(:final reason):
        final l10n = AppLocalizations.of(context);
        if (l10n == null) return;
        final message = switch (reason) {
          InternalLinkFailureReason.notebookNotFound =>
            l10n.internalLinkBrokenNotebookNotFound,
          InternalLinkFailureReason.notebookInTrash =>
            l10n.internalLinkBrokenNotebookInTrash,
          InternalLinkFailureReason.pageNotFound =>
            l10n.internalLinkBrokenPageNotFound,
          InternalLinkFailureReason.pageInTrash =>
            l10n.internalLinkBrokenPageInTrash,
          InternalLinkFailureReason.invalidTarget =>
            l10n.internalLinkBrokenInvalidTarget,
        };
        _showMessage(message);
    }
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
          onImportPdf: _documentActions.handleImportPdf,
          onEditPageTemplate: _documentActions.handleEditPageTemplate,
          onExportSinglePagePdf: _documentActions.handleExportSinglePagePdf,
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
        if (prev != next && _selectedObjectId.value != null) {
          _setSelectedObjectId(null);
        }
      },
    );
    ref.listen<bool>(editorToolProvider.select((s) => s.keepScreenOn), (
      prev,
      next,
    ) {
      unawaited(_wakeLockService.setEnabled(next));
    });
    ref.listen<bool>(editorToolProvider.select((s) => s.readOnlyMode), (
      prev,
      next,
    ) {
      if (next) {
        _stylusSideButtonController.clear();
        FocusManager.instance.primaryFocus?.unfocus();
        if (_notebookController.hasPages) {
          _notebookController.currentPage.canvasController
              .clearLassoSelection();
        }
        if (_selectedObjectId.value != null) {
          _setSelectedObjectId(null);
        }
      }
    });
    ref.listen<StylusSideButtonAction>(
      editorToolProvider.select((s) => s.stylusSideButtonAction),
      (prev, next) {
        if (next == StylusSideButtonAction.none) {
          _stylusSideButtonController.clear();
        }
      },
    );
    ref.listen<StylusButtonBinding>(
      editorToolProvider.select((s) => s.stylusButtonBinding),
      (prev, next) {
        if (prev != next) {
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
                return const EditorLoadingView();
              }

              final effectiveLayoutMode = PageSpreadLayout.effectiveMode(
                preferredMode: preferredLayoutMode,
                isWhiteboard: _notebookController.isWhiteboard,
              );

              final editorCanvasStack = LayoutBuilder(
                builder: (context, stackConstraints) {
                  final canvasWidth = stackConstraints.hasBoundedWidth
                      ? stackConstraints.maxWidth
                      : MediaQuery.sizeOf(context).width;
                  return Stack(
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
                                onSelectObject: (id) {
                                  if (id != null &&
                                      _notebookController.hasPages) {
                                    _notebookController
                                        .currentPage
                                        .canvasController
                                        .clearLassoSelection();
                                  }
                                  _setSelectedObjectId(id);
                                },
                                onInsertInternalLink: () => unawaited(
                                  _documentActions.handleInsertInternalLink(),
                                ),
                                onShowMessage: _showMessage,
                                onEditEquation: (page, eq) => unawaited(
                                  _documentActions.handleEditEquation(page, eq),
                                ),
                                onFollowInternalLink: (link) =>
                                    unawaited(_handleFollowInternalLink(link)),
                                onEditInternalLink: (page, link) => unawaited(
                                  _documentActions.handleEditInternalLink(
                                    page,
                                    link,
                                  ),
                                ),
                                onSaveObjectAsElement: (obj) => unawaited(
                                  _documentActions.handleSaveObjectAsElement(
                                    obj,
                                  ),
                                ),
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
                              onSelectObject: (id) {
                                if (id != null &&
                                    _notebookController.hasPages) {
                                  _notebookController
                                      .currentPage
                                      .canvasController
                                      .clearLassoSelection();
                                }
                                _setSelectedObjectId(id);
                              },
                              onInsertInternalLink: () => unawaited(
                                _documentActions.handleInsertInternalLink(),
                              ),
                              onShowMessage: _showMessage,
                              onLassoScreenshot:
                                  _documentActions.handleLassoScreenshot,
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
                              onLassoSaveToElements: (page) => unawaited(
                                _documentActions.handleSaveLassoAsElement(page),
                              ),
                              onEditEquation: (page, eq) => unawaited(
                                _documentActions.handleEditEquation(page, eq),
                              ),
                              onFollowInternalLink: (link) =>
                                  unawaited(_handleFollowInternalLink(link)),
                              onEditInternalLink: (page, link) => unawaited(
                                _documentActions.handleEditInternalLink(
                                  page,
                                  link,
                                ),
                              ),
                              onSaveObjectAsElement: (obj) => unawaited(
                                _documentActions.handleSaveObjectAsElement(obj),
                              ),
                              stylusSideButtonController:
                                  _stylusSideButtonController,
                              onMultiFingerUndo: _handleMultiFingerUndo,
                              onMultiFingerRedo: _handleMultiFingerRedo,
                              zoomboxController:
                                  _notebookController.isWhiteboard
                                  ? null
                                  : _zoomboxController,
                            );
                          },
                        ),
                      ),

                      // Floating top toolbar (or Exit-Zen button in Zen mode)
                      EditorTopBarOverlay(
                        notebookController: _notebookController,
                        isZenMode: _isZenMode,
                        isThumbnailsOpen: _isThumbnailsOpen,
                        isSearchOpen: _isSearchOpen,
                        isMinimapOpen: _isMinimapOpen,
                        zoomboxController: _zoomboxController,
                        effectiveLayoutMode: effectiveLayoutMode,
                        canPopToLibrary: canPopToLibrary,
                        onExitZen: () => _setZenMode(false),
                        onToggleThumbnails: () {
                          if (_notebookController.isWhiteboard) return;
                          _isThumbnailsOpen.value = !_isThumbnailsOpen.value;
                        },
                        onToggleSearch: _toggleSearchOverlay,
                        onGoToPage: () => unawaited(_handleGoToPage()),
                        onEditCurrentPageOutlineTitle: () =>
                            unawaited(_handleEditCurrentPageOutlineTitle()),
                        onImportPdf: _documentActions.handleImportPdf,
                        onInsertImage: _documentActions.handleInsertImage,
                        onInsertEquation: () =>
                            unawaited(_documentActions.handleInsertEquation()),
                        onOpenElements: () => unawaited(
                          _documentActions.handleOpenElementsLibrary(),
                        ),
                        onInsertInternalLink: () => unawaited(
                          _documentActions.handleInsertInternalLink(),
                        ),
                        onEditCurrentPageTemplate: () =>
                            _documentActions.handleEditPageTemplate(
                              _notebookController.currentPageIndex,
                            ),
                        onExportCurrentPagePdf: () =>
                            _documentActions.handleExportSinglePagePdf(
                              _notebookController.currentPageIndex,
                            ),
                        onExportPdf: _documentActions.handleExportPdf,
                        onBackToLibrary: _handleBackToLibrary,
                        onResetZoom: _resetViewport,
                        onShowShortcuts: () =>
                            unawaited(_handleShowShortcutsHelp()),
                        onFitToContent: _handleFitToContent,
                        onToggleMinimap: _handleToggleMinimap,
                        onToggleZoombox: _handleToggleZoombox,
                        onTogglePageLayoutMode: _handleTogglePageLayoutMode,
                        onPreviousPage: _handlePreviousPageOrSpread,
                        onNextPage: _handleNextPageOrSpread,
                        availableWidth: canvasWidth,
                      ),

                      // Transient stylus side-button latch indicator (zero setState)
                      Positioned(
                        top: 72,
                        left: 16,
                        right: 16,
                        child: IgnorePointer(
                          child: Center(
                            child: StylusLatchBadge(
                              activeLatch:
                                  _stylusSideButtonController.activeLatch,
                            ),
                          ),
                        ),
                      ),

                      // Floating internal-link back-navigation pill
                      EditorInternalLinkBackOverlay(
                        notebookController: _notebookController,
                        onNavigateBack: _notebookController.navigateBack,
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

                      EditorDiagnosticsOverlay(
                        notebookController: _notebookController,
                        isWideScreen: isWideScreen,
                      ),

                      EditorSaveStatusOverlay(
                        notebookController: _notebookController,
                      ),

                      if (_notebookController.isWhiteboard)
                        EditorWhiteboardMinimapOverlay(
                          notebookController: _notebookController,
                          isMinimapOpen: _isMinimapOpen,
                          readViewportController: () =>
                              _canvasKey.currentState?.viewportController,
                        ),

                      EditorFloatingUndoRedoOverlay(
                        notebookController: _notebookController,
                        isZenMode: _isZenMode,
                        availableWidth: canvasWidth,
                      ),

                      EditorFloatingZoomOverlay(
                        zoomNotifier: _zoomNotifier,
                        isWhiteboard: _notebookController.isWhiteboard,
                        notebookController: _notebookController,
                        effectiveLayoutMode: effectiveLayoutMode,
                        onGoToPage: () => unawaited(_handleGoToPage()),
                        availableWidth: canvasWidth,
                        onZoomOut: () => _zoomBy(0.85),
                        onZoomIn: () => _zoomBy(1.18),
                        onResetZoomInPlace: _resetZoomInPlace,
                        onFitPage: _resetViewport,
                      ),

                      if (!isWideScreen && !_notebookController.isWhiteboard)
                        EditorNarrowThumbnailsOverlay(
                          isThumbnailsOpen: _isThumbnailsOpen,
                          onDismiss: () => _isThumbnailsOpen.value = false,
                          drawerBuilder: (_) => _buildThumbnailsDrawer(),
                        ),
                    ],
                  );
                },
              );

              final viewportHeight = MediaQuery.sizeOf(context).height;
              final zoomboxHeight = (viewportHeight * 0.34).clamp(200.0, 340.0);

              final editorWorkspace = Column(
                children: [
                  Expanded(child: editorCanvasStack),
                  if (!_notebookController.isWhiteboard)
                    EditorZoomboxDock(
                      zoomboxController: _zoomboxController,
                      notebookController: _notebookController,
                      zoomNotifier: _zoomNotifier,
                      height: zoomboxHeight,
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
