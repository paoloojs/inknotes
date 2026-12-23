// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../shared/platform/desktop_shortcut_platform.dart';
import '../../domain/editor_tool_state.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import '../../state/viewport_controller.dart';
import '../../state/zoombox_controller.dart';
import 'diagnostics_bar.dart';
import 'editor_toolbar.dart';
import 'floating_zoom_pill.dart';
import 'toolbar/toolbar_hover_tooltip.dart';
import 'toolbar/toolbar_icon_buttons.dart';
import 'toolbar/toolbar_layout_metrics.dart';
import 'toolbar_action_buttons.dart';
import 'whiteboard_minimap.dart';
import 'zoombox_panel.dart';

/// Centered loading spinner shown while a persisted notebook hydrates.
class EditorLoadingView extends StatelessWidget {
  const EditorLoadingView({super.key});

  @override
  Widget build(BuildContext context) {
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
}

/// Floating top-right exit button shown while Zen / Fullscreen mode hides the
/// main [EditorToolbar].
class EditorExitZenButton extends StatelessWidget {
  const EditorExitZenButton({super.key, required this.onExitZen});

  final VoidCallback onExitZen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = (isDark ? const Color(0xFF181F2B) : Colors.white).withValues(
      alpha: 0.92,
    );
    final border = isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0);
    final fg = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    final exitTooltip = formatPlatformTooltip(
      l10n.editorExitZenTooltip,
      Theme.of(context).platform,
    );

