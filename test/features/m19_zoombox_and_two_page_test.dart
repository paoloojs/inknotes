import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/two_page_spread_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/zoombox_panel.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/editor/state/page_layout_mode.dart';
import 'package:ink_notes/features/editor/state/zoombox_controller.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(
  Widget child, {
  required AppDirectories dirs,
}) {
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(dirs),
      autoBackupTriggerProvider.overrideWith((ref) async => null),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
    ],
    child: InkNotesApp(
      localeOverride: const Locale('en'),
      home: child,
    ),
  );
}

Future<void> _deleteTempDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Group 1: ZoomboxController Geometry & Navigation', () {
    test(
      '1. panelToPage and pageToPanel round-trip within < 1e-6 across arbitrary panel aspect ratios and positions',
      () {
        final controller = ZoomboxController(
          pageSize: const Size(595.0, 842.0),
          magnification: 2.5,
          autoAdvanceZoneFraction: 0.22,
          initialTargetRect: const Rect.fromLTWH(40.0, 120.0, 240.0, 96.0),
        );
        addTearDown(controller.dispose);

        const panelSizes = <Size>[
          Size(900.0, 240.0), // Wide panel (letterboxed horizontally)
          Size(300.0, 260.0), // Narrow panel (letterboxed vertically)
          Size(600.0, 240.0), // Exact 2.5:1 aspect match
          Size(400.0, 400.0), // Square panel
        ];

        final targetPositions = <Rect>[
          const Rect.fromLTWH(40.0, 120.0, 240.0, 96.0),
          const Rect.fromLTWH(280.0, 460.0, 180.0, 110.0),
        ];

        for (final rect in targetPositions) {
          controller.setTargetRect(rect);
          final target = controller.targetRect;

          for (final panelSize in panelSizes) {
            final contentRect = controller.computePanelContentRect(panelSize);
            expect(contentRect.width, greaterThan(0.0));
            expect(contentRect.height, greaterThan(0.0));
            expect(contentRect.left, greaterThanOrEqualTo(-1e-6));
            expect(contentRect.top, greaterThanOrEqualTo(-1e-6));
            expect(
              contentRect.right,
              lessThanOrEqualTo(panelSize.width + 1e-6),
            );
            expect(
              contentRect.bottom,
              lessThanOrEqualTo(panelSize.height + 1e-6),
            );

            // Corner correspondence.
            final mappedTopLeft =
                controller.pageToPanel(target.topLeft, panelSize);
            final mappedBottomRight =
                controller.pageToPanel(target.bottomRight, panelSize);
            expect(mappedTopLeft.dx, closeTo(contentRect.left, 1e-6));
            expect(mappedTopLeft.dy, closeTo(contentRect.top, 1e-6));
            expect(mappedBottomRight.dx, closeTo(contentRect.right, 1e-6));
            expect(mappedBottomRight.dy, closeTo(contentRect.bottom, 1e-6));

            // Page -> Panel -> Page round-trip.
            final pageSamples = <Offset>[
              target.topLeft,
              target.center,
              target.bottomRight,
              Offset(target.left + 37.5, target.top + 61.25),
              Offset(target.right - 12.75, target.top + 19.5),
            ];
            for (final pagePt in pageSamples) {
              final panelPt = controller.pageToPanel(pagePt, panelSize);
              final backToPage = controller.panelToPage(panelPt, panelSize);
              expect(backToPage.dx, closeTo(pagePt.dx, 1e-6));
              expect(backToPage.dy, closeTo(pagePt.dy, 1e-6));
            }

            // Panel -> Page -> Panel round-trip.
            final panelSamples = <Offset>[
              contentRect.topLeft,
              contentRect.center,
              contentRect.bottomRight,
              Offset(
                contentRect.left + contentRect.width * 0.33,
                contentRect.top + contentRect.height * 0.71,
              ),
            ];
            for (final panelPt in panelSamples) {
              final pagePt = controller.panelToPage(panelPt, panelSize);
              final backToPanel = controller.pageToPanel(pagePt, panelSize);
              expect(backToPanel.dx, closeTo(panelPt.dx, 1e-6));
              expect(backToPanel.dy, closeTo(panelPt.dy, 1e-6));
            }
          }
        }

        // Verify auto-advance zone hit-test on aspect-matched panel.
        controller.setTargetRect(const Rect.fromLTWH(40.0, 120.0, 240.0, 96.0));
        const matchedPanel = Size(600.0, 240.0);
        expect(
          controller.isPointInAutoAdvanceZone(
            const Offset(60.0, 120.0),
            matchedPanel,
          ),
          isFalse,
        );
        expect(
          controller.isPointInAutoAdvanceZone(
            const Offset(560.0, 120.0),
            matchedPanel,
          ),
          isTrue,
        );
      },
    );

    test(
      '2. clamps targetRect, moveTargetBy, resizeTargetBy, and setPageSize strictly inside page bounds',
      () {
        const pageSize = Size(595.0, 842.0);
        final controller = ZoomboxController(
          pageSize: pageSize,
          initialTargetRect: const Rect.fromLTWH(50.0, 80.0, 200.0, 100.0),
        );
        addTearDown(controller.dispose);

        // Negative origin clamps to (0, 0).
        controller.setTargetRect(
          const Rect.fromLTWH(-120.0, -80.0, 200.0, 100.0),
        );
        expect(controller.targetRect.left, greaterThanOrEqualTo(0.0));
        expect(controller.targetRect.top, greaterThanOrEqualTo(0.0));
        expect(controller.targetRect.right, lessThanOrEqualTo(pageSize.width));
        expect(
          controller.targetRect.bottom,
          lessThanOrEqualTo(pageSize.height),
        );

        // Past bottom-right clamps inside page bounds.
        controller.setTargetRect(
          const Rect.fromLTWH(520.0, 790.0, 200.0, 120.0),
        );
        expect(controller.targetRect.left, greaterThanOrEqualTo(0.0));
        expect(controller.targetRect.top, greaterThanOrEqualTo(0.0));
        expect(controller.targetRect.right, lessThanOrEqualTo(pageSize.width));
        expect(
          controller.targetRect.bottom,
          lessThanOrEqualTo(pageSize.height),
        );

        // Oversized rect clamps to page size.
        controller.setTargetRect(
          const Rect.fromLTWH(0.0, 0.0, 900.0, 1200.0),
        );
        expect(controller.targetRect.width, lessThanOrEqualTo(pageSize.width));
        expect(
          controller.targetRect.height,
          lessThanOrEqualTo(pageSize.height),
        );

        // Reset to standard box and verify moveTargetBy clamps both extremes.
        controller.setTargetRect(
          const Rect.fromLTWH(100.0, 120.0, 180.0, 90.0),
        );
        controller.moveTargetBy(const Offset(-2000.0, -2000.0));
        expect(controller.targetRect.left, closeTo(0.0, 1e-6));
        expect(controller.targetRect.top, closeTo(0.0, 1e-6));
        expect(controller.targetRect.width, closeTo(180.0, 1e-6));
        expect(controller.targetRect.height, closeTo(90.0, 1e-6));

        controller.moveTargetBy(const Offset(5000.0, 5000.0));
        expect(controller.targetRect.right, closeTo(pageSize.width, 1e-6));
        expect(controller.targetRect.bottom, closeTo(pageSize.height, 1e-6));
        expect(controller.targetRect.width, closeTo(180.0, 1e-6));
        expect(controller.targetRect.height, closeTo(90.0, 1e-6));

        // Verify resizeTargetBy clamps max size to page bounds and min size > 0.
        controller.setTargetRect(
          const Rect.fromLTWH(200.0, 300.0, 180.0, 90.0),
        );
        controller.resizeTargetBy(const Offset(1000.0, 1000.0));
        expect(controller.targetRect.left, greaterThanOrEqualTo(0.0));
        expect(controller.targetRect.top, greaterThanOrEqualTo(0.0));
        expect(controller.targetRect.right, lessThanOrEqualTo(pageSize.width));
        expect(
          controller.targetRect.bottom,
          lessThanOrEqualTo(pageSize.height),
        );

        controller.resizeTargetBy(const Offset(-1000.0, -1000.0));
        expect(controller.targetRect.width, greaterThan(0.0));
        expect(controller.targetRect.height, greaterThan(0.0));
        expect(controller.targetRect.left, greaterThanOrEqualTo(0.0));
        expect(controller.targetRect.top, greaterThanOrEqualTo(0.0));

        // Shrinking page size clamps existing targetRect into the new page.
        controller.setTargetRect(
          const Rect.fromLTWH(400.0, 700.0, 160.0, 100.0),
        );
        controller.setPageSize(const Size(300.0, 400.0));
        expect(controller.targetRect.right, lessThanOrEqualTo(300.0));
        expect(controller.targetRect.bottom, lessThanOrEqualTo(400.0));
        expect(controller.targetRect.left, greaterThanOrEqualTo(0.0));
        expect(controller.targetRect.top, greaterThanOrEqualTo(0.0));
      },
    );

    test(
      '3. advanceRight keeps ~25% context overlap, clamps at right edge, and advanceLeft steps back cleanly',
      () {
        const pageSize = Size(595.0, 842.0);
        final controller = ZoomboxController(
          pageSize: pageSize,
          horizontalOverlapFraction: 0.25,
          initialTargetRect: const Rect.fromLTWH(20.0, 100.0, 200.0, 80.0),
        );
        addTearDown(controller.dispose);

        // First advance: step = width * (1 - 0.25) = 150.0 -> left = 170.0 (50.0 overlap).
        final moved1 = controller.advanceRight();
        expect(moved1, isTrue);
        expect(controller.targetRect.left, closeTo(170.0, 1e-3));
        expect(controller.targetRect.top, closeTo(100.0, 1e-6));
        expect(controller.targetRect.width, closeTo(200.0, 1e-6));

        // Continue advancing right until clamped at right edge (left = 395.0).
        var guard = 0;
        while (controller.advanceRight() && guard < 10) {
          guard++;
        }
        expect(controller.targetRect.right, closeTo(pageSize.width, 1e-3));
        expect(controller.targetRect.left, closeTo(395.0, 1e-3));

        // Already at right edge -> advanceRight returns false.
        expect(controller.advanceRight(), isFalse);
        expect(controller.targetRect.right, closeTo(pageSize.width, 1e-3));

        // Stepping left moves cleanly back toward left edge.
        final beforeLeft = controller.targetRect.left;
        expect(controller.advanceLeft(), isTrue);
        expect(controller.targetRect.left, closeTo(beforeLeft - 150.0, 1e-3));
        expect(controller.targetRect.top, closeTo(100.0, 1e-6));

        guard = 0;
        while (controller.advanceLeft() && guard < 10) {
          guard++;
        }
        expect(controller.targetRect.left, closeTo(0.0, 1e-3));
        expect(controller.advanceLeft(), isFalse);
      },
    );

    test(
      '4. carriageReturn returns to leftMarginX on next line and advanceOrCarriageReturn triggers it at right edge',
      () {
        const pageSize = Size(595.0, 842.0);
        final controller = ZoomboxController(
          pageSize: pageSize,
          horizontalOverlapFraction: 0.25,
          initialTargetRect: const Rect.fromLTWH(36.0, 80.0, 200.0, 80.0),
        );
        addTearDown(controller.dispose);

        controller.setTargetRect(
          const Rect.fromLTWH(36.0, 80.0, 200.0, 80.0),
          updateLeftMargin: true,
        );
        expect(controller.leftMarginX, closeTo(36.0, 1e-6));

        // Advance horizontally, then carriageReturn back to leftMarginX on next line.
        expect(controller.advanceRight(), isTrue);
        expect(controller.targetRect.left, greaterThan(36.0));
        final rowTop = controller.targetRect.top;

        expect(controller.carriageReturn(), isTrue);
        expect(controller.targetRect.left, closeTo(36.0, 1e-3));
        expect(controller.targetRect.top, greaterThan(rowTop));
        expect(
          controller.targetRect.bottom,
          lessThanOrEqualTo(pageSize.height),
        );

        // Move to right edge without updating leftMarginX -> advanceOrCarriageReturn wraps to next line.
        final wrappedRowTop = controller.targetRect.top;
        controller.setTargetRect(
          Rect.fromLTWH(pageSize.width - 200.0, wrappedRowTop, 200.0, 80.0),
        );
        expect(controller.targetRect.right, closeTo(pageSize.width, 1e-3));

        final advancedOrWrapped = controller.advanceOrCarriageReturn();
        expect(advancedOrWrapped, isTrue);
        expect(controller.targetRect.left, closeTo(36.0, 1e-3));
        expect(controller.targetRect.top, greaterThan(wrappedRowTop));

        // Verify enable/auto-advance/magnification controls.
        expect(controller.isEnabled, isFalse);
        controller.toggleEnabled();
        expect(controller.isEnabled, isTrue);
        controller.toggleAutoAdvance();
        expect(controller.autoAdvanceEnabled, isFalse);
        final prevMag = controller.magnification;
        controller.zoomIn();
        expect(controller.magnification, greaterThan(prevMag));
        controller.zoomOut();
        expect(controller.magnification, closeTo(prevMag, 1e-3));
      },
    );

    testWidgets(
      '5. ZoomboxPanel renders controls, maps stylus strokes via panelToPage, and auto-advances after debounce',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 420));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir =
            Directory.systemTemp.createTempSync('inknotes_m19_zoombox_panel_');
        addTearDown(() => _deleteTempDirSafely(tempDir));
        final dirs = AppDirectories(overrideRootDir: tempDir);

        final page = EditorPageSession(
          id: 'zoombox-test-page',
          width: 595.0,
          height: 842.0,
        );
        addTearDown(page.dispose);

        final controller = ZoomboxController(
          pageSize: const Size(595.0, 842.0),
          magnification: 2.5,
          autoAdvanceEnabled: true,
          autoAdvanceZoneFraction: 0.22,
          horizontalOverlapFraction: 0.25,
          initialTargetRect: const Rect.fromLTWH(24.0, 100.0, 240.0, 72.0),
        )..setEnabled(true);
        addTearDown(controller.dispose);

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        var closeCount = 0;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: 800.0,
                  height: 280.0,
                  child: Builder(
                    builder: (context) {
                      final l10n = AppLocalizations.of(context)!;
                      return ZoomboxPanel(
                        controller: controller,
                        page: page,
                        toolState: const EditorToolState(
                          activeMode: EditorActiveMode.ballpoint,
                          holdToShapeEnabled: false,
                        ),
                        zoomNotifier: zoomNotifier,
                        resolveImageFile: (_) async => null,
                        labels: ZoomboxPanelLabels(
                          title: l10n.zoomboxTitle,
                          moveLeftTooltip: l10n.zoomboxMoveLeftTooltip,
                          moveRightTooltip: l10n.zoomboxMoveRightTooltip,
                          carriageReturnTooltip:
                              l10n.zoomboxCarriageReturnTooltip,
                          autoAdvanceTooltip: l10n.zoomboxAutoAdvanceTooltip,
                          autoAdvanceLabel: l10n.zoomboxAutoAdvanceLabel,
                          zoomOutTooltip: l10n.zoomboxZoomOutTooltip,
                          zoomInTooltip: l10n.zoomboxZoomInTooltip,
                          closeTooltip: l10n.zoomboxCloseTooltip,
                        ),
                        onClose: () => closeCount++,
                        autoAdvanceDebounce: const Duration(milliseconds: 200),
                      );
                    },
                  ),
                ),
              ),
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        // All expected controls and writing surface keys are mounted.
        expect(find.byKey(const Key('zoombox_panel')), findsOneWidget);
        expect(
          find.byKey(const Key('zoombox_writing_surface')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('zoombox_auto_advance_zone')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('zoombox_btn_left')), findsOneWidget);
        expect(find.byKey(const Key('zoombox_btn_right')), findsOneWidget);
        expect(find.byKey(const Key('zoombox_btn_return')), findsOneWidget);
        expect(
          find.byKey(const Key('zoombox_btn_auto_advance')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('zoombox_btn_zoom_out')), findsOneWidget);
        expect(find.byKey(const Key('zoombox_btn_zoom_in')), findsOneWidget);
        expect(find.byKey(const Key('zoombox_btn_close')), findsOneWidget);

        // Compute stroke start/end inside writing surface ending in the right auto-advance zone.
        final surfaceRect = tester.getRect(
          find.byKey(const Key('zoombox_writing_surface')),
        );
        final surfaceSize = surfaceRect.size;
        final contentRect = controller.computePanelContentRect(surfaceSize);

        final localStart = Offset(
          contentRect.left + contentRect.width * 0.20,
          contentRect.center.dy,
        );
        final localEnd = Offset(
          contentRect.right - contentRect.width * 0.05,
          contentRect.center.dy,
        );
        expect(
          controller.isPointInAutoAdvanceZone(localEnd, surfaceSize),
          isTrue,
        );

        final expectedStart = controller.panelToPage(localStart, surfaceSize);
        final expectedEnd = controller.panelToPage(localEnd, surfaceSize);
        final initialLeft = controller.targetRect.left;

        // Draw stylus stroke across the zoombox writing surface.
        final gesture = await tester.startGesture(
          surfaceRect.topLeft + localStart,
          kind: PointerDeviceKind.stylus,
        );
        const steps = 6;
        for (var i = 1; i <= steps; i++) {
          final t = i / steps;
          final localPt = Offset.lerp(localStart, localEnd, t)!;
          await gesture.moveTo(surfaceRect.topLeft + localPt);
          await tester.pump(const Duration(milliseconds: 12));
        }
        await gesture.up();
        await tester.pump();

        // Stroke is committed onto page document at mapped page coordinates.
        expect(page.canvasController.document.strokes, hasLength(1));
        final committed = page.canvasController.document.strokes.single;
        expect(committed.points, isNotEmpty);
        expect(committed.points.first.x, closeTo(expectedStart.dx, 4.0));
        expect(committed.points.first.y, closeTo(expectedStart.dy, 4.0));
        expect(committed.points.last.x, closeTo(expectedEnd.dx, 4.0));
        expect(committed.points.last.y, closeTo(expectedEnd.dy, 4.0));

        // After autoAdvanceDebounce elapses, targetRect automatically advances right.
        await tester.pump(const Duration(milliseconds: 300));
        expect(controller.targetRect.left, greaterThan(initialLeft));

        // Close button invokes onClose callback.
        await tester.tap(find.byKey(const Key('zoombox_btn_close')));
        await tester.pump();
        expect(closeCount, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });

  group('Group 2: Two-Page Spread Pairing, Navigation & Auto-Focus', () {
    test(
      '6. PageSpreadLayout.buildPairs and pairForPage produce deterministic pairs for even (6) and odd (5) page counts',
      () {
        // Even page count: 6 -> (0,1), (2,3), (4,5).
        final evenPairs = PageSpreadLayout.buildPairs(6);
        expect(evenPairs, const <PageSpreadPair>[
          PageSpreadPair(leftPageIndex: 0, rightPageIndex: 1),
          PageSpreadPair(leftPageIndex: 2, rightPageIndex: 3),
          PageSpreadPair(leftPageIndex: 4, rightPageIndex: 5),
        ]);
        expect(PageSpreadLayout.spreadCount(6), 3);
        expect(evenPairs[0].hasRightPage, isTrue);
        expect(evenPairs[0].pageIndices, const <int>[0, 1]);
        expect(evenPairs[0].containsPage(0), isTrue);
        expect(evenPairs[0].containsPage(1), isTrue);
        expect(evenPairs[0].containsPage(2), isFalse);

        expect(
          PageSpreadLayout.pairForPage(0, 6),
          const PageSpreadPair(leftPageIndex: 0, rightPageIndex: 1),
        );
        expect(
          PageSpreadLayout.pairForPage(1, 6),
          const PageSpreadPair(leftPageIndex: 0, rightPageIndex: 1),
        );
        expect(
          PageSpreadLayout.pairForPage(2, 6),
          const PageSpreadPair(leftPageIndex: 2, rightPageIndex: 3),
        );
        expect(
          PageSpreadLayout.pairForPage(5, 6),
          const PageSpreadPair(leftPageIndex: 4, rightPageIndex: 5),
        );
        expect(PageSpreadLayout.spreadIndexForPage(0, 6), 0);
        expect(PageSpreadLayout.spreadIndexForPage(1, 6), 0);
        expect(PageSpreadLayout.spreadIndexForPage(2, 6), 1);
        expect(PageSpreadLayout.spreadIndexForPage(5, 6), 2);

        // Odd page count: 5 -> (0,1), (2,3), (4,null).
        final oddPairs = PageSpreadLayout.buildPairs(5);
        expect(oddPairs, const <PageSpreadPair>[
          PageSpreadPair(leftPageIndex: 0, rightPageIndex: 1),
          PageSpreadPair(leftPageIndex: 2, rightPageIndex: 3),
          PageSpreadPair(leftPageIndex: 4),
        ]);
        expect(PageSpreadLayout.spreadCount(5), 3);
        expect(oddPairs.last.hasRightPage, isFalse);
        expect(oddPairs.last.pageIndices, const <int>[4]);
        expect(oddPairs.last.containsPage(4), isTrue);
        expect(oddPairs.last.containsPage(3), isFalse);
        expect(
          PageSpreadLayout.pairForPage(4, 5),
          const PageSpreadPair(leftPageIndex: 4),
        );

        // Storage serialization fallback.
        expect(
          EditorPageLayoutMode.fromStorageName('singlePage'),
          EditorPageLayoutMode.singlePage,
        );
        expect(
          EditorPageLayoutMode.fromStorageName('twoPageSpread'),
          EditorPageLayoutMode.twoPageSpread,
        );
        expect(
          EditorPageLayoutMode.fromStorageName('unknown_value'),
          EditorPageLayoutMode.singlePage,
        );
        expect(
          EditorPageLayoutMode.fromStorageName(null),
          EditorPageLayoutMode.singlePage,
        );
      },
    );

    test(
      '7. previousSpreadPageIndex / nextSpreadPageIndex navigate in pairs of 2 and formatPageRangeLabel formats ranges',
      () {
        // Navigation in pairs of 2 across 6 pages.
        expect(PageSpreadLayout.canGoPreviousSpread(0, 6), isFalse);
        expect(PageSpreadLayout.canGoPreviousSpread(1, 6), isFalse);
        expect(PageSpreadLayout.canGoPreviousSpread(2, 6), isTrue);
        expect(PageSpreadLayout.canGoNextSpread(0, 6), isTrue);
        expect(PageSpreadLayout.canGoNextSpread(3, 6), isTrue);
        expect(PageSpreadLayout.canGoNextSpread(4, 6), isFalse);
        expect(PageSpreadLayout.canGoNextSpread(5, 6), isFalse);

        expect(PageSpreadLayout.nextSpreadPageIndex(0, 6), 2);
        expect(PageSpreadLayout.nextSpreadPageIndex(1, 6), 2);
        expect(PageSpreadLayout.nextSpreadPageIndex(2, 6), 4);
        expect(PageSpreadLayout.nextSpreadPageIndex(3, 6), 4);
        expect(PageSpreadLayout.nextSpreadPageIndex(4, 6), isNull);

        expect(PageSpreadLayout.previousSpreadPageIndex(0, 6), isNull);
        expect(PageSpreadLayout.previousSpreadPageIndex(1, 6), isNull);
        expect(PageSpreadLayout.previousSpreadPageIndex(2, 6), 0);
        expect(PageSpreadLayout.previousSpreadPageIndex(3, 6), 0);
        expect(PageSpreadLayout.previousSpreadPageIndex(4, 6), 2);
        expect(PageSpreadLayout.previousSpreadPageIndex(5, 6), 2);

        // Navigation on odd 5-page notebook.
        expect(PageSpreadLayout.nextSpreadPageIndex(0, 5), 2);
        expect(PageSpreadLayout.nextSpreadPageIndex(2, 5), 4);
        expect(PageSpreadLayout.nextSpreadPageIndex(4, 5), isNull);
        expect(PageSpreadLayout.previousSpreadPageIndex(4, 5), 2);

        // Range label formatting.
        expect(
          PageSpreadLayout.formatPageRangeLabel(
            currentPageIndex: 0,
            pageCount: 6,
            mode: EditorPageLayoutMode.twoPageSpread,
          ),
          '1\u20132 / 6',
        );
        expect(
          PageSpreadLayout.formatPageRangeLabel(
            currentPageIndex: 1,
            pageCount: 6,
            mode: EditorPageLayoutMode.twoPageSpread,
          ),
          '1\u20132 / 6',
        );
        expect(
          PageSpreadLayout.formatPageRangeLabel(
            currentPageIndex: 4,
            pageCount: 5,
            mode: EditorPageLayoutMode.twoPageSpread,
          ),
          '5 / 5',
        );
        expect(
          PageSpreadLayout.formatPageRangeLabel(
            currentPageIndex: 0,
            pageCount: 3,
            mode: EditorPageLayoutMode.twoPageSpread,
          ),
          '1\u20132 / 3',
        );
        expect(
          PageSpreadLayout.formatPageRangeLabel(
            currentPageIndex: 2,
            pageCount: 3,
            mode: EditorPageLayoutMode.twoPageSpread,
          ),
          '3 / 3',
        );
        final singleLabel = PageSpreadLayout.formatPageRangeLabel(
          currentPageIndex: 0,
          pageCount: 6,
          mode: EditorPageLayoutMode.singlePage,
        );
        expect(singleLabel, contains('1'));
        expect(singleLabel, contains('6'));
        expect(singleLabel, isNot(contains('\u2013')));
      },
    );

    test(
      '8. PageSpreadLayout.effectiveMode forces singlePage on Infinite Whiteboard',
      () {
        expect(
          PageSpreadLayout.effectiveMode(
            preferredMode: EditorPageLayoutMode.twoPageSpread,
            isWhiteboard: true,
          ),
          EditorPageLayoutMode.singlePage,
        );
        expect(
          PageSpreadLayout.effectiveMode(
            preferredMode: EditorPageLayoutMode.singlePage,
            isWhiteboard: true,
          ),
          EditorPageLayoutMode.singlePage,
        );
        expect(
          PageSpreadLayout.effectiveMode(
            preferredMode: EditorPageLayoutMode.twoPageSpread,
            isWhiteboard: false,
          ),
          EditorPageLayoutMode.twoPageSpread,
        );
        expect(
          PageSpreadLayout.effectiveMode(
            preferredMode: EditorPageLayoutMode.singlePage,
            isWhiteboard: false,
          ),
          EditorPageLayoutMode.singlePage,
        );
      },
    );

    testWidgets(
      '9. TwoPageSpreadView renders left + spine + right page and auto-focuses right page when drawing with stylus',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir =
            Directory.systemTemp.createTempSync('inknotes_m19_spread_view_');
        addTearDown(() => _deleteTempDirSafely(tempDir));
        final dirs = AppDirectories(overrideRootDir: tempDir);

        final notebook = NotebookEditorController();
        addTearDown(notebook.dispose);
        notebook.addBlankPage();
        notebook.addBlankPage();
        expect(notebook.pageCount, 3);
        notebook.selectPage(0);
        expect(notebook.currentPageIndex, 0);

        final zoomNotifier = ValueNotifier<double>(1.0);
        addTearDown(zoomNotifier.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: TwoPageSpreadView(
                notebookController: notebook,
                templateRevision: notebook.templateRevision,
                zoomNotifier: zoomNotifier,
                resolveImageFile: (_) async => null,
              ),
            ),
            dirs: dirs,
          ),
        );
        await tester.pumpAndSettle();

        // Spread 0 renders left page (0), spine divider, and right page (1).
        expect(find.byKey(const Key('spread_left_page')), findsOneWidget);
        expect(find.byKey(const Key('spread_spine_divider')), findsOneWidget);
        expect(find.byKey(const Key('spread_right_page')), findsOneWidget);
        expect(
          find.byKey(Key('spread_page_${notebook.pages[0].id}')),
          findsOneWidget,
        );
        expect(
          find.byKey(Key('spread_page_${notebook.pages[1].id}')),
          findsOneWidget,
        );

        // Drawing with stylus on spread_right_page auto-activates page index 1
        // and commits the stroke onto page 1 (NOT page 0).
        final rightRect = tester.getRect(
          find.byKey(const Key('spread_right_page')),
        );
        final start = rightRect.center - const Offset(40.0, 20.0);
        final end = rightRect.center + const Offset(40.0, 20.0);

        final gesture = await tester.startGesture(
          start,
          kind: PointerDeviceKind.stylus,
        );
        const steps = 6;
        for (var i = 1; i <= steps; i++) {
          await gesture.moveTo(Offset.lerp(start, end, i / steps)!);
          await tester.pump(const Duration(milliseconds: 12));
        }
        await gesture.up();
        await tester.pumpAndSettle();

        expect(notebook.currentPageIndex, 1);
        expect(notebook.pages[1].canvasController.document.strokes, hasLength(1));
        expect(notebook.pages[0].canvasController.document.strokes, isEmpty);

        // Selecting final unpaired odd page (index 2) renders left page without right page.
        notebook.selectPage(2);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('spread_left_page')), findsOneWidget);
        expect(
          find.byKey(Key('spread_page_${notebook.pages[2].id}')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('spread_right_page')), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });

  group(
    'Group 3: EditorScreen Integration (Zoombox & Two-Page Spread Controls)',
    () {
      late Directory tempDir;
      late AppDirectories dirs;

      setUp(() {
        tempDir = Directory.systemTemp.createTempSync('inknotes_m19_editor_');
        dirs = AppDirectories(overrideRootDir: tempDir);
      });

      tearDown(() async {
        await _deleteTempDirSafely(tempDir);
      });

      testWidgets(
        '10. Paginated EditorScreen shows Zoombox & Two-Page Spread toggles, opens Zoombox panel, and navigates spreads',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(1440, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          await tester.pumpWidget(
            _wrapApp(const EditorScreen(), dirs: dirs),
          );
          await tester.pumpAndSettle();

          final l10n = AppLocalizations.of(
            tester.element(find.byType(EditorScreen)),
          )!;

          // Add 2 blank pages so the standalone notebook has 3 pages total.
          final newPageBtn = find.byTooltip(l10n.toolbarNewPage);
          expect(newPageBtn, findsOneWidget);
          await tester.tap(newPageBtn);
          await tester.pumpAndSettle();
          await tester.tap(newPageBtn);
          await tester.pumpAndSettle();

          // Return to page 1 (index 0).
          final prevBtn = find.byKey(const Key('toolbar_prev_page_button'));
          final nextBtn = find.byKey(const Key('toolbar_next_page_button'));
          expect(prevBtn, findsOneWidget);
          expect(nextBtn, findsOneWidget);

          await tester.tap(prevBtn);
          await tester.pumpAndSettle();
          await tester.tap(prevBtn);
          await tester.pumpAndSettle();

          // Both Zoombox and Two-Page Spread buttons are visible on paginated notebooks.
          final zoomboxBtn = find.byKey(const Key('toolbar_zoombox_button'));
          final layoutBtn = find.byKey(const Key('toolbar_page_layout_button'));
          expect(zoomboxBtn, findsOneWidget);
          expect(layoutBtn, findsOneWidget);

          // Tapping toolbar_zoombox_button opens zoombox_panel; close button dismisses it.
          expect(find.byKey(const Key('zoombox_panel')), findsNothing);
          await tester.ensureVisible(zoomboxBtn);
          await tester.pumpAndSettle();
          await tester.tap(zoomboxBtn);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('zoombox_panel')), findsOneWidget);

          await tester.tap(find.byKey(const Key('zoombox_btn_close')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('zoombox_panel')), findsNothing);

          // Tapping toolbar_page_layout_button switches to TwoPageSpreadView showing "1–2 / 3".
          expect(find.byType(TwoPageSpreadView), findsNothing);
          await tester.ensureVisible(layoutBtn);
          await tester.pumpAndSettle();
          await tester.tap(layoutBtn);
          await tester.pumpAndSettle();

          expect(find.byType(TwoPageSpreadView), findsOneWidget);
          final indicator = find.byKey(
            const Key('toolbar_page_indicator_button'),
          );
          expect(
            find.descendant(of: indicator, matching: find.text('1\u20132 / 3')),
            findsOneWidget,
          );

          // Tapping next spread jumps to page 2 ("3 / 3"), and previous returns to "1–2 / 3".
          await tester.tap(nextBtn);
          await tester.pumpAndSettle();
          expect(
            find.descendant(of: indicator, matching: find.text('3 / 3')),
            findsOneWidget,
          );

          await tester.tap(prevBtn);
          await tester.pumpAndSettle();
          expect(
            find.descendant(of: indicator, matching: find.text('1\u20132 / 3')),
            findsOneWidget,
          );

          // Unmount and let any debounced preferences disk I/O settle cleanly.
          await tester.pumpWidget(const SizedBox.shrink());
          for (var i = 0; i < 6; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 20));
          }
        },
      );

      testWidgets(
        '11. Infinite Whiteboard EditorScreen hides both Zoombox and Two-Page Spread buttons',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(1440, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          await tester.pumpWidget(
            _wrapApp(
              const EditorScreen(initialNotebookType: NotebookType.whiteboard),
              dirs: dirs,
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('toolbar_zoombox_button')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('toolbar_page_layout_button')),
            findsNothing,
          );
          expect(find.byKey(const Key('zoombox_panel')), findsNothing);
          expect(find.byType(TwoPageSpreadView), findsNothing);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 50));
        },
      );
    },
  );
}
