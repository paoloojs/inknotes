// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/platform/android_intent_service.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_card_layers.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'e2e_fakes.dart';

export 'e2e_fakes.dart';

/// Isolated temporary filesystem workspace for one E2E test case.
final class E2eSandbox {
  E2eSandbox._({
    required this.baseDir,
    required this.appRootDir,
    required this.fixturesDir,
    required this.exportsDir,
    required this.remoteSyncDir,
    required this.secondaryAppRootDir,
  });

  final Directory baseDir;
  final Directory appRootDir;
  final Directory fixturesDir;
  final Directory exportsDir;
  final Directory remoteSyncDir;
  final Directory secondaryAppRootDir;

  AppDirectories createAppDirectories() =>
      AppDirectories(overrideRootDir: appRootDir);

  AppDirectories createSecondaryAppDirectories() =>
      AppDirectories(overrideRootDir: secondaryAppRootDir);

  static Future<E2eSandbox> create(String prefix) async {
    // Each E2E test and simulated cold restart mounts an isolated LocalDatabase.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final base = await Directory.systemTemp.createTemp('inknotes_e2e_$prefix');
    final appRoot = Directory(p.join(base.path, 'app_root'));
    final fixtures = Directory(p.join(base.path, 'fixtures'));
    final exports = Directory(p.join(base.path, 'exports'));
    final remoteSync = Directory(p.join(base.path, 'remote_sync'));
    final secondaryRoot = Directory(p.join(base.path, 'secondary_root'));
    await Future.wait(<Future<Directory>>[
      appRoot.create(recursive: true),
      fixtures.create(recursive: true),
      exports.create(recursive: true),
      remoteSync.create(recursive: true),
      secondaryRoot.create(recursive: true),
    ]);
    return E2eSandbox._(
      baseDir: base,
      appRootDir: appRoot,
      fixturesDir: fixtures,
      exportsDir: exports,
      remoteSyncDir: remoteSync,
      secondaryAppRootDir: secondaryRoot,
    );
  }

  /// Writes a valid multi-page PDF fixture using `package:pdf`.
  Future<File> writeSamplePdf({
    required String fileName,
    int pageCount = 2,
  }) async {
    final doc = pw.Document();
    for (var i = 0; i < pageCount; i++) {
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (_) => pw.Center(
            child: pw.Text(
              'InkNotes E2E PDF Page ${i + 1} of $pageCount',
              style: const pw.TextStyle(fontSize: 22),
            ),
          ),
        ),
      );
    }
    final bytes = await doc.save();
    final file = File(p.join(fixturesDir.path, fileName));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Writes a valid 1x1 PNG fixture to [fixturesDir].
  Future<File> writeSamplePng({required String fileName}) async {
    final file = File(p.join(fixturesDir.path, fileName));
    await file.writeAsBytes(kE2eTinyPngBytes, flush: true);
    return file;
  }

  /// Best-effort cleanup with retry for transient Windows SQLite file locks.
  Future<void> dispose() async {
    if (!await baseDir.exists()) return;
    for (var attempt = 0; attempt < 6; attempt++) {
      try {
        await baseDir.delete(recursive: true);
        return;
      } on FileSystemException {
        if (attempt == 5) return;
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }
  }
}

/// Mounts [InkNotesApp] inside an isolated [ProviderScope] backed by [sandbox].
Future<void> pumpInkNotesApp(
  WidgetTester tester, {
  required E2eSandbox sandbox,
  AndroidIntentService? intentService,
  Key? scopeKey,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      key: scopeKey ?? UniqueKey(),
      overrides: [
        appDirectoriesProvider.overrideWithValue(
          sandbox.createAppDirectories(),
        ),
        autoBackupTriggerProvider.overrideWith((ref) async => null),
        if (intentService != null)
          androidIntentServiceProvider.overrideWithValue(intentService),
      ],
      child: const InkNotesApp(localeOverride: Locale('en')),
    ),
  );
  await tester.pump(const Duration(milliseconds: 120));
}

/// Unmounts the current [ProviderScope] so Drift closes SQLite cleanly before
/// simulating a cold app restart on the same storage directory.
Future<void> unmountInkNotesApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// Pumps frames until [finder] matches at least one widget or [timeout] elapses.
Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 20),
  Duration step = const Duration(milliseconds: 80),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(step);
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
  await tester.pump();
  expect(
    finder,
    findsAtLeastNWidgets(1),
    reason: reason ?? 'Timed out waiting for widget: $finder',
  );
}

