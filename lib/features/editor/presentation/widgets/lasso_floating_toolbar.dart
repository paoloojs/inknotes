// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../domain/advanced_lasso.dart';
import '../../domain/editor_tool_state.dart';

/// Screen-space floating action toolbar for an active Advanced Lasso selection.
///
/// Positioned in viewport pixels (always crisp regardless of zoom level),
/// clamped strictly inside viewport bounds so it never clips off-screen, and
/// automatically hidden during active drag/resize/rotate gestures.
class LassoFloatingToolbar extends StatefulWidget {
  const LassoFloatingToolbar({
    super.key,
    required this.selection,
    required this.hasClipboard,
    required this.onDuplicate,
    required this.onRecolor,
    required this.onToggleLock,
    required this.onScreenshot,
    required this.onCut,
    required this.onCopy,
    required this.onPaste,
    required this.onDelete,
    this.onSaveToElements,
  });

  final AdvancedLassoSelection selection;
  final bool hasClipboard;
  final VoidCallback onDuplicate;
  final void Function(int colorArgb, {bool colorFollowsTheme}) onRecolor;
  final ValueChanged<bool> onToggleLock;
  final VoidCallback onScreenshot;
  final VoidCallback onCut;
  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onDelete;
  final VoidCallback? onSaveToElements;

  static const double estimatedWidth = 360.0;
  static const double estimatedHeight = 44.0;
  static const double topSafeInset = 76.0;
  static const double edgeMargin = 12.0;

  /// Computes a screen-space `(left, top)` origin for the floating toolbar
  /// anchored around [selectionViewportRect] (opposite [avoidViewportRect]
  /// when provided so it NEVER covers the rotation handle), clamped strictly
  /// inside [viewportSize].
  static Offset computeClampedPosition({
    required Rect selectionViewportRect,
    required Size viewportSize,
    Rect? avoidViewportRect,
    double toolbarWidth = estimatedWidth,
    double toolbarHeight = estimatedHeight,
    double topInset = topSafeInset,
    double margin = edgeMargin,
  }) {
    final maxLeft = math.max(
      margin,
      viewportSize.width - toolbarWidth - margin,
    );
    final idealLeft = selectionViewportRect.center.dx - toolbarWidth * 0.5;
    var left = idealLeft.clamp(margin, maxLeft).toDouble();

    final maxTop = math.max(
      topInset,
      viewportSize.height - toolbarHeight - margin,
    );
    const gap = 14.0;

    final double rawTop;
    if (avoidViewportRect != null) {
      final avoidIsAbove =
          avoidViewportRect.center.dy <= selectionViewportRect.center.dy;
      final clearAboveTop =
          math.min(selectionViewportRect.top, avoidViewportRect.top) -
          toolbarHeight -
          gap;
      final clearBelowTop =
          math.max(selectionViewportRect.bottom, avoidViewportRect.bottom) +
          gap;
      final oppBelowTop = selectionViewportRect.bottom + gap;
      final oppAboveTop = selectionViewportRect.top - toolbarHeight - gap;

      if (avoidIsAbove) {
        // Rotation handle is above selection -> prefer placing toolbar below
        // selection (opposite side), falling back cleanly above the handle.
        if (oppBelowTop <= maxTop) {
          rawTop = oppBelowTop;
        } else if (clearAboveTop >= topInset) {
          rawTop = clearAboveTop;
        } else {
          rawTop = oppBelowTop;
        }
      } else {
        // Rotation handle is below selection -> prefer placing toolbar above
        // selection (opposite side), falling back cleanly below the handle.
        if (oppAboveTop >= topInset) {
          rawTop = oppAboveTop;
        } else if (clearBelowTop <= maxTop) {
          rawTop = clearBelowTop;
        } else {
          rawTop = oppAboveTop;
        }
      }
    } else {
      final aboveTop = selectionViewportRect.top - toolbarHeight - gap;
      final belowTop = selectionViewportRect.bottom + gap;
      if (aboveTop >= topInset) {
        rawTop = aboveTop;
      } else if (belowTop <= maxTop) {
        rawTop = belowTop;
      } else {
        rawTop = aboveTop;
      }
    }

    var top = rawTop.clamp(topInset, maxTop).toDouble();

    // Final guarantee: when viewport clamping forced an overlap with
    // [avoidViewportRect], shift vertically or horizontally clear of it.
    if (avoidViewportRect != null) {
      final guard = avoidViewportRect.inflate(6.0);
      Rect toolbarRect() =>
          Rect.fromLTWH(left, top, toolbarWidth, toolbarHeight);
      if (toolbarRect().overlaps(guard)) {
        final belowGuard = guard.bottom + 6.0;
        final aboveGuard = guard.top - toolbarHeight - 6.0;
        if (belowGuard <= maxTop) {
          top = belowGuard;
        } else if (aboveGuard >= topInset) {
          top = aboveGuard;
        } else {
          final rightOfGuard = guard.right + 8.0;
          final leftOfGuard = guard.left - toolbarWidth - 8.0;
          if (rightOfGuard <= maxLeft) {
            left = rightOfGuard;
          } else if (leftOfGuard >= margin) {
            left = leftOfGuard;
          }
        }
      }
    }

    return Offset(left, top);
  }

