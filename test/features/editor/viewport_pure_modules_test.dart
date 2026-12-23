// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/state/viewport/cardinal_scroll_axis_locker.dart';
import 'package:ink_notes/features/editor/state/viewport/viewport_geometry.dart';
import 'package:ink_notes/features/editor/state/viewport/viewport_motion_driver.dart';
import 'package:ink_notes/features/editor/state/viewport/viewport_status_notifiers.dart';
import 'package:ink_notes/features/editor/state/viewport/viewport_strip_layout.dart';
import 'package:ink_notes/features/editor/state/viewport/viewport_visibility.dart';
import 'package:material_ui/material_ui.dart';

EditorPageSession _makePage(
  String id, {
  double width = 595,
  double height = 842,
  int rotationQuarterTurns = 0,
}) {
  final page = EditorPageSession(id: id, width: width, height: height)
    ..rotationQuarterTurns = rotationQuarterTurns;
  addTearDown(page.dispose);
  return page;
}

void main() {
  group('CardinalScrollAxisLocker', () {
    test(
      'eligibility enforces enabled, non-whiteboard, finite scale & epsilon',
      () {
        expect(
          CardinalScrollAxisLocker.isEligible(
            enabled: false,
            isWhiteboard: false,
            currentScale: 1.0,
            fitScale: 1.0,
          ),
          isFalse,
        );
        expect(
          CardinalScrollAxisLocker.isEligible(
            enabled: true,
            isWhiteboard: true,
            currentScale: 1.0,
            fitScale: 1.0,
          ),
          isFalse,
        );
        expect(
          CardinalScrollAxisLocker.isEligible(
            enabled: true,
            isWhiteboard: false,
            currentScale: double.nan,
            fitScale: 1.0,
          ),
          isFalse,
        );
        expect(
          CardinalScrollAxisLocker.isEligible(
            enabled: true,
            isWhiteboard: false,
            currentScale: 1.0,
            fitScale: 0.0,
          ),
          isFalse,
        );
        expect(
          CardinalScrollAxisLocker.isEligible(
            enabled: true,
            isWhiteboard: false,
            currentScale: 1.0 + CardinalScrollAxisLocker.fitScaleEpsilon,
            fitScale: 1.0,
          ),
          isTrue,
        );
        expect(
          CardinalScrollAxisLocker.isEligible(
            enabled: true,
            isWhiteboard: false,
            currentScale:
                1.0 + CardinalScrollAxisLocker.fitScaleEpsilon + 0.001,
            fitScale: 1.0,
          ),
          isFalse,
        );
      },
    );

    test('buffers sub-deadzone deltas, flushes without losing distance & constrains fling', () {
      final locker = CardinalScrollAxisLocker();

      // Within 5px deadzone -> buffers without moving.
      expect(
        locker.filterDelta(
          const Offset(3, 1),
          enabled: true,
          isWhiteboard: false,
          currentScale: 0.8,
          fitScale: 0.8,
        ),
        Offset.zero,
      );
      expect(locker.lockedAxis, isNull);

      // Crossing deadzone horizontally -> locks horizontal and flushes full dx.
      final flushed = locker.filterDelta(
        const Offset(4, 2),
        enabled: true,
        isWhiteboard: false,
        currentScale: 0.8,
        fitScale: 0.8,
      );
      expect(locker.lockedAxis, LockedScrollAxis.horizontal);
      expect(flushed, const Offset(7, 0));

      // Subsequent vertical-heavy delta remains projected onto locked horizontal axis.
      expect(
        locker.filterDelta(
          const Offset(2, 40),
          enabled: true,
          isWhiteboard: false,
          currentScale: 0.8,
          fitScale: 0.8,
        ),
        const Offset(2, 0),
      );

      // Fling velocity respects locked axis.
      expect(
        locker.constrainVelocity(
          const Offset(500, 1200),
          enabled: true,
          isWhiteboard: false,
          currentScale: 0.8,
          fitScale: 0.8,
        ),
        const Offset(500, 0),
      );

      // Zooming past fitScale releases lock and passes deltas unchanged.
      expect(
        locker.filterDelta(
          const Offset(12, 15),
          enabled: true,
          isWhiteboard: false,
          currentScale: 1.5,
          fitScale: 0.8,
        ),
        const Offset(12, 15),
      );
      expect(locker.lockedAxis, isNull);

      // Unlocked velocity infers dominant vertical axis when eligible.
      expect(
        locker.constrainVelocity(
          const Offset(200, -900),
          enabled: true,
          isWhiteboard: false,
          currentScale: 0.8,
          fitScale: 0.8,
        ),
        const Offset(0, -900),
      );
    });
  });

  group('StripLayout & StripLayoutCache', () {
    test('computes vertical, horizontal, and empty layouts with centered cross-axis', () {
      expect(
        StripLayout.compute(const [], PageScrollDirection.vertical).slots,
        isEmpty,
      );
      expect(
        StripLayout.compute(const [], PageScrollDirection.vertical).stripSize,
        Size.zero,
      );

      final p0 = _makePage('p0', width: 400, height: 600);
      final p1 = _makePage(
        'p1',
        width: 600,
        height: 800,
        rotationQuarterTurns: 1,
      );
      // p1 rotated 90° -> visualWidth = 800, visualHeight = 600.

      final vertical = StripLayout.compute(
        [p0, p1],
        PageScrollDirection.vertical,
        pageGap: 20,
      );
      expect(vertical.stripSize, const Size(800, 1220));
      expect(vertical.slots[0].rect, const Rect.fromLTWH(200, 0, 400, 600));
      expect(vertical.slots[1].rect, const Rect.fromLTWH(0, 620, 800, 600));

      final horizontal = StripLayout.compute(
        [p0, p1],
        PageScrollDirection.horizontal,
        pageGap: 30,
      );
      expect(horizontal.stripSize, const Size(1230, 600));
      expect(horizontal.slots[0].rect, const Rect.fromLTWH(0, 0, 400, 600));
      expect(horizontal.slots[1].rect, const Rect.fromLTWH(430, 0, 800, 600));
    });

    test('findSlotForStripPos honors exact hits, edgeSlop fallback & whiteboard mode', () {
      final p0 = _makePage('p0', width: 500, height: 700);
      final layout = StripLayout.compute([p0], PageScrollDirection.vertical);

      expect(
        layout
            .findSlotForStripPos(const Offset(250, 350), isWhiteboard: false)
            ?.index,
        0,
      );
      // 10px outside edge hits with default 14px slop, misses with 0 slop.
      expect(
        layout
            .findSlotForStripPos(
              const Offset(-10, 350),
              isWhiteboard: false,
              edgeSlop: 14.0,
            )
            ?.index,
        0,
      );
      expect(
        layout.findSlotForStripPos(
          const Offset(-10, 350),
          isWhiteboard: false,
          edgeSlop: 0.0,
        ),
        isNull,
      );
      // Whiteboard always resolves to slots.first regardless of coordinates.
      expect(
        layout
            .findSlotForStripPos(
              const Offset(-50000, 99999),
              isWhiteboard: true,
            )
            ?.index,
        0,
      );
      expect(
        StripLayout.empty.findSlotForStripPos(Offset.zero, isWhiteboard: true),
        isNull,
      );
    });

    test('StripLayoutCache memoizes unchanged pages and recomputes on direction or rotation change', () {
      final cache = StripLayoutCache(pageGap: 24);
      final p0 = _makePage('p0', width: 500, height: 700);

      expect(cache.update([p0], PageScrollDirection.vertical), isTrue);
      expect(cache.computationCount, 1);
      expect(cache.update([p0], PageScrollDirection.vertical), isFalse);
      expect(cache.computationCount, 1);

      expect(cache.update([p0], PageScrollDirection.horizontal), isTrue);
      expect(cache.computationCount, 2);

      p0.rotationQuarterTurns = 1;
      expect(cache.update([p0], PageScrollDirection.horizontal), isTrue);
      expect(cache.computationCount, 3);
    });
  });

  group('ViewportGeometry', () {
    test('round-trips viewport<->strip and strip<->page across all rotations and projects rects', () {
      const pan = Offset(-120, 85);
      const scale = 1.75;
      const vp = Offset(410, 290);
      final strip = ViewportGeometry.viewportToStrip(
        vp,
        panOffset: pan,
        scale: scale,
      );
      final backVp = ViewportGeometry.stripToViewport(
        strip,
        panOffset: pan,
        scale: scale,
      );
      expect(backVp.dx, closeTo(vp.dx, 1e-6));
      expect(backVp.dy, closeTo(vp.dy, 1e-6));

      final matrix = ViewportGeometry.buildTransformMatrix(
        panOffset: pan,
        scale: scale,
      );
      final transformed = MatrixUtils.transformPoint(matrix, strip);
      expect(transformed.dx, closeTo(vp.dx, 1e-6));
      expect(transformed.dy, closeTo(vp.dy, 1e-6));

      final page = _makePage('rot', width: 600, height: 800);
      for (final turns in const [-1, 0, 1, 2, 3, 4, 5]) {
        page.rotationQuarterTurns = turns;
        final slot = PageSlot(
          index: 0,
          page: page,
          rect: Rect.fromLTWH(50, 100, page.visualWidth, page.visualHeight),
        );
        const pagePt = Vec2(140, 230);
        final asStrip = ViewportGeometry.pageToStrip(pagePt, slot);
        final backPage = ViewportGeometry.stripToPage(asStrip, slot);
        expect(backPage.x, closeTo(pagePt.x, 1e-6));
        expect(backPage.y, closeTo(pagePt.y, 1e-6));
      }

      page.rotationQuarterTurns = 1;
      final slot90 = PageSlot(
        index: 0,
        page: page,
        rect: Rect.fromLTWH(0, 0, page.visualWidth, page.visualHeight),
      );
      final projected = ViewportGeometry.pageRectToViewport(
        const Rect2D(10, 20, 110, 70),
        slot90,
        panOffset: const Offset(100, 50),
        scale: 2.0,
      );
      // 90° CW maps (x, y) -> (h - y, x) with h = 800 -> x in [730..780], y in [10..110].
      expect(projected.left, closeTo(100 + 730 * 2.0, 1e-6));
      expect(projected.right, closeTo(100 + 780 * 2.0, 1e-6));
      expect(projected.top, closeTo(50 + 10 * 2.0, 1e-6));
      expect(projected.bottom, closeTo(50 + 110 * 2.0, 1e-6));
    });

    test('clampPanOffset handles 0x0 viewport/strip, bounded limits & whiteboard bypass', () {
      expect(
        ViewportGeometry.clampPanOffset(
          raw: const Offset(99999, -99999),
          stripSize: const Size(600, 800),
          viewport: Size.zero,
          scale: 1.0,
        ),
        const Offset(99999, -99999),
      );
      expect(
        ViewportGeometry.clampPanOffset(
          raw: const Offset(99999, -99999),
          stripSize: Size.zero,
          viewport: const Size(1000, 800),
          scale: 1.0,
        ),
        const Offset(99999, -99999),
      );
      expect(
        ViewportGeometry.clampPanIfBounded(
          raw: const Offset(99999, -99999),
          isWhiteboard: true,
          stripSize: const Size(600, 800),
          viewport: const Size(1000, 800),
          scale: 1.0,
        ),
        const Offset(99999, -99999),
      );
      final clamped = ViewportGeometry.clampPanOffset(
        raw: const Offset(99999, -99999),
        stripSize: const Size(600, 800),
        viewport: const Size(1000, 800),
        scale: 1.0,
      );
      // padX = 1064, maxX = 1064; padY = 864, minY = 800 - 800 - 864 = -864.
      expect(clamped.dx, closeTo(1064.0, 1e-6));
      expect(clamped.dy, closeTo(-864.0, 1e-6));
    });

    test('computeFitScaleForSlot, fitToContent, wheel delta, zoomAround & pinchZoom edge cases', () {
      // Degenerate viewport or slot returns 1.0.
      expect(
        ViewportGeometry.computeFitScaleForSlot(
          slotRect: const Rect.fromLTWH(0, 0, 595, 842),
          viewportSize: Size.zero,
        ),
        1.0,
      );
      expect(
        ViewportGeometry.computeFitScaleForSlot(
          slotRect: Rect.zero,
          viewportSize: const Size(1280, 800),
        ),
        1.0,
      );

      // Fit to null content centers (0, 0) at 1.0 (or keeps locked scale).
      final emptyFit = ViewportGeometry.computeFitToContentCamera(
        contentBounds: null,
        viewportSize: const Size(1000, 600),
        currentScale: 2.0,
        isZoomLocked: false,
        minAllowedScale: ViewportGeometry.whiteboardMinScale,
        maxAllowedScale: ViewportGeometry.maxScale,
      );
      expect(emptyFit.scale, 1.0);
      expect(emptyFit.panOffset, const Offset(500, 300));

      final lockedFit = ViewportGeometry.computeFitToContentCamera(
        contentBounds: const Rect.fromLTWH(0, 0, 5000, 5000),
        viewportSize: const Size(1000, 600),
        currentScale: 1.25,
        isZoomLocked: true,
        minAllowedScale: ViewportGeometry.whiteboardMinScale,
        maxAllowedScale: ViewportGeometry.maxScale,
      );
      expect(lockedFit.scale, 1.25);

      // Wheel delta swaps axes when horizontal XOR shift.
      expect(
        ViewportGeometry.computeWheelPanDelta(
          scrollDelta: const Offset(10, 40),
          scrollDirection: PageScrollDirection.vertical,
          isShiftPressed: false,
        ),
        const Offset(10, 40),
      );
      expect(
        ViewportGeometry.computeWheelPanDelta(
          scrollDelta: const Offset(10, 40),
          scrollDirection: PageScrollDirection.vertical,
          isShiftPressed: true,
        ),
        const Offset(40, 10),
      );
      expect(
        ViewportGeometry.computeWheelPanDelta(
          scrollDelta: const Offset(10, 40),
          scrollDirection: PageScrollDirection.horizontal,
          isShiftPressed: false,
        ),
        const Offset(40, 10),
      );
      expect(
        ViewportGeometry.computeWheelPanDelta(
          scrollDelta: const Offset(10, 40),
          scrollDirection: PageScrollDirection.horizontal,
          isShiftPressed: true,
        ),
        const Offset(10, 40),
      );

      // zoomAround returns null when already clamped at maxScale.
      expect(
        ViewportGeometry.computeZoomAroundCamera(
          focalViewportPos: const Offset(500, 400),
          factor: 1.5,
          currentScale: ViewportGeometry.maxScale,
          currentPanOffset: Offset.zero,
          minAllowedScale: ViewportGeometry.minScale,
          maxAllowedScale: ViewportGeometry.maxScale,
          isWhiteboard: false,
          stripSize: const Size(600, 800),
          viewportSize: const Size(1000, 800),
        ),
        isNull,
      );

      // pinchZoom freezes focal drift when actively pinching below minScale.
      final frozenMin = ViewportGeometry.computePinchZoomCamera(
        prevCenter: const Offset(500, 400),
        nextCenter: const Offset(560, 440),
        scaleDelta: 0.90,
        currentScale: ViewportGeometry.minScale,
        currentPanOffset: const Offset(100, 100),
        minAllowedScale: ViewportGeometry.minScale,
        maxAllowedScale: ViewportGeometry.maxScale,
        isWhiteboard: false,
        stripSize: const Size(600, 800),
        viewportSize: const Size(1000, 800),
      );
      expect(frozenMin.scale, ViewportGeometry.minScale);
      expect(frozenMin.panOffset, const Offset(100, 100));

      // Pure 2-finger pan at minScale (scaleDelta == 1.0) still pans freely.
      final panAtMin = ViewportGeometry.computePinchZoomCamera(
        prevCenter: const Offset(500, 400),
        nextCenter: const Offset(560, 440),
        scaleDelta: 0.99,
        currentScale: ViewportGeometry.minScale,
        currentPanOffset: const Offset(100, 100),
        minAllowedScale: ViewportGeometry.minScale,
        maxAllowedScale: ViewportGeometry.maxScale,
        isWhiteboard: false,
        stripSize: const Size(600, 800),
        viewportSize: const Size(1000, 800),
      );
      expect(panAtMin.scale, ViewportGeometry.minScale);
      expect(panAtMin.panOffset.dx, closeTo(160.0, 1e-6));
      expect(panAtMin.panOffset.dy, closeTo(140.0, 1e-6));
    });
  });

  group('ViewportVisibility & ViewportCullingTracker', () {
    test('handles 0x0 viewport, slot culling with pinned active/gesture pages, active index & offscreen edges', () {
      expect(
        ViewportVisibility.visibleStripRect(
          viewportSize: Size.zero,
          panOffset: Offset.zero,
          scale: 1.0,
        ),
        const Rect.fromLTWH(-1000, -1000, 3000, 3000),
      );

      final pages = [
        for (var i = 0; i < 6; i++)
          _makePage('page_$i', width: 600, height: 800),
      ];
      final layout = StripLayout.compute(pages, PageScrollDirection.vertical);
      const viewport = Size(1000, 800);

      // Viewing page 0 near top -> pages 3..5 culled, unless pinned by activeIndex or activeGesturePageId.
      final culled = ViewportVisibility.visibleSlots(
        layout: layout,
        viewportSize: viewport,
        panOffset: const Offset(200, 0),
        scale: 1.0,
        activeIndex: 4,
        activeGesturePageId: 'page_5',
      );
      final ids = culled.map((s) => s.page.id).toSet();
      expect(ids.contains('page_0'), isTrue);
      expect(ids.contains('page_4'), isTrue);
      expect(ids.contains('page_5'), isTrue);
      expect(ids.contains('page_3'), isFalse);

      // Active page index tracks largest visible intersection area.
      expect(
        ViewportVisibility.computeActivePageIndex(
          layout: layout,
          viewportSize: viewport,
          panOffset: const Offset(200, -1650),
          scale: 1.0,
        ),
        2,
      );
      expect(
        ViewportVisibility.computeActivePageIndex(
          layout: layout,
          viewportSize: Size.zero,
          panOffset: Offset.zero,
          scale: 1.0,
          fallbackIndex: 3,
        ),
        3,
      );

      // Offscreen direction detection on all 4 edges + whiteboard suppression.
      expect(
        ViewportVisibility.computeOffscreenDirection(
          layout: layout,
          viewportSize: viewport,
          panOffset: const Offset(200, -850),
          scale: 1.0,
          isWhiteboard: false,
          pageIndex: 0,
        ),
        OffscreenDirection.up,
      );
      expect(
        ViewportVisibility.computeOffscreenDirection(
          layout: layout,
          viewportSize: viewport,
          panOffset: const Offset(200, 850),
          scale: 1.0,
          isWhiteboard: false,
          pageIndex: 0,
        ),
        OffscreenDirection.down,
      );
      expect(
        ViewportVisibility.computeOffscreenDirection(
          layout: layout,
          viewportSize: viewport,
          panOffset: const Offset(-650, 0),
          scale: 1.0,
          isWhiteboard: false,
          pageIndex: 0,
        ),
        OffscreenDirection.left,
      );
      expect(
        ViewportVisibility.computeOffscreenDirection(
          layout: layout,
          viewportSize: viewport,
          panOffset: const Offset(1050, 0),
          scale: 1.0,
          isWhiteboard: false,
          pageIndex: 0,
        ),
        OffscreenDirection.right,
      );
      expect(
        ViewportVisibility.computeOffscreenDirection(
          layout: layout,
          viewportSize: viewport,
          panOffset: const Offset(1050, 0),
          scale: 1.0,
          isWhiteboard: true,
          pageIndex: 0,
        ),
        isNull,
      );
    });

    test(
      'ViewportCullingTracker only triggers on bucket/scale crossing or force',
      () {
        final tracker = ViewportCullingTracker();
        // Initial bucket is (0, 0, 10) for scale=2.0 -> scale=1.0 crosses scale bucket (5 != 10).
        expect(
          tracker.markIfCrossed(panOffset: Offset.zero, scale: 1.0),
          isTrue,
        );
        // Small pan inside the same 160pt bucket -> false.
        expect(
          tracker.markIfCrossed(panOffset: const Offset(-10, -10), scale: 1.0),
          isFalse,
        );
        // Crossing 160pt bucket -> true.
        expect(
          tracker.markIfCrossed(panOffset: const Offset(-200, -10), scale: 1.0),
          isTrue,
        );
        // Force always returns true even with identical coords.
        expect(
          tracker.markIfCrossed(
            panOffset: const Offset(-200, -10),
            scale: 1.0,
            force: true,
          ),
          isTrue,
        );
      },
    );
  });

  group('ViewportMotionDriver & ViewportStatusNotifiers', () {
    test('drives deterministic fling & recenter steps and halts at bounds', () {
      var pan = Offset.zero;
      var scale = 1.0;
      var stateChanges = 0;
      var recenterDoneCount = 0;

      final driver = ViewportMotionDriver(
        isDisposed: () => false,
        readPanOffset: () => pan,
        readScale: () => scale,
        clampPan: (raw) =>
            Offset(raw.dx.clamp(-100.0, 100.0), raw.dy.clamp(-100.0, 100.0)),
        onMotionStateChanged: () => stateChanges++,
        onFlingFrame: (next) => pan = next,
        onRecenterFrame: (nextOffset, nextScale, {required scaleChanged}) {
          pan = nextOffset;
          scale = nextScale;
        },
        onRecenterCompleted: () => recenterDoneCount++,
      );
      addTearDown(driver.dispose);

      // Sub-threshold or non-finite velocities are rejected.
      expect(driver.startFling(const Offset(50, 0)), isFalse);
      expect(driver.startFling(const Offset(double.nan, 500)), isFalse);

      // Valid fling moves and stops automatically when pinned at clamp bound.
      expect(driver.startFling(const Offset(0, -2500)), isTrue);
      expect(driver.isFlinging, isTrue);
      expect(stateChanges, greaterThan(0));
      driver.stepFlingAt(0.2);
      expect(pan.dy, closeTo(-100.0, 1e-6));
      // Next step at bound sees clamped == prevOffset -> stops fling.
      expect(driver.stepFlingAt(0.3), isFalse);
      expect(driver.isFlinging, isFalse);

      // Recenter animation interpolates both pan and scale and finishes cleanly.
      driver.startRecenter(
        startOffset: pan,
        targetOffset: const Offset(20, 40),
        startScale: 1.0,
        targetScale: 2.0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.linear,
      );
      expect(driver.isAnimatingToPage, isTrue);
      expect(driver.stepRecenterAt(const Duration(milliseconds: 100)), isTrue);
      expect(pan.dx, closeTo(10.0, 1e-6));
      expect(pan.dy, closeTo(-30.0, 1e-6));
      expect(scale, closeTo(1.5, 1e-6));

      expect(driver.stepRecenterAt(const Duration(milliseconds: 200)), isFalse);
      expect(driver.isAnimatingToPage, isFalse);
      expect(pan, const Offset(20, 40));
      expect(scale, closeTo(2.0, 1e-6));
      expect(recenterDoneCount, 1);
    });

    test('ViewportStatusNotifiers coalesces interaction transitions and guards post-dispose updates', () {
      final zoom = ValueNotifier<double>(1.0);
      addTearDown(zoom.dispose);
      var interactingEvents = 0;

      final status = ViewportStatusNotifiers(zoomNotifier: zoom);
      status.interactingListenable.addListener(() => interactingEvents++);

      status.beginInteraction(isMotionActive: false);
      status.beginInteraction(isMotionActive: false);
      expect(status.interactingListenable.value, isTrue);
      expect(interactingEvents, 1);

      // Still interacting while 1 gesture remains.
      status.endInteraction(isMotionActive: false);
      expect(status.interactingListenable.value, isTrue);
      expect(interactingEvents, 1);

      // Ending last gesture while fling is still active stays true.
      status.endInteraction(isMotionActive: true);
      expect(status.interactingListenable.value, isTrue);
      expect(interactingEvents, 1);

      // Once motion ends, transitions back to false.
      status.syncInteracting(isMotionActive: false);
      expect(status.interactingListenable.value, isFalse);
      expect(interactingEvents, 2);

      // syncZoom filters tiny noise below 1e-5.
      status.syncZoom(1.000001);
      expect(zoom.value, 1.0);
      status.syncZoom(1.25);
      expect(zoom.value, 1.25);

      status.markDisposing();
      status.bumpCullingRevision();
      status.clearOffscreenDirection();
      status.disposeNotifiers();
    });
  });
}
