// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';

/// Positioned page slot inside the continuous multi-page strip.
final class PageSlot {
  const PageSlot({required this.index, required this.page, required this.rect});

  final int index;
  final EditorPageSession page;
  final Rect rect;
}

/// Precomputed layout of all pages arranged vertically or horizontally.
final class StripLayout {
  const StripLayout({required this.slots, required this.stripSize});

  static const double defaultPageGap = 28.0;

  static const StripLayout empty = StripLayout(
    slots: <PageSlot>[],
    stripSize: Size.zero,
  );

  final List<PageSlot> slots;
  final Size stripSize;

  /// Computes a continuous strip layout for [pages] along [direction].
  static StripLayout compute(
    List<EditorPageSession> pages,
    PageScrollDirection direction, {
    double pageGap = defaultPageGap,
  }) {
    if (pages.isEmpty) return StripLayout.empty;

    final slots = <PageSlot>[];
    if (direction == PageScrollDirection.vertical) {
      var maxW = 0.0;
      for (final p in pages) {
        if (p.visualWidth > maxW) maxW = p.visualWidth;
      }
      var y = 0.0;
      for (var i = 0; i < pages.length; i++) {
        final p = pages[i];
        final x = (maxW - p.visualWidth) * 0.5;
        slots.add(
          PageSlot(
            index: i,
            page: p,
            rect: Rect.fromLTWH(x, y, p.visualWidth, p.visualHeight),
          ),
        );
        y += p.visualHeight + pageGap;
      }
      final totalH = math.max(1.0, y - pageGap);
      return StripLayout(slots: slots, stripSize: Size(maxW, totalH));
    } else {
      var maxH = 0.0;
      for (final p in pages) {
        if (p.visualHeight > maxH) maxH = p.visualHeight;
      }
      var x = 0.0;
      for (var i = 0; i < pages.length; i++) {
        final p = pages[i];
        final y = (maxH - p.visualHeight) * 0.5;
        slots.add(
          PageSlot(
            index: i,
            page: p,
            rect: Rect.fromLTWH(x, y, p.visualWidth, p.visualHeight),
          ),
        );
        x += p.visualWidth + pageGap;
      }
      final totalW = math.max(1.0, x - pageGap);
      return StripLayout(slots: slots, stripSize: Size(totalW, maxH));
    }
  }

  /// Finds the [PageSlot] containing [stripPos], falling back to a slight
  /// [edgeSlop] margin so handles and border strokes near page edges still hit.
  PageSlot? findSlotForStripPos(
    Offset stripPos, {
    required bool isWhiteboard,
    double edgeSlop = 14.0,
  }) {
    if (isWhiteboard && slots.isNotEmpty) {
      return slots.first;
    }
    for (final slot in slots) {
      if (slot.rect.contains(stripPos)) return slot;
    }
    if (edgeSlop > 0) {
      for (final slot in slots) {
        if (slot.rect.inflate(edgeSlop).contains(stripPos)) return slot;
      }
    }
    return null;
  }
}

/// Memoizes [StripLayout] computation across frames so pointer events never
/// recompute multi-page strip geometry unless pages, dimensions, rotations,
/// or scroll direction actually change.
final class StripLayoutCache {
  StripLayoutCache({this.pageGap = StripLayout.defaultPageGap});

  final double pageGap;

  StripLayout _layout = StripLayout.empty;
  PageScrollDirection _scrollDirection = PageScrollDirection.vertical;
  int _computationCount = 0;

  int _cachedHash = 0;
  int _cachedPageCount = -1;
  PageScrollDirection? _cachedDirection;

  StripLayout get layout => _layout;
  PageScrollDirection get scrollDirection => _scrollDirection;
  int get computationCount => _computationCount;

  /// Recomputes [layout] ONLY when page list, visual dimensions, or
  /// [direction] changed. Returns `true` if recomputed.
  bool update(List<EditorPageSession> pages, PageScrollDirection direction) {
    final hash = computePagesHash(pages, direction);
    if (_cachedPageCount == pages.length &&
        _cachedDirection == direction &&
        _cachedHash == hash) {
      return false;
    }

    _scrollDirection = direction;
    _layout = StripLayout.compute(pages, direction, pageGap: pageGap);
    _cachedPageCount = pages.length;
    _cachedDirection = direction;
    _cachedHash = hash;
    _computationCount++;
    return true;
  }

  /// Lightweight deterministic cache key for [pages] and [direction].
  static int computePagesHash(
    List<EditorPageSession> pages,
    PageScrollDirection direction,
  ) {
    var h = direction.index;
    for (final p in pages) {
      h = Object.hash(h, p.id, p.visualWidth, p.visualHeight);
    }
    return h;
  }
}
