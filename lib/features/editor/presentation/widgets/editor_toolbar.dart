// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/editor_tool_state.dart';
import '../../state/canvas_controller.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import 'toolbar/scrollable_toolbar_center.dart';
import 'toolbar/toolbar_center_tools.dart';
import 'toolbar/toolbar_icon_buttons.dart';
import 'toolbar/toolbar_interaction_dispatcher.dart';
import 'toolbar/toolbar_layout_metrics.dart';
import 'toolbar/toolbar_left_zone.dart';
import 'toolbar/toolbar_popover_host.dart';
import 'toolbar/toolbar_right_zone.dart';

/// Compact, icon-first, responsive 3-zone floating toolbar for InkNotes.
///
/// Adapts cleanly across Portrait (`600×960`, `768×1024`), Landscape (`840+`,
/// `1280×800`, `1440×900`), and narrow fallback (`< 480 dp`) viewports without
/// losing any tool or document action.
class EditorToolbar extends ConsumerStatefulWidget {
  const EditorToolbar({
    super.key,
    required this.notebookController,
    required this.isThumbnailsOpen,
    required this.onToggleThumbnails,
    required this.onImportPdf,
    required this.onInsertImage,
    required this.onEditCurrentPageTemplate,
    required this.onExportCurrentPagePdf,
    required this.onResetZoom,
    this.isSearchOpen = false,
    this.onToggleSearch,
    this.onGoToPage,
    this.onEditCurrentPageOutlineTitle,
    this.onBackToLibrary,
    this.onExportPdf,
    this.onShowShortcuts,
    this.isMinimapVisible = false,
    this.onFitToContent,
    this.onToggleMinimap,
    this.onInsertEquation,
    this.onOpenElements,
    this.onInsertInternalLink,
    this.isZoomboxEnabled = false,
    this.onToggleZoombox,
    this.effectiveLayoutMode = EditorPageLayoutMode.singlePage,
    this.onTogglePageLayoutMode,
    this.onPreviousPage,
    this.onNextPage,
  });

  final NotebookEditorController notebookController;
  final bool isThumbnailsOpen;
  final VoidCallback onToggleThumbnails;
  final VoidCallback onImportPdf;
  final VoidCallback onInsertImage;
  final VoidCallback onEditCurrentPageTemplate;
  final VoidCallback onExportCurrentPagePdf;
  final VoidCallback onResetZoom;
  final bool isSearchOpen;
  final VoidCallback? onToggleSearch;
  final VoidCallback? onGoToPage;
  final VoidCallback? onEditCurrentPageOutlineTitle;
  final VoidCallback? onBackToLibrary;
  final VoidCallback? onExportPdf;
  final VoidCallback? onShowShortcuts;
  final bool isMinimapVisible;
  final VoidCallback? onFitToContent;
  final VoidCallback? onToggleMinimap;
  final VoidCallback? onInsertEquation;
  final VoidCallback? onOpenElements;
  final VoidCallback? onInsertInternalLink;
  final bool isZoomboxEnabled;
  final VoidCallback? onToggleZoombox;
  final EditorPageLayoutMode effectiveLayoutMode;
  final VoidCallback? onTogglePageLayoutMode;
  final VoidCallback? onPreviousPage;
  final VoidCallback? onNextPage;

  static const double landscapeWidthThreshold =
      ToolbarLayoutMetrics.landscapeThreshold;

  @override
  ConsumerState<EditorToolbar> createState() => _EditorToolbarState();
}

class _EditorToolbarState extends ConsumerState<EditorToolbar> {
  ToolbarPopoverKind? _activePopover;

  void _setPopover(ToolbarPopoverKind? kind) {
    if (_activePopover != kind) {
      setState(() => _activePopover = kind);
    }
  }

  void _togglePopover(ToolbarPopoverKind kind) =>
      _setPopover(_activePopover == kind ? null : kind);

  VoidCallback? _closeThen(VoidCallback? callback) => callback == null
      ? null
      : () {
          _setPopover(null);
          callback();
        };

  void _handlePenSlotTap(
    int slotIndex,
    EditorToolState state,
    EditorToolNotifier notifier,
  ) {
    if (state.readOnlyMode) return;
    if (state.isPenActive && state.activePenSlotIndex == slotIndex) {
      _togglePopover(ToolbarPopoverKind.pen);
    } else {
      notifier.selectPenSlot(slotIndex);
      _setPopover(null);
    }
  }

  void _handleDropdownModeTap(
    EditorActiveMode mode,
    ToolbarPopoverKind popover,
    EditorToolState state,
    EditorToolNotifier notifier, {
    bool openOnSelect = false,
  }) {
    if (state.readOnlyMode) return;
    if (state.activeMode != mode) {
      notifier.selectMode(mode);
      _setPopover(openOnSelect ? popover : null);
    } else {
      _togglePopover(popover);
    }
  }

