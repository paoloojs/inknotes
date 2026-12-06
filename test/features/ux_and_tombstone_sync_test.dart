import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/domain/page_record.dart';
import 'package:ink_notes/features/library/presentation/library_screen.dart';
import 'package:ink_notes/features/library/presentation/widgets/create_speed_dial_fab.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/inkpack_service.dart';
import 'package:ink_notes/features/sync/data/local_folder_sync_provider.dart';
import 'package:ink_notes/features/sync/data/manifest_sync_engine.dart';
import 'package:ink_notes/features/sync/data/sync_preferences_store.dart';
import 'package:ink_notes/features/sync/domain/notebook_tombstone.dart';
import 'package:ink_notes/features/sync/presentation/widgets/sync_settings_dialog.dart';
import 'package:ink_notes/features/sync/state/sync_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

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

Stroke _sampleStroke(String id, {double x0 = 18.0, double y0 = 24.0}) {
  return Stroke(
    id: id,
    zIndex: 1,
    style: const StrokeStyle(
      toolType: InkToolType.fountainPen,
      colorArgb: 0xFF1A1D24,
      baseWidth: 2.4,
      opacity: 0.95,
      smoothing: 0.50,
      streamline: 0.0,
      pressureSensitivity: 0.70,
      simulatePressure: true,
      colorFollowsTheme: false,
      lineType: StrokeLineType.solid,
      isUniformShape: false,
    ),
    points: <StrokePoint>[
      StrokePoint(x: x0, y: y0, pressure: 0.5),
      StrokePoint(x: x0 + 40.0, y: y0 + 20.0, pressure: 0.7),
      StrokePoint(x: x0 + 80.0, y: y0 + 12.0, pressure: 0.55),
    ],
  );
}

final class _TestDevice {
  _TestDevice._({
    required this.rootDir,
    required this.dirs,
    required this.db,
    required this.storage,
    required this.repo,
    required this.inkpack,
    required this.syncEngine,
  });

  final Directory rootDir;
  final AppDirectories dirs;
  final LocalDatabase db;
  final PageStorageService storage;
  final LibraryRepository repo;
  final InkpackService inkpack;
  final ManifestSyncEngine syncEngine;

  static Future<_TestDevice> create(String prefix) async {
    final rootDir = await Directory.systemTemp.createTemp(prefix);
    final dirs = AppDirectories(overrideRootDir: rootDir);
    final db = LocalDatabase.forTesting(NativeDatabase.memory());
    final storage = PageStorageService(directories: dirs);
    final repo = LibraryRepository(database: db, storage: storage);
    final inkpack = InkpackService(repository: repo, storage: storage);
    final syncEngine = ManifestSyncEngine(repository: repo, storage: storage);
    return _TestDevice._(
      rootDir: rootDir,
      dirs: dirs,
      db: db,
      storage: storage,
      repo: repo,
      inkpack: inkpack,
      syncEngine: syncEngine,
    );
  }

