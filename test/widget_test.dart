// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'Editor prototype renders, enforces palm rejection, and draws with stylus',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const ProviderScope(child: InkNotesApp(home: EditorScreen())),
      );
      await tester.pumpAndSettle();

      final l10n = AppLocalizations.of(tester.element(find.byType(Scaffold)))!;

      expect(
        find.byKey(const Key('toolbar_palm_reject_button')),
        findsOneWidget,
      );
      // Diagnostics bar is hidden by default for zero 120Hz UI overhead;
      // dedicated floating zoom pill is always available.
      expect(find.byKey(const Key('floating_zoom_pill')), findsOneWidget);
      expect(find.text(l10n.diagStrokes(0)), findsNothing);

      // Enable opt-in diagnostics bar via Document Overflow menu to inspect
      // live palm rejection & stroke counts.
      await tester.tap(find.byKey(const Key('toolbar_overflow_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('overflow_menu_diagnostics')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.diagStrokes(0)), findsOneWidget);

      // 1. Touch drag while Palm Rejection is ON should NOT create a stroke.
      final touchGesture = await tester.startGesture(
        const Offset(640, 400),
        kind: PointerDeviceKind.touch,
      );
      await touchGesture.moveBy(const Offset(60, 40));
      await touchGesture.up();
      await tester.pump();

      expect(find.text(l10n.diagStrokes(0)), findsOneWidget);
      expect(find.text(l10n.diagRejectedTouches(1)), findsOneWidget);

      // 2. Stylus drag while Palm Rejection is ON MUST create a stroke.
      final stylusGesture = await tester.startGesture(
        const Offset(600, 380),
        kind: PointerDeviceKind.stylus,
      );
      await stylusGesture.moveBy(const Offset(80, 30));
      await stylusGesture.moveBy(const Offset(40, 50));
      await stylusGesture.up();
      await tester.pump();

      expect(find.text(l10n.diagStrokes(1)), findsOneWidget);
    },
  );
}