  void _selectModeAndClose(
    EditorActiveMode mode,
    EditorToolState state,
    EditorToolNotifier notifier,
  ) {
    if (state.readOnlyMode) return;
    notifier.selectMode(mode);
    _setPopover(null);
  }

  void _handleConfigureGeometry(
    EditorToolState state,
    CanvasController canvasController,
    EditorToolNotifier notifier,
  ) {
    if (state.readOnlyMode) return;
    notifier.setLastStudyHubTool(StudyHubTool.geometry);
    canvasController.geometryTool.setVisible(true);
    _setPopover(ToolbarPopoverKind.geometry);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<EditorToolState>(editorToolProvider, (prev, next) {
      if (prev == null || _activePopover == null) return;
      if (next.readOnlyMode && !prev.readOnlyMode) {
        _setPopover(null);
        return;
      }
      if (prev.activeMode != next.activeMode &&
          !ToolbarPopoverHost.matchesToolState(_activePopover!, next)) {
        _setPopover(null);
      }
    });
    final state = ref.watch(editorToolProvider);
    final notifier = ref.read(editorToolProvider.notifier);
    final notebook = widget.notebookController;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final barBgOpaque = isDark ? const Color(0xFF181F2B) : Colors.white;
    final barBg = barBgOpaque.withValues(alpha: 0.96);
    final barBorder = isDark
        ? const Color(0xFF2B3548)
        : const Color(0xFFE2E8F0);
    final fgPrimary = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF1E293B);
    final fgMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return ListenableBuilder(
      listenable: notebook,
      builder: (context, _) {
        final activePage = notebook.currentPage;
        final canvasController = activePage.canvasController;
        final fallbackWidth = MediaQuery.sizeOf(context).width;

        void handleToggleReadOnly() {
          final willEnable = !state.readOnlyMode;
          notifier.toggleReadOnlyMode();
          if (willEnable) _setPopover(null);
        }

        final handleShowShortcuts = _closeThen(widget.onShowShortcuts);
        final handleInsertEquation = _closeThen(widget.onInsertEquation);
        final handleOpenElements = _closeThen(widget.onOpenElements);
        final handleInsertInternalLink = _closeThen(
          widget.onInsertInternalLink,
        );

        return LayoutBuilder(
          builder: (context, constraints) {
            final effectiveWidth = constraints.hasBoundedWidth
                ? constraints.maxWidth
                : fallbackWidth;
            final metrics = ToolbarLayoutMetrics.forWidth(
              effectiveWidth,
              hasBackButton: widget.onBackToLibrary != null,
            );
            final maxAvailableHeight = constraints.hasBoundedHeight
                ? constraints.maxHeight
                : null;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  container: true,
                  explicitChildNodes: true,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1480),
                    child: Container(
                      key: const Key('editor_toolbar_container'),
                      padding: EdgeInsets.symmetric(
                        horizontal: metrics.barHorizontalPadding,
                        vertical: metrics.barVerticalPadding,
                      ),
                      decoration: BoxDecoration(
                        color: barBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: barBorder),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: isDark ? 0.36 : 0.08,
                            ),
                            blurRadius: 18,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          ToolbarLeftZone(
                            notebook: notebook,
                            activePage: activePage,
                            metrics: metrics,
                            isThumbnailsOpen: widget.isThumbnailsOpen,
                            onToggleThumbnails: widget.onToggleThumbnails,
                            isSearchOpen: widget.isSearchOpen,
                            onToggleSearch: widget.onToggleSearch,
                            onGoToPage: widget.onGoToPage,
                            onBackToLibrary: widget.onBackToLibrary,
                            effectiveLayoutMode: widget.effectiveLayoutMode,
                            onPreviousPage: widget.onPreviousPage,
                            onNextPage: widget.onNextPage,
                            isDark: isDark,
                          ),
                          CompactToolbarDivider(
                            isDark: isDark,
                            horizontalMargin: metrics.dividerHorizontalMargin,
                          ),
                          Expanded(
                            child: ScrollableToolbarCenter(
                              key: const Key('toolbar_center_scroll'),
                              fadeColor: barBgOpaque,
                              child: ToolbarCenterTools(
                                notebook: notebook,
                                canvasController: canvasController,
                                state: state,
                                metrics: metrics,
                                activePopover: _activePopover,
                                isDark: isDark,
                                fgPrimary: fgPrimary,
                                onPenSlotTap: (i) =>
                                    _handlePenSlotTap(i, state, notifier),
                                onQuickCyclePenSlot: () {
                                  if (state.readOnlyMode) return;
                                  final nextSlot =
                                      (state.activePenSlotIndex + 1) %
                                      EditorToolState.penSlotCount;
                                  notifier.selectPenSlot(nextSlot);
                                  _setPopover(null);
                                },
                                onHighlighterTap: () => _handleDropdownModeTap(
                                  EditorActiveMode.highlighter,
                                  ToolbarPopoverKind.highlighter,
                                  state,
                                  notifier,
                                ),
                                onEraserTap: () => _handleDropdownModeTap(
                                  EditorActiveMode.strokeEraser,
                                  ToolbarPopoverKind.eraser,
                                  state,
                                  notifier,
                                ),
                                onLassoTap: () => _handleDropdownModeTap(
                                  EditorActiveMode.lasso,
                                  ToolbarPopoverKind.lasso,
                                  state,
                                  notifier,
                                ),
                                onShapeTap: () => _handleDropdownModeTap(
                                  EditorActiveMode.shape,
                                  ToolbarPopoverKind.shape,
                                  state,
                                  notifier,
                                  openOnSelect: true,
                                ),
                                onSelectTextTool: () => _selectModeAndClose(
                                  EditorActiveMode.textBox,
                                  state,
                                  notifier,
                                ),
                                onSelectStickyNote: () => _selectModeAndClose(
                                  EditorActiveMode.stickyNote,
                                  state,
                                  notifier,
                                ),
                                onToggleInsertHub: () {
                                  if (!state.readOnlyMode) {
                                    _togglePopover(
                                      ToolbarPopoverKind.insertHub,
                                    );
                                  }
                                },
                                onStudyHubPrimaryTap: () => _setPopover(
                                  ToolbarInteractionDispatcher.handleStudyHubPrimaryTap(
                                    state: state,
                                    canvasController: canvasController,
                                    notifier: notifier,
                                    currentPopover: _activePopover,
                                  ),
                                ),
                                onStudyHubChevronTap: () {
                                  if (!state.readOnlyMode) {
                                    _togglePopover(ToolbarPopoverKind.studyHub);
                                  }
                                },
                                onInsertEquation: handleInsertEquation,
                              ),
                            ),
                          ),
                          CompactToolbarDivider(
                            isDark: isDark,
                            horizontalMargin: metrics.dividerHorizontalMargin,
                          ),
                          ToolbarRightZone(
                            notebook: notebook,
                            activePage: activePage,
                            canvasController: canvasController,
                            state: state,
                            notifier: notifier,
                            metrics: metrics,
                            isDark: isDark,
                            onEditCurrentPageTemplate:
                                widget.onEditCurrentPageTemplate,
                            onImportPdf: widget.onImportPdf,
                            onExportCurrentPagePdf:
                                widget.onExportCurrentPagePdf,
                            onExportPdf: widget.onExportPdf,
                            onToggleSearch: widget.onToggleSearch,
                            onResetZoom: widget.onResetZoom,
                            onGoToPage: widget.onGoToPage,
                            onEditCurrentPageOutlineTitle:
                                widget.onEditCurrentPageOutlineTitle,
                            isMinimapVisible: widget.isMinimapVisible,
                            onFitToContent: widget.onFitToContent,
                            onToggleMinimap: widget.onToggleMinimap,
                            isZoomboxEnabled: widget.isZoomboxEnabled,
                            onToggleZoombox: widget.onToggleZoombox,
                            effectiveLayoutMode: widget.effectiveLayoutMode,
                            onTogglePageLayoutMode:
                                widget.onTogglePageLayoutMode,
                            onToggleReadOnly: handleToggleReadOnly,
                            onToggleTuning: () =>
                                _togglePopover(ToolbarPopoverKind.tuning),
                            onShowShortcuts: handleShowShortcuts,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_activePopover != null)
                  ToolbarPopoverHost(
                    activePopover: _activePopover,
                    maxAvailableHeight: maxAvailableHeight,
                    state: state,
                    notifier: notifier,
                    notebook: notebook,
                    activePage: activePage,
                    canvasController: canvasController,
                    isDark: isDark,
                    barBg: barBg,
                    barBorder: barBorder,
                    fgPrimary: fgPrimary,
                    fgMuted: fgMuted,
                    onClose: () => _setPopover(null),
                    onSelectStickyNote: () => _selectModeAndClose(
                      EditorActiveMode.stickyNote,
                      state,
                      notifier,
                    ),
                    onInsertPhoto: () {
                      if (state.readOnlyMode) return;
                      _setPopover(null);
                      widget.onInsertImage();
                    },
                    onInsertEquation: handleInsertEquation,
                    onOpenElements: handleOpenElements,
                    onInsertInternalLink: handleInsertInternalLink,
                    onSelectInternalLinkTool: () => _selectModeAndClose(
                      EditorActiveMode.internalLink,
                      state,
                      notifier,
                    ),
                    onSelectStudyHubTool: (tool) => _setPopover(
                      ToolbarInteractionDispatcher.handleStudyHubPopoverPick(
                        tool: tool,
                        state: state,
                        canvasController: canvasController,
                        notifier: notifier,
                      ),
                    ),
                    onConfigureGeometry: () => _handleConfigureGeometry(
                      state,
                      canvasController,
                      notifier,
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