  @override
  State<LassoFloatingToolbar> createState() => _LassoFloatingToolbarState();
}

class _LassoFloatingToolbarState extends State<LassoFloatingToolbar> {
  bool _showRecolorSwatches = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final sel = widget.selection;
    final canMutate = sel.hasUnlockedContent;
    final allLocked = sel.allObjectsLocked && sel.strokeIds.isEmpty;

    return Material(
      key: const Key('lasso_floating_toolbar'),
      color: const Color(0xFF161C27).withValues(alpha: 0.97),
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFF2B3548)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (canMutate) ...[
                    _LassoActionBtn(
                      key: const Key('lasso_action_duplicate'),
                      icon: Icons.control_point_duplicate_rounded,
                      tooltip: l10n.lassoActionDuplicate,
                      onTap: widget.onDuplicate,
                    ),
                    _LassoActionBtn(
                      key: const Key('lasso_action_recolor'),
                      icon: Icons.palette_outlined,
                      tooltip: l10n.lassoActionRecolor,
                      active: _showRecolorSwatches,
                      onTap: () => setState(
                        () => _showRecolorSwatches = !_showRecolorSwatches,
                      ),
                    ),
                  ],
                  if (sel.hasObjects)
                    _LassoActionBtn(
                      key: const Key('lasso_action_lock'),
                      icon: allLocked || sel.hasLockedObjects
                          ? Icons.lock_open_rounded
                          : Icons.lock_outline_rounded,
                      tooltip: allLocked || sel.hasLockedObjects
                          ? l10n.lassoActionUnlock
                          : l10n.lassoActionLock,
                      color: allLocked || sel.hasLockedObjects
                          ? const Color(0xFFF59E0B)
                          : null,
                      onTap: () => widget.onToggleLock(
                        !(allLocked || sel.hasLockedObjects),
                      ),
                    ),
                  _LassoActionBtn(
                    key: const Key('lasso_action_screenshot'),
                    icon: Icons.screenshot_rounded,
                    tooltip: l10n.lassoActionScreenshot,
                    onTap: widget.onScreenshot,
                  ),
                  if (widget.onSaveToElements != null)
                    Semantics(
                      button: true,
                      label: l10n.elementsSaveAction,
                      child: _LassoActionBtn(
                        key: const Key('lasso_save_to_elements_button'),
                        icon: Icons.bookmark_add_outlined,
                        tooltip: l10n.elementsSaveAction,
                        onTap: widget.onSaveToElements!,
                      ),
                    ),
                  _ToolbarSep(),
                  if (canMutate)
                    _LassoActionBtn(
                      key: const Key('lasso_action_cut'),
                      icon: Icons.content_cut_rounded,
                      tooltip: l10n.lassoActionCut,
                      onTap: widget.onCut,
                    ),
                  _LassoActionBtn(
                    key: const Key('lasso_action_copy'),
                    icon: Icons.content_copy_rounded,
                    tooltip: l10n.lassoActionCopy,
                    onTap: widget.onCopy,
                  ),
                  if (widget.hasClipboard)
                    _LassoActionBtn(
                      key: const Key('lasso_action_paste'),
                      icon: Icons.content_paste_rounded,
                      tooltip: l10n.lassoActionPaste,
                      onTap: widget.onPaste,
                    ),
                  if (canMutate) ...[
                    _ToolbarSep(),
                    _LassoActionBtn(
                      key: const Key('lasso_action_delete'),
                      icon: Icons.delete_outline_rounded,
                      tooltip: l10n.lassoActionDelete,
                      color: const Color(0xFFF87171),
                      onTap: widget.onDelete,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_showRecolorSwatches && canMutate)
            Container(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFF2B3548))),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Adaptive ink swatch
                  Tooltip(
                    message: l10n.objectAutoAdaptive,
                    child: InkWell(
                      key: const Key('lasso_recolor_adaptive'),
                      onTap: () {
                        widget.onRecolor(0xFF1A1D24, colorFollowsTheme: true);
                        setState(() => _showRecolorSwatches = false);
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            stops: [0.5, 0.5],
                            colors: [Color(0xFF1A1D24), Color(0xFFF8FAFC)],
                          ),
                          border: Border.all(color: Colors.white54, width: 1.2),
                        ),
                      ),
                    ),
                  ),
                  for (final argb in EditorToolState.penPalette)
                    InkWell(
                      key: ValueKey('lasso_recolor_${argb.toRadixString(16)}'),
                      onTap: () {
                        widget.onRecolor(argb);
                        setState(() => _showRecolorSwatches = false);
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(argb),
                          border: Border.all(color: Colors.white38, width: 1.2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _LassoActionBtn extends StatelessWidget {
  const _LassoActionBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: active
                ? const Color(0xFF2563EB).withValues(alpha: 0.35)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            icon,
            size: 17,
            color: color ?? (active ? Colors.white : const Color(0xFFE2E8F0)),
          ),
        ),
      ),
    );
  }
}

class _ToolbarSep extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      color: const Color(0xFF2B3548),
    );
  }
}