    return Align(
      alignment: Alignment.topRight,
      child: Semantics(
        container: true,
        button: true,
        enabled: true,
        label: exitTooltip,
        tooltip: exitTooltip,
        onTap: onExitZen,
        excludeSemantics: true,
        child: ToolbarHoverTooltip(
          message: exitTooltip,
          formatShortcuts: false,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: const Key('editor_exit_zen_button'),
              onTap: onExitZen,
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
                child: Icon(Icons.fullscreen_exit_rounded, size: 18, color: fg),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Floating top bar slot switching between [EditorExitZenButton] and the
/// centered [EditorToolbar] without rebuilding the underlying canvas.
class EditorTopBarOverlay extends StatelessWidget {
  const EditorTopBarOverlay({
    super.key,
    required this.notebookController,
    required this.isZenMode,
    required this.isThumbnailsOpen,
    required this.isSearchOpen,
    required this.isMinimapOpen,
    required this.zoomboxController,
    required this.effectiveLayoutMode,
    required this.canPopToLibrary,
    required this.onExitZen,
    required this.onToggleThumbnails,
    required this.onToggleSearch,
    required this.onGoToPage,
    required this.onEditCurrentPageOutlineTitle,
    required this.onImportPdf,
    required this.onInsertImage,
    required this.onInsertEquation,
    this.onOpenElements,
    this.onInsertInternalLink,
    required this.onEditCurrentPageTemplate,
    required this.onExportCurrentPagePdf,
    required this.onExportPdf,
    required this.onBackToLibrary,
    required this.onResetZoom,
    required this.onShowShortcuts,
    required this.onFitToContent,
    required this.onToggleMinimap,
    required this.onToggleZoombox,
    required this.onTogglePageLayoutMode,
    this.onPreviousPage,
    this.onNextPage,
    this.availableWidth,
  });

  final NotebookEditorController notebookController;
  final ValueListenable<bool> isZenMode;
  final ValueListenable<bool> isThumbnailsOpen;
  final ValueListenable<bool> isSearchOpen;
  final ValueListenable<bool> isMinimapOpen;
  final ZoomboxController zoomboxController;
  final EditorPageLayoutMode effectiveLayoutMode;
  final bool canPopToLibrary;
  final VoidCallback onExitZen;
  final VoidCallback onToggleThumbnails;
  final VoidCallback onToggleSearch;
  final VoidCallback onGoToPage;
  final VoidCallback onEditCurrentPageOutlineTitle;
  final VoidCallback onImportPdf;
  final VoidCallback onInsertImage;
  final VoidCallback onInsertEquation;
  final VoidCallback? onOpenElements;
  final VoidCallback? onInsertInternalLink;
  final VoidCallback onEditCurrentPageTemplate;
  final VoidCallback onExportCurrentPagePdf;
  final VoidCallback onExportPdf;
  final VoidCallback onBackToLibrary;
  final VoidCallback onResetZoom;
  final VoidCallback onShowShortcuts;
  final VoidCallback onFitToContent;
  final VoidCallback onToggleMinimap;
  final VoidCallback onToggleZoombox;
  final VoidCallback onTogglePageLayoutMode;
  final VoidCallback? onPreviousPage;
  final VoidCallback? onNextPage;
  final double? availableWidth;

  @override
  Widget build(BuildContext context) {
    final width = availableWidth ?? MediaQuery.sizeOf(context).width;
    final horizontalInset =
        width < ToolbarLayoutMetrics.fullTargetWidthThreshold
        ? 6.0
        : (width < ToolbarLayoutMetrics.landscapeViewportThreshold
              ? 10.0
              : 16.0);

    return Positioned(
      top: 12,
      left: horizontalInset,
      right: horizontalInset,
      child: ValueListenableBuilder<bool>(
        valueListenable: isZenMode,
        builder: (context, isZen, _) {
          if (isZen) {
            return EditorExitZenButton(onExitZen: onExitZen);
          }
          return Center(
            child: ListenableBuilder(
              listenable: Listenable.merge(<Listenable>[
                isThumbnailsOpen,
                isSearchOpen,
                isMinimapOpen,
                zoomboxController,
              ]),
              builder: (context, _) => EditorToolbar(
                notebookController: notebookController,
                isThumbnailsOpen:
                    !notebookController.isWhiteboard && isThumbnailsOpen.value,
                onToggleThumbnails: onToggleThumbnails,
                isSearchOpen: isSearchOpen.value,
                onToggleSearch: onToggleSearch,
                onGoToPage: onGoToPage,
                onEditCurrentPageOutlineTitle: onEditCurrentPageOutlineTitle,
                onImportPdf: onImportPdf,
                onInsertImage: onInsertImage,
                onInsertEquation: onInsertEquation,
                onOpenElements: onOpenElements,
                onInsertInternalLink: onInsertInternalLink,
                onEditCurrentPageTemplate: onEditCurrentPageTemplate,
                onExportCurrentPagePdf: onExportCurrentPagePdf,
                onExportPdf: onExportPdf,
                onBackToLibrary: canPopToLibrary ? onBackToLibrary : null,
                onResetZoom: onResetZoom,
                onShowShortcuts: onShowShortcuts,
                isMinimapVisible: isMinimapOpen.value,
                onFitToContent: notebookController.isWhiteboard
                    ? onFitToContent
                    : null,
                onToggleMinimap: notebookController.isWhiteboard
                    ? onToggleMinimap
                    : null,
                isZoomboxEnabled:
                    !notebookController.isWhiteboard &&
                    zoomboxController.isEnabled,
                onToggleZoombox: notebookController.isWhiteboard
                    ? null
                    : onToggleZoombox,
                effectiveLayoutMode: effectiveLayoutMode,
                onTogglePageLayoutMode: notebookController.isWhiteboard
                    ? null
                    : onTogglePageLayoutMode,
                onPreviousPage: onPreviousPage,
                onNextPage: onNextPage,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Floating back-navigation pill shown after following an internal hyperlink,
/// allowing one-tap return to the previous page in [NotebookEditorController].
class EditorInternalLinkBackOverlay extends StatelessWidget {
  const EditorInternalLinkBackOverlay({
    super.key,
    required this.notebookController,
    required this.onNavigateBack,
  });

  final NotebookEditorController notebookController;
  final VoidCallback onNavigateBack;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 116,
      left: 16,
      child: ListenableBuilder(
        listenable: notebookController,
        builder: (context, _) {
          if (!notebookController.canNavigateBack) {
            return const SizedBox.shrink();
          }
          final l10n = AppLocalizations.of(context)!;
          final isDark = Theme.of(context).brightness == Brightness.dark;
          final entry = notebookController.lastNavigationEntry;
          final backLabel = l10n.internalLinkBackPillLabel(
            (entry?.pageIndex ?? 0) + 1,
          );
          final bg = isDark
              ? const Color(0xFF1E293B).withValues(alpha: 0.96)
              : Colors.white.withValues(alpha: 0.96);
          final border = isDark
              ? const Color(0xFF3B82F6)
              : const Color(0xFF93C5FD);
          final fg = isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8);

          return Semantics(
            container: true,
            button: true,
            enabled: true,
            label: backLabel,
            tooltip: l10n.internalLinkBackPillTooltip,
            onTap: onNavigateBack,
            excludeSemantics: true,
            child: Tooltip(
              message: l10n.internalLinkBackPillTooltip,
              child: Material(
                key: const Key('internal_link_back_pill'),
                color: bg,
                elevation: 6,
                shadowColor: Colors.black.withValues(
                  alpha: isDark ? 0.40 : 0.14,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(color: border, width: 1.2),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onNavigateBack,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.arrow_back_rounded, size: 15, color: fg),
                        const SizedBox(width: 6),
                        Text(
                          backLabel,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Opt-in bottom diagnostics strip positioned clear of the floating zoom pill.
class EditorDiagnosticsOverlay extends StatelessWidget {
  const EditorDiagnosticsOverlay({
    super.key,
    required this.notebookController,
    required this.isWideScreen,
  });

  final NotebookEditorController notebookController;
  final bool isWideScreen;

  @override
  Widget build(BuildContext context) {
    return Positioned(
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
            child: DiagnosticsBar(notebookController: notebookController),
          );
        },
      ),
    );
  }
}

/// Discreet fixed-width autosave indicator anchored at the bottom-left corner.
class EditorSaveStatusOverlay extends StatelessWidget {
  const EditorSaveStatusOverlay({super.key, required this.notebookController});

  final NotebookEditorController notebookController;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 16,
      bottom: 14,
      child: RepaintBoundary(
        child: ValueListenableBuilder<NotebookSaveStatus>(
          valueListenable: notebookController.saveStatus,
          builder: (context, status, child) => IgnorePointer(
            ignoring: status != NotebookSaveStatus.error,
            child: child,
          ),
          child: Consumer(
            builder: (context, ref, _) {
              final showDiagnostics = ref.watch(
                editorToolProvider.select((s) => s.showDiagnostics),
              );
              return Padding(
                padding: EdgeInsets.only(bottom: showDiagnostics ? 40 : 0),
                child: ToolbarSaveStatusBadge(
                  key: const Key('editor_save_status_indicator'),
                  saveStatus: notebookController.saveStatus,
                  isDark: Theme.of(context).brightness == Brightness.dark,
                  onRetry: () =>
                      unawaited(notebookController.retryPendingSaves()),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Interactive whiteboard overview minimap anchored above the zoom pill.
class EditorWhiteboardMinimapOverlay extends StatelessWidget {
  const EditorWhiteboardMinimapOverlay({
    super.key,
    required this.notebookController,
    required this.isMinimapOpen,
    required this.readViewportController,
  });

  final NotebookEditorController notebookController;
  final ValueListenable<bool> isMinimapOpen;
  final ViewportController? Function() readViewportController;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      right: 16,
      bottom: 62,
      child: ValueListenableBuilder<bool>(
        valueListenable: isMinimapOpen,
        builder: (context, isOpen, _) {
          if (!isOpen) return const SizedBox.shrink();
          final viewport = readViewportController();
          if (viewport == null || !notebookController.hasPages) {
            return const SizedBox.shrink();
          }
          return WhiteboardMinimap(
            viewport: viewport,
            page: notebookController.currentPage,
          );
        },
      ),
    );
  }
}

/// Dedicated bottom-right floating zoom controls mini-pill, paired on Portrait
/// viewports (`< 840 dp`) with the compact `1/N` Go-to-Page chip.
class EditorFloatingZoomOverlay extends StatelessWidget {
  const EditorFloatingZoomOverlay({
    super.key,
    required this.zoomNotifier,
    required this.isWhiteboard,
    required this.onZoomOut,
    required this.onZoomIn,
    required this.onResetZoomInPlace,
    required this.onFitPage,
    this.notebookController,
    this.effectiveLayoutMode = EditorPageLayoutMode.singlePage,
    this.onGoToPage,
    this.availableWidth,
  });

  final ValueNotifier<double> zoomNotifier;
  final bool isWhiteboard;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomIn;
  final VoidCallback onResetZoomInPlace;
  final VoidCallback onFitPage;
  final NotebookEditorController? notebookController;
  final EditorPageLayoutMode effectiveLayoutMode;
  final VoidCallback? onGoToPage;
  final double? availableWidth;

  @override
  Widget build(BuildContext context) {
    final width = availableWidth ?? MediaQuery.sizeOf(context).width;
    final showBottomPagePill =
        !isWhiteboard &&
        notebookController != null &&
        width < ToolbarLayoutMetrics.landscapeViewportThreshold;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final rightInset = width < ToolbarLayoutMetrics.narrowScrollThreshold
        ? 12.0
        : 16.0;

    return Positioned(
      right: rightInset,
      bottom: 14,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showBottomPagePill) ...[
            ListenableBuilder(
              listenable: notebookController!,
              builder: (context, _) {
                if (!notebookController!.hasPages) {
                  return const SizedBox.shrink();
                }
                return KeyedSubtree(
                  key: const Key('bottom_zoom_page_indicator'),
                  child: CompactPageIndicatorChip(
                    key: const Key('toolbar_page_indicator_button'),
                    currentPageIndex: notebookController!.currentPageIndex,
                    pageCount: notebookController!.pageCount,
                    effectiveLayoutMode: effectiveLayoutMode,
                    isBookmarked: notebookController!.currentPage.isBookmarked,
                    isDark: isDark,
                    asFloatingPill: true,
                    onTap: onGoToPage,
                  ),
                );
              },
            ),
            const SizedBox(width: 8),
          ],
          Consumer(
            builder: (context, ref, _) {
              final lockZoom = ref.watch(
                editorToolProvider.select((s) => s.lockZoom),
              );
              return FloatingZoomPill(
                zoomNotifier: zoomNotifier,
                isZoomLocked: lockZoom,
                minScale: isWhiteboard
                    ? ViewportController.whiteboardMinScale
                    : ViewportController.minScale,
                onToggleLockZoom: () =>
                    ref.read(editorToolProvider.notifier).toggleLockZoom(),
                onZoomOut: onZoomOut,
                onZoomIn: onZoomIn,
                onResetZoomInPlace: onResetZoomInPlace,
                onFitPage: onFitPage,
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Modal overlay scrim + page thumbnails sidebar on narrower viewports.
class EditorNarrowThumbnailsOverlay extends StatelessWidget {
  const EditorNarrowThumbnailsOverlay({
    super.key,
    required this.isThumbnailsOpen,
    required this.onDismiss,
    required this.drawerBuilder,
  });

  final ValueListenable<bool> isThumbnailsOpen;
  final VoidCallback onDismiss;
  final WidgetBuilder drawerBuilder;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ValueListenableBuilder<bool>(
        valueListenable: isThumbnailsOpen,
        builder: (context, isOpen, _) => IgnorePointer(
          ignoring: !isOpen,
          child: isOpen
              ? Stack(
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        onTap: onDismiss,
                        child: Container(
                          color: Colors.black.withValues(alpha: 0.25),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      bottom: 0,
                      left: 0,
                      child: drawerBuilder(context),
                    ),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}

/// Docked bottom magnified writing window (`ZoomboxPanel`) for paginated notebooks.
class EditorZoomboxDock extends StatelessWidget {
  const EditorZoomboxDock({
    super.key,
    required this.zoomboxController,
    required this.notebookController,
    required this.zoomNotifier,
    required this.height,
  });

  final ZoomboxController zoomboxController;
  final NotebookEditorController notebookController;
  final ValueNotifier<double> zoomNotifier;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: zoomboxController,
      builder: (context, _) {
        if (!zoomboxController.isEnabled || !notebookController.hasPages) {
          return const SizedBox.shrink();
        }
        final l10n = AppLocalizations.of(context)!;
        return SizedBox(
          height: height,
          child: Consumer(
            builder: (context, ref, _) {
              final toolState = ref.watch(editorToolProvider);
              return ZoomboxPanel(
                controller: zoomboxController,
                page: notebookController.currentPage,
                toolState: toolState,
                zoomNotifier: zoomNotifier,
                resolveImageFile: notebookController.resolveImageFile,
                labels: ZoomboxPanelLabels(
                  title: l10n.zoomboxTitle,
                  moveLeftTooltip: l10n.zoomboxMoveLeftTooltip,
                  moveRightTooltip: l10n.zoomboxMoveRightTooltip,
                  carriageReturnTooltip: l10n.zoomboxCarriageReturnTooltip,
                  autoAdvanceTooltip: l10n.zoomboxAutoAdvanceTooltip,
                  autoAdvanceLabel: l10n.zoomboxAutoAdvanceLabel,
                  zoomOutTooltip: l10n.zoomboxZoomOutTooltip,
                  zoomInTooltip: l10n.zoomboxZoomInTooltip,
                  closeTooltip: l10n.zoomboxCloseTooltip,
                ),
                onClose: () => zoomboxController.setEnabled(false),
                onEraseAutoDeselect: () => ref
                    .read(editorToolProvider.notifier)
                    .returnToPreviousWritingTool(),
              );
            },
          ),
        );
      },
    );
  }
}
