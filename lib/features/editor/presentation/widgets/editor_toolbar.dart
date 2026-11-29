import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/advanced_lasso.dart';
import '../../domain/editor_tool_state.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import 'eraser_settings_popover.dart';
import 'lasso_settings_popover.dart';
import 'page_menu_button.dart';
import 'pen_settings_popover.dart';
import 'shape_settings_popover.dart';
import 'tool_tuning_panel.dart';
import 'toolbar_action_buttons.dart';

/// Responsive floating toolbar for the multi-page + PDF editor.
///
/// Composes modular controls from [toolbar_action_buttons.dart],
/// [page_menu_button.dart], [pen_settings_popover.dart],
/// [shape_settings_popover.dart], and [tool_tuning_panel.dart].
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
  bool _showEraserPopover = false;
  bool _showLassoPopover = false;
  bool _showShapePopover = false;
  bool _showTuningPanel = false;

  void _closeAllPopovers() {
    if (_showPenPopover ||
        _showEraserPopover ||
        _showLassoPopover ||
        _showShapePopover ||
        _showTuningPanel) {
      setState(() {
        _showPenPopover = false;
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

  void _handlePenButtonTap(EditorToolState state, EditorToolNotifier notifier) {
    if (!state.isPenActive) {
      notifier.activatePen();
      setState(() {
        _showTuningPanel = false;
        _showEraserPopover = false;
        _showLassoPopover = false;
        _showShapePopover = false;
      });
    } else {
      setState(() {
        _showPenPopover = !_showPenPopover;
        if (_showPenPopover) {
          _showTuningPanel = false;
          _showEraserPopover = false;
          _showLassoPopover = false;
          _showShapePopover = false;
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
      setState(() {
        _showPenPopover = false;
        _showLassoPopover = false;
        _showShapePopover = false;
        _showTuningPanel = false;
        _showEraserPopover = false;
      });
    } else {
      setState(() {
        _showEraserPopover = !_showEraserPopover;
        if (_showEraserPopover) {
          _showPenPopover = false;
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
      setState(() {
        _showPenPopover = false;
        _showEraserPopover = false;
        _showShapePopover = false;
        _showTuningPanel = false;
        _showLassoPopover = false;
      });
    } else {
      setState(() {
        _showLassoPopover = !_showLassoPopover;
        if (_showLassoPopover) {
          _showPenPopover = false;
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
          _showEraserPopover = false;
          _showLassoPopover = false;
          _showTuningPanel = false;
        }
      });
    }
  }

  void _selectNonPenMode(EditorActiveMode mode, EditorToolNotifier notifier) {
    notifier.selectMode(mode);
    if (_showPenPopover ||
        _showEraserPopover ||
        _showLassoPopover ||
        _showShapePopover) {
      setState(() {
        _showPenPopover = false;
        _showEraserPopover = false;
        _showLassoPopover = false;
        _showShapePopover = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final state = ref.watch(editorToolProvider);
    final notifier = ref.read(editorToolProvider.notifier);
    final notebook = widget.notebookController;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final barBg = isDark
        ? const Color(0xFF181F2B).withValues(alpha: 0.96)
        : Colors.white.withValues(alpha: 0.96);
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
        final activePenMode = state.selectedPenMode;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Main floating pill toolbar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: barBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: barBorder),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.08),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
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

                    // Thumbnails drawer toggle & multi-page controls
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
                            horizontal: 4,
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
                                  fontSize: 12,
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

                    // Import PDF button
                    Tooltip(
                      message: l10n.toolbarImportPdfBackground,
                      child: InkWell(
                        onTap: notebook.isImportingPdf
                            ? null
                            : widget.onImportPdf,
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (notebook.isImportingPdf)
                                const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              else
                                const Icon(
                                  Icons.picture_as_pdf_rounded,
                                  size: 17,
                                  color: Color(0xFFEF4444),
                                ),
                              const SizedBox(width: 4),
                              Text(
                                l10n.commonPdf,
                                style: TextStyle(
                                  fontSize: 12,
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

                    ToolbarDivider(isDark: isDark),

                    // Per-page Undo / Redo
                    ListenableBuilder(
                      listenable: canvasController.toolbarStateListenable,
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

                    // Unified Goodnotes-style "Pen" dropdown button
                    ToolbarDropdownToolButton(
                      tooltip: l10n.toolbarPenTooltip(
                        localizedPenLabel(l10n, activePenMode),
                      ),
                      icon: penModeIcon(activePenMode),
                      label: localizedPenLabel(l10n, activePenMode),
                      selected: state.isPenActive && !state.readOnlyMode,
                      isPopoverOpen: _showPenPopover && !state.readOnlyMode,
                      fgPrimary: fgPrimary,
                      fgMuted: fgMuted,
                      onTap: () => _handlePenButtonTap(state, notifier),
                    ),

                    // 3 Quick Pen Slots (persisted + 1/2/3 keyboard shortcuts)
                    for (var i = 0; i < state.penSlots.length; i++)
                      ToolbarPenSlotButton(
                        key: Key('toolbar_pen_slot_${i + 1}'),
                        slotNumber: i + 1,
                        slot: state.penSlots[i],
                        selected: state.isPenActive &&
                            !state.readOnlyMode &&
                            state.activePenSlotIndex == i,
                        isDark: isDark,
                        onTap: () => _handlePenSlotTap(i, state, notifier),
                      ),

                    ToolbarToolButton(
                      icon: Icons.border_color_rounded,
                      label: l10n.toolbarHighlighter,
                      selected:
                          state.activeMode == EditorActiveMode.highlighter,
                      isDark: isDark,
                      onTap: () => _selectNonPenMode(
                        EditorActiveMode.highlighter,
                        notifier,
                      ),
                    ),
                    // Eraser dropdown button (custom vector icon + chevron)
                    ToolbarDropdownToolButton(
                      key: const Key('toolbar_eraser_button'),
                      tooltip: l10n.toolbarEraserTooltip(
                        localizedEraserModeLabel(l10n, state.eraserMode),
                      ),
                      iconWidget: EraserVectorIcon(
                        color: state.activeMode == EditorActiveMode.strokeEraser
                            ? Colors.white
                            : fgPrimary,
                        accentColor: state.eraserMode == EraserMode.precision
                            ? EraserSettingsPopover.precisionAccent
                            : EraserSettingsPopover.wholeStrokeAccent,
                      ),
                      label: l10n.toolbarEraser,
                      selected:
                          state.activeMode == EditorActiveMode.strokeEraser,
                      isPopoverOpen: _showEraserPopover &&
                          state.activeMode == EditorActiveMode.strokeEraser,
                      fgPrimary: fgPrimary,
                      fgMuted: fgMuted,
                      horizontalPadding: 9,
                      fontWeight: FontWeight.w600,
                      onTap: () => _handleEraserButtonTap(state, notifier),
                    ),
                    // Advanced Lasso dropdown button (2nd tap opens settings popover)
                    ToolbarDropdownToolButton(
                      key: const Key('toolbar_lasso_button'),
                      tooltip: l10n.toolbarLassoTooltip(
                        localizedLassoModeLabel(l10n, state.lassoMode),
                      ),
                      icon: state.lassoMode == LassoMode.rectangular
                          ? Icons.crop_free_rounded
                          : Icons.gesture_rounded,
                      label: l10n.toolbarLasso,
                      selected: state.activeMode == EditorActiveMode.lasso,
                      isPopoverOpen: _showLassoPopover &&
                          state.activeMode == EditorActiveMode.lasso,
                      fgPrimary: fgPrimary,
                      fgMuted: fgMuted,
                      horizontalPadding: 9,
                      fontWeight: FontWeight.w600,
                      onTap: () => _handleLassoButtonTap(state, notifier),
                    ),

                    // Preset Shapes dropdown button
                    ToolbarDropdownToolButton(
                      tooltip: l10n.toolbarShapesTooltip(
                        localizedShapeKindLabel(l10n, state.selectedShapeKind),
                      ),
                      icon: ShapeSettingsPopover.iconFor(
                        state.selectedShapeKind,
                      ),
                      label: l10n.toolbarShapes,
                      selected: state.activeMode == EditorActiveMode.shape,
                      isPopoverOpen: _showShapePopover,
                      fgPrimary: fgPrimary,
                      fgMuted: fgMuted,
                      horizontalPadding: 9,
                      fontWeight: FontWeight.w600,
                      onTap: () => _handleShapeButtonTap(state, notifier),
                    ),

                    ToolbarToolButton(
                      icon: Icons.flare_rounded,
                      label: l10n.toolbarLaser,
                      selected: state.activeMode == EditorActiveMode.laser,
                      isDark: isDark,
                      onTap: () =>
                          _selectNonPenMode(EditorActiveMode.laser, notifier),
                    ),

                    ToolbarDivider(isDark: isDark),

                    ToolbarToolButton(
                      icon: Icons.text_fields_rounded,
                      label: l10n.toolbarText,
                      selected: state.activeMode == EditorActiveMode.textBox,
                      isDark: isDark,
                      onTap: () =>
                          _selectNonPenMode(EditorActiveMode.textBox, notifier),
                    ),
                    ToolbarToolButton(
                      icon: Icons.add_photo_alternate_outlined,
                      label: l10n.toolbarPhoto,
                      selected: false,
                      isDark: isDark,
                      onTap: () {
                        if (_showPenPopover ||
                            _showEraserPopover ||
                            _showLassoPopover ||
                            _showShapePopover) {
                          setState(() {
                            _showPenPopover = false;
                            _showEraserPopover = false;
                            _showLassoPopover = false;
                            _showShapePopover = false;
                          });
                        }
                        widget.onInsertImage();
                      },
                    ),
                    ToolbarToolButton(
                      icon: Icons.sticky_note_2_outlined,
                      label: l10n.toolbarStickyNote,
                      selected: state.activeMode == EditorActiveMode.stickyNote,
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
                      listenable: canvasController.toolbarStateListenable,
                      builder: (context, _) {
                        final sel = canvasController.advancedLassoSelection;
                        if (sel.isEmpty || !sel.hasUnlockedContent) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: FilledButton.tonalIcon(
                            onPressed: canvasController.deleteLassoSelection,
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 16,
                            ),
                            label: Text(
                              l10n.toolbarDeleteSelection(sel.totalCount),
                              style: const TextStyle(fontSize: 12),
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: isDark
                                  ? const Color(0xFF451A1A)
                                  : const Color(0xFFFEE2E2),
                              foregroundColor: isDark
                                  ? const Color(0xFFFCA5A5)
                                  : const Color(0xFFB91C1C),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        );
                      },
                    ),

                    ToolbarDivider(isDark: isDark),

                    // Quick color swatches (including Adaptive Light/Dark swatch)
                    if (state.isDrawingTool) ...[
                      if (state.activeMode != EditorActiveMode.highlighter)
                        ToolbarAdaptiveColorDot(
                          selected: state.penColorFollowsTheme,
                          onTap: notifier.setAdaptivePenColor,
                        ),
                      for (final argb in state.activeMode ==
                              EditorActiveMode.highlighter
                          ? EditorToolState.highlighterPalette
                          : EditorToolState.penPalette)
                        ToolbarColorDot(
                          argb: argb,
                          selected: state.activeMode ==
                                  EditorActiveMode.highlighter
                              ? state.highlighterColorArgb == argb
                              : (!state.penColorFollowsTheme &&
                                  state.penColorArgb == argb),
                          isDark: isDark,
                          onTap: () => notifier.setColor(argb),
                        ),
                      ToolbarDivider(isDark: isDark),
                    ],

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

                    const SizedBox(width: 4),

                    ToolbarPalmRejectionPill(
                      rejectTouchForDrawing: state.rejectTouchForDrawing,
                      isDark: isDark,
                      chipBg: chipBg,
                      barBorder: barBorder,
                      fgMuted: fgMuted,
                      onTap: notifier.togglePalmRejection,
                    ),

                    const SizedBox(width: 4),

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
                      icon: Icons.tune_rounded,
                      tooltip: l10n.toolbarTuningTooltip,
                      active: _showTuningPanel,
                      isDark: isDark,
                      onTap: () => setState(() {
                        _showTuningPanel = !_showTuningPanel;
                        if (_showTuningPanel) {
                          _showPenPopover = false;
                          _showEraserPopover = false;
                          _showLassoPopover = false;
                          _showShapePopover = false;
                        }
                      }),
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

            if (_showPenPopover)
              PenSettingsPopover(
                state: state,
                notifier: notifier,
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
