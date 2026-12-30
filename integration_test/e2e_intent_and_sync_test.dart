// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/platform/android_intent_service.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_canvas_view.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/local_folder_sync_provider.dart';
import 'package:ink_notes/features/sync/presentation/widgets/sync_settings_dialog.dart';
import 'package:ink_notes/features/sync/state/sync_providers.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'support/e2e_harness.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerIntentAndSyncE2eTests();
}

void registerIntentAndSyncE2eTests() {
  group('Android Intent & Sync E2E', () {
    late E2eSandbox sandbox;

    setUp(() async {
      sandbox = await E2eSandbox.create('intent_sync_');
    });

    tearDown(() async {
      await sandbox.dispose();
    });

    testWidgets(
      'Flow 3: Android Intent cold PDF, warm image, and file_too_large guard',
      (WidgetTester tester) async {
        final samplePdf = await sandbox.writeSamplePdf(
          fileName: 'signals_exam.pdf',
          pageCount: 2,
        );
        final samplePng = await sandbox.writeSamplePng(
          fileName: 'circuit_diagram.png',
        );

        final messenger = FakeAndroidIntentBinaryMessenger(
          initialIntentPayload: <String, Object?>{
            'action': 'VIEW',
            'files': <Map<String, Object?>>[
              <String, Object?>{
                'path': samplePdf.path,
                'mimeType': 'application/pdf',
                'displayName': 'signals_exam.pdf',
              },
            ],
          },
        );
        final intentChannel = MethodChannel(
          kAndroidIntentsChannelName,
          const StandardMethodCodec(),
          messenger,
        );
        final intentService = AndroidIntentService(
          channel: intentChannel,
          isAndroidOverride: true,
        );

        try {
          // 1. Cold-launch VIEW PDF intent opens directly into EditorScreen.
          await pumpInkNotesApp(
            tester,
            sandbox: sandbox,
            intentService: intentService,
          );

          await pumpUntilFound(
            tester,
            find.byType(EditorScreen),
            reason: 'Cold-launch PDF intent should open EditorScreen.',
          );
          await pumpUntilFound(tester, find.byType(PageCanvasView));
          await pumpUntilCondition(tester, () {
            final state = tester.state<PageCanvasViewState>(
              find.byType(PageCanvasView),
            );
            return state.widget.notebookController.pageCount == 2;
          }, reason: 'Cold-launch imported PDF should have 2 pages.');

          // Return to Library before testing warm-launch intents.
          await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
          await pumpUntilCondition(
            tester,
            () => find.byType(EditorScreen).evaluate().isEmpty,
            reason: 'EditorScreen should pop completely back to Library.',
          );
          await pumpUntilFound(tester, find.text('signals_exam'));

          // 2. Warm-launch SEND image/* intent creates and opens image notebook.
          await messenger.emitWarmIntent(<String, Object?>{
            'action': 'SEND',
            'files': <Map<String, Object?>>[
              <String, Object?>{
                'path': samplePng.path,
                'mimeType': 'image/png',
                'displayName': 'circuit_diagram.png',
              },
            ],
          });

          await pumpUntilFound(
            tester,
            find.byType(EditorScreen),
            reason: 'Warm-launch image intent should open EditorScreen.',
          );
          await pumpUntilFound(tester, find.byType(PageCanvasView));
          await pumpUntilCondition(
            tester,
            () {
              final state = tester.state<PageCanvasViewState>(
                find.byType(PageCanvasView),
              );
              final nb = state.widget.notebookController;
              return nb.hasPages && nb.currentPage.objects.isNotEmpty;
            },
            reason: 'Imported image intent should place an image on the page.',
          );

          await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
          await pumpUntilCondition(
            tester,
            () => find.byType(EditorScreen).evaluate().isEmpty,
            reason: 'EditorScreen should pop completely back to Library.',
          );
          await pumpUntilFound(tester, find.text('circuit_diagram'));

          // 3. Edge case: file_too_large error payload shows SnackBar safely
          // without opening EditorScreen or creating a corrupt notebook.
          await messenger.emitWarmIntent(<String, Object?>{
            'action': 'SEND',
            'files': const <Map<String, Object?>>[],
            'errorCode': kAndroidIntentErrorFileTooLarge,
            'maxSizeMb': kAndroidIntentMaxFileSizeMb,
            'oversizedFiles': const <String>['huge_scan.pdf'],
          });

          await pumpUntilFound(
            tester,
            find.byType(SnackBar),
            reason:
                'Oversized intent payload should surface a SnackBar notice.',
          );
          expect(find.byType(EditorScreen), findsNothing);

          // Unmount app before opening a fresh verification container on the same DB.
          await unmountInkNotesApp(tester);

          // Verify exactly 2 clean notebooks exist in SQLite.
          final verifyContainer = ProviderContainer(
            overrides: [
              appDirectoriesProvider.overrideWithValue(
                sandbox.createAppDirectories(),
              ),
            ],
          );
          try {
            final notebooks = await verifyContainer
                .read(libraryRepositoryProvider)
                .getAllActiveNotebooks();
            expect(notebooks.length, 2);
            expect(
              notebooks.map((n) => n.title).toSet(),
              containsAll(<String>['signals_exam', 'circuit_diagram']),
            );
          } finally {
            await verifyContainer.read(localDatabaseProvider).close();
            verifyContainer.dispose();
          }
        } finally {
          await unmountInkNotesApp(tester);
          intentService.dispose();
        }
      },
    );

    testWidgets(
      'Flow 4: Local Folder sync via UI, remote manifest/.ink verification, and bidirectional convergence',
      (WidgetTester tester) async {
        const notebookTitle = 'E2E Synced Lecture';
        late String createdNotebookId;
        late int createdPointCount;

        // 1. Seed a real local notebook with a saved ink stroke on Client A.
        final seedContainer = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              sandbox.createAppDirectories(),
            ),
          ],
        );
        try {
          final repo = seedContainer.read(libraryRepositoryProvider);
          final nb = await repo.createNotebook(title: notebookTitle);
          createdNotebookId = nb.id;
          final pages = await repo.getActivePages(nb.id);
          expect(pages.length, 1);

          final stroke = Stroke(
            id: 'e2e-sync-stroke-1',
            style: const StrokeStyle(
              toolType: InkToolType.fountainPen,
              colorArgb: 0xFF1D4ED8,
              baseWidth: 3.0,
            ),
            points: const <StrokePoint>[
              StrokePoint(x: 80, y: 120, pressure: 0.4, timestampMicros: 1000),
              StrokePoint(x: 160, y: 150, pressure: 0.7, timestampMicros: 9000),
              StrokePoint(
                x: 240,
                y: 130,
                pressure: 0.6,
                timestampMicros: 17000,
              ),
            ],
          );
          createdPointCount = stroke.points.length;
          await repo.savePageInk(
            notebookId: nb.id,
            pageId: pages.single.id,
            strokes: <Stroke>[stroke],
          );
        } finally {
          await seedContainer.read(localDatabaseProvider).close();
          seedContainer.dispose();
        }

        // 2. Mount Client A UI, open Settings -> Sync & Portable Backup,
        // configure Local Folder / Syncthing, and run Sync Now.
        await pumpInkNotesApp(tester, sandbox: sandbox);
        try {
          await pumpUntilFound(tester, find.text(notebookTitle));

          await tester.tap(find.byIcon(Icons.settings_outlined));
          await tester.pump(const Duration(milliseconds: 200));

          final openSyncTile = find.byKey(const Key('settings_open_sync_tile'));
          await pumpUntilFound(tester, openSyncTile);
          await tester.ensureVisible(openSyncTile);
          await tester.tap(openSyncTile);
          await pumpUntilFound(tester, find.byType(SyncSettingsDialog));

          final syncthingChip = find.byKey(const Key('sync_mode_syncthing'));
          await pumpUntilFound(tester, syncthingChip);
          await tester.ensureVisible(syncthingChip);
          await tester.tap(syncthingChip);
          await tester.pump(const Duration(milliseconds: 150));

          final folderField = find.byKey(
            const Key('sync_syncthing_folder_field'),
          );
          await pumpUntilFound(tester, folderField);
          await tester.ensureVisible(folderField);
          await tester.enterText(folderField, sandbox.remoteSyncDir.path);
          await tester.pump(const Duration(milliseconds: 120));

          final syncNowBtn = find.byKey(const Key('sync_syncthing_now_button'));
          await pumpUntilFound(tester, syncNowBtn);
          await tester.ensureVisible(syncNowBtn);
          await tester.tap(syncNowBtn);

          // Wait for manifest.json to appear in remoteSyncDir and sync to finish.
          final remoteManifestFile = File(
            p.join(
              sandbox.remoteSyncDir.path,
              'notebooks',
              createdNotebookId,
              'manifest.json',
            ),
          );
          await pumpUntilCondition(
            tester,
            () =>
                remoteManifestFile.existsSync() &&
                find
                    .byKey(const Key('sync_progress_indicator'))
                    .evaluate()
                    .isEmpty,
            timeout: const Duration(seconds: 25),
            reason: 'Local folder sync did not produce remote manifest.json.',
          );

          // 3. Verify remote folder contents: valid manifest.json, .ink file,
          // and strictly zero .sqlite* files exported.
          final manifestJson = jsonDecode(
            await remoteManifestFile.readAsString(),
          ) as Map<String, Object?>;
          expect(manifestJson['notebookId'], createdNotebookId);
          expect(manifestJson['title'], notebookTitle);

          final remoteFiles = <String>[];
          await for (final entity in sandbox.remoteSyncDir.list(
            recursive: true,
            followLinks: false,
          )) {
            if (entity is File) {
              remoteFiles.add(
                p.relative(entity.path, from: sandbox.remoteSyncDir.path),
              );
            }
          }
          expect(
            remoteFiles.any((f) => f.toLowerCase().endsWith('.ink')),
            isTrue,
            reason: 'Remote sync folder must contain synced .ink page data.',
          );
          expect(
            remoteFiles.any((f) => f.toLowerCase().contains('.sqlite')),
            isFalse,
            reason: 'SQLite databases must never be synced to remote storage.',
          );
        } finally {
          await unmountInkNotesApp(tester);
        }

        // 4. Sync a second isolated client (Client B) against the same remote
        // folder and verify full convergence with 0 conflicts, 0 warnings, 0 errors.
        final clientB = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(
              sandbox.createSecondaryAppDirectories(),
            ),
          ],
        );
        try {
          final remoteProvider = LocalFolderSyncProvider(
            rootDirectory: sandbox.remoteSyncDir,
          );
          final engineB = clientB.read(manifestSyncEngineProvider);

          final firstPull = await engineB.syncWith(remoteProvider);
          expect(firstPull.hasErrors, isFalse);
          expect(firstPull.hasWarnings, isFalse);
          expect(firstPull.conflictsCreated, isEmpty);
          expect(firstPull.downloadedNotebooks, 1);

          final repoB = clientB.read(libraryRepositoryProvider);
          final pulledNotebook = await repoB.getNotebook(createdNotebookId);
          expect(pulledNotebook, isNotNull);
          expect(pulledNotebook!.title, notebookTitle);

          final pulledPages = await repoB.getActivePages(createdNotebookId);
          expect(pulledPages.length, 1);
          final pulledStrokes = await repoB.loadPageInk(pulledPages.single);
          expect(pulledStrokes.length, 1);
          expect(pulledStrokes.single.points.length, createdPointCount);

          // Second sync pass on Client B must converge cleanly as a no-op.
          final secondPass = await engineB.syncWith(remoteProvider);
          expect(secondPass.hasErrors, isFalse);
          expect(secondPass.hasWarnings, isFalse);
          expect(secondPass.conflictsCreated, isEmpty);
          expect(secondPass.uploadedNotebooks, 0);
          expect(secondPass.downloadedNotebooks, 0);
        } finally {
          await clientB.read(localDatabaseProvider).close();
          clientB.dispose();
        }
      },
    );
  });
}
