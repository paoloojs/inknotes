import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/advanced_lasso.dart';
import '../../domain/editor_tool_state.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import 'eraser_settings_popover.dart';
import 'highlighter_settings_popover.dart';
import 'lasso_settings_popover.dart';
import 'page_menu_button.dart';
import 'pen_settings_popover.dart';
import 'shape_settings_popover.dart';
import 'tool_tuning_panel.dart';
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

  @override
  ConsumerState<EditorToolbar> createState() => _EditorToolbarState();
}

class _EditorToolbarState extends ConsumerState<EditorToolbar> {
  bool _showPenPopover = false;
  bool _showHighlighterPopover = false;
  bool _showEraserPopover = false;
  bool _showLassoPopover = false;
  bool _showShapePopover = false;
  bool _showTuningPanel = false;

  void _closeAllPopovers() {
    if (_showPenPopover ||
        _showHighlighterPopover ||
        _showEraserPopover ||
        _showLassoPopover ||
        _showShapePopover ||
        _showTuningPanel) {
      setState(() {
        _showPenPopover = false;
        _showHighlighterPopover = false;
        _showEraserPopover = false;
        _showLassoPopover = false;
        _showShapePopover = false;
        _showTuningPanel = false;
      });
    }
  }

  void _handlePenSlotTap(
    int slotIndex,
    EditorToolState state,
    EditorToolNotifier notifier,
  ) {
    if (state.isPenActive && state.activePenSlotIndex == slotIndex) {
      setState(() {
        _showPenPopover = !_showPenPopover;
        if (_showPenPopover) {
          _showHighlighterPopover = false;
          _showTuningPanel = false;
          _showEraserPopover = false;
          _showLassoPopover = false;
          _showShapePopover = false;
        }
      });
    } else {
      notifier.selectPenSlot(slotIndex);
      _closeAllPopovers();
    }
  }

  void _handleHighlighterButtonTap(
    EditorToolState state,
    EditorToolNotifier notifier,
  ) {
    if (state.activeMode != EditorActiveMode.highlighter) {
      notifier.selectMode(EditorActiveMode.highlighter);
      _closeAllPopovers();
    } else {
      setState(() {
        _showHighlighterPopover = !_showHighlighterPopover;
        if (_showHighlighterPopover) {
          _showPenPopover = false;
          _showEraserPopover = false;
          _showLassoPopover = false;
          _showShapePopover = false;
          _showTuningPanel = false;
        }
      });
    }
  }

  void _handleEraserButtonTap(
    EditorToolState state,
    EditorToolNotifier notifier,
  ) {
    if (state.activeMode != EditorActiveMode.strokeEraser) {
      notifier.selectMode(EditorActiveMode.strokeEraser);
      _closeAllPopovers();
    } else {
      setState(() {
        _showEraserPopover = !_showEraserPopover;
        if (_showEraserPopover) {
          _showPenPopover = false;
          _showHighlighterPopover = false;
          _showLassoPopover = false;
          _showShapePopover = false;
          _showTuningPanel = false;
        }
      });
    }
  }

  void _handleLassoButtonTap(
    EditorToolState state,
    EditorToolNotifier notifier,
  ) {
    if (state.activeMode != EditorActiveMode.lasso) {
      notifier.selectMode(EditorActiveMode.lasso);
      _closeAllPopovers();
    } else {
      setState(() {
        _showLassoPopover = !_showLassoPopover;
        if (_showLassoPopover) {
          _showPenPopover = false;
          _showHighlighterPopover = false;
          _showEraserPopover = false;
          _showShapePopover = false;
          _showTuningPanel = false;
        }
      });
    }
  }

  void _handleShapeButtonTap(
    EditorToolState state,
    EditorToolNotifier notifier,
  ) {
    if (state.activeMode != EditorActiveMode.shape) {
      notifier.selectMode(EditorActiveMode.shape);
      setState(() {
        _showPenPopover = false;
        _showHighlighterPopover = false;
        _showEraserPopover = false;
        _showLassoPopover = false;
        _showTuningPanel = false;
        _showShapePopover = true;
      });
    } else {
      setState(() {
        _showShapePopover = !_showShapePopover;
        if (_showShapePopover) {
          _showPenPopover = false;
          _showHighlighterPopover = false;
          _showEraserPopover = false;
          _showLassoPopover = false;
          _showTuningPanel = false;
        }
      });
    }
  }

