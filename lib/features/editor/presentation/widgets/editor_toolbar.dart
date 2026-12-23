// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/editor_tool_state.dart';
import '../../state/canvas_controller.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import 'toolbar/scrollable_toolbar_center.dart';
import 'toolbar/toolbar_center_tools.dart';
import 'toolbar/toolbar_compact_top_row.dart';
import 'toolbar/toolbar_left_zone.dart';
import 'toolbar/toolbar_popover_host.dart';
import 'toolbar/toolbar_right_zone.dart';
import 'toolbar_action_buttons.dart';

/// Responsive 3-zone floating toolbar for the multi-page + PDF editor.
///
/// Layout:
/// - **Left (fixed):** document & page navigation, page menu, PDF import/export,
///   and quick paper template selector.
/// - **Center (`Expanded` scrollable):** drawing, insertion & utility tools with
///   smooth touch/drag + mouse-wheel horizontal scrolling and subtle edge fades
///   only when overflow occurs.
/// - **Right (fixed):** Read-Only toggle and Tuning/Settings button, always
///   visible and never clipped even in narrow windows.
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

  static const double compactSplitWidthThreshold = 680.0;

  @override
  ConsumerState<EditorToolbar> createState() => _EditorToolbarState();
}

class _EditorToolbarState extends ConsumerState<EditorToolbar> {
  ToolbarPopoverKind? _activePopover;

  void _closeAllPopovers() {
    if (_activePopover != null) {
      setState(() => _activePopover = null);
    }
  }

  void _togglePopover(ToolbarPopoverKind kind) {
    setState(() {
      _activePopover = _activePopover == kind ? null : kind;
    });
  }

  void _handlePenSlotTap(
    int slotIndex,
    EditorToolState state,
    EditorToolNotifier notifier,
  ) {
    if (state.isPenActive && state.activePenSlotIndex == slotIndex) {
      _togglePopover(ToolbarPopoverKind.pen);
    } else {
      notifier.selectPenSlot(slotIndex);
      _closeAllPopovers();
    }
  }

  void _handleDropdownModeTap(
    EditorActiveMode mode,
    ToolbarPopoverKind popover,
    EditorToolState state,
    EditorToolNotifier notifier, {
    bool openOnSelect = false,
  }) {
    if (state.activeMode != mode) {
      notifier.selectMode(mode);
      if (openOnSelect) {
        setState(() => _activePopover = popover);
      } else {
        _closeAllPopovers();
      }
    } else {
      _togglePopover(popover);
    }
  }

  void _selectNonPenMode(EditorActiveMode mode, EditorToolNotifier notifier) {
    notifier.selectMode(mode);
    _closeAllPopovers();
  }

  void _handleGeometryToolTap(
    CanvasController canvasController,
    EditorToolState state,
  ) {
    if (state.readOnlyMode) return;
    final geometryTool = canvasController.geometryTool;
    if (!geometryTool.isVisible) {
      geometryTool.setVisible(true);
      setState(() => _activePopover = ToolbarPopoverKind.geometry);
    } else {
      geometryTool.setVisible(false);
      _closeAllPopovers();
    }
  }

