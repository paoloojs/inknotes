// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../core/text/bidi_text_utils.dart';
import '../../domain/page_objects.dart';
import '../../rendering/lasso_selection_frame_painter.dart';
import '../../rendering/shape_object_painter.dart';
import '../../state/tools/lasso_selection_controller.dart';
import '../../state/viewport_controller.dart';
import 'page_objects/text/rich_text_editing_controller.dart';

/// Viewport-sized floating painter rendering an active Lasso translation drag
/// **above all page cards** (unclipped by source page `ClipRect`) in world/strip
/// or two-page spread coordinates.
///
/// Replays the source page's cached `ui.Picture` (`obtainLassoPicture`) in O(1)
/// per frame with zero committed-layer repaints and zero `setState()`.
final class CrossPageLassoOverlayPainter extends CustomPainter {
  CrossPageLassoOverlayPainter({
    required this.dragStateListenable,
    required this.transformListenable,
    required this.transformProvider,
    required this.slotsProvider,
  }) : super(
         repaint: Listenable.merge(<Listenable>[
           dragStateListenable,
           transformListenable,
         ]),
       );

  final ValueListenable<CrossPageLassoDragState?> dragStateListenable;
  final Listenable transformListenable;
  final Matrix4 Function() transformProvider;
  final List<PageSlot> Function() slotsProvider;

