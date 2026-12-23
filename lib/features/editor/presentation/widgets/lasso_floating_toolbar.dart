// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../domain/advanced_lasso.dart';
import '../../domain/page_objects.dart';
import 'page_objects/lasso_unified_object_controls.dart';
import 'page_objects/lasso_unified_sub_popover_host.dart';
import 'page_objects/page_object_handle_geometry.dart';
import 'page_objects/stylus_tap_target.dart';

/// Screen-space floating action toolbar for an active Advanced Lasso selection.
///
/// Positioned in viewport pixels (always crisp regardless of zoom level),
/// clamped strictly inside viewport bounds so it never clips off-screen, and
/// automatically hidden during active drag/resize/rotate gestures.
///
/// When the Lasso selection contains **exactly 1 [PageObject] and 0 strokes**
/// (and [singleSelectedObject] + [onUpdateObject] are provided), renders ONE
/// unified toolbar combining the object's direct editing controls with the
/// essential Lasso actions (Copy, Cut, Duplicate, Save to Elements, Lock,
/// Delete) so two toolbars can never overlap.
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
    this.singleSelectedObject,
    this.onUpdateObject,
    this.onEditEquation,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onClaimPointer,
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
  final PageObject? singleSelectedObject;
  final ValueChanged<PageObject>? onUpdateObject;
  final VoidCallback? onEditEquation;
  final VoidCallback? onFollowInternalLink;
  final VoidCallback? onEditInternalLink;
  final ValueChanged<int>? onClaimPointer;

  static const double estimatedWidth = 360.0;
  static const double unifiedSingleObjectEstimatedWidth = 460.0;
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
        if (oppBelowTop <= maxTop) {
          rawTop = oppBelowTop;
        } else if (clearAboveTop >= topInset) {
          rawTop = clearAboveTop;
        } else {
          rawTop = oppBelowTop;
        }
      } else {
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
  UnifiedLassoSubPopover _openObjectSub = UnifiedLassoSubPopover.none;
  final List<int> _sessionCustomColors = <int>[];

  bool get _isUnifiedSingleObject =>
      widget.singleSelectedObject != null &&
      widget.onUpdateObject != null &&
      widget.selection.strokeIds.isEmpty &&
      widget.selection.objectIds.length == 1;

  @override
  void didUpdateWidget(covariant LassoFloatingToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.singleSelectedObject?.id != widget.singleSelectedObject?.id ||
        (widget.singleSelectedObject?.isLocked ?? false)) {
      _openObjectSub = UnifiedLassoSubPopover.none;
    }
    if (_isUnifiedSingleObject && _showRecolorSwatches) {
      _showRecolorSwatches = false;
    }
  }

  void _toggleObjectSub(UnifiedLassoSubPopover target) {
    setState(() {
      _openObjectSub = _openObjectSub == target
          ? UnifiedLassoSubPopover.none
          : target;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final sel = widget.selection;
    final canMutate = sel.hasUnlockedContent;
    final allLocked = sel.allObjectsLocked && sel.strokeIds.isEmpty;
    final singleObj = _isUnifiedSingleObject
        ? widget.singleSelectedObject
        : null;
    final showGenericRecolor =
        canMutate &&
        (singleObj == null ||
            singleObj is ImagePageObject ||
            singleObj is EquationPageObject);
    final claim = widget.onClaimPointer;

    final mainBar = Material(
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
                  if (singleObj != null && !singleObj.isLocked)
                    LassoUnifiedObjectControls(
                      object: singleObj,
                      openSub: _openObjectSub,
                      onToggleSub: _toggleObjectSub,
                      onUpdate: widget.onUpdateObject!,
                      onClaimPointer: claim,
                      onEditEquation: widget.onEditEquation,
                      onFollowInternalLink: widget.onFollowInternalLink,
                      onEditInternalLink: widget.onEditInternalLink,
                    ),
                  if (canMutate) ...[
                    _LassoActionBtn(
                      key: const Key('lasso_action_duplicate'),
                      icon: Icons.control_point_duplicate_rounded,
                      tooltip: l10n.lassoActionDuplicate,
                      onClaimPointer: claim,
                      onTap: widget.onDuplicate,
                    ),
                    if (showGenericRecolor)
                      _LassoActionBtn(
                        key: const Key('lasso_action_recolor'),
                        icon: Icons.palette_outlined,
                        tooltip: l10n.lassoActionRecolor,
                        active: _showRecolorSwatches,
                        onClaimPointer: claim,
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
                      onClaimPointer: claim,
                      onTap: () => widget.onToggleLock(
                        !(allLocked || sel.hasLockedObjects),
                      ),
                    ),
                  _LassoActionBtn(
                    key: const Key('lasso_action_screenshot'),
                    icon: Icons.screenshot_rounded,
                    tooltip: l10n.lassoActionScreenshot,
                    onClaimPointer: claim,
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
                        onClaimPointer: claim,
                        onTap: widget.onSaveToElements!,
                      ),
                    ),
                  const ObjectToolbarSeparator(),
                  if (canMutate)
                    _LassoActionBtn(
                      key: const Key('lasso_action_cut'),
                      icon: Icons.content_cut_rounded,
                      tooltip: l10n.lassoActionCut,
                      onClaimPointer: claim,
                      onTap: widget.onCut,
                    ),
                  _LassoActionBtn(
                    key: const Key('lasso_action_copy'),
                    icon: Icons.content_copy_rounded,
                    tooltip: l10n.lassoActionCopy,
                    onClaimPointer: claim,
                    onTap: widget.onCopy,
                  ),
                  if (widget.hasClipboard)
                    _LassoActionBtn(
                      key: const Key('lasso_action_paste'),
                      icon: Icons.content_paste_rounded,
                      tooltip: l10n.lassoActionPaste,
                      onClaimPointer: claim,
                      onTap: widget.onPaste,
                    ),
                  if (canMutate) ...[
                    const ObjectToolbarSeparator(),
                    _LassoActionBtn(
                      key: const Key('lasso_action_delete'),
                      icon: Icons.delete_outline_rounded,
                      tooltip: l10n.lassoActionDelete,
                      color: const Color(0xFFF87171),
                      onClaimPointer: claim,
                      onTap: widget.onDelete,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_showRecolorSwatches && showGenericRecolor)
            LassoRecolorRow(
              onClaimPointer: claim,
              onRecolor: (argb, {colorFollowsTheme = false}) {
                widget.onRecolor(argb, colorFollowsTheme: colorFollowsTheme);
                setState(() => _showRecolorSwatches = false);
              },
            ),
          if (singleObj != null &&
              _openObjectSub == UnifiedLassoSubPopover.textColor)
            LassoUnifiedSubPopoverHost(
              object: singleObj,
              openSub: _openObjectSub,
              customColors: _sessionCustomColors,
              onClaimPointer: claim,
              onUpdate: widget.onUpdateObject!,
              onAddCustomColor: (argb) {
                if (!_sessionCustomColors.contains(argb)) {
                  setState(() => _sessionCustomColors.add(argb));
                }
              },
              onCloseSub: () =>
                  setState(() => _openObjectSub = UnifiedLassoSubPopover.none),
            ),
        ],
      ),
    );

    Widget content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        mainBar,
        if (singleObj is ShapePageObject &&
            _openObjectSub != UnifiedLassoSubPopover.none &&
            _openObjectSub != UnifiedLassoSubPopover.textColor)
          LassoUnifiedSubPopoverHost(
            object: singleObj,
            openSub: _openObjectSub,
            customColors: _sessionCustomColors,
            onClaimPointer: claim,
            onUpdate: widget.onUpdateObject!,
            onAddCustomColor: (argb) {
              if (!_sessionCustomColors.contains(argb)) {
                setState(() => _sessionCustomColors.add(argb));
              }
            },
            onCloseSub: () =>
                setState(() => _openObjectSub = UnifiedLassoSubPopover.none),
          ),
      ],
    );

    content = Focus(
      canRequestFocus: false,
      descendantsAreFocusable: false,
      child: content,
    );
    if (singleObj != null) {
      content = TapRegion(
        groupId: PageObjectHandleGeometry.tapRegionGroupIdFor(singleObj.id),
        child: content,
      );
    }
    return content;
  }
}

class _LassoActionBtn extends StatelessWidget {
  const _LassoActionBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.onClaimPointer,
    this.active = false,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final ValueChanged<int>? onClaimPointer;
  final bool active;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return ObjectMiniIconButton(
      icon: icon,
      tooltip: tooltip,
      onTap: onTap,
      onClaimPointer: onClaimPointer,
      active: active,
      color: color ?? (active ? Colors.white : const Color(0xFFE2E8F0)),
      iconSize: 17.0,
      minWidth: 31.0,
      minHeight: 31.0,
    );
  }
}
