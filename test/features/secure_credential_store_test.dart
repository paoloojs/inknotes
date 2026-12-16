import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/sync_preferences_store.dart';
import 'package:ink_notes/features/sync/state/sync_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';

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

final class _ThrowingCredentialStore implements SecureCredentialStore {
  _ThrowingCredentialStore(this.errorFactory);

  final Exception Function(String operation) errorFactory;
  int callCount = 0;

  @override
  Future<String?> read(String key) async {
    callCount++;
    throw errorFactory('read');
  }

  @override
  Future<void> write(String key, String value) async {
    callCount++;
    throw errorFactory('write');
  }

  @override
  Future<void> delete(String key) async {
    callCount++;
    throw errorFactory('delete');
  }

  @override
  Future<void> deleteAll() async {
    callCount++;
    throw errorFactory('deleteAll');
  }
}

void main() {
  group('SyncCredentialStore CRUD & Corruption Resilience', () {
    test(
      'saves, reads, overwrites, deletes, and clears WebDAV password, Google Drive tokens, and client secret',
      () async {
        final rawStore = InMemorySecureCredentialStore();
        final store = SyncCredentialStore(rawStore);

        // Empty initial state.
        expect(await store.readWebDavPassword(), isNull);
        expect(await store.readGoogleDriveTokens(), isNull);
        expect(await store.readGoogleDriveClientSecret(), isNull);

        // Save all three credentials.
        const initialPass = 'webdav-pass-initial-!@#';
        const initialSecret = 'GOCSPX-initial-secret-xyz';
        final initialExpiry = DateTime.utc(2027, 5, 1, 12, 30, 0);
        final initialTokens = GoogleDriveTokens(
          accessToken: 'ya29.initial-access-token',
          refreshToken: '1//initial-refresh-token',
          expiresAtUtc: initialExpiry,
          scope: GoogleDriveScope.driveFile,
        );

        await store.writeWebDavPassword(initialPass);
        await store.writeGoogleDriveTokens(initialTokens);
        await store.writeGoogleDriveClientSecret(initialSecret);

        expect(await store.readWebDavPassword(), initialPass);
        expect(await store.readGoogleDriveClientSecret(), initialSecret);
        final readTokens = await store.readGoogleDriveTokens();
        expect(readTokens, isNotNull);
        expect(readTokens!.accessToken, 'ya29.initial-access-token');
        expect(readTokens.refreshToken, '1//initial-refresh-token');
        expect(readTokens.expiresAtUtc, initialExpiry);
        expect(readTokens.scope, GoogleDriveScope.driveFile);

        // Overwrite values.
        const updatedPass = 'webdav-pass-rotated-456';
        const updatedSecret = 'GOCSPX-rotated-secret-999';
        final updatedExpiry = DateTime.utc(2027, 6, 15, 8, 0, 0);
        final updatedTokens = GoogleDriveTokens(
          accessToken: 'ya29.refreshed-access-token',
          refreshToken: '1//rotated-refresh-token',
          expiresAtUtc: updatedExpiry,
          scope: GoogleDriveScope.appDataFolder,
        );

        await store.writeWebDavPassword(updatedPass);
        await store.writeGoogleDriveTokens(updatedTokens);
        await store.writeGoogleDriveClientSecret(updatedSecret);

        expect(await store.readWebDavPassword(), updatedPass);
        expect(await store.readGoogleDriveClientSecret(), updatedSecret);
        final rereadTokens = await store.readGoogleDriveTokens();
        expect(rereadTokens, isNotNull);
        expect(rereadTokens!.accessToken, 'ya29.refreshed-access-token');
        expect(rereadTokens.refreshToken, '1//rotated-refresh-token');
        expect(rereadTokens.expiresAtUtc, updatedExpiry);
        expect(rereadTokens.scope, GoogleDriveScope.appDataFolder);

        // Individual deletes.
        await store.deleteWebDavPassword();
        expect(await store.readWebDavPassword(), isNull);
        expect(await store.readGoogleDriveTokens(), isNotNull);
        expect(await store.readGoogleDriveClientSecret(), updatedSecret);

        await store.deleteGoogleDriveTokens();
        expect(await store.readGoogleDriveTokens(), isNull);
        expect(await store.readGoogleDriveClientSecret(), updatedSecret);

        await store.deleteGoogleDriveClientSecret();
        expect(await store.readGoogleDriveClientSecret(), isNull);

        // Re-populate and verify deleteAll clears everything.
        await store.writeWebDavPassword('p1');
        await store.writeGoogleDriveTokens(updatedTokens);
        await store.writeGoogleDriveClientSecret('s1');
        await store.deleteAll();

        expect(await store.readWebDavPassword(), isNull);
        expect(await store.readGoogleDriveTokens(), isNull);
        expect(await store.readGoogleDriveClientSecret(), isNull);
      },
    );

    test(
      'readGoogleDriveTokens returns null gracefully for corrupt or incomplete JSON',
      () async {
        final rawStore = InMemorySecureCredentialStore();
        final store = SyncCredentialStore(rawStore);

        for (final badPayload in const <String>[
          'not-valid-json{{{',
          '[]',
          '{}',
          '{"accessToken": ""}',
          '{"accessToken": "ya29.ok", "expiresAtUtc": "not-a-date", "scope": "driveFile"}',
          '{"accessToken": "ya29.ok", "expiresAtUtc": "2027-01-01T00:00:00Z", "scope": "unknownScope"}',
        ]) {
          await rawStore.write(
            SyncCredentialStore.googleDriveTokensKey,
            badPayload,
          );
          expect(
            await store.readGoogleDriveTokens(),
            isNull,
            reason: 'Corrupt payload should safely return null: $badPayload',
          );
        }
      },
    );
  });

  group('Transparent Legacy Plaintext Migration', () {
    test(
      'migrates legacy plaintext secrets from sync_preferences.json, scrubs file, preserves non-secret prefs, and is idempotent',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'inknotes_cred_migration_',
        );
        addTearDown(() => _deleteTempDirSafely(tempDir));

        final dirs = AppDirectories(overrideRootDir: tempDir);
        final prefsFile = await dirs.syncPreferencesFile();

        const legacySecret = 'GOCSPX-legacy-plaintext-secret-777';
        const legacyWebDavPass = 'legacy-webdav-plaintext-pass-888';
        const legacyAccess = 'ya29.legacy-access-token-111';
        const legacyRefresh = '1//legacy-refresh-token-222';
        final legacyExpiry = DateTime.utc(2027, 8, 10, 14, 0, 0);
        final lastSynced = DateTime.utc(2026, 11, 20, 9, 15, 0);

        await prefsFile.writeAsString(
          const JsonEncoder.withIndent('  ').convert(<String, Object?>{
            'version': 1,
            'mode': SyncMode.googleDrive.name,
            'syncthingFolderPath': '/sync/folder',
            'webdavUrl': 'https://dav.example.org/notes',
            'webdavUsername': 'engineer',
            'webdavRemoteRoot': 'InkNotes',
            'googleDriveScope': GoogleDriveScope.driveFile.name,
            'googleDriveClientId': 'client-abc.apps.googleusercontent.com',
            'googleDriveClientSecret': legacySecret,
            'webdavPassword': legacyWebDavPass,
            'googleDriveTokens': <String, Object?>{
              'accessToken': legacyAccess,
              'refreshToken': legacyRefresh,
              'expiresAtUtc': legacyExpiry.toIso8601String(),
              'scope': GoogleDriveScope.driveFile.name,
            },
            'lastSyncedAt': lastSynced.toIso8601String(),
          }),
          flush: true,
        );

        final rawStore = InMemorySecureCredentialStore();
        final credentials = SyncCredentialStore(rawStore);
        final migration = SyncCredentialMigration(
          directories: dirs,
          credentials: credentials,
        );

        final firstResult = await migration.migrateIfNeeded();
        expect(firstResult.didMigrateAny, isTrue);
        expect(firstResult.migratedClientSecret, isTrue);
        expect(firstResult.migratedWebDavPassword, isTrue);
        expect(firstResult.migratedGoogleDriveTokens, isTrue);
        expect(firstResult.scrubbedPreferencesFile, isTrue);

        // Verify all secrets landed in SecureCredentialStore.
        expect(await credentials.readGoogleDriveClientSecret(), legacySecret);
        expect(await credentials.readWebDavPassword(), legacyWebDavPass);
        final migratedTokens = await credentials.readGoogleDriveTokens();
        expect(migratedTokens, isNotNull);
        expect(migratedTokens!.accessToken, legacyAccess);
        expect(migratedTokens.refreshToken, legacyRefresh);
        expect(migratedTokens.expiresAtUtc, legacyExpiry);
        expect(migratedTokens.scope, GoogleDriveScope.driveFile);

        // Verify plaintext secrets and secret keys are completely removed on disk.
        final scrubbedRaw = await prefsFile.readAsString();
        expect(scrubbedRaw, isNot(contains(legacySecret)));
        expect(scrubbedRaw, isNot(contains(legacyWebDavPass)));
        expect(scrubbedRaw, isNot(contains(legacyAccess)));
        expect(scrubbedRaw, isNot(contains(legacyRefresh)));
        expect(scrubbedRaw, isNot(contains('googleDriveClientSecret')));
        expect(scrubbedRaw, isNot(contains('webdavPassword')));
        expect(scrubbedRaw, isNot(contains('googleDriveTokens')));

        // Verify non-secret preferences remain intact.
        final prefsStore = SyncPreferencesStore(directories: dirs);
        final reloaded = await prefsStore.load();
        expect(reloaded.mode, SyncMode.googleDrive);
        expect(reloaded.syncthingFolderPath, '/sync/folder');
        expect(reloaded.webdavUrl, 'https://dav.example.org/notes');
        expect(reloaded.webdavUsername, 'engineer');
        expect(reloaded.webdavRemoteRoot, 'InkNotes');
        expect(reloaded.googleDriveScope, GoogleDriveScope.driveFile);
        expect(
          reloaded.googleDriveClientId,
          'client-abc.apps.googleusercontent.com',
        );
        expect(reloaded.googleDriveClientSecret, isEmpty);
        expect(reloaded.lastSyncedAt, lastSynced);

        // Re-running migration must be a strict no-op (idempotent).
        final beforeSecondStat = await prefsFile.stat();
        final secondResult = await migration.migrateIfNeeded();
        expect(secondResult.didMigrateAny, isFalse);
        expect(secondResult.scrubbedPreferencesFile, isFalse);
        expect(await prefsFile.readAsString(), scrubbedRaw);
        expect(
          (await prefsFile.stat()).modified,
          beforeSecondStat.modified,
        );
      },
    );

    test(
      'does not overwrite already-present secure credentials while still scrubbing legacy JSON',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'inknotes_cred_no_overwrite_',
        );
        addTearDown(() => _deleteTempDirSafely(tempDir));

        final dirs = AppDirectories(overrideRootDir: tempDir);
        final prefsFile = await dirs.syncPreferencesFile();
        await prefsFile.writeAsString(
          jsonEncode(<String, Object?>{
            'version': 1,
            'mode': SyncMode.webdav.name,
            'googleDriveClientSecret': 'old-plaintext-secret',
            'webdav_password': 'old-plaintext-pass',
          }),
          flush: true,
        );

        final credentials = SyncCredentialStore(InMemorySecureCredentialStore());
        await credentials.writeGoogleDriveClientSecret('newer-secure-secret');
        await credentials.writeWebDavPassword('newer-secure-pass');

        final migration = SyncCredentialMigration(
          directories: dirs,
          credentials: credentials,
        );
        final result = await migration.migrateIfNeeded();
        expect(result.migratedClientSecret, isFalse);
        expect(result.migratedWebDavPassword, isFalse);
        expect(result.scrubbedPreferencesFile, isTrue);

        expect(
          await credentials.readGoogleDriveClientSecret(),
          'newer-secure-secret',
        );
        expect(await credentials.readWebDavPassword(), 'newer-secure-pass');

        final scrubbed = await prefsFile.readAsString();
        expect(scrubbed, isNot(contains('old-plaintext-secret')));
        expect(scrubbed, isNot(contains('old-plaintext-pass')));
      },
    );
  });

  group('Resilient Fallback & Zero-Secret Logging', () {
    test(
      'falls back cleanly to in-memory store on MissingPluginException and emits sanitized warning',
      () async {
        final warnings = <String>[];
        final primary = _ThrowingCredentialStore(
          (op) => MissingPluginException('No implementation for $op'),
        );
        final resilient = ResilientSecureCredentialStore(
          primary: primary,
          onWarning: warnings.add,
        );
        final store = SyncCredentialStore(resilient);

        const secretPassword = 'top-secret-webdav-password-42';
        await store.writeWebDavPassword(secretPassword);

        expect(resilient.isUsingFallback, isTrue);
        expect(await store.readWebDavPassword(), secretPassword);
        expect(warnings.length, 1);
        expect(warnings.single, contains('write'));
        expect(warnings.single, contains('MissingPluginException'));
        expect(warnings.single, isNot(contains(secretPassword)));

        // Subsequent calls stay on fallback without spamming primary or warnings.
        final callsAfterFallback = primary.callCount;
        await store.deleteWebDavPassword();
        expect(await store.readWebDavPassword(), isNull);
        expect(primary.callCount, callsAfterFallback);
        expect(warnings.length, 1);
      },
    );

    test(
      'falls back cleanly on PlatformException containing secret payloads and NEVER leaks secrets in warnings or toString()',
      () async {
        const secretPassword = 'SUPER_SECRET_PASSWORD_987654321';
        const secretToken = 'ya29.SECRET_ACCESS_TOKEN_ABCDEF';
        const secretRefresh = '1//SECRET_REFRESH_TOKEN_ZYXWVU';
        const secretClient = 'GOCSPX-SECRET_CLIENT_SECRET_555';

        final warnings = <String>[];
        final primary = _ThrowingCredentialStore(
          (op) => PlatformException(
            code: secretPassword,
            message:
                'Keychain error writing $secretPassword / $secretToken / $secretClient',
            details: <String, Object?>{
              'payload': secretRefresh,
              'password': secretPassword,
            },
          ),
        );
        final fallback = InMemorySecureCredentialStore();
        final resilient = ResilientSecureCredentialStore(
          primary: primary,
          fallback: fallback,
          onWarning: warnings.add,
        );
        final store = SyncCredentialStore(resilient);

        final tokens = GoogleDriveTokens(
          accessToken: secretToken,
          refreshToken: secretRefresh,
          expiresAtUtc: DateTime.utc(2027, 9, 1),
          scope: GoogleDriveScope.appDataFolder,
        );
        const prefs = SyncPreferences(
          mode: SyncMode.googleDrive,
          googleDriveClientSecret: secretClient,
        );

        await store.writeWebDavPassword(secretPassword);
        await store.writeGoogleDriveTokens(tokens);
        await store.writeGoogleDriveClientSecret(secretClient);

        expect(resilient.isUsingFallback, isTrue);
        expect(await store.readWebDavPassword(), secretPassword);
        expect((await store.readGoogleDriveTokens())?.accessToken, secretToken);
        expect(await store.readGoogleDriveClientSecret(), secretClient);

        expect(warnings.length, 1);
        expect(warnings.single, contains('PlatformException'));

        // Verify ZERO secret leakage in logged warnings AND all toString() outputs.
        final inspectionSurface = <String>[
          ...warnings,
          fallback.toString(),
          resilient.toString(),
          store.toString(),
          tokens.toString(),
          prefs.toString(),
        ].join('\n');

        expect(inspectionSurface, isNot(contains(secretPassword)));
        expect(inspectionSurface, isNot(contains(secretToken)));
        expect(inspectionSurface, isNot(contains(secretRefresh)));
        expect(inspectionSurface, isNot(contains(secretClient)));
      },
    );
  });

  group('SyncPreferencesNotifier Integration with SecureCredentialStore', () {
    test(
      'persists credentials across container reload without writing secrets to sync_preferences.json, and clears Drive tokens on disconnect & scope change',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'inknotes_sync_notifier_secure_',
        );
        addTearDown(() => _deleteTempDirSafely(tempDir));

        final dirs = AppDirectories(overrideRootDir: tempDir);
        final sharedSecureStore = InMemorySecureCredentialStore();

        const webDavPassword = 'persisted-webdav-password-!23';
        const clientSecret = 'GOCSPX-persisted-client-secret-789';
        final expiry = DateTime.utc(2027, 10, 1, 10, 0, 0);
        final tokens = GoogleDriveTokens(
          accessToken: 'ya29.persisted-access-token',
          refreshToken: '1//persisted-refresh-token',
          expiresAtUtc: expiry,
          scope: GoogleDriveScope.appDataFolder,
        );

        // Session 1: configure and persist credentials.
        final container1 = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(dirs),
            secureCredentialStoreProvider.overrideWithValue(sharedSecureStore),
          ],
        );
        final notifier1 = container1.read(syncPreferencesProvider.notifier);
        await notifier1.ensureLoaded();

        await notifier1.setMode(SyncMode.googleDrive);
        await notifier1.setWebDavConfig(
          url: 'https://cloud.example.com/dav',
          username: 'alice',
        );
        notifier1.setSessionWebDavPassword(webDavPassword);
        await notifier1.setGoogleDriveConfig(
          scope: GoogleDriveScope.appDataFolder,
          clientId: 'client-id-123',
          clientSecret: clientSecret,
        );
        notifier1.setSessionGoogleDriveTokens(tokens);
        await notifier1.flushPendingSaves();
        container1.dispose();

        // Verify sync_preferences.json on disk contains ZERO secrets.
        final prefsFile = await dirs.syncPreferencesFile();
        final rawJson = await prefsFile.readAsString();
        expect(rawJson, contains('client-id-123'));
        expect(rawJson, isNot(contains(webDavPassword)));
        expect(rawJson, isNot(contains(clientSecret)));
        expect(rawJson, isNot(contains(tokens.accessToken)));
        expect(rawJson, isNot(contains(tokens.refreshToken!)));
        expect(rawJson, isNot(contains('googleDriveClientSecret')));

        // Session 2: reload in a fresh container and verify full credential hydration.
        final container2 = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(dirs),
            secureCredentialStoreProvider.overrideWithValue(sharedSecureStore),
          ],
        );
        addTearDown(container2.dispose);

        final notifier2 = container2.read(syncPreferencesProvider.notifier);
        await notifier2.ensureLoaded();

        expect(notifier2.sessionWebDavPassword, webDavPassword);
        final hydratedPrefs = container2.read(syncPreferencesProvider);
        expect(hydratedPrefs.mode, SyncMode.googleDrive);
        expect(hydratedPrefs.googleDriveClientId, 'client-id-123');
        expect(hydratedPrefs.googleDriveClientSecret, clientSecret);

        final hydratedTokens = container2.read(googleDriveSessionTokensProvider);
        expect(hydratedTokens, isNotNull);
        expect(hydratedTokens!.accessToken, tokens.accessToken);
        expect(hydratedTokens.refreshToken, tokens.refreshToken);
        expect(hydratedTokens.expiresAtUtc, expiry);
        expect(hydratedTokens.scope, GoogleDriveScope.appDataFolder);

        // Changing scope must clear Drive tokens both in memory and in secure storage.
        await notifier2.setGoogleDriveConfig(
          scope: GoogleDriveScope.driveFile,
        );
        await notifier2.flushPendingSaves();

        expect(container2.read(googleDriveSessionTokensProvider), isNull);
        final typedStore = SyncCredentialStore(sharedSecureStore);
        expect(await typedStore.readGoogleDriveTokens(), isNull);

        // Reconnect and then explicitly disconnect -> must clear secure store.
        final driveFileTokens = tokens.copyWith(
          scope: GoogleDriveScope.driveFile,
        );
        notifier2.setSessionGoogleDriveTokens(driveFileTokens);
        await notifier2.flushPendingSaves();
        expect(await typedStore.readGoogleDriveTokens(), isNotNull);

        notifier2.clearSessionGoogleDriveTokens();
        await notifier2.flushPendingSaves();
        expect(container2.read(googleDriveSessionTokensProvider), isNull);
        expect(await typedStore.readGoogleDriveTokens(), isNull);
      },
    );

    test(
      'transparently migrates legacy plaintext sync_preferences.json during SyncPreferencesNotifier hydration',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'inknotes_sync_notifier_migrate_',
        );
        addTearDown(() => _deleteTempDirSafely(tempDir));

        final dirs = AppDirectories(overrideRootDir: tempDir);
        final prefsFile = await dirs.syncPreferencesFile();
        await prefsFile.writeAsString(
          jsonEncode(<String, Object?>{
            'version': 1,
            'mode': SyncMode.googleDrive.name,
            'googleDriveScope': GoogleDriveScope.appDataFolder.name,
            'googleDriveClientId': 'legacy-client-id',
            'googleDriveClientSecret': 'GOCSPX-migrated-via-notifier',
          }),
          flush: true,
        );

        final sharedSecureStore = InMemorySecureCredentialStore();
        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(dirs),
            secureCredentialStoreProvider.overrideWithValue(sharedSecureStore),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(syncPreferencesProvider.notifier);
        await notifier.ensureLoaded();

        final prefs = container.read(syncPreferencesProvider);
        expect(prefs.googleDriveClientId, 'legacy-client-id');
        expect(prefs.googleDriveClientSecret, 'GOCSPX-migrated-via-notifier');

        final typedStore = SyncCredentialStore(sharedSecureStore);
        expect(
          await typedStore.readGoogleDriveClientSecret(),
          'GOCSPX-migrated-via-notifier',
        );

        final scrubbedDiskJson = await prefsFile.readAsString();
        expect(scrubbedDiskJson, isNot(contains('GOCSPX-migrated-via-notifier')));
        expect(scrubbedDiskJson, isNot(contains('googleDriveClientSecret')));
      },
    );
  });
}