  void _selectNonPenMode(EditorActiveMode mode, EditorToolNotifier notifier) {
    notifier.selectMode(mode);
    _closeAllPopovers();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final state = ref.watch(editorToolProvider);
    final notifier = ref.read(editorToolProvider.notifier);
    final notebook = widget.notebookController;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final barBgOpaque = isDark ? const Color(0xFF181F2B) : Colors.white;
    final barBg = barBgOpaque.withValues(alpha: 0.96);
    final barBorder =
        isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0);
    final fgPrimary =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    final fgMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final chipBg = isDark ? const Color(0xFF222B3B) : const Color(0xFFF1F5F9);

    return ListenableBuilder(
      listenable: notebook,
      builder: (context, _) {
        final activePage = notebook.currentPage;
        final canvasController = activePage.canvasController;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Main responsive 3-zone floating pill toolbar
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1480),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: barBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: barBorder),
                  boxShadow: [
                    BoxShadow(
                      color:
                          Colors.black.withValues(alpha: isDark ? 0.36 : 0.08),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    // === LEFT ZONE (fixed): Document & page navigation ===
                    Row(
                      key: const Key('toolbar_left_zone'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.onBackToLibrary != null) ...[
                          ToolbarIconAction(
                            icon: Icons.arrow_back_rounded,
                            tooltip: l10n.toolbarBackToLibrary,
                            isDark: isDark,
                            onTap: widget.onBackToLibrary!,
                          ),
                          ToolbarDivider(isDark: isDark),
                        ],
                        ToolbarIconAction(
                          key: const Key('toolbar_sidebar_button'),
                          icon: Icons.view_sidebar_outlined,
                          tooltip: l10n.toolbarPageThumbnails,
                          active: widget.isThumbnailsOpen,
                          isDark: isDark,
                          onTap: widget.onToggleThumbnails,
                        ),
                        if (widget.onToggleSearch != null)
                          ToolbarIconAction(
                            key: const Key('toolbar_search_button'),
                            icon: Icons.search_rounded,
                            tooltip: l10n.toolbarSearchTooltip,
                            active: widget.isSearchOpen,
                            isDark: isDark,
                            onTap: widget.onToggleSearch!,
                          ),
                        ToolbarIconAction(
                          icon: Icons.chevron_left_rounded,
                          tooltip: l10n.toolbarPreviousPage,
                          enabled: notebook.canGoPrevious,
                          isDark: isDark,
                          onTap: notebook.previousPage,
                        ),
                        Tooltip(
                          message: l10n.toolbarGoToPageTooltip,
                          child: InkWell(
                            key: const Key('toolbar_page_indicator_button'),
                            onTap: widget.onGoToPage,
                            borderRadius: BorderRadius.circular(6),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 3,
                                vertical: 4,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (activePage.isBookmarked) ...[
                                    const Icon(
                                      Icons.bookmark_rounded,
                                      size: 13,
                                      color: Color(0xFFF59E0B),
                                    ),
                                    const SizedBox(width: 2),
                                  ],
                                  Text(
                                    '${notebook.currentPageIndex + 1}/${notebook.pageCount}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: fgPrimary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        ToolbarIconAction(
                          icon: Icons.chevron_right_rounded,
                          tooltip: l10n.toolbarNextPage,
                          enabled: notebook.canGoNext,
                          isDark: isDark,
                          onTap: notebook.nextPage,
                        ),
                        ToolbarIconAction(
                          icon: Icons.note_add_outlined,
                          tooltip: l10n.toolbarNewPage,
                          isDark: isDark,
                          onTap: () => notebook.addBlankPage(),
                        ),
                        ActivePageMenuButton(
                          notebook: notebook,
                          activePage: activePage,
                          state: state,
                          notifier: notifier,
                          fgPrimary: fgPrimary,
                          onEditCurrentPageTemplate:
                              widget.onEditCurrentPageTemplate,
                          onExportCurrentPagePdf: widget.onExportCurrentPagePdf,
                          onEditCurrentPageOutlineTitle:
                              widget.onEditCurrentPageOutlineTitle,
                          onGoToPage: widget.onGoToPage,
                        ),
                        Tooltip(
                          message: l10n.toolbarImportPdfBackground,
                          child: InkWell(
                            onTap: notebook.isImportingPdf
                                ? null
                                : widget.onImportPdf,
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 5,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (notebook.isImportingPdf)
                                    const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  else
                                    const Icon(
                                      Icons.picture_as_pdf_rounded,
                                      size: 16,
                                      color: Color(0xFFEF4444),
                                    ),
                                  const SizedBox(width: 3),
                                  Text(
                                    l10n.commonPdf,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: fgPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (widget.onExportPdf != null)
                          ToolbarIconAction(
                            icon: Icons.ios_share_rounded,
                            tooltip: l10n.toolbarExportVectorPdf,
                            isDark: isDark,
                            onTap: widget.onExportPdf!,
                          ),
                        PageTemplateQuickMenu(
                          activeTemplate: activePage.template,
                          chipBg: chipBg,
                          fgPrimary: fgPrimary,
                          fgMuted: fgMuted,
                          onSelected: (template) {
                            notebook.setCurrentPageTemplate(template);
                            notifier.setPaperTemplate(template);
                          },
                        ),
                      ],
                    ),

                    ToolbarDivider(isDark: isDark),

                    // === CENTER ZONE (Expanded + horizontal scroll + wheel + edge fades) ===
                    Expanded(
                      child: _ScrollableToolbarCenter(
                        key: const Key('toolbar_center_scroll'),
                        fadeColor: barBgOpaque,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Per-page Undo / Redo
                            ListenableBuilder(
                              listenable:
                                  canvasController.toolbarStateListenable,
                              builder: (context, _) => Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ToolbarIconAction(
                                    icon: Icons.undo_rounded,
                                    tooltip: l10n.toolbarUndo,
                                    enabled: canvasController.canUndo,
                                    isDark: isDark,
                                    onTap: canvasController.undo,
                                  ),
                                  ToolbarIconAction(
                                    icon: Icons.redo_rounded,
                                    tooltip: l10n.toolbarRedo,
                                    enabled: canvasController.canRedo,
                                    isDark: isDark,
                                    onTap: canvasController.redo,
                                  ),
                                ],
                              ),
                            ),
                            ToolbarDivider(isDark: isDark),

                            // 3 Compact Independent Pens (Pen 1 / Pen 2 / Pen 3)
                            for (var i = 0; i < state.penSlots.length; i++)
                              ToolbarPenSlotButton(
                                key: Key('toolbar_pen_slot_${i + 1}'),
                                slotNumber: i + 1,
                                slot: state.penSlots[i],
                                selected: state.isPenActive &&
                                    !state.readOnlyMode &&
                                    state.activePenSlotIndex == i,
                                isPopoverOpen: _showPenPopover &&
                                    state.isPenActive &&
                                    !state.readOnlyMode &&
                                    state.activePenSlotIndex == i,
                                isDark: isDark,
                                onTap: () =>
                                    _handlePenSlotTap(i, state, notifier),
                              ),

                            // Highlighter dropdown
                            ToolbarDropdownToolButton(
                              key: const Key('toolbar_highlighter_button'),
                              tooltip: l10n.toolbarHighlighterTooltip,
                              icon: Icons.border_color_rounded,
                              label: l10n.toolbarHighlighter,
                              selected: state.activeMode ==
                                      EditorActiveMode.highlighter &&
                                  !state.readOnlyMode,
                              isPopoverOpen: _showHighlighterPopover &&
                                  state.activeMode ==
                                      EditorActiveMode.highlighter &&
                                  !state.readOnlyMode,
                              fgPrimary: fgPrimary,
                              fgMuted: fgMuted,
                              horizontalPadding: 7.5,
                              fontWeight: FontWeight.w600,
                              onTap: () =>
                                  _handleHighlighterButtonTap(state, notifier),
                            ),

                            // Eraser dropdown
                            ToolbarDropdownToolButton(
                              key: const Key('toolbar_eraser_button'),
                              tooltip: l10n.toolbarEraserTooltip(
                                localizedEraserModeLabel(
                                  l10n,
                                  state.eraserMode,
                                ),
                              ),
                              iconWidget: EraserVectorIcon(
                                color: state.activeMode ==
                                        EditorActiveMode.strokeEraser
                                    ? Colors.white
                                    : fgPrimary,
                                accentColor:
                                    state.eraserMode == EraserMode.precision
                                        ? EraserSettingsPopover.precisionAccent
                                        : EraserSettingsPopover
                                            .wholeStrokeAccent,
                              ),
                              label: l10n.toolbarEraser,
                              selected: state.activeMode ==
                                  EditorActiveMode.strokeEraser,
                              isPopoverOpen: _showEraserPopover &&
                                  state.activeMode ==
                                      EditorActiveMode.strokeEraser,
                              fgPrimary: fgPrimary,
                              fgMuted: fgMuted,
                              horizontalPadding: 7.5,
                              fontWeight: FontWeight.w600,
                              onTap: () =>
                                  _handleEraserButtonTap(state, notifier),
                            ),

                            // Advanced Lasso dropdown
                            ToolbarDropdownToolButton(
                              key: const Key('toolbar_lasso_button'),
                              tooltip: l10n.toolbarLassoTooltip(
                                localizedLassoModeLabel(l10n, state.lassoMode),
                              ),
                              icon: state.lassoMode == LassoMode.rectangular
                                  ? Icons.crop_free_rounded
                                  : Icons.gesture_rounded,
                              label: l10n.toolbarLasso,
                              selected:
                                  state.activeMode == EditorActiveMode.lasso,
                              isPopoverOpen: _showLassoPopover &&
                                  state.activeMode == EditorActiveMode.lasso,
                              fgPrimary: fgPrimary,
                              fgMuted: fgMuted,
                              horizontalPadding: 7.5,
                              fontWeight: FontWeight.w600,
                              onTap: () =>
                                  _handleLassoButtonTap(state, notifier),
                            ),

                            // Preset Shapes dropdown
                            ToolbarDropdownToolButton(
                              key: const Key('toolbar_shape_button'),
                              tooltip: l10n.toolbarShapesTooltip(
                                localizedShapeKindLabel(
                                  l10n,
                                  state.selectedShapeKind,
                                ),
                              ),
                              icon: ShapeSettingsPopover.iconFor(
                                state.selectedShapeKind,
                              ),
                              label: l10n.toolbarShapes,
                              selected:
                                  state.activeMode == EditorActiveMode.shape,
                              isPopoverOpen: _showShapePopover,
                              fgPrimary: fgPrimary,
                              fgMuted: fgMuted,
                              horizontalPadding: 7.5,
                              fontWeight: FontWeight.w600,
                              onTap: () =>
                                  _handleShapeButtonTap(state, notifier),
                            ),

                            ToolbarToolButton(
                              icon: Icons.flare_rounded,
                              label: l10n.toolbarLaser,
                              selected:
                                  state.activeMode == EditorActiveMode.laser,
                              isDark: isDark,
                              onTap: () => _selectNonPenMode(
                                EditorActiveMode.laser,
                                notifier,
                              ),
                            ),

                            ToolbarDivider(isDark: isDark),

                            ToolbarToolButton(
                              icon: Icons.text_fields_rounded,
                              label: l10n.toolbarText,
                              selected:
                                  state.activeMode == EditorActiveMode.textBox,
                              isDark: isDark,
                              onTap: () => _selectNonPenMode(
                                EditorActiveMode.textBox,
                                notifier,
                              ),
                            ),
                            ToolbarToolButton(
                              icon: Icons.add_photo_alternate_outlined,
                              label: l10n.toolbarPhoto,
                              selected: false,
                              isDark: isDark,
                              onTap: () {
                                _closeAllPopovers();
                                widget.onInsertImage();
                              },
                            ),
                            ToolbarToolButton(
                              icon: Icons.sticky_note_2_outlined,
                              label: l10n.toolbarStickyNote,
                              selected: state.activeMode ==
                                  EditorActiveMode.stickyNote,
                              isDark: isDark,
                              onTap: () => _selectNonPenMode(
                                EditorActiveMode.stickyNote,
                                notifier,
                              ),
                            ),

                            if (notebook.hasLassoClipboard)
                              Padding(
                                padding: const EdgeInsets.only(left: 2),
                                child: ToolbarIconAction(
                                  key: const Key('toolbar_lasso_paste_button'),
                                  icon: Icons.content_paste_rounded,
                                  tooltip: l10n.lassoActionPaste,
                                  isDark: isDark,
                                  onTap: notebook.pasteLassoToCurrentPage,
                                ),
                              ),

                            // Delete active lasso selection when present
                            ListenableBuilder(
                              listenable:
                                  canvasController.toolbarStateListenable,
                              builder: (context, _) {
                                final sel =
                                    canvasController.advancedLassoSelection;
                                if (sel.isEmpty || !sel.hasUnlockedContent) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(left: 4),
                                  child: FilledButton.tonalIcon(
                                    onPressed:
                                        canvasController.deleteLassoSelection,
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 15,
                                    ),
                                    label: Text(
                                      l10n.toolbarDeleteSelection(
                                        sel.totalCount,
                                      ),
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: isDark
                                          ? const Color(0xFF451A1A)
                                          : const Color(0xFFFEE2E2),
                                      foregroundColor: isDark
                                          ? const Color(0xFFFCA5A5)
                                          : const Color(0xFFB91C1C),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 5,
                                      ),
                                      minimumSize: Size.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                  ),
                                );
                              },
                            ),

                            ToolbarDivider(isDark: isDark),

                            // Secondary page/input utilities (scrollable when narrow)
                            ToolbarPalmRejectionPill(
                              rejectTouchForDrawing:
                                  state.rejectTouchForDrawing,
                              isDark: isDark,
                              chipBg: chipBg,
                              barBorder: barBorder,
                              fgMuted: fgMuted,
                              onTap: notifier.togglePalmRejection,
                            ),
                            const SizedBox(width: 2),
                            ToolbarIconAction(
                              key: const Key('toolbar_keep_screen_on_button'),
                              icon: state.keepScreenOn
                                  ? Icons.wb_sunny_rounded
                                  : Icons.wb_sunny_outlined,
                              tooltip: l10n.toolbarKeepScreenOnTooltip,
                              active: state.keepScreenOn,
                              isDark: isDark,
                              onTap: notifier.toggleKeepScreenOn,
                            ),
                            ToolbarIconAction(
                              icon: Icons.center_focus_strong_rounded,
                              tooltip: l10n.toolbarFitPageTooltip,
                              isDark: isDark,
                              onTap: widget.onResetZoom,
                            ),
                            ToolbarIconAction(
                              icon: Icons.bug_report_outlined,
                              tooltip: l10n.toolbarDiagnosticsTooltip,
                              active: state.showDiagnostics,
                              isDark: isDark,
                              onTap: notifier.toggleDiagnostics,
                            ),
                            ToolbarIconAction(
                              icon: Icons.delete_sweep_outlined,
                              tooltip: l10n.toolbarClearPageTooltip,
                              isDark: isDark,
                              onTap: canvasController.clearPage,
                            ),
                          ],
                        ),
                      ),
                    ),