  @override
  Widget build(BuildContext context) {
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
    final chipBg = isDark ? const Color(0xFF222B3B) : const Color(0xFFF1F5F9);

    return ListenableBuilder(
      listenable: notebook,
      builder: (context, _) {
        final activePage = notebook.currentPage;
        final canvasController = activePage.canvasController;

        final viewportWidth = MediaQuery.sizeOf(context).width;

        Widget buildCenterTools({required bool showUndoRedo}) =>
            ToolbarCenterTools(
              notebook: notebook,
              canvasController: canvasController,
              state: state,
              notifier: notifier,
              activePopover: _activePopover,
              isDark: isDark,
              fgPrimary: fgPrimary,
              fgMuted: fgMuted,
              chipBg: chipBg,
              barBorder: barBorder,
              showUndoRedo: showUndoRedo,
              onPenSlotTap: (slotIndex) =>
                  _handlePenSlotTap(slotIndex, state, notifier),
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
              onGeometryToolTap: () =>
                  _handleGeometryToolTap(canvasController, state),
              onSelectNonPenMode: (mode) => _selectNonPenMode(mode, notifier),
              onInsertImageTap: () {
                _closeAllPopovers();
                widget.onInsertImage();
              },
              onInsertEquation: widget.onInsertEquation == null
                  ? null
                  : () {
                      _closeAllPopovers();
                      widget.onInsertEquation!();
                    },
              onOpenElements: widget.onOpenElements == null
                  ? null
                  : () {
                      _closeAllPopovers();
                      widget.onOpenElements!();
                    },
              onInsertInternalLink: widget.onInsertInternalLink == null
                  ? null
                  : () {
                      _closeAllPopovers();
                      widget.onInsertInternalLink!();
                    },
              onResetZoom: widget.onResetZoom,
            );

        void handleToggleReadOnly() {
          final willEnable = !state.readOnlyMode;
          notifier.toggleReadOnlyMode();
          if (willEnable) {
            _closeAllPopovers();
          }
        }

        final VoidCallback? handleShowShortcuts = widget.onShowShortcuts == null
            ? null
            : () {
                _closeAllPopovers();
                widget.onShowShortcuts!();
              };

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Main responsive floating pill toolbar:
            // - width >= 680: single-row 3-zone layout
            // - width < 680: compact 2-row Split-Screen layout
            LayoutBuilder(
              builder: (context, constraints) {
                final effectiveWidth = constraints.hasBoundedWidth
                    ? math.min(viewportWidth, constraints.maxWidth)
                    : viewportWidth;
                final isCompactSplit =
                    effectiveWidth < EditorToolbar.compactSplitWidthThreshold;

                return Semantics(
                  container: true,
                  explicitChildNodes: true,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1480),
                    child: Container(
                      padding: isCompactSplit
                          ? const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            )
                          : const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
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
                      child: isCompactSplit
                          ? Column(
                              key: const Key('editor_toolbar_compact_two_row'),
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ToolbarCompactTopRow(
                                  notebook: notebook,
                                  activePage: activePage,
                                  canvasController: canvasController,
                                  state: state,
                                  isThumbnailsOpen: widget.isThumbnailsOpen,
                                  onToggleThumbnails: widget.onToggleThumbnails,
                                  isSearchOpen: widget.isSearchOpen,
                                  onToggleSearch: widget.onToggleSearch,
                                  onGoToPage: widget.onGoToPage,
                                  onImportPdf: widget.onImportPdf,
                                  onEditCurrentPageTemplate:
                                      widget.onEditCurrentPageTemplate,
                                  onBackToLibrary: widget.onBackToLibrary,
                                  onExportPdf: widget.onExportPdf,
                                  onToggleReadOnly: handleToggleReadOnly,
                                  onToggleTuning: () =>
                                      _togglePopover(ToolbarPopoverKind.tuning),
                                  onShowShortcuts: handleShowShortcuts,
                                  isMinimapVisible: widget.isMinimapVisible,
                                  onFitToContent: widget.onFitToContent,
                                  onToggleMinimap: widget.onToggleMinimap,
                                  isZoomboxEnabled: widget.isZoomboxEnabled,
                                  onToggleZoombox: widget.onToggleZoombox,
                                  effectiveLayoutMode:
                                      widget.effectiveLayoutMode,
                                  onTogglePageLayoutMode:
                                      widget.onTogglePageLayoutMode,
                                  onPreviousPage: widget.onPreviousPage,
                                  onNextPage: widget.onNextPage,
                                  isDark: isDark,
                                  fgPrimary: fgPrimary,
                                ),
                                Container(height: 1, color: barBorder),
                                SizedBox(
                                  key: const Key(
                                    'editor_toolbar_compact_tools_row',
                                  ),
                                  height: 44,
                                  width: double.infinity,
                                  child: ScrollableToolbarCenter(
                                    key: const Key('toolbar_center_scroll'),
                                    fadeColor: barBgOpaque,
                                    child: buildCenterTools(
                                      showUndoRedo: false,
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : Row(
                              children: [
                                // === LEFT ZONE (fixed): Document & page navigation ===
                                ToolbarLeftZone(
                                  notebook: notebook,
                                  activePage: activePage,
                                  state: state,
                                  notifier: notifier,
                                  isThumbnailsOpen: widget.isThumbnailsOpen,
                                  onToggleThumbnails: widget.onToggleThumbnails,
                                  isSearchOpen: widget.isSearchOpen,
                                  onToggleSearch: widget.onToggleSearch,
                                  onGoToPage: widget.onGoToPage,
                                  onEditCurrentPageOutlineTitle:
                                      widget.onEditCurrentPageOutlineTitle,
                                  onImportPdf: widget.onImportPdf,
                                  onEditCurrentPageTemplate:
                                      widget.onEditCurrentPageTemplate,
                                  onExportCurrentPagePdf:
                                      widget.onExportCurrentPagePdf,
                                  onBackToLibrary: widget.onBackToLibrary,
                                  onExportPdf: widget.onExportPdf,
                                  effectiveLayoutMode:
                                      widget.effectiveLayoutMode,
                                  onPreviousPage: widget.onPreviousPage,
                                  onNextPage: widget.onNextPage,
                                  isDark: isDark,
                                  fgPrimary: fgPrimary,
                                  fgMuted: fgMuted,
                                  chipBg: chipBg,
                                ),

                                ToolbarDivider(isDark: isDark),

                                // === CENTER ZONE (Expanded + horizontal scroll + wheel + edge fades) ===
                                Expanded(
                                  child: ScrollableToolbarCenter(
                                    key: const Key('toolbar_center_scroll'),
                                    fadeColor: barBgOpaque,
                                    child: buildCenterTools(showUndoRedo: true),
                                  ),
                                ),

                                ToolbarDivider(isDark: isDark),

                                // === RIGHT ZONE (fixed): Read-Only, Tuning/Settings & Shortcuts ===
                                ToolbarRightZone(
                                  activePage: activePage,
                                  readOnlyMode: state.readOnlyMode,
                                  isTuningOpen:
                                      _activePopover ==
                                      ToolbarPopoverKind.tuning,
                                  isDark: isDark,
                                  chipBg: chipBg,
                                  barBorder: barBorder,
                                  fgMuted: fgMuted,
                                  isWhiteboard: notebook.isWhiteboard,
                                  isMinimapVisible: widget.isMinimapVisible,
                                  onFitToContent: widget.onFitToContent,
                                  onToggleMinimap: widget.onToggleMinimap,
                                  isZoomboxEnabled: widget.isZoomboxEnabled,
                                  onToggleZoombox: widget.onToggleZoombox,
                                  effectiveLayoutMode:
                                      widget.effectiveLayoutMode,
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
                );
              },
            ),

            if (_activePopover != null)
              ToolbarPopoverHost(
                activePopover: _activePopover,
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
                onClose: _closeAllPopovers,
              ),
          ],
        );
      },
    );
  }
}
