// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/gestures.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/features/editor/domain/page_model.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/item/page_object_drag_controller.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/item/page_object_interaction_wrapper.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/item/page_object_media_and_link_bodies.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/item/page_object_study_tape_body.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/item/page_object_text_bodies.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_objects/page_object_item.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapLocalized(Widget child) {
  return MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  group('PageObjectItemGeometry', () {
    test('rotateLocalDeltaToWorld preserves identity at 0 rad and rotates', () {
      expect(
        PageObjectItemGeometry.rotateLocalDeltaToWorld(
          const Offset(12, -5),
          0.0,
        ),
        const Offset(12, -5),
      );

      final rotated90 = PageObjectItemGeometry.rotateLocalDeltaToWorld(
        const Offset(10, 0),
        math.pi / 2,
      );
      expect(rotated90.dx, closeTo(0.0, 1e-9));
      expect(rotated90.dy, closeTo(10.0, 1e-9));

      final rotated180 = PageObjectItemGeometry.rotateLocalDeltaToWorld(
        const Offset(10, -4),
        math.pi,
      );
      expect(rotated180.dx, closeTo(-10.0, 1e-9));
      expect(rotated180.dy, closeTo(4.0, 1e-9));
    });

    test('computeMovedPosition clamps bounded pages and leaves whiteboards '
        'unbounded', () {
      final clampedMin = PageObjectItemGeometry.computeMovedPosition(
        x: 10,
        y: 12,
        localDelta: const Offset(-50, -40),
        rotationRadians: 0.0,
        isWhiteboard: false,
        pageWidth: 595,
        pageHeight: 842,
      );
      expect(clampedMin, (x: 0.0, y: 0.0));

      final clampedMax = PageObjectItemGeometry.computeMovedPosition(
        x: 500,
        y: 800,
        localDelta: const Offset(200, 200),
        rotationRadians: 0.0,
        isWhiteboard: false,
        pageWidth: 595,
        pageHeight: 842,
      );
      expect(clampedMax, (x: 571.0, y: 818.0));

      final tinyPage = PageObjectItemGeometry.computeMovedPosition(
        x: 5,
        y: 5,
        localDelta: const Offset(10, 10),
        rotationRadians: 0.0,
        isWhiteboard: false,
        pageWidth: 10,
        pageHeight: 12,
      );
      expect(tinyPage, (x: 0.0, y: 0.0));

      final whiteboard = PageObjectItemGeometry.computeMovedPosition(
        x: 10,
        y: 12,
        localDelta: const Offset(-50, -40),
        rotationRadians: 0.0,
        isWhiteboard: true,
        pageWidth: 595,
        pageHeight: 842,
      );
      expect(whiteboard, (x: -40.0, y: -28.0));
    });

    test('applyMoveDelta rotates local delta before updating rect', () {
      const textObj = TextPageObject(
        id: 't1',
        x: 100,
        y: 100,
        width: 120,
        height: 40,
        rotationRadians: math.pi / 2,
      );
      final moved = PageObjectItemGeometry.applyMoveDelta(
        object: textObj,
        localDelta: const Offset(20, 0),
        isWhiteboard: false,
        pageWidth: 595,
        pageHeight: 842,
      );
      expect(moved.x, closeTo(100.0, 1e-9));
      expect(moved.y, closeTo(120.0, 1e-9));
    });
  });

  group('PageObjectPointerTracker', () {
    test(
      'isAllowedPrimaryPointer accepts stylus/touch and primary mouse only',
      () {
        expect(
          PageObjectPointerTracker.isAllowedPrimaryPointer(
            const PointerDownEvent(
              pointer: 1,
              kind: PointerDeviceKind.stylus,
              buttons: 0,
            ),
          ),
          isTrue,
        );
        expect(
          PageObjectPointerTracker.isAllowedPrimaryPointer(
            const PointerDownEvent(
              pointer: 2,
              kind: PointerDeviceKind.touch,
              buttons: 0,
            ),
          ),
          isTrue,
        );
        expect(
          PageObjectPointerTracker.isAllowedPrimaryPointer(
            const PointerDownEvent(
              pointer: 3,
              kind: PointerDeviceKind.mouse,
              buttons: kPrimaryMouseButton,
            ),
          ),
          isTrue,
        );
        expect(
          PageObjectPointerTracker.isAllowedPrimaryPointer(
            const PointerDownEvent(
              pointer: 4,
              kind: PointerDeviceKind.mouse,
              buttons: kSecondaryMouseButton,
            ),
          ),
          isFalse,
        );
      },
    );

    test(
      'body stylus drag respects 12px threshold and flushes pending delta',
      () {
        final claimed = <int>[];
        final moves = <Offset>[];
        var selectCount = 0;
        var dragStartCount = 0;
        var dragEndCount = 0;
        var tapCount = 0;

        final tracker = PageObjectPointerTracker(
          onClaimPointer: claimed.add,
          onSelect: () => selectCount++,
          onDragStart: () => dragStartCount++,
          onMoveBy: moves.add,
          onDragEnd: () => dragEndCount++,
          onItemTap: () => tapCount++,
        );

        tracker.handleItemPointerDown(
          const PointerDownEvent(
            pointer: 7,
            kind: PointerDeviceKind.stylus,
            position: Offset(100, 100),
            buttons: 0,
          ),
          allowDrag: true,
        );
        expect(claimed, [7]);
        expect(tracker.hasActivePointer, isTrue);

        // Move 6px (< 12px stylus threshold): should not start dragging yet.
        tracker.handleItemPointerMove(
          const PointerMoveEvent(
            pointer: 7,
            kind: PointerDeviceKind.stylus,
            position: Offset(106, 100),
            delta: Offset(6, 0),
          ),
        );
        expect(tracker.isItemDragging, isFalse);
        expect(dragStartCount, 0);
        expect(moves, isEmpty);

        // Move another 8px (total 14px >= 12px): starts drag and flushes 14px.
        tracker.handleItemPointerMove(
          const PointerMoveEvent(
            pointer: 7,
            kind: PointerDeviceKind.stylus,
            position: Offset(114, 100),
            delta: Offset(8, 0),
          ),
        );
        expect(tracker.isItemDragging, isTrue);
        expect(selectCount, 1);
        expect(dragStartCount, 1);
        expect(moves, [const Offset(14, 0)]);

        // Subsequent move forwards incremental delta.
        tracker.handleItemPointerMove(
          const PointerMoveEvent(
            pointer: 7,
            kind: PointerDeviceKind.stylus,
            position: Offset(119, 105),
            delta: Offset(5, 5),
          ),
        );
        expect(moves, [const Offset(14, 0), const Offset(5, 5)]);

        tracker.handleItemPointerUp(
          const PointerUpEvent(
            pointer: 7,
            kind: PointerDeviceKind.stylus,
            position: Offset(119, 105),
          ),
        );
        expect(tracker.isItemDragging, isFalse);
        expect(tracker.hasActivePointer, isFalse);
        expect(dragEndCount, 1);
        expect(tapCount, 0);
      },
    );

    test('locked body taps within drift threshold and aborts beyond 24px', () {
      var tapCount = 0;
      var dragStartCount = 0;

      final tracker = PageObjectPointerTracker(
        onClaimPointer: (_) {},
        onSelect: () {},
        onDragStart: () => dragStartCount++,
        onMoveBy: (_) {},
        onDragEnd: () {},
        onItemTap: () => tapCount++,
      );

      // Small drift (10px <= 24px) triggers tap.
      tracker.handleItemPointerDown(
        const PointerDownEvent(
          pointer: 10,
          kind: PointerDeviceKind.touch,
          position: Offset(50, 50),
        ),
        allowDrag: false,
      );
      tracker.handleItemPointerMove(
        const PointerMoveEvent(
          pointer: 10,
          kind: PointerDeviceKind.touch,
          position: Offset(60, 50),
          delta: Offset(10, 0),
        ),
      );
      tracker.handleItemPointerUp(
        const PointerUpEvent(
          pointer: 10,
          kind: PointerDeviceKind.touch,
          position: Offset(60, 50),
        ),
      );
      expect(tapCount, 1);
      expect(dragStartCount, 0);

      // Excessive drift (30px > 24px) cancels tap.
      tracker.handleItemPointerDown(
        const PointerDownEvent(
          pointer: 11,
          kind: PointerDeviceKind.touch,
          position: Offset(50, 50),
        ),
        allowDrag: false,
      );
      tracker.handleItemPointerMove(
        const PointerMoveEvent(
          pointer: 11,
          kind: PointerDeviceKind.touch,
          position: Offset(80, 50),
          delta: Offset(30, 0),
        ),
      );
      expect(tracker.hasActivePointer, isFalse);
      tracker.handleItemPointerUp(
        const PointerUpEvent(
          pointer: 11,
          kind: PointerDeviceKind.touch,
          position: Offset(80, 50),
        ),
      );
      expect(tapCount, 1);
    });

    test('drag bar starts drag past 1.5px slop and cancelActiveTracking ends '
        'active drag', () {
      final moves = <Offset>[];
      var selectCount = 0;
      var dragStartCount = 0;
      var dragEndCount = 0;

      final tracker = PageObjectPointerTracker(
        onClaimPointer: (_) {},
        onSelect: () => selectCount++,
        onDragStart: () => dragStartCount++,
        onMoveBy: moves.add,
        onDragEnd: () => dragEndCount++,
        onItemTap: () {},
      );

      // Tap without drag calls onSelect.
      tracker.handleDragBarPointerDown(
        const PointerDownEvent(
          pointer: 20,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
          position: Offset(10, 10),
        ),
      );
      tracker.handleDragBarPointerUp(
        const PointerUpEvent(
          pointer: 20,
          kind: PointerDeviceKind.mouse,
          position: Offset(10, 10),
        ),
      );
      expect(selectCount, 1);
      expect(dragStartCount, 0);

      // Drag past slop, then cancelActiveTracking fires onDragEnd.
      tracker.handleDragBarPointerDown(
        const PointerDownEvent(
          pointer: 21,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
          position: Offset(10, 10),
        ),
      );
      tracker.handleDragBarPointerMove(
        const PointerMoveEvent(
          pointer: 21,
          kind: PointerDeviceKind.mouse,
          position: Offset(12, 10),
          delta: Offset(2, 0),
        ),
      );
      expect(tracker.isDragBarDragging, isTrue);
      expect(dragStartCount, 1);
      expect(moves, [const Offset(2, 0)]);

      tracker.cancelActiveTracking();
      expect(tracker.isDragBarDragging, isFalse);
      expect(tracker.hasActivePointer, isFalse);
      expect(dragEndCount, 1);
    });
  });

  group('PageObjectItem sub-widgets', () {
    testWidgets('PageObjectSelectionChrome toggles lock badge by mode', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapLocalized(
          const SizedBox(
            width: 100,
            height: 60,
            child: PageObjectSelectionChrome(
              objectId: 'obj_1',
              isLocked: true,
              isSelected: true,
              isThumbnail: false,
              interactive: true,
              child: SizedBox.expand(),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('lock_badge_obj_1')), findsOneWidget);

      await tester.pumpWidget(
        _wrapLocalized(
          const SizedBox(
            width: 100,
            height: 60,
            child: PageObjectSelectionChrome(
              objectId: 'obj_1',
              isLocked: true,
              isSelected: true,
              isThumbnail: true,
              interactive: true,
              child: SizedBox.expand(),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('lock_badge_obj_1')), findsNothing);
    });

    testWidgets('PageObjectTextBoxBody and PageObjectStickyNoteBody render '
        'drag handle and emit updates when selected', (tester) async {
      const textObj = TextPageObject(
        id: 'txt_1',
        x: 20,
        y: 20,
        width: 180,
        height: 80,
      );
      const stickyObj = StickyNotePageObject(
        id: 'stk_1',
        x: 20,
        y: 120,
        width: 180,
        height: 100,
      );
      final page = EditorPageSession(
        id: 'pg_text',
        initialObjects: const [textObj, stickyObj],
      );
      addTearDown(page.dispose);

      final textController = TextEditingController();
      final textFocus = FocusNode();
      final stickyController = TextEditingController();
      final stickyFocus = FocusNode();
      addTearDown(() {
        textController.dispose();
        textFocus.dispose();
        stickyController.dispose();
        stickyFocus.dispose();
      });

      final tracker = PageObjectPointerTracker(
        onClaimPointer: (_) {},
        onSelect: () {},
        onDragStart: () {},
        onMoveBy: (_) {},
        onDragEnd: () {},
        onItemTap: () {},
      );

      final updates = <PageObject>[];
      await tester.pumpWidget(
        _wrapLocalized(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 180,
                height: 80,
                child: PageObjectTextBoxBody(
                  textObject: textObj,
                  page: page,
                  isSelected: true,
                  isThumbnail: false,
                  tapRegionGroupId: 'grp_t',
                  textController: textController,
                  focusNode: textFocus,
                  pointerTracker: tracker,
                  onSelect: () {},
                  onTextChanged: updates.add,
                ),
              ),
              SizedBox(
                width: 180,
                height: 100,
                child: PageObjectStickyNoteBody(
                  stickyNote: stickyObj,
                  page: page,
                  isSelected: true,
                  isThumbnail: false,
                  tapRegionGroupId: 'grp_s',
                  textController: stickyController,
                  focusNode: stickyFocus,
                  pointerTracker: tracker,
                  onSelect: () {},
                  onTextChanged: updates.add,
                ),
              ),
            ],
          ),
        ),
      );

      expect(find.byKey(const ValueKey('drag_handle_txt_1')), findsOneWidget);
      expect(find.byKey(const ValueKey('drag_handle_stk_1')), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'Hello');
      await tester.enterText(find.byType(TextField).last, 'Note');

      expect(updates, hasLength(2));
      expect((updates[0] as TextPageObject).text, 'Hello');
      expect((updates[1] as StickyNotePageObject).text, 'Note');
    });

    testWidgets('PageObjectStudyTapeBody switches icon and label across '
        'covered/revealed states and StudyTapePainter checks shouldRepaint', (
      tester,
    ) async {
      const covered = TapePageObject(
        id: 'tape_1',
        x: 0,
        y: 0,
        width: 160,
        height: 40,
        label: 'Formula',
        isRevealed: false,
      );
      await tester.pumpWidget(
        _wrapLocalized(
          const SizedBox(
            width: 160,
            height: 40,
            child: PageObjectStudyTapeBody(tape: covered),
          ),
        ),
      );
      expect(find.text('Formula'), findsOneWidget);
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);

      await tester.pumpWidget(
        _wrapLocalized(
          SizedBox(
            width: 160,
            height: 40,
            child: PageObjectStudyTapeBody(
              tape: covered.copyWith(isRevealed: true),
            ),
          ),
        ),
      );
      expect(find.text('Formula'), findsNothing);
      expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);

      const p1 = StudyTapePainter(
        color: Color(0xFF2563EB),
        isRevealed: false,
        hatchColor: Colors.white,
      );
      const p2 = StudyTapePainter(
        color: Color(0xFF2563EB),
        isRevealed: false,
        hatchColor: Colors.white,
      );
      const p3 = StudyTapePainter(
        color: Color(0xFF2563EB),
        isRevealed: true,
        hatchColor: Colors.white,
      );
      expect(p1.shouldRepaint(p2), isFalse);
      expect(p1.shouldRepaint(p3), isTrue);
    });

    testWidgets('PageObjectInternalLinkBody uses localized default label and '
        'shows cross-notebook subtitle only when height >= 44', (tester) async {
      const link = InternalLinkPageObject(
        id: 'lnk_1',
        x: 0,
        y: 0,
        width: 200,
        height: 48,
        targetNotebookId: 'nb_2',
        targetNotebookTitle: 'Calculus II',
        targetPageIndex: 2,
        label: '',
      );

      await tester.pumpWidget(
        _wrapLocalized(
          const SizedBox(
            width: 200,
            height: 48,
            child: PageObjectInternalLinkBody(
              link: link,
              isDarkBackground: false,
              isThumbnail: false,
            ),
          ),
        ),
      );

      final l10n = AppLocalizations.of(
        tester.element(find.byType(PageObjectInternalLinkBody)),
      )!;
      expect(
        find.byKey(const ValueKey('internal_link_badge_lnk_1')),
        findsOneWidget,
      );
      expect(find.text(l10n.internalLinkDefaultLabel(3)), findsOneWidget);
      expect(find.text('Calculus II'), findsOneWidget);
      expect(find.byType(Tooltip), findsOneWidget);

      // Compact height (< 44) and thumbnail mode suppress subtitle & Tooltip.
      await tester.pumpWidget(
        _wrapLocalized(
          SizedBox(
            width: 200,
            height: 36,
            child: PageObjectInternalLinkBody(
              link: link.copyWith(height: 36),
              isDarkBackground: true,
              isThumbnail: true,
            ),
          ),
        ),
      );
      expect(find.text('Calculus II'), findsNothing);
      expect(find.byType(Tooltip), findsNothing);
    });

    testWidgets('PageObjectItem rotates child when rotationRadians != 0', (
      tester,
    ) async {
      const shape = ShapePageObject(
        id: 'shp_rot',
        x: 40,
        y: 50,
        width: 100,
        height: 60,
        shapeKind: PresetShapeKind.square,
        rotationRadians: 0.5,
      );
      final page = EditorPageSession(
        id: 'pg_rot',
        initialObjects: const [shape],
      );
      addTearDown(page.dispose);

      await tester.pumpWidget(
        _wrapLocalized(
          SizedBox(
            width: 300,
            height: 300,
            child: Stack(
              children: [
                PageObjectItem(
                  object: shape,
                  page: page,
                  isSelected: false,
                  isThumbnail: false,
                  renderImageRaster: false,
                  resolveImageFile: (_) async => null,
                  tapRegionGroupId: 'grp_rot',
                  onSelect: () {},
                  onDragStart: () {},
                  onLiveUpdate: (_) {},
                  onDragEnd: () {},
                  onTextChanged: (_) {},
                ),
              ],
            ),
          ),
        ),
      );

      expect(
        find.descendant(
          of: find.byType(PageObjectItem),
          matching: find.byType(Transform),
        ),
        findsOneWidget,
      );
    });
  });
}
