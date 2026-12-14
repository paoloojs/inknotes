import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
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
import 'package:ink_notes/features/sync/domain/notebook_manifest.dart';
import 'package:ink_notes/features/sync/domain/notebook_tombstone.dart';
import 'package:ink_notes/features/sync/domain/sync_remote_provider.dart';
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

  group('Group 4: Deterministic HLC Ordering & Clock-Skew Protection', () {
    test(
      'HlcTimestamp serializes cleanly, breaks physical ties via logical counter & nodeId, and decodes legacy manifests/tombstones without HLC',
      () {
        // 1. HlcTimestamp round-trip & total order (physical -> logical -> nodeId).
        const h1 = HlcTimestamp(physicalMs: 1700000000000, logical: 0, nodeId: 'dev-a');
        const h2 = HlcTimestamp(physicalMs: 1700000000000, logical: 1, nodeId: 'dev-a');
        const h3 = HlcTimestamp(physicalMs: 1700000000000, logical: 1, nodeId: 'dev-b');
        const h4 = HlcTimestamp(physicalMs: 1700000000001, logical: 0, nodeId: 'dev-a');

        expect(HlcTimestamp.tryFromJson(h2.toJson()), h2);
        expect(h1.compareTo(h2), lessThan(0));
        expect(h2.compareTo(h3), lessThan(0));
        expect(h3.compareTo(h4), lessThan(0));

        // 2. Monotonic tick & receive with maxPhysicalMs clamping.
        final tickedSameMs = HlcTimestamp.tick(
          nowUtcMs: 1700000000000,
          nodeId: 'dev-a',
          previous: h1,
        );
        expect(tickedSameMs, h2);

        final tickedFutureMs = HlcTimestamp.tick(
          nowUtcMs: 1700000005000,
          nodeId: 'dev-a',
          previous: h2,
        );
        expect(tickedFutureMs.physicalMs, 1700000005000);
        expect(tickedFutureMs.logical, 0);

        final skewedRemote = const HlcTimestamp(
          physicalMs: 1700009999000,
          logical: 4,
          nodeId: 'dev-skewed',
        );
        final clampedReceive = HlcTimestamp.receive(
          nowUtcMs: 1700000000000,
          nodeId: 'dev-local',
          remote: skewedRemote,
          local: h1,
          maxPhysicalMs: 1700000000000,
        );
        expect(clampedReceive.physicalMs, 1700000000000);
        expect(clampedReceive.logical, 5);

        // 3. Backwards-compatible decoding of legacy manifest JSON (no hlc/revision).
        final legacyManifestJson = jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'notebookId': 'nb-legacy-1',
          'title': 'Legacy Notes',
          'createdAt': '2025-01-01T10:00:00.000Z',
          'updatedAt': '2025-01-01T12:00:00.000Z',
          'pages': const <Object?>[],
          'assetHashes': const <String, String>{},
        });
        final parsedLegacyManifest = NotebookManifest.decodeJson(
          legacyManifestJson,
        );
        expect(parsedLegacyManifest.notebookId, 'nb-legacy-1');
        expect(parsedLegacyManifest.hlc, isNull);
        expect(parsedLegacyManifest.revision, isNull);

        // 4. Backwards-compatible decoding of legacy tombstone JSON (no hlc).
        final legacyTombstoneJson = jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'notebookId': 'nb-legacy-1',
          'deletedAtUtcMs': DateTime.utc(2025, 1, 1, 13, 0).millisecondsSinceEpoch,
          'deviceId': 'old-device',
        });
        final parsedLegacyTombstone = NotebookTombstone.decodeJson(
          legacyTombstoneJson,
        );
        expect(parsedLegacyTombstone.notebookId, 'nb-legacy-1');
        expect(parsedLegacyTombstone.hlc, isNull);

        // Fallback ordering works cleanly when comparing legacy payloads.
        expect(
          NotebookManifest.compareManifestToTombstone(
            parsedLegacyManifest,
            parsedLegacyTombstone,
          ),
          lessThan(0),
        );

        // HLC tie-breaking between equal-millisecond manifest & tombstone.
        final equalMs = DateTime.utc(2025, 6, 1, 12, 0).millisecondsSinceEpoch;
        final manifestTie = parsedLegacyManifest.copyWith(
          updatedAt: DateTime.fromMillisecondsSinceEpoch(equalMs, isUtc: true),
          hlc: HlcTimestamp(physicalMs: equalMs, logical: 2, nodeId: 'dev-a'),
          revision: 3,
        );
        final tombstoneTie = NotebookTombstone(
          notebookId: 'nb-legacy-1',
          deletedAtUtcMs: equalMs,
          deviceId: 'dev-b',
          hlc: HlcTimestamp(physicalMs: equalMs, logical: 1, nodeId: 'dev-b'),
        );
        expect(
          NotebookManifest.compareManifestToTombstone(manifestTie, tombstoneTie),
          greaterThan(0),
        );

        // Re-encoding with HLC & revision round-trips losslessly.
        final roundTrippedManifest = NotebookManifest.decodeJson(
          manifestTie.encodeJson(),
        );
        expect(roundTrippedManifest.hlc, manifestTie.hlc);
        expect(roundTrippedManifest.revision, 3);

        final roundTrippedTombstone = NotebookTombstone.decodeJson(
          tombstoneTie.encodeJson(),
        );
        expect(roundTrippedTombstone.hlc, tombstoneTie.hlc);
      },
    );

    test(
      'Future-skewed remote tombstone (>5 min ahead) emits SyncWarning + LocalLogService WARN and does NOT trash active local notebook',
      () async {
        final deviceB = await _TestDevice.create('inknotes_skew_tomb_b_');
        final sharedRemoteDir = await Directory.systemTemp.createTemp(
          'inknotes_skew_tomb_remote_',
        );
        final logRoot = await Directory.systemTemp.createTemp(
          'inknotes_skew_tomb_logs_',
        );
        addTearDown(() async {
          await deviceB.dispose();
          await _deleteTempDirSafely(sharedRemoteDir);
          await _deleteTempDirSafely(logRoot);
        });

        final fixedNow = DateTime.utc(2026, 6, 15, 12, 0, 0);
        final logger = LocalLogService(
          rootDirectory: logRoot,
          clock: () => fixedNow,
        );
        final engine = ManifestSyncEngine(
          repository: deviceB.repo,
          storage: deviceB.storage,
          clock: () => fixedNow,
          maxClockSkew: const Duration(minutes: 5),
          logger: logger,
          nodeId: 'device-b',
        );
        final provider = LocalFolderSyncProvider(rootDirectory: sharedRemoteDir);

        // Device B has an active notebook with valuable ink strokes.
        final nb = await deviceB.repo.createNotebook(title: 'Important Thesis');
        final page = (await deviceB.repo.getActivePages(nb.id)).single;
        await deviceB.repo.savePageInk(
          notebookId: nb.id,
          pageId: page.id,
          strokes: <Stroke>[_sampleStroke('thesis-stroke-1')],
        );

        // A remote device with a clock +20 minutes in the future uploads a
        // tombstone for this notebook.
        final skewedDeleteMs =
            fixedNow.add(const Duration(minutes: 20)).millisecondsSinceEpoch;
        final skewedTombstone = NotebookTombstone(
          notebookId: nb.id,
          deletedAtUtcMs: skewedDeleteMs,
          deviceId: 'skewed-device',
          hlc: HlcTimestamp(
            physicalMs: skewedDeleteMs,
            logical: 0,
            nodeId: 'skewed-device',
          ),
        );
        await provider.uploadFile(
          NotebookTombstone.remotePathFor(nb.id),
          Uint8List.fromList(utf8.encode(skewedTombstone.encodeJson())),
        );

        final report = await engine.syncWith(provider);
        expect(report.hasErrors, isFalse);
        expect(report.deletedNotebooks, 0);
        expect(report.hasWarnings, isTrue);
        expect(report.clockSkewWarningsCount, 1);
        expect(
          report.warnings.single.kind,
          SyncWarningKind.clockSkewTombstone,
        );
        expect(report.warnings.single.notebookId, nb.id);

        // LocalLogService recorded a WARN entry for the clock skew.
        final logText = await logger.readLogs();
        expect(logText, contains('[WARN]'));
        expect(logText, contains('Clock skew detected'));
        expect(logText, contains(nb.id));

        // Active local notebook & strokes remain completely intact (NOT trashed).
        final activeNotebooks = await deviceB.repo.getAllActiveNotebooks();
        expect(activeNotebooks, hasLength(1));
        expect(activeNotebooks.single.id, nb.id);
        expect(await deviceB.repo.getTrashedNotebooks(), isEmpty);
        final intactStrokes = await deviceB.repo.loadPageInk(
          (await deviceB.repo.getActivePages(nb.id)).single,
        );
        expect(intactStrokes.map((s) => s.id), <String>['thesis-stroke-1']);

        // Local tombstone store was NOT poisoned by the future-skewed tombstone.
        expect(
          (await deviceB.repo.tombstoneStore.loadAll()).containsKey(nb.id),
          isFalse,
        );
      },
    );

    test(
      'Future-skewed remote manifest (>5 min ahead) warns, logs WARN, protects local page as conflict instead of blind overwrite, and clamps committed HLC',
      () async {
        final deviceA = await _TestDevice.create('inknotes_skew_mf_a_');
        final deviceB = await _TestDevice.create('inknotes_skew_mf_b_');
        final sharedRemoteDir = await Directory.systemTemp.createTemp(
          'inknotes_skew_mf_remote_',
        );
        final logRoot = await Directory.systemTemp.createTemp(
          'inknotes_skew_mf_logs_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await deviceB.dispose();
          await _deleteTempDirSafely(sharedRemoteDir);
          await _deleteTempDirSafely(logRoot);
        });

        final fixedNow = DateTime.utc(2026, 6, 15, 12, 0, 0);
        final skewedFuture = fixedNow.add(const Duration(minutes: 30));

        final loggerB = LocalLogService(
          rootDirectory: logRoot,
          clock: () => fixedNow,
        );
        final engineA = ManifestSyncEngine(
          repository: deviceA.repo,
          storage: deviceA.storage,
          clock: () => fixedNow,
          nodeId: 'device-a',
        );
        final engineB = ManifestSyncEngine(
          repository: deviceB.repo,
          storage: deviceB.storage,
          clock: () => fixedNow,
          maxClockSkew: const Duration(minutes: 5),
          logger: loggerB,
          nodeId: 'device-b',
        );
        final provider = LocalFolderSyncProvider(rootDirectory: sharedRemoteDir);

        // 1. Create baseline notebook on A, sync to B (both at fixedNow).
        final nb = await deviceA.repo.createNotebook(title: 'Lab Report');
        final page = (await deviceA.repo.getActivePages(nb.id)).single;
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: page.id,
          strokes: <Stroke>[_sampleStroke('baseline-stroke')],
        );
        await engineA.syncWith(provider);
        await engineB.syncWith(provider);

        // 2. Device A edits the page and uploads a manifest stamped +30 minutes
        //    in the future (simulating a severely skewed remote device).
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: page.id,
          strokes: <Stroke>[_sampleStroke('skewed-remote-stroke', x0: 90)],
        );
        final nbA = (await deviceA.repo.getNotebook(nb.id))!;
        await deviceA.repo.upsertNotebookRecord(
          nbA.copyWith(title: 'Skewed Remote Title', updatedAt: skewedFuture),
        );
        await engineA.syncWith(provider);

        // Verify the remote manifest indeed carries the +30 min timestamp.
        final remoteManifestBytes = await provider.downloadFile(
          PageStorageService.relativeManifestPath(nb.id),
        );
        final remoteManifest = NotebookManifest.decodeJson(
          utf8.decode(remoteManifestBytes!),
        );
        expect(
          remoteManifest.maxPhysicalUtcMs,
          greaterThanOrEqualTo(skewedFuture.millisecondsSinceEpoch - 1000),
        );

        // 3. Device B syncs -> MUST detect clock skew, log WARN, NOT overwrite
        //    local title or local page in-place, create non-destructive
        //    [Conflict] copy, and clamp committed HLC to <= fixedNow.
        final reportB = await engineB.syncWith(provider);
        expect(reportB.hasErrors, isFalse);
        expect(reportB.hasWarnings, isTrue);
        expect(reportB.clockSkewWarningsCount, 1);
        expect(
          reportB.warnings.single.kind,
          SyncWarningKind.clockSkewManifest,
        );
        expect(reportB.conflictsCreated, hasLength(1));

        final logText = await loggerB.readLogs();
        expect(logText, contains('[WARN]'));
        expect(logText, contains('Clock skew detected'));

        // Local notebook title was protected against silent overwrite.
        final nbBAfter = (await deviceB.repo.getNotebook(nb.id))!;
        expect(nbBAfter.title, 'Lab Report');

        // Local original page still contains baseline-stroke untouched, while
        // remote strokes are preserved in the [Conflict] copy.
        final pagesB = await deviceB.repo.getActivePages(nb.id);
        expect(pagesB, hasLength(2));
        final origPageB = pagesB.firstWhere((p) => p.id == page.id);
        expect(
          (await deviceB.repo.loadPageInk(origPageB)).map((s) => s.id),
          <String>['baseline-stroke'],
        );
        final conflictPageB = pagesB.firstWhere(
          (p) => p.id == reportB.conflictsCreated.single.conflictPageId,
        );
        expect(
          (await deviceB.repo.loadPageInk(conflictPageB)).map((s) => s.id),
          <String>['skewed-remote-stroke'],
        );

        // Committed canonical manifest HLC was clamped (not poisoned by +30m).
        final savedState = await SyncStateStore(storage: deviceB.storage).load();
        final committedManifest = savedState[nb.id]!;
        expect(committedManifest.hlc, isNotNull);
        expect(
          committedManifest.hlc!.physicalMs,
          lessThanOrEqualTo(fixedNow.millisecondsSinceEpoch),
        );
      },
    );
  });

  group('Group 5: Safe Tombstone Ordering & Conservative Retention Pruning', () {
    test(
      'Tombstone upload strictly precedes every remote deleteFile call for the deleted notebook',
      () async {
        final deviceA = await _TestDevice.create('inknotes_tomb_order_a_');
        final sharedRemoteDir = await Directory.systemTemp.createTemp(
          'inknotes_tomb_order_remote_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await _deleteTempDirSafely(sharedRemoteDir);
        });

        final baseProvider = LocalFolderSyncProvider(
          rootDirectory: sharedRemoteDir,
        );

        // 1. Create a 2-page notebook with strokes on Device A and upload it.
        final nb = await deviceA.repo.createNotebook(title: 'Ordered Delete');
        final p1 = (await deviceA.repo.getActivePages(nb.id)).single;
        final p2 = await deviceA.repo.insertPage(
          notebookId: nb.id,
          pageIndex: 1,
        );
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: p1.id,
          strokes: <Stroke>[_sampleStroke('ord-s1')],
        );
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: p2.id,
          strokes: <Stroke>[_sampleStroke('ord-s2', x0: 50)],
        );

        final uploadReport = await deviceA.syncEngine.syncWith(baseProvider);
        expect(uploadReport.hasErrors, isFalse);
        expect(uploadReport.uploadedNotebooks, 1);

        // 2. Permanently delete notebook on A and sync via recording wrapper.
        final deleteTimeUtc = DateTime.now().toUtc().add(
          const Duration(seconds: 3),
        );
        await deviceA.repo.purgeNotebook(nb.id, deletedAtUtc: deleteTimeUtc);

        final ops = <({String op, String path})>[];
        final recordingProvider = _TombstoneOrderRecordingProvider(
          delegate: baseProvider,
          ops: ops,
        );

        final deleteReport = await deviceA.syncEngine.syncWith(recordingProvider);
        expect(deleteReport.hasErrors, isFalse);
        expect(deleteReport.deletedNotebooks, 1);

        final tombstonePath = NotebookTombstone.remotePathFor(nb.id);
        final tombstoneUploadIdx = ops.indexWhere(
          (e) => e.op == 'upload' && e.path == tombstonePath,
        );
        expect(
          tombstoneUploadIdx,
          greaterThanOrEqualTo(0),
          reason: 'Expected tombstone upload for $tombstonePath',
        );

        final notebookDeleteIndices = <int>[
          for (var i = 0; i < ops.length; i++)
            if (ops[i].op == 'delete' &&
                ops[i].path.startsWith('notebooks/${nb.id}/'))
              i,
        ];
        expect(
          notebookDeleteIndices,
          hasLength(greaterThanOrEqualTo(3)),
          reason: 'Expected manifest + both page .ink deletes',
        );
        for (final deleteIdx in notebookDeleteIndices) {
          expect(
            tombstoneUploadIdx,
            lessThan(deleteIdx),
            reason:
                'Tombstone upload ($tombstoneUploadIdx) must strictly precede '
                'remote delete ($deleteIdx: ${ops[deleteIdx].path})',
          );
        }
      },
    );

    test(
      'Conservative tombstone pruning retains <=90d tombstones, cleans files before pruning >90d, and prunes expired tombstones once both sides are empty',
      () async {
        final deviceA = await _TestDevice.create('inknotes_tomb_prune_a_');
        final sharedRemoteDir = await Directory.systemTemp.createTemp(
          'inknotes_tomb_prune_remote_',
        );
        final logDir = await Directory.systemTemp.createTemp(
          'inknotes_tomb_prune_logs_',
        );
        addTearDown(() async {
          await deviceA.dispose();
          await _deleteTempDirSafely(sharedRemoteDir);
          await _deleteTempDirSafely(logDir);
        });

        var currentNow = DateTime.utc(2026, 1, 1, 12, 0, 0);
        final logger = LocalLogService(
          rootDirectory: logDir,
          clock: () => currentNow,
        );
        final engine = ManifestSyncEngine(
          repository: deviceA.repo,
          storage: deviceA.storage,
          clock: () => currentNow,
          tombstoneRetention: const Duration(days: 90),
          logger: logger,
          nodeId: 'prune-dev-a',
        );
        final provider = LocalFolderSyncProvider(rootDirectory: sharedRemoteDir);

        // 1. Create & sync notebook at Day 0, then purge it at Day 0 + 10s.
        final nb = await deviceA.repo.createNotebook(title: 'Old Lecture');
        final page = (await deviceA.repo.getActivePages(nb.id)).single;
        await deviceA.repo.savePageInk(
          notebookId: nb.id,
          pageId: page.id,
          strokes: <Stroke>[_sampleStroke('old-s1')],
        );
        expect((await engine.syncWith(provider)).hasErrors, isFalse);

        final deleteTime = currentNow.add(const Duration(seconds: 10));
        await deviceA.repo.purgeNotebook(nb.id, deletedAtUtc: deleteTime);
        final tombstonePath = NotebookTombstone.remotePathFor(nb.id);

        // 2. Jump directly to Day 91 while remote files STILL EXIST:
        //    tombstone must NOT be pruned prematurely — it must first upload
        //    the tombstone and delete remote files.
        currentNow = deleteTime.add(const Duration(days: 91));
        final cleanupSync = await engine.syncWith(provider);
        expect(cleanupSync.hasErrors, isFalse);
        expect(cleanupSync.deletedNotebooks, 1);
        expect(
          await provider.downloadFile(
            PageStorageService.relativeManifestPath(nb.id),
          ),
          isNull,
        );
        expect(await provider.downloadFile(tombstonePath), isNotNull);
        expect(
          (await deviceA.repo.tombstoneStore.loadAll()).containsKey(nb.id),
          isTrue,
        );

        // 3. Verify 89-day-old tombstone is NOT pruned (even when empty).
        currentNow = deleteTime.add(const Duration(days: 89));
        final withinRetentionSync = await engine.syncWith(provider);
        expect(withinRetentionSync.hasErrors, isFalse);
        expect(await provider.downloadFile(tombstonePath), isNotNull);
        expect(
          (await deviceA.repo.tombstoneStore.loadAll()).containsKey(nb.id),
          isTrue,
        );

        // 4. Advance to Day 91 with zero local/remote files remaining ->
        //    tombstone IS conservatively pruned from both local store & remote.
        currentNow = deleteTime.add(const Duration(days: 91));
        final pruneSync = await engine.syncWith(provider);
        expect(pruneSync.hasErrors, isFalse);
        expect(pruneSync.deletedNotebooks, 0);
        expect(await provider.downloadFile(tombstonePath), isNull);
        expect(
          (await deviceA.repo.tombstoneStore.loadAll()).containsKey(nb.id),
          isFalse,
        );

        final logs = await logger.readLogs();
        expect(logs, contains('Conservatively pruned expired tombstone'));
        expect(logs, contains(nb.id));
      },
    );
  });
}

final class _TombstoneOrderRecordingProvider implements SyncRemoteProvider {
  _TombstoneOrderRecordingProvider({
    required this.delegate,
    required this.ops,
  });

  final SyncRemoteProvider delegate;
  final List<({String op, String path})> ops;

  @override
  String get providerId => delegate.providerId;

  @override
  Future<SyncConnectionResult> testConnection() => delegate.testConnection();

  @override
  Future<List<SyncRemoteFile>> listFiles({String prefix = ''}) =>
      delegate.listFiles(prefix: prefix);

  @override
  Future<Uint8List?> downloadFile(String relativePath) =>
      delegate.downloadFile(relativePath);

  @override
  Future<void> uploadFile(String relativePath, Uint8List bytes) async {
    ops.add((op: 'upload', path: relativePath));
    await delegate.uploadFile(relativePath, bytes);
  }

  @override
  Future<void> deleteFile(String relativePath) async {
    ops.add((op: 'delete', path: relativePath));
    await delegate.deleteFile(relativePath);
  }
}
