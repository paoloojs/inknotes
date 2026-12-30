// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/google_drive_oauth_client.dart';
import 'package:ink_notes/features/sync/data/sync_preferences_store.dart';
import 'package:ink_notes/features/sync/presentation/widgets/sync_settings_dialog.dart';
import 'package:ink_notes/features/sync/state/sync_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:ink_notes/shared/theme/theme_provider.dart';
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

final class _BlockingRevokeHttpClient implements HttpClient {
  _BlockingRevokeHttpClient({
    required this.revokeStarted,
    required this.releaseRevoke,
  });

  final Completer<void> revokeStarted;
  final Completer<void> releaseRevoke;
  Uri? requestedUri;

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    requestedUri = url;
    if (!revokeStarted.isCompleted) {
      revokeStarted.complete();
    }
    await releaseRevoke.future;
    throw const SocketException('Simulated post-unmount revocation finish');
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('PR-H4 Widget & Provider Hardening', () {
    testWidgets(
      'SyncSettingsDialog Disconnect clears local & keystore tokens even if unmounted while revokeToken is in flight',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync(
          'inknotes_prh4_disconnect_',
        );
        final dirs = AppDirectories(overrideRootDir: tempDir);
        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);
        final secureStore = InMemorySecureCredentialStore();

        final revokeStarted = Completer<void>();
        final releaseRevoke = Completer<void>();
        final blockingHttpClient = _BlockingRevokeHttpClient(
          revokeStarted: revokeStarted,
          releaseRevoke: releaseRevoke,
        );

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

        final blockingOAuth = GoogleDriveOAuthClient(
          clientId: 'test-client-id',
          httpClient: blockingHttpClient,
          revokeEndpoint: Uri.parse('https://oauth2.googleapis.com/revoke'),
        );

        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(dirs),
            localDatabaseProvider.overrideWithValue(db),
            pageStorageServiceProvider.overrideWithValue(storage),
            libraryRepositoryProvider.overrideWithValue(repo),
            secureCredentialStoreProvider.overrideWithValue(secureStore),
            autoBackupTriggerProvider.overrideWith((ref) async => null),
            screenWakeLockServiceProvider.overrideWithValue(
              const NoopScreenWakeLockService(),
            ),
          ],
        );

        addTearDown(() async {
          if (!releaseRevoke.isCompleted) {
            releaseRevoke.complete();
          }
          container.dispose();
          await tester.runAsync(db.close);
          await _deleteTempDirSafely(tempDir);
        });

        await tester.binding.setSurfaceSize(const Size(1024, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: InkNotesApp(
              localeOverride: const Locale('en'),
              home: Scaffold(
                body: SyncSettingsDialog(
                  googleDriveOAuthFactory: (_) => blockingOAuth,
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        await tester.runAsync(() async {
          await container
              .read(syncPreferencesProvider.notifier)
              .setMode(SyncMode.googleDrive);
          container
              .read(syncPreferencesProvider.notifier)
              .setSessionGoogleDriveTokens(
                GoogleDriveTokens(
                  accessToken: 'ya29.in-flight',
                  refreshToken: '1//refresh-in-flight',
                  expiresAtUtc: DateTime.now().toUtc().add(
                    const Duration(hours: 1),
                  ),
                  scope: GoogleDriveScope.appDataFolder,
                ),
              );
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(container.read(googleDriveSessionTokensProvider), isNotNull);
        expect(
          await tester.runAsync(
            () => secureStore.read(SyncCredentialStore.googleDriveTokensKey),
          ),
          isNotNull,
        );

        final disconnectBtn = find.byKey(
          const Key('sync_gdrive_disconnect_button'),
        );
        expect(disconnectBtn, findsOneWidget);
        await tester.ensureVisible(disconnectBtn);
        await tester.tap(disconnectBtn);
        await tester.pump();

        // Wait until revokeToken is actively in flight, then unmount dialog!
        await revokeStarted.future;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const InkNotesApp(
              localeOverride: Locale('en'),
              home: SizedBox.shrink(),
            ),
          ),
        );
        await tester.pump();

        // Release revokeToken after the dialog has already been disposed.
        releaseRevoke.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );

        // Session tokens and keystore credentials MUST already be cleared.
        expect(container.read(googleDriveSessionTokensProvider), isNull);
        expect(
          await tester.runAsync(
            () => secureStore.read(SyncCredentialStore.googleDriveTokensKey),
          ),
          isNull,
        );
        expect(
          blockingHttpClient.requestedUri,
          Uri.parse('https://oauth2.googleapis.com/revoke'),
        );
      },
    );

    test('folderBreadcrumbProvider updates live when renaming current folder or an ancestor', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'inknotes_prh4_breadcrumb_',
      );
      final dirs = AppDirectories(overrideRootDir: tempDir);
      final db = LocalDatabase.forTesting(NativeDatabase.memory());
      final storage = PageStorageService(directories: dirs);
      final repo = LibraryRepository(database: db, storage: storage);
      final container = ProviderContainer(
        overrides: [
          appDirectoriesProvider.overrideWithValue(dirs),
          localDatabaseProvider.overrideWithValue(db),
          pageStorageServiceProvider.overrideWithValue(storage),
          libraryRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
        await _deleteTempDirSafely(tempDir);
      });

      final parent = await repo.createFolder(name: 'Engineering');
      final child = await repo.createFolder(
        name: 'Circuits',
        parentId: parent.id,
      );

      container.read(currentFolderIdProvider.notifier).openFolder(child.id);
      final initial = await container.read(folderBreadcrumbProvider.future);
      expect(initial.map((f) => f.name).toList(), <String>[
        'Engineering',
        'Circuits',
      ]);

      final observed = <List<String>>[];
      final sub = container.listen(folderBreadcrumbProvider, (_, next) {
        if (next.hasValue) {
          observed.add(next.value!.map((f) => f.name).toList());
        }
      }, fireImmediately: false);
      addTearDown(sub.close);

      // Rename current folder -> breadcrumb updates reactively.
      await repo.renameFolder(child.id, 'Analog Circuits');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final afterChildRename = await container.read(
        folderBreadcrumbProvider.future,
      );
      expect(afterChildRename.map((f) => f.name).toList(), <String>[
        'Engineering',
        'Analog Circuits',
      ]);

      // Rename ancestor folder -> breadcrumb updates reactively too.
      await repo.renameFolder(parent.id, 'STEM');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final afterParentRename = await container.read(
        folderBreadcrumbProvider.future,
      );
      expect(afterParentRename.map((f) => f.name).toList(), <String>[
        'STEM',
        'Analog Circuits',
      ]);
      expect(observed, isNotEmpty);
    });