  @override
  void paint(Canvas canvas, Size size) {
    final state = dragStateListenable.value;
    if (state == null) return;

    final slots = slotsProvider();
    PageSlot? sourceSlot;
    PageSlot? hoveredTargetSlot;
    for (final slot in slots) {
      if (identical(slot.page.canvasController, state.sourceHost)) {
        sourceSlot = slot;
      }
      if (state.hoveredTargetPageIndex != null &&
          slot.index == state.hoveredTargetPageIndex) {
        hoveredTargetSlot = slot;
      }
    }
    if (sourceSlot == null) return;

    final zoom = state.zoomHint.clamp(0.5, 3.0);
    final pageToWorld = CrossPageLassoGeometry.pageToWorldTransform(
      slotRect: Rect2D(
        sourceSlot.rect.left,
        sourceSlot.rect.top,
        sourceSlot.rect.right,
        sourceSlot.rect.bottom,
      ),
      pageWidth: sourceSlot.page.width,
      pageHeight: sourceSlot.page.height,
      rotationQuarterTurns: sourceSlot.page.rotationQuarterTurns,
    );
    final combinedMatrix = _transform2DToMatrix4(
      state.liveTransform.compose(pageToWorld),
    );

    canvas.save();
    canvas.transform(transformProvider().storage);

    if (hoveredTargetSlot != null) {
      const targetAccent = Color(0xFF2563EB);
      canvas.drawRect(
        hoveredTargetSlot.rect,
        Paint()
          ..color = targetAccent.withValues(alpha: 0.05)
          ..style = PaintingStyle.fill,
      );
      canvas.drawRect(
        hoveredTargetSlot.rect,
        Paint()
          ..color = targetAccent.withValues(alpha: 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (2.5 / zoom).clamp(1.2, 4.5),
      );
    }

    if (state.draggedObjects.isNotEmpty) {
      canvas.save();
      canvas.clipRect(sourceSlot.rect, clipOp: ui.ClipOp.difference);
      canvas.transform(combinedMatrix);
      final isDarkBg = sourceSlot.page.isDarkBackground;
      for (final obj in state.draggedObjects) {
        _paintFloatingPageObjectPreview(
          canvas,
          obj,
          isDarkBackground: isDarkBg,
        );
      }
      canvas.restore();
    }

    canvas.save();
    canvas.transform(combinedMatrix);

    if (state.draggedStrokes.isNotEmpty) {
      final lassoPicture = state.sourceHost.inkCache.obtainLassoPicture(
        state.draggedStrokes,
        isDarkBackground: sourceSlot.page.isDarkBackground,
      );
      canvas.drawPicture(lassoPicture);
    }

    if (!state.selectionBounds.isEmpty) {
      LassoSelectionFramePainter.paintCrossPageSelectionFrame(
        canvas,
        selectionBounds: state.selectionBounds,
        orientedBox: state.orientedBox,
        allObjectsLocked: state.allObjectsLocked,
        hasDraggedStrokes: state.draggedStrokes.isNotEmpty,
        hasLockedObjects: state.hasLockedObjects,
        zoom: zoom,
      );
    }

    canvas.restore();
    canvas.restore();
  }

  static void _paintFloatingPageObjectPreview(
    Canvas canvas,
    PageObject obj, {
    required bool isDarkBackground,
  }) {
    final rect = Rect.fromLTWH(obj.x, obj.y, obj.width, obj.height);
    if (obj is ShapePageObject) {
      ShapeVectorPainter.drawShapeObject(
        canvas,
        obj,
        bounds: rect,
        isDarkBackground: isDarkBackground,
        applyRotation: true,
      );
      return;
    }

    canvas.save();
    if (obj.rotationRadians != 0.0) {
      final c = rect.center;
      canvas.translate(c.dx, c.dy);
      canvas.rotate(obj.rotationRadians);
      canvas.translate(-c.dx, -c.dy);
    }

    switch (obj) {
      case ShapePageObject _:
        break;
      case final TextPageObject t:
        final color = Color(
          t.resolvedColorArgb(isDarkBackground: isDarkBackground),
        );
        final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = t.backgroundColorValue != null
                ? Color(t.backgroundColorValue!)
                : color.withValues(alpha: 0.06)
            ..style = PaintingStyle.fill,
        );
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = t.borderColorValue != null
                ? Color(t.borderColorValue!)
                : color.withValues(alpha: 0.35)
            ..style = PaintingStyle.stroke
            ..strokeWidth = t.borderColorValue != null ? 1.2 : 1.0,
        );
        if (t.text.isNotEmpty) {
          final maxW = math.max(8.0, rect.width - 12.0);
          final dir = TextBoxRichStyleHelper.resolveTextDirection(t);
          _paintWithDispose(
            TextPainter(
              text: TextBoxRichStyleHelper.buildRichTextSpan(
                t,
                isDarkBackground: isDarkBackground,
              ),
              textDirection: dir,
              textAlign: TextBoxRichStyleHelper.resolveTextAlign(
                t.align,
                textDirection: dir,
              ),
            ),
            minWidth: maxW,
            maxWidth: maxW,
            paint: (tp) {
              canvas.save();
              canvas.clipRRect(rrect);
              tp.paint(canvas, Offset(rect.left + 6.0, rect.top + 6.0));
              canvas.restore();
            },
          );
        }
      case final StickyNotePageObject sn:
        final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(8));
        canvas.drawRRect(rrect, Paint()..color = Color(sn.noteColor.fillArgb));
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = Color(sn.noteColor.borderArgb)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
        if (sn.text.isNotEmpty) {
          final maxW = math.max(8.0, rect.width - 16.0);
          _paintWithDispose(
            TextPainter(
              text: TextSpan(
                text: sn.text,
                style: TextStyle(
                  color: const Color(0xFF1E293B),
                  fontSize: sn.fontSize,
                ),
              ),
              textDirection: detectTextDirection(sn.text),
            ),
            minWidth: maxW,
            maxWidth: maxW,
            paint: (tp) {
              canvas.save();
              canvas.clipRect(rect);
              tp.paint(canvas, Offset(rect.left + 8.0, rect.top + 8.0));
              canvas.restore();
            },
          );
        }
      case ImagePageObject _:
        final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = const Color(0xFF2563EB).withValues(alpha: 0.12)
            ..style = PaintingStyle.fill,
        );
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = const Color(0xFF2563EB).withValues(alpha: 0.7)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      case final EquationPageObject eq:
        final color = Color(
          eq.resolvedColorArgb(isDarkBackground: isDarkBackground),
        );
        final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = color.withValues(alpha: 0.08)
            ..style = PaintingStyle.fill,
        );
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = color.withValues(alpha: 0.45)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
        if (eq.latex.isNotEmpty) {
          _paintWithDispose(
            TextPainter(
              text: TextSpan(
                text: eq.latex,
                style: TextStyle(
                  color: color,
                  fontSize: (eq.fontSizePt * 0.72).clamp(10.0, 26.0),
                  fontStyle: FontStyle.italic,
                ),
              ),
              textDirection: TextDirection.ltr,
              maxLines: 2,
            ),
            maxWidth: math.max(8.0, rect.width - 12.0),
            paint: (tp) {
              canvas.save();
              canvas.clipRect(rect);
              tp.paint(
                canvas,
                Offset(
                  rect.left + math.max(6.0, (rect.width - tp.width) * 0.5),
                  rect.top + math.max(4.0, (rect.height - tp.height) * 0.5),
                ),
              );
              canvas.restore();
            },
          );
        }
      case final TapePageObject tape:
        final color = Color(tape.colorArgb);
        final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(4));
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = color.withValues(alpha: tape.isRevealed ? 0.22 : 0.92)
            ..style = PaintingStyle.fill,
        );
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      case final InternalLinkPageObject link:
        final color = Color(link.colorArgb);
        final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(14));
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = color.withValues(alpha: 0.14)
            ..style = PaintingStyle.fill,
        );
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
        if (link.label.isNotEmpty) {
          final maxW = math.max(8.0, rect.width - 16.0);
          _paintWithDispose(
            TextPainter(
              text: TextSpan(
                text: link.label,
                style: TextStyle(
                  color: color,
                  fontSize: 12.0,
                  fontWeight: FontWeight.w600,
                ),
              ),
              textDirection: detectTextDirection(link.label),
              maxLines: 1,
            ),
            minWidth: maxW,
            maxWidth: maxW,
            paint: (tp) {
              canvas.save();
              canvas.clipRect(rect);
              tp.paint(
                canvas,
                Offset(
                  rect.left + 8.0,
                  rect.top + math.max(2.0, (rect.height - tp.height) * 0.5),
                ),
              );
              canvas.restore();
            },
          );
        }
    }

    canvas.restore();
  }

  static void _paintWithDispose(
    TextPainter tp, {
    double minWidth = 0.0,
    required double maxWidth,
    required void Function(TextPainter tp) paint,
  }) {
    try {
      tp.layout(minWidth: minWidth, maxWidth: maxWidth);
      paint(tp);
    } finally {
      tp.dispose();
    }
  }

  static Float64List _transform2DToMatrix4(Transform2D t) =>
      LassoSelectionFramePainter.transform2DToMatrix4(t);

  @override
  bool shouldRepaint(covariant CrossPageLassoOverlayPainter oldDelegate) =>
      oldDelegate.dragStateListenable != dragStateListenable ||
      oldDelegate.transformListenable != transformListenable ||
      oldDelegate.slotsProvider != slotsProvider;
}