  Future<void> dispose() async {
    await db.close();
    await _deleteTempDirSafely(rootDir);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('Group 1: Google Drive Auto-Disconnect on Scope Change', () {
    test(
      'SyncPreferencesNotifier clears session tokens when Drive scope changes while connected',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'inknotes_gdrive_scope_unit_',
        );
        addTearDown(() => _deleteTempDirSafely(tempDir));

        final dirs = AppDirectories(overrideRootDir: tempDir);
        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(dirs),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(syncPreferencesProvider.notifier);
        final sampleTokens = GoogleDriveTokens(
          accessToken: 'ya29.test-token',
          refreshToken: '1//test-refresh',
          expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
          scope: GoogleDriveScope.appDataFolder,
        );
        notifier.setSessionGoogleDriveTokens(sampleTokens);
        expect(container.read(googleDriveSessionTokensProvider), isNotNull);

        // Updating without changing scope keeps session tokens active.
        await notifier.setGoogleDriveConfig(
          scope: GoogleDriveScope.appDataFolder,
          clientId: 'client-123',
        );
        expect(container.read(googleDriveSessionTokensProvider), isNotNull);

        // Changing scope automatically disconnects session tokens.
        await notifier.setGoogleDriveConfig(
          scope: GoogleDriveScope.driveFile,
        );
        expect(container.read(googleDriveSessionTokensProvider), isNull);
        expect(
          container.read(syncPreferencesProvider).googleDriveScope,
          GoogleDriveScope.driveFile,
        );
      },
    );

    testWidgets(
      'SyncSettingsDialog disconnects Drive, reverts connect CTA, and shows warning when switching scope while connected',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync(
          'inknotes_gdrive_scope_widget_',
        );
        final dirs = AppDirectories(overrideRootDir: tempDir);
        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);

        // Seed preferences with Google Drive mode + appDataFolder scope.
        await tester.runAsync(() async {
          final store = SyncPreferencesStore(
            directories: dirs,
            storage: storage,
          );
          await store.save(
            const SyncPreferences(
              mode: SyncMode.googleDrive,
              googleDriveScope: GoogleDriveScope.appDataFolder,
              googleDriveClientId: 'test-client-id',
            ),
          );
        });

        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(dirs),
            localDatabaseProvider.overrideWithValue(db),
            pageStorageServiceProvider.overrideWithValue(storage),
            libraryRepositoryProvider.overrideWithValue(repo),
            autoBackupTriggerProvider.overrideWith((ref) async => null),
            screenWakeLockServiceProvider.overrideWithValue(
              const NoopScreenWakeLockService(),
            ),
          ],
        );

        addTearDown(() async {
          container.dispose();
          await _deleteTempDirSafely(tempDir);
        });

        await tester.binding.setSurfaceSize(const Size(1024, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(
              localeOverride: Locale('en'),
              home: Scaffold(body: SyncSettingsDialog()),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Ensure Google Drive mode is active and simulate an active session.
        await tester.runAsync(() async {
          await container
              .read(syncPreferencesProvider.notifier)
              .setMode(SyncMode.googleDrive);
          await container
              .read(syncPreferencesProvider.notifier)
              .setGoogleDriveConfig(
                scope: GoogleDriveScope.appDataFolder,
                clientId: 'test-client-id',
              );
        });
        container
            .read(syncPreferencesProvider.notifier)
            .setSessionGoogleDriveTokens(
          GoogleDriveTokens(
            accessToken: 'ya29.active-session',
            refreshToken: '1//refresh',
            expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
            scope: GoogleDriveScope.appDataFolder,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          find.byKey(const Key('sync_gdrive_disconnect_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('sync_gdrive_connect_button')),
          findsNothing,
        );

        // Switch scope to drive.file -> must auto-disconnect & prompt reconnect.
        final driveFileChip = find.byKey(const Key('sync_gdrive_scope_file'));
        await tester.ensureVisible(driveFileChip);
        await tester.tap(driveFileChip);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(container.read(googleDriveSessionTokensProvider), isNull);
        expect(
          find.byKey(const Key('sync_gdrive_connect_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('sync_gdrive_disconnect_button')),
          findsNothing,
        );

        final ctx = tester.element(find.byType(SyncSettingsDialog));
        final l10n = AppLocalizations.of(ctx)!;
        expect(find.byKey(const Key('sync_status_banner')), findsOneWidget);
        expect(find.text(l10n.syncGDriveScopeChangedReconnect), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(db.close);
      },
    );
  });

  group('Group 2: Speed-Dial FAB .inkpack Import', () {
    testWidgets(
      'CreateSpeedDialFab reveals Import backup (.inkpack) item and invokes callback',
      (tester) async {
        var importTapped = false;

        await tester.pumpWidget(
          ProviderScope(
            child: InkNotesApp(
              localeOverride: const Locale('en'),
              home: Scaffold(
                body: Stack(
                  children: [
                    CreateSpeedDialFab(
                      isBusy: false,
                      onCreateNotebook: () {},
                      onCreateWhiteboard: () {},
                      onImportPdf: () {},
                      onImportInkpack: () => importTapped = true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('speed_dial_fab_button')));
        await tester.pumpAndSettle();

        final ctx = tester.element(find.byType(CreateSpeedDialFab));
        final l10n = AppLocalizations.of(ctx)!;

        final importAction = find.byKey(const Key('speed_dial_import_inkpack'));
        expect(importAction, findsOneWidget);
        expect(find.text(l10n.speedDialImportInkpack), findsOneWidget);

        await tester.tap(importAction);
        await tester.pumpAndSettle();

        expect(importTapped, isTrue);
      },
    );

    testWidgets(
      'LibraryScreen imports a real .inkpack archive directly from Speed-Dial FAB and shows confirmation SnackBar',
      (tester) async {
        // 1. Export a real .inkpack archive from a source device.
        final archiveDir = Directory.systemTemp.createTempSync(
          'inknotes_fab_import_zip_',
        );
        final archivePath = p.join(archiveDir.path, 'backup.inkpack');

        await tester.runAsync(() async {
          final sourceDevice = await _TestDevice.create(
            'inknotes_fab_import_src_',
          );
          try {
            final nb = await sourceDevice.repo.createNotebook(
              title: 'Thermodynamics Backup',
            );
            final pages = await sourceDevice.repo.getActivePages(nb.id);
            await sourceDevice.repo.savePageInk(
              notebookId: nb.id,
              pageId: pages.first.id,
              strokes: <Stroke>[_sampleStroke('s_fab_1')],
            );
            await sourceDevice.inkpack.exportFullLibraryToInkpack(
              destinationFilePath: archivePath,
            );
          } finally {
            await sourceDevice.dispose();
          }
        });

        // 2. Mount a fresh target LibraryScreen with injected file picker.
        final targetRoot = Directory.systemTemp.createTempSync(
          'inknotes_fab_import_dst_',
        );
        final targetDirs = AppDirectories(overrideRootDir: targetRoot);
        final targetDb = LocalDatabase.forTesting(NativeDatabase.memory());
        final targetStorage = PageStorageService(directories: targetDirs);
        final targetRepo = LibraryRepository(
          database: targetDb,
          storage: targetStorage,
        );

        addTearDown(() async {
          await _deleteTempDirSafely(targetRoot);
          await _deleteTempDirSafely(archiveDir);
        });

        await tester.binding.setSurfaceSize(const Size(1280, 820));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        var pickerCalled = false;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(targetDirs),
              localDatabaseProvider.overrideWithValue(targetDb),
              pageStorageServiceProvider.overrideWithValue(targetStorage),
              libraryRepositoryProvider.overrideWithValue(targetRepo),
              autoBackupTriggerProvider.overrideWith((ref) async => null),
              screenWakeLockServiceProvider.overrideWithValue(
                const NoopScreenWakeLockService(),
              ),
            ],
            child: InkNotesApp(
              localeOverride: const Locale('en'),
              home: LibraryScreen(
                importInkpackFilePicker: () async {
                  pickerCalled = true;
                  return archivePath;
                },
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Open Speed-Dial FAB and tap Import backup (.inkpack).
        await tester.tap(find.byKey(const Key('speed_dial_fab_button')));
        await tester.pumpAndSettle();

        final ctx = tester.element(find.byType(LibraryScreen));
        final l10n = AppLocalizations.of(ctx)!;

        await tester.tap(find.byKey(const Key('speed_dial_import_inkpack')));
        await tester.pump();
        expect(pickerCalled, isTrue);

        // Pump real I/O + FakeAsync frames until the import finishes and the
        // confirmation SnackBar is displayed.
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 25));
          if (find.text(l10n.syncImportSuccess(1, 1)).evaluate().isNotEmpty) {
            break;
          }
        }

        expect(find.text(l10n.syncImportSuccess(1, 1)), findsOneWidget);
        expect(find.text('Thermodynamics Backup'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(targetDb.close);
      },
    );
  });

  group('Group 3: Tombstone Sync Propagation', () {
    test(
      'Device A deletes notebook -> sync removes remote files + uploads tombstone -> second sync does NOT re-download',
      () async {
        final deviceA = await _TestDevice.create('inknotes_tomb_a_');
        final sharedRemoteDir = await Directory.systemTemp.createTemp(
          'inknotes_tomb_remote_1_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await _deleteTempDirSafely(sharedRemoteDir);
        });

        final provider = LocalFolderSyncProvider(rootDirectory: sharedRemoteDir);

        // 1. Create notebook on Device A and sync it to remote.
        final nb = await deviceA.repo.createNotebook(title: 'Ephemeral Notes');
        final pages = await deviceA.repo.getActivePages(nb.id);
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: pages.first.id,
          strokes: <Stroke>[_sampleStroke('s1')],
        );

        final firstSync = await deviceA.syncEngine.syncWith(provider);
        expect(firstSync.hasErrors, isFalse);
        expect(firstSync.uploadedNotebooks, 1);
        expect(firstSync.deletedNotebooks, 0);

        final remoteManifestPath = PageStorageService.relativeManifestPath(nb.id);
        final remoteInkPath = PageStorageService.relativeInkPath(
          nb.id,
          pages.first.id,
        );
        expect(await provider.downloadFile(remoteManifestPath), isNotNull);
        expect(await provider.downloadFile(remoteInkPath), isNotNull);

        // 2. Permanently delete notebook on Device A (records persistent tombstone).
        final deleteTimeUtc = DateTime.now().toUtc().add(
          const Duration(seconds: 2),
        );
        await deviceA.repo.purgeNotebook(nb.id, deletedAtUtc: deleteTimeUtc);

        final localTombstones = await deviceA.repo.tombstoneStore.loadAll();
        expect(localTombstones.containsKey(nb.id), isTrue);

        // 3. Sync Device A -> remote notebook files deleted & tombstone uploaded.
        final deleteSync = await deviceA.syncEngine.syncWith(provider);
        expect(deleteSync.hasErrors, isFalse);
        expect(deleteSync.deletedNotebooks, 1);
        expect(deleteSync.downloadedNotebooks, 0);

        expect(await provider.downloadFile(remoteManifestPath), isNull);
        expect(await provider.downloadFile(remoteInkPath), isNull);

        final tombstonePath = NotebookTombstone.remotePathFor(nb.id);
        final remoteTombstoneBytes = await provider.downloadFile(tombstonePath);
        expect(remoteTombstoneBytes, isNotNull);

        // 4. Sync Device A again -> notebook is NOT re-downloaded, no extra deletions.
        final secondSync = await deviceA.syncEngine.syncWith(provider);
        expect(secondSync.hasErrors, isFalse);
        expect(secondSync.downloadedNotebooks, 0);
        expect(secondSync.uploadedNotebooks, 0);
        expect(secondSync.deletedNotebooks, 0);
        expect(await deviceA.repo.getAllActiveNotebooks(), isEmpty);
      },
    );

    test(
      'Remote tombstone propagates to Device B with an older local copy and moves it safely to local Trash',
      () async {
        final deviceA = await _TestDevice.create('inknotes_tomb_b1_a_');
        final deviceB = await _TestDevice.create('inknotes_tomb_b1_b_');
        final sharedRemoteDir = await Directory.systemTemp.createTemp(
          'inknotes_tomb_remote_2_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await deviceB.dispose();
          await _deleteTempDirSafely(sharedRemoteDir);
        });

        final provider = LocalFolderSyncProvider(rootDirectory: sharedRemoteDir);

        // 1. Device A creates notebook -> syncs -> Device B downloads it.
        final nb = await deviceA.repo.createNotebook(title: 'Shared Lecture');
        final pagesA = await deviceA.repo.getActivePages(nb.id);
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: pagesA.first.id,
          strokes: <Stroke>[_sampleStroke('s_shared')],
        );

        await deviceA.syncEngine.syncWith(provider);
        final bInitial = await deviceB.syncEngine.syncWith(provider);
        expect(bInitial.downloadedNotebooks, 1);
        expect((await deviceB.repo.getAllActiveNotebooks()).length, 1);

        // 2. Device A permanently deletes the notebook and syncs tombstone to remote.
        final deleteTimeUtc = DateTime.now().toUtc().add(
          const Duration(seconds: 5),
        );
        await deviceA.repo.purgeNotebook(nb.id, deletedAtUtc: deleteTimeUtc);
        final aDeleteSync = await deviceA.syncEngine.syncWith(provider);
        expect(aDeleteSync.deletedNotebooks, 1);

        // 3. Device B syncs -> older local copy is moved to local Trash (NOT
        //    permanently purged) and tombstone is recorded locally.
        final bDeleteSync = await deviceB.syncEngine.syncWith(provider);
        expect(bDeleteSync.hasErrors, isFalse);
        expect(bDeleteSync.deletedNotebooks, 1);
        expect(bDeleteSync.uploadedNotebooks, 0);
        expect(bDeleteSync.downloadedNotebooks, 0);
        expect(await deviceB.repo.getAllActiveNotebooks(), isEmpty);

        final trashedRecord = await deviceB.repo.getNotebook(nb.id);
        expect(trashedRecord, isNotNull);
        expect(trashedRecord!.isDeleted, isTrue);
        expect(trashedRecord.deletedAt, isNotNull);

        final trashedNotebooks = await deviceB.repo.getTrashedNotebooks();
        expect(trashedNotebooks.map((n) => n.id), <String>[nb.id]);

        final trashItems = await deviceB.repo.watchTrashItems().first;
        expect(
          trashItems.any(
            (item) => item.id == nb.id && item.kind == TrashItemKind.notebook,
          ),
          isTrue,
        );

        // On-disk page files and ink data remain completely intact in Trash.
        final bPagesInTrash = await deviceB.repo.getActivePages(nb.id);
        expect(bPagesInTrash, hasLength(1));
        final inkFile = await deviceB.storage.resolveFile(
          bPagesInTrash.single.inkFileRelPath,
        );
        expect(await inkFile.exists(), isTrue);
        final intactStrokes = await deviceB.repo.loadPageInk(
          bPagesInTrash.single,
        );
        expect(intactStrokes.map((s) => s.id), <String>['s_shared']);

        final bTombstones = await deviceB.repo.tombstoneStore.loadAll();
        expect(bTombstones.containsKey(nb.id), isTrue);

        // 4. Subsequent sync on Device B is a clean no-op: no errors, no
        //    re-upload as active, and notebook remains safely in local Trash.
        final bFollowUp = await deviceB.syncEngine.syncWith(provider);
        expect(bFollowUp.hasErrors, isFalse);
        expect(bFollowUp.deletedNotebooks, 0);
        expect(bFollowUp.uploadedNotebooks, 0);
        expect(bFollowUp.downloadedNotebooks, 0);
        expect(await deviceB.repo.getAllActiveNotebooks(), isEmpty);
        expect((await deviceB.repo.getNotebook(nb.id))?.isDeleted, isTrue);
        expect(
          await provider.downloadFile(
            PageStorageService.relativeManifestPath(nb.id),
          ),
          isNull,
        );
      },
    );

    test(
      'Restoring a remote-tombstoned notebook from local Trash recovers all pages/strokes and survives subsequent sync',
      () async {
        final deviceA = await _TestDevice.create('inknotes_tomb_restore_a_');
        final deviceB = await _TestDevice.create('inknotes_tomb_restore_b_');
        final sharedRemoteDir = await Directory.systemTemp.createTemp(
          'inknotes_tomb_remote_restore_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await deviceB.dispose();
          await _deleteTempDirSafely(sharedRemoteDir);
        });

        final provider = LocalFolderSyncProvider(rootDirectory: sharedRemoteDir);

        // 1. Device A creates a 2-page notebook with strokes, syncs to Device B.
        final nb = await deviceA.repo.createNotebook(title: 'Recoverable Notes');
        final page0 = (await deviceA.repo.getActivePages(nb.id)).single;
        final page1 = await deviceA.repo.insertPage(
          notebookId: nb.id,
          pageIndex: 1,
        );
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: page0.id,
          strokes: <Stroke>[_sampleStroke('s_page0')],
        );
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: page1.id,
          strokes: <Stroke>[_sampleStroke('s_page1', x0: 42.0, y0: 58.0)],
        );

        await deviceA.syncEngine.syncWith(provider);
        await deviceB.syncEngine.syncWith(provider);

        // 2. Device A permanently deletes the notebook (even with clock slightly
        //    ahead) and syncs tombstone -> Device B moves it to local Trash.
        final deleteTimeUtc = DateTime.now().toUtc().add(
          const Duration(seconds: 5),
        );
        await deviceA.repo.purgeNotebook(nb.id, deletedAtUtc: deleteTimeUtc);
        await deviceA.syncEngine.syncWith(provider);

        final bTrashSync = await deviceB.syncEngine.syncWith(provider);
        expect(bTrashSync.hasErrors, isFalse);
        expect(bTrashSync.deletedNotebooks, 1);
        expect(await deviceB.repo.getAllActiveNotebooks(), isEmpty);
        expect((await deviceB.repo.getNotebook(nb.id))?.isDeleted, isTrue);

        // 3. User on Device B restores the notebook from Trash.
        await deviceB.repo.restoreNotebook(nb.id);

        final activeAfterRestore = await deviceB.repo.getAllActiveNotebooks();
        expect(activeAfterRestore, hasLength(1));
        expect(activeAfterRestore.single.id, nb.id);
        expect(activeAfterRestore.single.title, 'Recoverable Notes');
        expect(activeAfterRestore.single.isDeleted, isFalse);
        expect(await deviceB.repo.getTrashedNotebooks(), isEmpty);
        expect(
          (await deviceB.repo.tombstoneStore.loadAll()).containsKey(nb.id),
          isFalse,
        );

        final restoredPages = await deviceB.repo.getActivePages(nb.id);
        expect(restoredPages, hasLength(2));
        expect(
          (await deviceB.repo.loadPageInk(restoredPages[0])).map((s) => s.id),
          <String>['s_page0'],
        );
        expect(
          (await deviceB.repo.loadPageInk(restoredPages[1])).map((s) => s.id),
          <String>['s_page1'],
        );

        // 4. Subsequent sync on Device B keeps the restored notebook active,
        //    clears the remote tombstone, and re-publishes it to remote.
        final bPostRestoreSync = await deviceB.syncEngine.syncWith(provider);
        expect(bPostRestoreSync.hasErrors, isFalse);
        expect(bPostRestoreSync.deletedNotebooks, 0);
        expect(bPostRestoreSync.uploadedNotebooks, 1);
        expect(
          await provider.downloadFile(NotebookTombstone.remotePathFor(nb.id)),
          isNull,
        );
        expect(
          await provider.downloadFile(
            PageStorageService.relativeManifestPath(nb.id),
          ),
          isNotNull,
        );
      },
    );

    test(
      'Remote tombstone handles a notebook already in local Trash without errors, churn, or re-upload',
      () async {
        final deviceA = await _TestDevice.create('inknotes_tomb_trashed_a_');
        final deviceB = await _TestDevice.create('inknotes_tomb_trashed_b_');
        final sharedRemoteDir = await Directory.systemTemp.createTemp(
          'inknotes_tomb_remote_trashed_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await deviceB.dispose();
          await _deleteTempDirSafely(sharedRemoteDir);
        });

        final provider = LocalFolderSyncProvider(rootDirectory: sharedRemoteDir);

        // 1. Device A creates notebook -> syncs -> Device B downloads it.
        final nb = await deviceA.repo.createNotebook(title: 'Already Trashed');
        final pageA = (await deviceA.repo.getActivePages(nb.id)).single;
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: pageA.id,
          strokes: <Stroke>[_sampleStroke('s_trashed')],
        );

        await deviceA.syncEngine.syncWith(provider);
        await deviceB.syncEngine.syncWith(provider);

        // 2. User on Device B locally moves the notebook to Trash first.
        final firstMove = await deviceB.repo.softDeleteNotebook(nb.id);
        expect(firstMove, isTrue);
        final originalDeletedAt = (await deviceB.repo.getNotebook(nb.id))!.deletedAt;
        expect(originalDeletedAt, isNotNull);

        // Idempotency check: calling softDeleteNotebook again is a clean no-op.
        final secondMove = await deviceB.repo.softDeleteNotebook(nb.id);
        expect(secondMove, isFalse);
        expect(
          (await deviceB.repo.getNotebook(nb.id))!.deletedAt,
          originalDeletedAt,
        );

        // 3. Device A purges the notebook and syncs tombstone to remote.
        final deleteTimeUtc = DateTime.now().toUtc().add(
          const Duration(seconds: 5),
        );
        await deviceA.repo.purgeNotebook(nb.id, deletedAtUtc: deleteTimeUtc);
        await deviceA.syncEngine.syncWith(provider);

        // 4. Device B syncs -> reconciles tombstone cleanly without errors,
        //    duplicates, or re-uploading the trashed notebook.
        final bSync1 = await deviceB.syncEngine.syncWith(provider);
        expect(bSync1.hasErrors, isFalse);
        expect(bSync1.deletedNotebooks, 0);
        expect(bSync1.uploadedNotebooks, 0);
        expect(bSync1.downloadedNotebooks, 0);
        expect(await deviceB.repo.getAllActiveNotebooks(), isEmpty);

        final trashedAfterSync1 = await deviceB.repo.getNotebook(nb.id);
        expect(trashedAfterSync1, isNotNull);
        expect(trashedAfterSync1!.isDeleted, isTrue);
        expect(trashedAfterSync1.deletedAt, originalDeletedAt);
        expect(
          (await deviceB.repo.tombstoneStore.loadAll()).containsKey(nb.id),
          isTrue,
        );

        // On-disk ink file is still preserved while in local Trash.
        final pagesB = await deviceB.repo.getActivePages(nb.id);
        expect(pagesB, hasLength(1));
        expect(
          (await deviceB.repo.loadPageInk(pagesB.single)).map((s) => s.id),
          <String>['s_trashed'],
        );

        // 5. Repeat sync cycle -> still a clean no-op, not re-uploaded as active.
        final bSync2 = await deviceB.syncEngine.syncWith(provider);
        expect(bSync2.hasErrors, isFalse);
        expect(bSync2.deletedNotebooks, 0);
        expect(bSync2.uploadedNotebooks, 0);
        expect(bSync2.downloadedNotebooks, 0);
        expect(
          await provider.downloadFile(
            PageStorageService.relativeManifestPath(nb.id),
          ),
          isNull,
        );
      },
    );

    test(
      'Newer edit on Device B after tombstone deletedAt wins, preserves notebook, clears tombstone, and re-publishes',
      () async {
        final deviceA = await _TestDevice.create('inknotes_tomb_c1_a_');
        final deviceB = await _TestDevice.create('inknotes_tomb_c1_b_');
        final sharedRemoteDir = await Directory.systemTemp.createTemp(
          'inknotes_tomb_remote_3_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await deviceB.dispose();
          await _deleteTempDirSafely(sharedRemoteDir);
        });

        final provider = LocalFolderSyncProvider(rootDirectory: sharedRemoteDir);

        // 1. Create notebook on A, sync to B.
        final nb = await deviceA.repo.createNotebook(title: 'Calculus Draft');
        final pagesA = await deviceA.repo.getActivePages(nb.id);
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: pagesA.first.id,
          strokes: <Stroke>[_sampleStroke('s_orig')],
        );

        await deviceA.syncEngine.syncWith(provider);
        await deviceB.syncEngine.syncWith(provider);

        // 2. Device A deletes the notebook at T = now + 2s and pushes tombstone.
        final deleteTimeUtc = DateTime.now().toUtc().add(
          const Duration(seconds: 2),
        );
        await deviceA.repo.purgeNotebook(nb.id, deletedAtUtc: deleteTimeUtc);
        final aDeleteSync = await deviceA.syncEngine.syncWith(provider);
        expect(aDeleteSync.deletedNotebooks, 1);

        final tombstonePath = NotebookTombstone.remotePathFor(nb.id);
        expect(await provider.downloadFile(tombstonePath), isNotNull);

        // 3. Device B edits the notebook strictly AFTER deleteTimeUtc (T + 15s).
        final bNotebook = (await deviceB.repo.getAllActiveNotebooks()).single;
        final newerEditTimeUtc = deleteTimeUtc.add(const Duration(seconds: 15));
        await deviceB.repo.upsertNotebookRecord(
          bNotebook.copyWith(
            title: 'Calculus Final Edition',
            updatedAt: newerEditTimeUtc,
          ),
        );

        // 4. Device B syncs -> newer edit beats tombstone, re-publishes notebook, removes remote tombstone.
        final bResurrectSync = await deviceB.syncEngine.syncWith(provider);
        expect(bResurrectSync.hasErrors, isFalse);
        expect(bResurrectSync.deletedNotebooks, 0);
        expect(bResurrectSync.uploadedNotebooks, 1);

        final bNotebooksAfter = await deviceB.repo.getAllActiveNotebooks();
        expect(bNotebooksAfter, hasLength(1));
        expect(bNotebooksAfter.single.title, 'Calculus Final Edition');
        expect(await provider.downloadFile(tombstonePath), isNull);
        expect(
          await provider.downloadFile(
            PageStorageService.relativeManifestPath(nb.id),
          ),
          isNotNull,
        );

        // 5. Device A syncs -> sees newer remote notebook > its older local tombstone,
        //    clears its local tombstone and downloads the resurrected notebook.
        final aRehydrateSync = await deviceA.syncEngine.syncWith(provider);
        expect(aRehydrateSync.hasErrors, isFalse);
        expect(aRehydrateSync.downloadedNotebooks, 1);
        expect(aRehydrateSync.deletedNotebooks, 0);

        final aNotebooksAfter = await deviceA.repo.getAllActiveNotebooks();
        expect(aNotebooksAfter, hasLength(1));
        expect(aNotebooksAfter.single.title, 'Calculus Final Edition');
        expect(
          (await deviceA.repo.tombstoneStore.loadAll()).containsKey(nb.id),
          isFalse,
        );
      },
    );

    test(
      'Restoring or recreating a notebook with the same ID removes any stored tombstone',
      () async {
        final device = await _TestDevice.create('inknotes_tomb_clear_');
        addTearDown(() => device.dispose());

        final nb = await device.repo.createNotebook(title: 'Phoenix Notes');
        await device.repo.purgeNotebook(nb.id);

        expect(
          (await device.repo.tombstoneStore.loadAll()).containsKey(nb.id),
          isTrue,
        );

        // Recreate / import active notebook with the same ID.
        await device.repo.upsertNotebookRecord(
          Notebook(
            id: nb.id,
            title: 'Phoenix Notes Restored',
            createdAt: DateTime.now().toUtc(),
            updatedAt: DateTime.now().toUtc(),
          ),
        );

        expect(
          (await device.repo.tombstoneStore.loadAll()).containsKey(nb.id),
          isFalse,
        );
      },
    );
  });
}
