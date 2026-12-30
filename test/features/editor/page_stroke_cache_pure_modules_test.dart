// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/rendering/page_stroke_cache.dart';
import 'package:ink_notes/features/editor/rendering/stroke_cache/stroke_bake_scheduler.dart';
import 'package:ink_notes/features/editor/rendering/stroke_cache/stroke_cache_models.dart';
import 'package:ink_notes/features/editor/rendering/stroke_cache/stroke_cache_policy.dart';

Stroke _makeStroke({
  required String id,
  required int zIndex,
  bool isHighlighter = false,
  double offsetY = 40.0,
}) {
  return Stroke(
    id: id,
    zIndex: zIndex,
    style: isHighlighter
        ? const StrokeStyle(
            toolType: InkToolType.highlighter,
            colorArgb: 0x66FFEB3B,
            baseWidth: 14.0,
            opacity: 0.4,
          )
        : const StrokeStyle(
            toolType: InkToolType.fountainPen,
            colorArgb: 0xFF111111,
            baseWidth: 2.2,
          ),
    points: <StrokePoint>[
      StrokePoint(x: 20.0, y: offsetY, pressure: 0.6, timestampMicros: 1000),
      StrokePoint(
        x: 120.0,
        y: offsetY + 12.0,
        pressure: 0.65,
        timestampMicros: 5000,
      ),
      StrokePoint(
        x: 220.0,
        y: offsetY + 4.0,
        pressure: 0.55,
        timestampMicros: 9000,
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const a4Size = ui.Size(595.0, 842.0);
  const a4Bounds = ui.Rect.fromLTWH(0.0, 0.0, 595.0, 842.0);
  const policy = StrokeCachePolicy(
    maxTextureDimensionPx: PageStrokeCache.defaultMaxTextureDimensionPx,
    maxEffectiveScale: PageStrokeCache.defaultMaxEffectiveScale,
    zoomRebuildRatio: PageStrokeCache.defaultZoomRebuildRatio,
    maxWarmStrokes: PageStrokeCache.defaultMaxWarmStrokes,
  );

  group('StrokeCachePolicy — target sizing, scale caps & LOD thresholds', () {
    test('clamps DPR and zoom bounds and preserves aspect ratio under cap', () {
      final minClamped = policy.computeTargetPixelSize(
        logicalSize: a4Size,
        zoomScale: 0.1,
        devicePixelRatio: 0.5,
      );
      // Clamped DPR = 1.0, clamped zoom = 0.5 -> 595*0.5=298, 842*0.5=421.
      expect(minClamped.widthPx, 298);
      expect(minClamped.heightPx, 421);

      final maxCapped = policy.computeTargetPixelSize(
        logicalSize: a4Size,
        zoomScale: 6.0,
        devicePixelRatio: 6.0,
      );
      expect(maxCapped.heightPx, 2048);
      expect(maxCapped.widthPx, lessThanOrEqualTo(2048));
      expect(
        maxCapped.widthPx / maxCapped.heightPx,
        closeTo(a4Size.width / a4Size.height, 0.01),
      );

      // Landscape page caps width at 2048 and scales height proportionally.
      const landscape = ui.Size(1200.0, 600.0);
      final landscapeCapped = policy.computeTargetPixelSize(
        logicalSize: landscape,
        zoomScale: 3.0,
        devicePixelRatio: 2.0,
      );
      expect(landscapeCapped.widthPx, 2048);
      expect(landscapeCapped.heightPx, 1024);

      // Degenerate tiny size clamps safely to >= 1px.
      final tiny = policy.computeTargetPixelSize(
        logicalSize: ui.Size.zero,
        zoomScale: 1.0,
        devicePixelRatio: 1.0,
      );
      expect(tiny.widthPx, 1);
      expect(tiny.heightPx, 1);
    });

    test('computeEffectiveRasterScale obeys maxTextureDimensionPx ceiling', () {
      final normal = policy.computeEffectiveRasterScale(
        logicalSize: a4Size,
        zoomScale: 1.5,
        devicePixelRatio: 1.0,
      );
      expect(normal, closeTo(1.5, 1e-9));

      final capped = policy.computeEffectiveRasterScale(
        logicalSize: a4Size,
        zoomScale: 5.0,
        devicePixelRatio: 3.0,
      );
      expect(capped, closeTo(2048.0 / 842.0, 1e-9));
    });

    test(
      'needsZoomRebuild checks pixel equality, in-flight target, and ratio',
      () {
        // Exact pixel match never triggers rebuild even if scale differs.
        expect(
          policy.needsZoomRebuild(
            targetWidthPx: 1447,
            targetHeightPx: 2048,
            targetScale: 2.43,
            cachedPixelWidth: 1447,
            cachedPixelHeight: 2048,
            cachedScale: 1.0,
            isBaking: false,
            bakingPixelWidth: 0,
            bakingPixelHeight: 0,
          ),
          isFalse,
        );

        // Already baking the same target pixel dimensions -> false.
        expect(
          policy.needsZoomRebuild(
            targetWidthPx: 893,
            targetHeightPx: 1263,
            targetScale: 1.5,
            cachedPixelWidth: 595,
            cachedPixelHeight: 842,
            cachedScale: 1.0,
            isBaking: true,
            bakingPixelWidth: 893,
            bakingPixelHeight: 1263,
          ),
          isFalse,
        );

        // Delta 15% (< 20%) -> false; delta 25% (>= 20%) -> true.
        expect(
          policy.needsZoomRebuild(
            targetWidthPx: 684,
            targetHeightPx: 968,
            targetScale: 1.15,
            cachedPixelWidth: 595,
            cachedPixelHeight: 842,
            cachedScale: 1.0,
            isBaking: false,
            bakingPixelWidth: 0,
            bakingPixelHeight: 0,
          ),
          isFalse,
        );
        expect(
          policy.needsZoomRebuild(
            targetWidthPx: 744,
            targetHeightPx: 1053,
            targetScale: 1.25,
            cachedPixelWidth: 595,
            cachedPixelHeight: 842,
            cachedScale: 1.0,
            isBaking: false,
            bakingPixelWidth: 0,
            bakingPixelHeight: 0,
          ),
          isTrue,
        );
      },
    );

    test(
      'warm-tail flush and path-cache prune thresholds match invariants',
      () {
        expect(policy.shouldFlushWarmTailImmediately(23), isFalse);
        expect(policy.shouldFlushWarmTailImmediately(24), isTrue);
        expect(
          StrokeCachePolicy.shouldPrunePathCache(
            pathCacheLength: 132,
            strokeCount: 100,
          ),
          isFalse,
        );
        expect(
          StrokeCachePolicy.shouldPrunePathCache(
            pathCacheLength: 133,
            strokeCount: 100,
          ),
          isTrue,
        );
      },
    );
  });

  group('StrokeCachePolicy — prefix, sub-layer & hidden-set helpers', () {
    test('hasMatchingBakedPrefix enforces exact stroke object identity', () {
      final s0 = _makeStroke(id: 's0', zIndex: 0);
      final s1 = _makeStroke(id: 's1', zIndex: 1);
      final s2 = _makeStroke(id: 's2', zIndex: 2);
      final s1Clone = _makeStroke(id: 's1', zIndex: 1);

      expect(
        StrokeCachePolicy.hasMatchingBakedPrefix(
          documentStrokes: <Stroke>[s0, s1, s2],
          bakedStrokeRefs: <Stroke>[s0, s1],
          bakedStrokeCount: 2,
        ),
        isTrue,
      );
      expect(
        StrokeCachePolicy.hasMatchingBakedPrefix(
          documentStrokes: <Stroke>[s0, s1Clone, s2],
          bakedStrokeRefs: <Stroke>[s0, s1],
          bakedStrokeCount: 2,
        ),
        isFalse,
      );
      expect(
        StrokeCachePolicy.hasMatchingBakedPrefix(
          documentStrokes: <Stroke>[s0],
          bakedStrokeRefs: <Stroke>[s0, s1],
          bakedStrokeCount: 2,
        ),
        isFalse,
      );
    });

    test(
      'detectVisibleSubLayers & partitionTailStrokes filter hidden strokes',
      () {
        final pen0 = _makeStroke(id: 'p0', zIndex: 0);
        final hl1 = _makeStroke(id: 'h1', zIndex: 1, isHighlighter: true);
        final pen2 = _makeStroke(id: 'p2', zIndex: 2);
        final hl3 = _makeStroke(id: 'h3', zIndex: 3, isHighlighter: true);
        final all = <Stroke>[pen0, hl1, pen2, hl3];

        final visibleAll = StrokeCachePolicy.detectVisibleSubLayers(
          all,
          hiddenStrokeIds: const <String>{},
        );
        expect(visibleAll.hasHighlighters, isTrue);
        expect(visibleAll.hasPens, isTrue);

        final visibleNoHl = StrokeCachePolicy.detectVisibleSubLayers(
          all,
          hiddenStrokeIds: const <String>{'h1', 'h3'},
        );
        expect(visibleNoHl.hasHighlighters, isFalse);
        expect(visibleNoHl.hasPens, isTrue);

        final tail = StrokeCachePolicy.partitionTailStrokes(
          all,
          startIndex: 1,
          hiddenStrokeIds: const <String>{'p2'},
        );
        expect(tail.highlighters, <Stroke>[hl1, hl3]);
        expect(tail.pens, isEmpty);
        expect(() => tail.highlighters.add(hl1), throwsUnsupportedError);
      },
    );

    test(
      'sameStrokeIdSet & matchesDescriptor validate exact identity and sets',
      () {
        expect(
          StrokeCachePolicy.sameStrokeIdSet(
            const <String>{'a', 'b'},
            const <String>{'b', 'a'},
          ),
          isTrue,
        );
        expect(
          StrokeCachePolicy.sameStrokeIdSet(
            const <String>{'a', 'b'},
            const <String>{'a', 'c'},
          ),
          isFalse,
        );

        final docA = PageInkDocument(pageWidth: 595, pageHeight: 842);
        final docB = PageInkDocument(pageWidth: 595, pageHeight: 842);
        final desc = StrokeRenderDescriptor(
          document: docA,
          revision: docA.revision,
          hiddenStrokeIds: StrokeCachePolicy.freezeStrokeIdSet({'x'}),
          isDarkBackground: true,
          logicalBounds: a4Bounds,
        );

        expect(
          StrokeCachePolicy.matchesDescriptor(
            desc,
            document: docA,
            revision: docA.revision,
            logicalBounds: a4Bounds,
            hiddenStrokeIds: const <String>{'x'},
            isDarkBackground: true,
          ),
          isTrue,
        );
        expect(
          StrokeCachePolicy.matchesDescriptor(
            desc,
            document: docB,
            revision: docB.revision,
            logicalBounds: a4Bounds,
            hiddenStrokeIds: const <String>{'x'},
            isDarkBackground: true,
          ),
          isFalse,
        );
      },
    );
  });

  group('StrokeBakeScheduler — serialization, generation guard & timers', () {
    StrokeBakeRequest makeRequest({
      required PageInkDocument doc,
      required int generation,
      int pixelWidth = 595,
    }) => StrokeBakeRequest(
      kind: StrokeBakeKind.full,
      generation: generation,
      document: doc,
      logicalBounds: a4Bounds,
      pixelWidth: pixelWidth,
      pixelHeight: 842,
      rasterScale: 1.0,
      hiddenStrokeIds: const <String>{},
      isDarkBackground: false,
    );

    test(
      'serializes bakes, coalesces pending requests, and drops stale epochs',
      () async {
        final scheduler = StrokeBakeScheduler();
        final doc = PageInkDocument(pageWidth: 595, pageHeight: 842);
        final startedWidths = <int>[];
        final activeCompleters = <Completer<CachedRasterImages?>>[];
        final startedTokens = <int>[];

        Future<CachedRasterImages?> fakeRunner(StrokeBakeRequest req) {
          startedWidths.add(req.pixelWidth);
          final token = scheduler.acquireBakeSlot();
          startedTokens.add(token);
          scheduler.beginBake(req, revision: doc.revision);
          final completer = Completer<CachedRasterImages?>();
          activeCompleters.add(completer);
          return scheduler.trackActiveBake(completer.future, token: token);
        }

        final gen1 = scheduler.bumpGeneration();
        scheduler.enqueueOrStart(
          request: makeRequest(doc: doc, generation: gen1, pixelWidth: 600),
          isDisposed: false,
          runRequest: fakeRunner,
        );
        expect(scheduler.isBaking, isTrue);
        expect(startedWidths, <int>[600]);

        // Enqueue two follow-ups while baking -> latest coalesces.
        scheduler.enqueueOrStart(
          request: makeRequest(doc: doc, generation: gen1, pixelWidth: 900),
          isDisposed: false,
          runRequest: fakeRunner,
        );
        scheduler.enqueueOrStart(
          request: makeRequest(doc: doc, generation: gen1, pixelWidth: 1200),
          isDisposed: false,
          runRequest: fakeRunner,
        );
        expect(startedWidths, <int>[600]);
        expect(scheduler.hasPendingBakeRequest, isTrue);

        // Finishing slot 1 starts only the coalesced 1200px request.
        activeCompleters.first.complete(null);
        scheduler.finishBakeSlot(
          token: startedTokens.first,
          isDisposed: false,
          runRequest: fakeRunner,
        );
        expect(startedWidths, <int>[600, 1200]);

        // Queue another gen1 request, then invalidate (bumps generation) -> dropped!
        scheduler.enqueueOrStart(
          request: makeRequest(doc: doc, generation: gen1, pixelWidth: 1400),
          isDisposed: false,
          runRequest: fakeRunner,
        );
        scheduler.invalidate();
        expect(scheduler.isCurrentGeneration(gen1), isFalse);
        expect(scheduler.hasPendingBakeRequest, isFalse);
        activeCompleters.last.complete(null);
        scheduler.finishBakeSlot(
          token: startedTokens.last,
          isDisposed: false,
          runRequest: fakeRunner,
        );
        expect(startedWidths, <int>[600, 1200]);
      },
    );

    test(
      'deduplicates pending mutation metadata and cancels timers on invalidate',
      () {
        final scheduler = StrokeBakeScheduler();
        final doc = PageInkDocument(pageWidth: 595, pageHeight: 842);
        var fired = false;

        scheduler.scheduleMutationTimer(
          delay: const Duration(seconds: 5),
          document: doc,
          logicalBounds: a4Bounds,
          hiddenStrokeIds: const <String>{'h1'},
          isDarkBackground: false,
          onFire: () => fired = true,
        );

        expect(scheduler.hasAnyTimer, isTrue);
        expect(
          scheduler.matchesPendingMutation(
            document: doc,
            logicalBounds: a4Bounds,
            hiddenStrokeIds: const <String>{'h1'},
            isDarkBackground: false,
          ),
          isTrue,
        );

        scheduler.invalidate();
        expect(scheduler.hasActiveWork, isFalse);
        expect(
          scheduler.matchesPendingMutation(
            document: doc,
            logicalBounds: a4Bounds,
            hiddenStrokeIds: const <String>{'h1'},
            isDarkBackground: false,
          ),
          isFalse,
        );
        expect(fired, isFalse);
      },
    );
  });

  group('PageStrokeCache — lifecycle, warm-tail undo & sub-layer preservation', () {
    test('undoing warm tail back to baked prefix reuses cached images with 0 rebakes', () async {
      final cache = PageStrokeCache(enableIncrementalAppend: true);
      addTearDown(cache.dispose);

      final doc = PageInkDocument(pageWidth: 595, pageHeight: 842);
      final basePen = _makeStroke(id: 'p_base', zIndex: 0);
      final baseHl = _makeStroke(
        id: 'h_base',
        zIndex: 1,
        isHighlighter: true,
        offsetY: 90.0,
      );
      doc.addStroke(basePen);
      doc.addStroke(baseHl);

      final initial = await cache.bakeNow(
        document: doc,
        logicalBounds: a4Bounds,
        zoomScale: 1.0,
      );
      expect(initial, isNotNull);
      final initialPens = initial!.pensImage;
      final initialHl = initial.highlightersImage;

      // Append a warm pen stroke, observe warm tail, then remove it (undo).
      final warmPen = _makeStroke(id: 'p_warm', zIndex: 2, offsetY: 140.0);
      doc.addStroke(warmPen);
      final withWarm = cache.obtainOrSchedule(
        document: doc,
        logicalBounds: a4Bounds,
        zoomScale: 1.0,
      );
      expect(withWarm, isNotNull);
      expect(withWarm!.warmPens, <Stroke>[warmPen]);

      doc.removeStrokes(const <String>['p_warm']);
      final afterUndo = cache.obtainOrSchedule(
        document: doc,
        logicalBounds: a4Bounds,
        zoomScale: 1.0,
      );
      expect(afterUndo, isNotNull);
      expect(afterUndo!.hasWarmStrokes, isFalse);
      expect(identical(afterUndo.pensImage, initialPens), isTrue);
      expect(identical(afterUndo.highlightersImage, initialHl), isTrue);
      expect(cache.rebuildCount, 1);
    });

    test(
      'pen-only incremental merge preserves untouched highlighter image handle',
      () async {
        final cache = PageStrokeCache(enableIncrementalAppend: true);
        addTearDown(cache.dispose);

        final doc = PageInkDocument(pageWidth: 595, pageHeight: 842);
        doc.addStroke(_makeStroke(id: 'p0', zIndex: 0));
        doc.addStroke(
          _makeStroke(id: 'h0', zIndex: 1, isHighlighter: true, offsetY: 80.0),
        );

        final baked = await cache.bakeNow(
          document: doc,
          logicalBounds: a4Bounds,
          zoomScale: 1.0,
        );
        expect(baked, isNotNull);
        final origHl = baked!.highlightersImage;
        final origPens = baked.pensImage;

        doc.addStroke(_makeStroke(id: 'p1', zIndex: 2, offsetY: 160.0));
        final merged = await cache.flushIncrementalMergeNow(document: doc);
        expect(merged, isNotNull);
        expect(cache.incrementalMergeCount, 1);
        expect(cache.fullBakeCount, 1);
        expect(identical(merged!.highlightersImage, origHl), isTrue);
        expect(identical(merged.pensImage, origPens), isFalse);
      },
    );

    test(
      'empty document invalidates snapshot and post-dispose calls return null',
      () async {
        final cache = PageStrokeCache();
        final doc = PageInkDocument(pageWidth: 595, pageHeight: 842);
        doc.addStroke(_makeStroke(id: 'p0', zIndex: 0));

        await cache.bakeNow(
          document: doc,
          logicalBounds: a4Bounds,
          zoomScale: 1.0,
        );
        expect(cache.hasCachedImages, isTrue);

        doc.removeStrokes(const <String>['p0']);
        expect(
          cache.obtainOrSchedule(
            document: doc,
            logicalBounds: a4Bounds,
            zoomScale: 1.0,
          ),
          isNull,
        );
        expect(cache.hasCachedImages, isFalse);

        cache.dispose();
        expect(cache.isDisposed, isTrue);
        expect(cache.currentSnapshot, isNull);
        expect(
          cache.obtainOrSchedule(
            document: doc,
            logicalBounds: a4Bounds,
            zoomScale: 1.0,
          ),
          isNull,
        );
        expect(
          await cache.bakeNow(
            document: doc,
            logicalBounds: a4Bounds,
            zoomScale: 1.0,
          ),
          isNull,
        );
        expect(await cache.flushIncrementalMergeNow(document: doc), isNull);
      },
    );
  });
}