                    ToolbarDivider(isDark: isDark),

                    // === RIGHT ZONE (fixed): Read-Only & Tuning/Settings ===
                    Row(
                      key: const Key('toolbar_right_zone'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ToolbarReadOnlyPill(
                          key: const Key('toolbar_read_only_button'),
                          readOnlyMode: state.readOnlyMode,
                          isDark: isDark,
                          chipBg: chipBg,
                          barBorder: barBorder,
                          fgMuted: fgMuted,
                          onTap: () {
                            final willEnable = !state.readOnlyMode;
                            notifier.toggleReadOnlyMode();
                            if (willEnable) {
                              _closeAllPopovers();
                            }
                          },
                        ),
                        const SizedBox(width: 3),
                        ToolbarIconAction(
                          key: const Key('toolbar_tuning_button'),
                          icon: Icons.tune_rounded,
                          tooltip: l10n.toolbarTuningTooltip,
                          active: _showTuningPanel,
                          isDark: isDark,
                          onTap: () => setState(() {
                            _showTuningPanel = !_showTuningPanel;
                            if (_showTuningPanel) {
                              _showPenPopover = false;
                              _showHighlighterPopover = false;
                              _showEraserPopover = false;
                              _showLassoPopover = false;
                              _showShapePopover = false;
                            }
                          }),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            if (_showPenPopover && state.isPenActive && !state.readOnlyMode)
              PenSettingsPopover(
                state: state,
                notifier: notifier,
                onClose: _closeAllPopovers,
              ),

            if (_showHighlighterPopover &&
                state.activeMode == EditorActiveMode.highlighter &&
                !state.readOnlyMode)
              HighlighterSettingsPopover(
                state: state,
                notifier: notifier,
                onClose: _closeAllPopovers,
              ),

            if (_showEraserPopover &&
                state.activeMode == EditorActiveMode.strokeEraser)
              EraserSettingsPopover(
                state: state,
                notifier: notifier,
                canClearPage: !canvasController.document.isEmpty,
                onClearPage: () {
                  canvasController.clearPage();
                  setState(() => _showEraserPopover = false);
                },
              ),

            if (_showLassoPopover &&
                state.activeMode == EditorActiveMode.lasso)
              LassoSettingsPopover(
                state: state,
                notifier: notifier,
              ),

            if (_showShapePopover)
              ShapeSettingsPopover(
                state: state,
                notifier: notifier,
                onClose: _closeAllPopovers,
              ),

            if (_showTuningPanel)
              ToolTuningPanel(
                state: state,
                notifier: notifier,
                notebook: notebook,
                activePage: activePage,
                isDark: isDark,
                barBg: barBg,
                barBorder: barBorder,
                fgPrimary: fgPrimary,
                fgMuted: fgMuted,
              ),
          ],
        );
      },
    );
  }
}