/// Pumps frames until [predicate] returns `true` or [timeout] elapses.
Future<void> pumpUntilCondition(
  WidgetTester tester,
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 20),
  Duration step = const Duration(milliseconds: 80),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (predicate()) return;
    await tester.pump(step);
  }
  expect(
    predicate(),
    isTrue,
    reason: reason ?? 'Timed out waiting for condition.',
  );
}

/// Draws a realistic synthetic stylus stroke (`PointerDeviceKind.stylus`) with
/// variable hardware pressure across the visible [PageCardLayers] page rect.
Future<void> drawStylusStrokeOnCanvas(
  WidgetTester tester, {
  required int pointerId,
  required Offset startFraction,
  required Offset endFraction,
  int steps = 18,
  double waveAmplitudePx = 14.0,
}) async {
  final canvasFinder = find.byType(PageCanvasView);
  await pumpUntilFound(tester, canvasFinder);
  final pageCardFinder = find.byType(PageCardLayers);
  await pumpUntilFound(tester, pageCardFinder);
  final rect = tester.getRect(pageCardFinder.first);

  Offset pointAt(double t) {
    final fx = startFraction.dx + (endFraction.dx - startFraction.dx) * t;
    final fy = startFraction.dy + (endFraction.dy - startFraction.dy) * t;
    final x = rect.left + rect.width * fx;
    final y =
        rect.top +
        rect.height * fy +
        waveAmplitudePx * math.sin(t * math.pi * 2.0);
    return Offset(x, y);
  }

  final baseMicros = DateTime.now().microsecondsSinceEpoch;
  final start = pointAt(0.0);

  await tester.sendEventToBinding(
    PointerAddedEvent(
      pointer: pointerId,
      device: pointerId,
      kind: PointerDeviceKind.stylus,
      position: start,
      timeStamp: Duration(microseconds: baseMicros),
    ),
  );
  await tester.sendEventToBinding(
    PointerDownEvent(
      pointer: pointerId,
      device: pointerId,
      kind: PointerDeviceKind.stylus,
      buttons: kPrimaryButton,
      position: start,
      pressure: 0.35,
      pressureMin: 0.0,
      pressureMax: 1.0,
      timeStamp: Duration(microseconds: baseMicros + 4000),
    ),
  );
  await tester.pump(const Duration(milliseconds: 16));

  var prev = start;
  for (var i = 1; i <= steps; i++) {
    final t = i / steps;
    final next = pointAt(t);
    final pressure = (0.30 + 0.55 * math.sin(t * math.pi)).clamp(0.15, 0.95);
    await tester.sendEventToBinding(
      PointerMoveEvent(
        pointer: pointerId,
        device: pointerId,
        kind: PointerDeviceKind.stylus,
        buttons: kPrimaryButton,
        position: next,
        delta: next - prev,
        pressure: pressure,
        pressureMin: 0.0,
        pressureMax: 1.0,
        timeStamp: Duration(microseconds: baseMicros + (i + 1) * 8333),
      ),
    );
    prev = next;
    await tester.pump(const Duration(milliseconds: 10));
  }

  await tester.sendEventToBinding(
    PointerUpEvent(
      pointer: pointerId,
      device: pointerId,
      kind: PointerDeviceKind.stylus,
      position: prev,
      pressure: 0.0,
      pressureMin: 0.0,
      pressureMax: 1.0,
      timeStamp: Duration(microseconds: baseMicros + (steps + 2) * 8333),
    ),
  );
  await tester.sendEventToBinding(
    PointerRemovedEvent(
      pointer: pointerId,
      device: pointerId,
      kind: PointerDeviceKind.stylus,
      position: prev,
      timeStamp: Duration(microseconds: baseMicros + (steps + 3) * 8333),
    ),
  );
  await tester.pump(const Duration(milliseconds: 80));
}

/// Triggers the Editor PDF export action cleanly in both wide and narrow
/// (`< 480 dp`) toolbar layouts.
Future<void> tapEditorExportPdfAction(WidgetTester tester) async {
  final directButton = find.byKey(const Key('toolbar_export_button'));
  if (directButton.evaluate().isNotEmpty) {
    await tester.tap(directButton.first);
    await tester.pump(const Duration(milliseconds: 120));
    return;
  }

  final overflowMenu = find.byKey(const Key('toolbar_overflow_menu_button'));
  await pumpUntilFound(tester, overflowMenu);
  await tester.tap(overflowMenu);
  await tester.pump(const Duration(milliseconds: 180));

  final menuItem = find.byKey(const Key('overflow_menu_export_pdf'));
  await pumpUntilFound(tester, menuItem);
  await tester.tap(menuItem.last);
  await tester.pump(const Duration(milliseconds: 120));
}
