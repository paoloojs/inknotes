// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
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
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/local_folder_sync_provider.dart';
import 'package:ink_notes/features/sync/data/manifest_sync_engine.dart';
import 'package:ink_notes/features/sync/data/sync_preferences_store.dart';
import 'package:ink_notes/features/sync/presentation/widgets/sections/sync_status_and_progress_section.dart';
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

Stroke _sampleStroke(String id, {double x0 = 16.0, double y0 = 20.0}) => Stroke(
  id: id,
  zIndex: 1,
  style: const StrokeStyle(
    toolType: InkToolType.fountainPen,
    colorArgb: 0xFF1A1D24,
    baseWidth: 2.2,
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
    StrokePoint(x: x0 + 36.0, y: y0 + 18.0, pressure: 0.65),
    StrokePoint(x: x0 + 72.0, y: y0 + 10.0, pressure: 0.5),
  ],
);

Future<
  ({
    Directory rootDir,
    AppDirectories dirs,
    LocalDatabase db,
    PageStorageService storage,
    LibraryRepository repo,
  })
>
_createDevice(String prefix) async {
  final rootDir = await Directory.systemTemp.createTemp(prefix);
  final dirs = AppDirectories(overrideRootDir: rootDir);
  final db = LocalDatabase.forTesting(NativeDatabase.memory());
  final storage = PageStorageService(directories: dirs);
  final repo = LibraryRepository(database: db, storage: storage);
  return (rootDir: rootDir, dirs: dirs, db: db, storage: storage, repo: repo);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('Step 1 Adversarial TDD: SyncStateStore & Tombstone Quarantine', () {
    test(
      'partial corruption in sync_state.json followed by lock-aborted sync '
      'quarantines original and preserves valid baseline in sync_state.json',
      () async {
        final device = await _createDevice('ink_q_partial_dev_');
        final remoteDir = await Directory.systemTemp.createTemp(
          'ink_q_partial_remote_',
        );
        final logDir = await Directory.systemTemp.createTemp(
          'ink_q_partial_logs_',
        );
        addTearDown(() async {
          await device.db.close();
          await _deleteTempDirSafely(device.rootDir);
          await _deleteTempDirSafely(remoteDir);
          await _deleteTempDirSafely(logDir);
        });

        final fixedNow = DateTime.utc(2026, 8, 10, 9, 0, 0);
        final logger = LocalLogService(
          rootDirectory: logDir,
          clock: () => fixedNow,
        );
        final engine = ManifestSyncEngine(
          repository: device.repo,
          storage: device.storage,
          clock: () => fixedNow,
          logger: logger,
          nodeId: 'dev-partial-a',
        );
        final provider = LocalFolderSyncProvider(rootDirectory: remoteDir);

        // 1. Sync two notebooks cleanly so sync_state.json contains both.
        final nbValid = await device.repo.createNotebook(title: 'Valid Linear');
        final nbCorrupt = await device.repo.createNotebook(title: 'Broken One');
        final pValid = (await device.repo.getActivePages(nbValid.id)).single;
        await device.repo.savePageInk(
          notebookId: nbValid.id,
          pageId: pValid.id,
          strokes: <Stroke>[_sampleStroke('s-valid-1')],
        );
        final initial = await engine.syncWith(provider);
        expect(initial.hasErrors, isFalse);

        // 2. Corrupt ONLY nbCorrupt's entry in sync_state.json while keeping
        //    nbValid completely valid.
        final stateFile = await device.dirs.syncStateFile();
        final decoded =
            jsonDecode(await stateFile.readAsString()) as Map<String, Object?>;
        final notebooksMap = Map<String, Object?>.from(
          decoded['notebooks']! as Map<String, Object?>,
        );
        notebooksMap[nbCorrupt.id] = 'corrupted-not-a-manifest-object';
        decoded['notebooks'] = notebooksMap;
        final partiallyCorruptRaw = const JsonEncoder.withIndent('  ')
            .convert(decoded);
        await stateFile.writeAsString(partiallyCorruptRaw, flush: true);

        // 3. Place an active remote lock owned by another device so the sync
        //    pass aborts early BEFORE step 5 saves nextBaseState.
        final peerLock = SyncRemoteLock(
          lockId: 'peer-lock-1',
          ownerDeviceId: 'peer-tablet',
          acquiredAtUtcMs: fixedNow.millisecondsSinceEpoch,
          expiresAtUtcMs: fixedNow
              .add(const Duration(minutes: 4))
              .millisecondsSinceEpoch,
        );
        await provider.uploadFile(
          SyncRemoteLock.remotePath,
          Uint8List.fromList(utf8.encode(peerLock.encodeJson())),
        );

        final report = await engine.syncWith(provider);
        expect(report.hasErrors, isFalse);
        expect(report.hasCorruptSyncStateWarning, isTrue);
        expect(report.hasRemoteLockWarning, isTrue);

        final corruptWarning = report.warnings.singleWhere(
          (w) => w.kind == SyncWarningKind.corruptSyncState,
        );
        expect(corruptWarning.detailPath, isNotNull);
        final quarantineFile = File(corruptWarning.detailPath!);
        expect(await quarantineFile.exists(), isTrue);
        expect(await quarantineFile.readAsString(), partiallyCorruptRaw);

        // 4. Critical invariant: even though the sync pass aborted early due to
        //    the active remote lock, sync_state.json MUST still exist on disk
        //    with the surviving valid baseline (nbValid) cleanly persisted!
        expect(
          await stateFile.exists(),
          isTrue,
          reason:
              'Partial corruption must rewrite surviving valid manifests to '
              'sync_state.json after quarantining the corrupt original.',
        );
        final reloaded = await SyncStateStore(
          storage: device.storage,
          logger: logger,
          clock: () => fixedNow,
        ).loadWithReport();
        expect(reloaded.wasCorrupted, isFalse);
        expect(reloaded.manifests.containsKey(nbValid.id), isTrue);
        expect(reloaded.manifests.containsKey(nbCorrupt.id), isFalse);
      },
    );

    test('corrupt sync_tombstones.json is quarantined and logged via '
        'LocalLogService instead of silently swallowed', () async {
      final device = await _createDevice('ink_q_tomb_dev_');
      final logDir = await Directory.systemTemp.createTemp('ink_q_tomb_logs_');
      addTearDown(() async {
        await device.db.close();
        await _deleteTempDirSafely(device.rootDir);
        await _deleteTempDirSafely(logDir);
      });

      LocalLogService.instance.initializeSync(logDir);

      final tombFile = await device.dirs.syncTombstonesFile();
      const brokenTombJson = '{"deviceId": "dev-1", "tombstones": {BROKEN';
      await tombFile.writeAsString(brokenTombJson, flush: true);

      final loaded = await device.repo.tombstoneStore.loadAll();
      expect(loaded, isEmpty);

      // Quarantined copy MUST exist on disk with exact broken contents.
      final quarantineCandidates = device.rootDir
          .listSync()
          .whereType<File>()
          .where(
            (f) =>
                p.basename(f.path).startsWith('sync_tombstones.json.corrupt.'),
          )
          .toList();
      expect(
        quarantineCandidates,
        hasLength(1),
        reason:
            'Corrupt sync_tombstones.json must be moved to '
            'sync_tombstones.json.corrupt.<timestamp>.',
      );
      expect(await quarantineCandidates.single.readAsString(), brokenTombJson);

      // LocalLogService MUST record the corruption (zero silent catch).
      final logs = await LocalLogService.instance.readLogs();
      expect(logs, contains('NotebookTombstoneStore'));
      expect(logs, contains('sync_tombstones.json.corrupt.'));
    });

    testWidgets(
      'SyncSettingsDialog shows localized warning banner (EN & IT) for '
      'corrupt sync_state.json without hardcoded data-layer strings',
      (tester) async {
        for (final locale in const <Locale>[Locale('en'), Locale('it')]) {
          final device = await tester.runAsync(
            () => _createDevice('ink_ui_corrupt_${locale.languageCode}_'),
          );
          final remoteDir = Directory.systemTemp.createTempSync(
            'ink_ui_corrupt_remote_${locale.languageCode}_',
          );
          addTearDown(() async {
            await _deleteTempDirSafely(device!.rootDir);
            await _deleteTempDirSafely(remoteDir);
          });

          await tester.runAsync(() async {
            final nb = await device!.repo.createNotebook(title: 'Physics');
            final page = (await device.repo.getActivePages(nb.id)).single;
            await device.repo.savePageInk(
              notebookId: nb.id,
              pageId: page.id,
              strokes: <Stroke>[_sampleStroke('s-ui-1')],
            );

            final prefsStore = SyncPreferencesStore(
              directories: device.dirs,
              storage: device.storage,
            );
            await prefsStore.save(
              SyncPreferences(
                mode: SyncMode.syncthingFolder,
                syncthingFolderPath: remoteDir.path,
              ),
            );

            final stateFile = await device.dirs.syncStateFile();
            await stateFile.writeAsString('{broken sync state', flush: true);
          });

          final container = ProviderContainer(
            overrides: [
              appDirectoriesProvider.overrideWithValue(device!.dirs),
              localDatabaseProvider.overrideWithValue(device.db),
              pageStorageServiceProvider.overrideWithValue(device.storage),
              libraryRepositoryProvider.overrideWithValue(device.repo),
              secureCredentialStoreProvider.overrideWithValue(
                InMemorySecureCredentialStore(),
              ),
              autoBackupTriggerProvider.overrideWith((ref) async => null),
              screenWakeLockServiceProvider.overrideWithValue(
                const NoopScreenWakeLockService(),
              ),
            ],
          );

          await tester.runAsync(() async {
            container.read(syncPreferencesProvider);
            await container
                .read(syncPreferencesProvider.notifier)
                .ensureLoaded();
            await container
                .read(syncPreferencesProvider.notifier)
                .setMode(SyncMode.syncthingFolder);
            await container
                .read(syncPreferencesProvider.notifier)
                .setSyncthingFolderPath(remoteDir.path);
            await container
                .read(syncPreferencesProvider.notifier)
                .flushPendingSaves();
          });

          await tester.binding.setSurfaceSize(const Size(1024, 900));
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: InkNotesApp(
                localeOverride: locale,
                home: const Scaffold(body: SyncSettingsDialog()),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          final syncButton = find.byKey(const Key('sync_syncthing_now_button'));
          await tester.ensureVisible(syncButton);
          await tester.tap(syncButton);
          await tester.pump();

          final deadline = Stopwatch()..start();
          while (deadline.elapsed < const Duration(seconds: 10)) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 30)),
            );
            await tester.pump();
            final currentBanner = tester.widget<SyncStatusBanner>(
              find.byKey(const Key('sync_status_banner')),
            );
            if (!container.read(syncRunProvider).isRunning &&
                container.read(syncRunProvider).lastReport != null &&
                currentBanner.message != null) {
              break;
            }
          }
          await tester.pump();

          final banner = tester.widget<SyncStatusBanner>(
            find.byKey(const Key('sync_status_banner')),
          );
          expect(
            banner.tone,
            SyncStatusTone.warning,
            reason:
                'Corrupt sync_state.json must surface as warning tone '
                '(locale=${locale.languageCode}).',
          );
          expect(banner.message, isNotNull);
          expect(banner.message!, contains('sync_state.json.corrupt.'));
          // Must NEVER leak raw hardcoded English data-layer strings.
          expect(
            banner.message!,
            isNot(contains('Corrupt sync_state.json detected')),
          );
          if (locale.languageCode == 'it') {
            expect(
              banner.message!.toLowerCase(),
              contains('quarantena'),
              reason: 'Italian locale must render localized Italian text.',
            );
          } else {
            expect(
              banner.message!.toLowerCase(),
              contains('quarantine'),
              reason: 'English locale must render localized English text.',
            );
          }

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 50));
          container.dispose();
          await tester.runAsync(device.db.close);
        }
        await tester.binding.setSurfaceSize(null);
      },
    );

    testWidgets(
      'SyncSettingsDialog shows localized warning banner (EN & IT) when '
      'remoteLockActive skips sync and does NOT call markSyncedNow()',
      (tester) async {
        final messagesByLocale = <String, String>{};

        for (final locale in const <Locale>[Locale('en'), Locale('it')]) {
          final device = await tester.runAsync(
            () => _createDevice('ink_ui_lock_${locale.languageCode}_'),
          );
          final remoteDir = Directory.systemTemp.createTempSync(
            'ink_ui_lock_remote_${locale.languageCode}_',
          );
          addTearDown(() async {
            await _deleteTempDirSafely(device!.rootDir);
            await _deleteTempDirSafely(remoteDir);
          });

          await tester.runAsync(() async {
            final prefsStore = SyncPreferencesStore(
              directories: device!.dirs,
              storage: device.storage,
            );
            await prefsStore.save(
              SyncPreferences(
                mode: SyncMode.syncthingFolder,
                syncthingFolderPath: remoteDir.path,
              ),
            );

            final provider = LocalFolderSyncProvider(rootDirectory: remoteDir);
            final now = DateTime.now().toUtc();
            final activeLock = SyncRemoteLock(
              lockId: 'active-peer-lock',
              ownerDeviceId: 'other-laptop',
              acquiredAtUtcMs: now.millisecondsSinceEpoch,
              expiresAtUtcMs: now
                  .add(const Duration(minutes: 5))
                  .millisecondsSinceEpoch,
            );
            await provider.uploadFile(
              SyncRemoteLock.remotePath,
              Uint8List.fromList(utf8.encode(activeLock.encodeJson())),
            );
          });

          final container = ProviderContainer(
            overrides: [
              appDirectoriesProvider.overrideWithValue(device!.dirs),
              localDatabaseProvider.overrideWithValue(device.db),
              pageStorageServiceProvider.overrideWithValue(device.storage),
              libraryRepositoryProvider.overrideWithValue(device.repo),
              secureCredentialStoreProvider.overrideWithValue(
                InMemorySecureCredentialStore(),
              ),
              autoBackupTriggerProvider.overrideWith((ref) async => null),
              screenWakeLockServiceProvider.overrideWithValue(
                const NoopScreenWakeLockService(),
              ),
            ],
          );

          await tester.runAsync(() async {
            container.read(syncPreferencesProvider);
            await container
                .read(syncPreferencesProvider.notifier)
                .ensureLoaded();
            await container
                .read(syncPreferencesProvider.notifier)
                .setMode(SyncMode.syncthingFolder);
            await container
                .read(syncPreferencesProvider.notifier)
                .setSyncthingFolderPath(remoteDir.path);
            await container
                .read(syncPreferencesProvider.notifier)
                .flushPendingSaves();
          });

          await tester.binding.setSurfaceSize(const Size(1024, 900));
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: InkNotesApp(
                localeOverride: locale,
                home: const Scaffold(body: SyncSettingsDialog()),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          final ctx = tester.element(find.byType(SyncSettingsDialog));
          final l10n = AppLocalizations.of(ctx)!;

          final syncButton = find.byKey(const Key('sync_syncthing_now_button'));
          await tester.ensureVisible(syncButton);
          await tester.tap(syncButton);
          await tester.pump();

          final deadline = Stopwatch()..start();
          while (deadline.elapsed < const Duration(seconds: 10)) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 30)),
            );
            await tester.pump();
            final currentBanner = tester.widget<SyncStatusBanner>(
              find.byKey(const Key('sync_status_banner')),
            );
            if (!container.read(syncRunProvider).isRunning &&
                container.read(syncRunProvider).lastReport != null &&
                currentBanner.message != null) {
              break;
            }
          }
          await tester.pump();

          final banner = tester.widget<SyncStatusBanner>(
            find.byKey(const Key('sync_status_banner')),
          );
          expect(
            banner.tone,
            SyncStatusTone.warning,
            reason:
                'Active remote lock must surface as warning tone, not success '
                '(locale=${locale.languageCode}).',
          );
          expect(
            container.read(syncPreferencesProvider).lastSyncedAt,
            isNull,
            reason:
                'Skipped sync due to remoteLockActive MUST NOT call '
                'markSyncedNow().',
          );
          expect(banner.message, isNotNull);
          expect(
            banner.message!,
            isNot(contains(l10n.syncCompletedSummary(0, 0, 0))),
            reason:
                'Skipped sync must not display misleading completed summary.',
          );
          expect(
            banner.message!,
            isNot(contains('Remote sync lock is currently held')),
            reason: 'Must not leak raw hardcoded English data-layer string.',
          );
          messagesByLocale[locale.languageCode] = banner.message!;

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 50));
          container.dispose();
          await tester.runAsync(device.db.close);
        }
        await tester.binding.setSurfaceSize(null);

        expect(
          messagesByLocale['en'],
          isNot(equals(messagesByLocale['it'])),
          reason: 'EN and IT remote-lock warnings must be localized.',
        );
      },
    );
  });
}