    test('ThemeModeNotifier preserves user setThemeMode before load completes, handles early dispose, and serializes concurrent writes atomically', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'inknotes_prh4_theme_',
      );
      addTearDown(() => _deleteTempDirSafely(tempDir));

      // Seed persisted settings.json with ThemeMode.light.
      final settingsFile = File(p.join(tempDir.path, 'settings.json'));
      await settingsFile.writeAsString(
        jsonEncode(<String, Object?>{'themeMode': 'light'}),
        flush: true,
      );

      // 1. User calls setThemeMode immediately while _loadPersisted() is still
      //    in-flight on disk I/O -> user choice MUST win!
      final dirs1 = AppDirectories(overrideRootDir: tempDir);
      final c1 = ProviderContainer(
        overrides: [appDirectoriesProvider.overrideWithValue(dirs1)],
      );
      addTearDown(c1.dispose);

      expect(c1.read(themeModeProvider), ThemeMode.dark);
      final notifier1 = c1.read(themeModeProvider.notifier);
      final saveFuture1 = notifier1.setThemeMode(ThemeMode.system);
      expect(c1.read(themeModeProvider), ThemeMode.system);
      await Future.wait<void>(<Future<void>>[
        notifier1.ensureLoaded(),
        saveFuture1,
      ]);
      expect(
        c1.read(themeModeProvider),
        ThemeMode.system,
        reason:
            'Initial _loadPersisted must never overwrite an explicit user '
            'setThemeMode call.',
      );

      // 2. Disposing ProviderContainer before _loadPersisted completes must
      //    not throw StateError.
      final dirs2 = AppDirectories(overrideRootDir: tempDir);
      final c2 = ProviderContainer(
        overrides: [appDirectoriesProvider.overrideWithValue(dirs2)],
      );
      c2.read(themeModeProvider);
      final loadFuture2 = c2.read(themeModeProvider.notifier).ensureLoaded();
      c2.dispose();
      await expectLater(loadFuture2, completes);

      // 3. Concurrent setThemeMode burst persists final state atomically.
      final dirs3 = AppDirectories(overrideRootDir: tempDir);
      final c3 = ProviderContainer(
        overrides: [appDirectoriesProvider.overrideWithValue(dirs3)],
      );
      addTearDown(c3.dispose);
      final notifier3 = c3.read(themeModeProvider.notifier);
      await notifier3.ensureLoaded();

      final modes = <ThemeMode>[
        ThemeMode.light,
        ThemeMode.dark,
        ThemeMode.system,
        ThemeMode.light,
        ThemeMode.dark,
        ThemeMode.system,
        ThemeMode.light,
      ];
      await Future.wait<void>(modes.map(notifier3.setThemeMode));
      await notifier3.flushPendingSaves();

      expect(c3.read(themeModeProvider), ThemeMode.light);
      expect(await settingsFile.exists(), isTrue);
      final persisted =
          jsonDecode(await settingsFile.readAsString()) as Map<String, Object?>;
      expect(persisted['themeMode'], 'light');

      // Zero leftover temp files after atomic writes.
      final strayTemps = tempDir
          .listSync()
          .where((e) => p.basename(e.path).endsWith('.tmp'))
          .toList();
      expect(strayTemps, isEmpty);
    });
  });
}
