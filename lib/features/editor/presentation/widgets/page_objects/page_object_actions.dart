// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../domain/page_model.dart';
import '../../../domain/page_objects.dart';
import 'page_object_handle_geometry.dart';
import 'text/text_box_auto_grow.dart';

/// Pure mutation helpers for directly editing selected [PageObject]s
/// (duplication, atomic z-order changes, and rotated corner/side resizing)
/// backed by `InkCommandStack` Undo/Redo.
abstract final class PageObjectActions {
  static const Uuid _uuid = Uuid();

  /// Creates an unlocked duplicate of [source] with a smart visible offset and
  /// fresh UUID + top `zIndex`, suitable for atomic `addObjectUndoable`.
  static PageObject buildDuplicate({
    required EditorPageSession page,
    required PageObject source,
  }) {
    final double nextX;
    final double nextY;
    if (page.isWhiteboard) {
      nextX = source.x + 20.0;
      nextY = source.y + 20.0;
    } else {
      final dx = source.x + source.width + 20.0 <= page.width ? 20.0 : -20.0;
      final dy = source.y + source.height + 20.0 <= page.height ? 20.0 : -20.0;
      nextX = (source.x + dx)
          .clamp(4.0, math.max(4.0, page.width - source.width - 4.0))
          .toDouble();
      nextY = (source.y + dy)
          .clamp(4.0, math.max(4.0, page.height - source.height - 4.0))
          .toDouble();
    }
    return source
        .copyWithId(_uuid.v4())
        .copyWithLocked(false)
        .copyWithRect(x: nextX, y: nextY)
        .copyWithZIndex(page.nextObjectZIndex());
  }

  /// Brings [objectId] to the front of [page.objects] in a single atomic
  /// `InkCommandStack` Undo/Redo step. Returns `true` if the order changed.
  static bool bringToFrontUndoable(EditorPageSession page, String objectId) =>
      _reorderZIndexUndoable(page, objectId, toFront: true);

  /// Sends [objectId] to the back of [page.objects] in a single atomic
  /// `InkCommandStack` Undo/Redo step. Returns `true` if the order changed.
  static bool sendToBackUndoable(EditorPageSession page, String objectId) =>
      _reorderZIndexUndoable(page, objectId, toFront: false);

  static bool _reorderZIndexUndoable(
    EditorPageSession page,
    String objectId, {
    required bool toFront,
  }) {
    final before = List<PageObject>.of(page.objects);
    if (before.length < 2) return false;
    final idx = before.indexWhere((o) => o.id == objectId);
    if (idx == -1) return false;
    if (toFront && idx == before.length - 1) return false;
    if (!toFront && idx == 0) return false;

    final reordered = List<PageObject>.of(before);
    final target = reordered.removeAt(idx);
    if (toFront) {
      reordered.add(target);
    } else {
      reordered.insert(0, target);
    }

    final after = <PageObject>[
      for (var i = 0; i < reordered.length; i++) reordered[i].copyWithZIndex(i),
    ];

    page.canvasController.document.executeCustomAction(
      onApply: () => page.replaceObjects(after),
      onRevert: () => page.replaceObjects(before),
    );
    page.canvasController.notifyHistoryChanged();
    return true;
  }

  /// Computes the resized [PageObject] after dragging corner or side handle
  /// `(sx, sy)` (`sx, sy ∈ {-1, 0, 1}`) by [worldDelta] in page coordinates,
  /// anchoring the opposite edge/corner in page space even when rotated.
  static PageObject applyHandleResizeDelta({
    required PageObject object,
    required double sx,
    required double sy,
    required Offset worldDelta,
    required bool isWhiteboard,
    required double pageWidth,
    required double pageHeight,
    bool isDarkBackground = false,
  }) {
    final a = object.rotationRadians;
    final cosA = math.cos(a);
    final sinA = math.sin(a);

    final localDx = worldDelta.dx * cosA + worldDelta.dy * sinA;
    final localDy = -worldDelta.dx * sinA + worldDelta.dy * cosA;

    final anchorWorld = PageObjectHandleGeometry.objectLocalToPage(
      object,
      -sx * object.width * 0.5,
      -sy * object.height * 0.5,
    );

    final minW = object is ShapePageObject
        ? 32.0
        : (object is InternalLinkPageObject ? 96.0 : 48.0);
    final minH = object is TextPageObject || object is StickyNotePageObject
        ? 44.0
        : (object is InternalLinkPageObject
              ? 32.0
              : (object is TapePageObject ? 24.0 : 32.0));

    final nextW = sx == 0.0
        ? object.width
        : (isWhiteboard
              ? math.max(minW, object.width + sx * localDx)
              : (object.width + sx * localDx)
                    .clamp(minW, pageWidth)
                    .toDouble());
    double nextH = sy == 0.0
        ? object.height
        : (isWhiteboard
              ? math.max(minH, object.height + sy * localDy)
              : (object.height + sy * localDy)
                    .clamp(minH, pageHeight)
                    .toDouble());

    if (object is TextPageObject && sx != 0.0) {
      final minTextH = TextBoxAutoGrow.computeMinHeight(
        object,
        isDarkBackground: isDarkBackground,
        widthOverride: nextW,
      );
      if (sy == 0.0) {
        // Horizontal side-handle drag recalculates wrapped height cleanly.
        nextH = isWhiteboard
            ? minTextH
            : minTextH.clamp(minH, pageHeight).toDouble();
      } else if (minTextH > nextH) {
        nextH = isWhiteboard
            ? minTextH
            : minTextH.clamp(minH, pageHeight).toDouble();
      }
    }

    final halfLocalX = sx == 0.0 ? 0.0 : sx * nextW * 0.5;
    final halfLocalY = sy == 0.0 ? 0.0 : sy * nextH * 0.5;
    final newCenterX = anchorWorld.dx + halfLocalX * cosA - halfLocalY * sinA;
    final newCenterY = anchorWorld.dy + halfLocalX * sinA + halfLocalY * cosA;

    final nextX = isWhiteboard
        ? newCenterX - nextW * 0.5
        : (newCenterX - nextW * 0.5)
              .clamp(0.0, math.max(0.0, pageWidth - nextW))
              .toDouble();
    final nextY = isWhiteboard
        ? newCenterY - nextH * 0.5
        : (newCenterY - nextH * 0.5)
              .clamp(0.0, math.max(0.0, pageHeight - nextH))
              .toDouble();

    return object.copyWithRect(x: nextX, y: nextY, width: nextW, height: nextH);
  }
}