/// Horizontal scrollable middle toolbar strip with:
/// - centered alignment when content fits without scrolling,
/// - touch/mouse drag + mouse-wheel vertical-to-horizontal scroll conversion,
/// - subtle left/right edge fades rendered only when scrollable in that direction.
class _ScrollableToolbarCenter extends StatefulWidget {
  const _ScrollableToolbarCenter({
    super.key,
    required this.fadeColor,
    required this.child,
  });

  final Color fadeColor;
  final Widget child;

  @override
  State<_ScrollableToolbarCenter> createState() =>
      _ScrollableToolbarCenterState();
}

class _ScrollableToolbarCenterState extends State<_ScrollableToolbarCenter> {
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<({bool left, bool right})> _edgeFades =
      ValueNotifier<({bool left, bool right})>((left: false, right: false));

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_syncEdgeFades);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncEdgeFades());
  }

  @override
  void didUpdateWidget(covariant _ScrollableToolbarCenter oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncEdgeFades());
  }

  @override
  void dispose() {
    _scrollController.removeListener(_syncEdgeFades);
    _scrollController.dispose();
    _edgeFades.dispose();
    super.dispose();
  }

  void _syncEdgeFades() {
    if (!mounted || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions) return;
    final canLeft = pos.pixels > 1.0;
    final canRight = pos.pixels < pos.maxScrollExtent - 1.0;
    final prev = _edgeFades.value;
    if (prev.left != canLeft || prev.right != canRight) {
      _edgeFades.value = (left: canLeft, right: canRight);
    }
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions || pos.maxScrollExtent <= 0.0) return;

    final delta = event.scrollDelta.dy != 0.0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta == 0.0) return;

    final target = (pos.pixels + delta).clamp(0.0, pos.maxScrollExtent);
    if (target != pos.pixels) {
      _scrollController.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: _handlePointerSignal,
      child: LayoutBuilder(
        builder: (context, constraints) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _syncEdgeFades());
          return Stack(
            alignment: Alignment.center,
            children: [
              ScrollConfiguration(
                behavior: const _ToolbarHorizontalScrollBehavior(),
                child: SingleChildScrollView(
                  controller: _scrollController,
                  scrollDirection: Axis.horizontal,
                  physics: const ClampingScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: constraints.maxWidth),
                    child: Center(child: widget.child),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: ValueListenableBuilder<({bool left, bool right})>(
                    valueListenable: _edgeFades,
                    builder: (context, fades, _) {
                      if (!fades.left && !fades.right) {
                        return const SizedBox.shrink();
                      }
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          if (fades.left)
                            Container(
                              width: 22,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    widget.fadeColor,
                                    widget.fadeColor.withValues(alpha: 0.0),
                                  ],
                                ),
                              ),
                            )
                          else
                            const SizedBox.shrink(),
                          if (fades.right)
                            Container(
                              width: 22,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    widget.fadeColor.withValues(alpha: 0.0),
                                    widget.fadeColor,
                                  ],
                                ),
                              ),
                            )
                          else
                            const SizedBox.shrink(),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ToolbarHorizontalScrollBehavior extends MaterialScrollBehavior {
  const _ToolbarHorizontalScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.stylus,
        PointerDeviceKind.trackpad,
      };

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) =>
      child;
}
