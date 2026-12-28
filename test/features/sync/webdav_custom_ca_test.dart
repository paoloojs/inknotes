// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/sync_preferences_store.dart';
import 'package:ink_notes/features/sync/data/webdav_sync_provider.dart';
import 'package:ink_notes/features/sync/presentation/widgets/sync_settings_dialog.dart';
import 'package:ink_notes/features/sync/state/sync_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/l10n/app_localizations_en.dart';
import 'package:ink_notes/l10n/app_localizations_it.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

// Test-only self-signed loopback TLS fixtures (SAN: IP:127.0.0.1, DNS:localhost,
// valid 2020-01-01 to 2120-01-01). NOT production credentials or signing keys.
const String _testCa1Pem = '''
-----BEGIN CERTIFICATE-----
MIIBmjCCAT+gAwIBAgICEAAwCgYIKoZIzj0EAwIwIjEgMB4GA1UEAwwXSW5rTm90
ZXMgVGVzdCBSb290IENBIDEwIBcNMjAwMTAxMDAwMDAwWhgPMjEyMDAxMDEwMDAw
MDBaMCIxIDAeBgNVBAMMF0lua05vdGVzIFRlc3QgUm9vdCBDQSAxMFkwEwYHKoZI
zj0CAQYIKoZIzj0DAQcDQgAEJxtllrn7KPCEomtovwT4jDC1WqTQIFFnxvdTj2un
EhmvP7Z6EJ/oqnk1mlknA+luruukUqJQRS1lC3yja+jzyaNjMGEwDwYDVR0TAQH/
BAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwHQYDVR0OBBYEFBJM+QcsnTr2SJY526Xm
puXmuoAwMB8GA1UdIwQYMBaAFBJM+QcsnTr2SJY526XmpuXmuoAwMAoGCCqGSM49
BAMCA0kAMEYCIQCgwWlLOswt66YJ4g5x2vx/T7rf7chmQbbttAUfIgFNiAIhANXy
lvkGrk3LSWl7Ux321fzv4uTlSq7wy8YWVo6IG64H
-----END CERTIFICATE-----
''';

const String _testServer1CertPem = '''
-----BEGIN CERTIFICATE-----
MIIBvDCCAWGgAwIBAgICEAEwCgYIKoZIzj0EAwIwIjEgMB4GA1UEAwwXSW5rTm90
ZXMgVGVzdCBSb290IENBIDEwIBcNMjAwMTAxMDAwMDAwWhgPMjEyMDAxMDEwMDAw
MDBaMBQxEjAQBgNVBAMMCTEyNy4wLjAuMTBZMBMGByqGSM49AgEGCCqGSM49AwEH
A0IABHIW2Ng1phBgHZHoPwYoQP/zF4efO2l/hFRsTgKidmYp/3G5a/IMCmJUZy7L
SxwhKykdOfHquFKtO8nH+Ijgy46jgZIwgY8wDAYDVR0TAQH/BAIwADAOBgNVHQ8B
Af8EBAMCBaAwEwYDVR0lBAwwCgYIKwYBBQUHAwEwGgYDVR0RBBMwEYcEfwAAAYIJ
bG9jYWxob3N0MB0GA1UdDgQWBBScsGhuliMNWUpnlrMdEksheW3rwzAfBgNVHSME
GDAWgBQSTPkHLJ069kiWOdul5qbl5rqAMDAKBggqhkjOPQQDAgNJADBGAiEAoc4H
9qC9wdZiPBNQN7zUkuM5pKz9bKfH5Mgll5Br7RICIQDJeHaT0NCCBID6kk7tkdis
9NcwDQobtMYXZ+ttbwf5lQ==
-----END CERTIFICATE-----
''';

const String _testServer1KeyPem = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgb1ov/Hk18Bg+apVM
cx5fP6CTPDiNl5WUyV9kptPCqUqhRANCAARyFtjYNaYQYB2R6D8GKED/8xeHnztp
f4RUbE4ConZmKf9xuWvyDApiVGcuy0scISspHTnx6rhSrTvJx/iI4MuO
-----END PRIVATE KEY-----
''';

const String _testUnrelatedCa2Pem = '''
-----BEGIN CERTIFICATE-----
MIIBojCCAUmgAwIBAgICEAIwCgYIKoZIzj0EAwIwJzElMCMGA1UEAwwcSW5rTm90
ZXMgVW5yZWxhdGVkIFRlc3QgQ0EgMjAgFw0yMDAxMDEwMDAwMDBaGA8yMTIwMDEw
MTAwMDAwMFowJzElMCMGA1UEAwwcSW5rTm90ZXMgVW5yZWxhdGVkIFRlc3QgQ0Eg
MjBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABER2Lk8EjghUVQnEL9c3r5YMhi/P
C8QdO0kBLYCDmHNO1BidNu7lVgcvcLuzBghOBzv+BQAbTT0PgnWz9lLXWPujYzBh
MA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMB0GA1UdDgQWBBRDpdQf
3MyED0epv0w4M5crhBVh8jAfBgNVHSMEGDAWgBRDpdQf3MyED0epv0w4M5crhBVh
8jAKBggqhkjOPQQDAgNHADBEAiAOB69S0x7sdtqsk3ZigJntMxuEKCf3ULE03LSO
5VlMZgIgVwu4hkwfeghuW80AnGfB+NDX5lmkb6RoPtzFkI+mPOA=
-----END CERTIFICATE-----
''';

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

/// Starts a real local HTTPS WebDAV server backed by [_testServer1CertPem]
/// (signed by [_testCa1Pem]) with in-memory PUT/GET/PROPFIND/MKCOL storage.
Future<({HttpServer server, Map<String, Uint8List> files})>
_startHttpsWebDavServer() async {
  final serverContext = SecurityContext()
    ..useCertificateChainBytes(utf8.encode(_testServer1CertPem))
    ..usePrivateKeyBytes(utf8.encode(_testServer1KeyPem));

  final files = <String, Uint8List>{};
  final server = await HttpServer.bindSecure(
    InternetAddress.loopbackIPv4,
    0,
    serverContext,
  );
  unawaited(
    server.forEach((HttpRequest request) async {
      try {
        final path = request.uri.path;
        if (request.method == 'PROPFIND') {
          await request.drain<void>();
          request.response.statusCode = 207;
          request.response.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/xml; charset=utf-8',
          );
          request.response.write(
            '<?xml version="1.0" encoding="utf-8"?>'
            '<d:multistatus xmlns:d="DAV:">'
            '<d:response><d:href>$path</d:href>'
            '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>'
            '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
            '</d:multistatus>',
          );
          await request.response.close();
          return;
        }
        if (request.method == 'MKCOL') {
          await request.drain<void>();
          request.response.statusCode = HttpStatus.created;
          await request.response.close();
          return;
        }
        if (request.method == 'PUT') {
          final builder = BytesBuilder(copy: false);
          await for (final chunk in request) {
            builder.add(chunk);
          }
          files[path] = builder.takeBytes();
          request.response.statusCode = HttpStatus.created;
          await request.response.close();
          return;
        }
        if (request.method == 'GET') {
          await request.drain<void>();
          final payload = files[path];
          if (payload == null) {
            request.response.statusCode = HttpStatus.notFound;
          } else {
            request.response.statusCode = HttpStatus.ok;
            request.response.contentLength = payload.length;
            request.response.add(payload);
          }
          await request.response.close();
          return;
        }
        await request.drain<void>();
        request.response.statusCode = HttpStatus.methodNotAllowed;
        await request.response.close();
      } on SocketException {
        // Expected on aborted TLS handshakes.
      } on HttpException {
        // Expected on closed sockets.
      }
    }),
  );
  return (server: server, files: files);
}

void main() {
  HttpOverrides? previousHttpOverrides;

  setUp(() {
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });

  tearDown(() {
    HttpOverrides.global = previousHttpOverrides;
  });

  group(
    '1. WebDavSyncProvider HTTPS with custom CA (real HttpServer.bindSecure)',
    () {
      test('rejects self-hosted HTTPS server with HandshakeException when no custom CA is configured', () async {
        final fixture = await _startHttpsWebDavServer();
        try {
          final provider = WebDavSyncProvider(
            config: WebDavConfig(
              baseUrl: 'https://127.0.0.1:${fixture.server.port}/dav',
              remoteRootPath: 'InkNotes',
            ),
          );

          final conn = await provider.testConnection();
          expect(conn.ok, isFalse);
          expect(conn.message, contains('HandshakeException'));

          await expectLater(
            () => provider.uploadFile(
              'notebooks/nb1/manifest.json',
              Uint8List.fromList(utf8.encode('{}')),
            ),
            throwsA(isA<HandshakeException>()),
          );
          await expectLater(
            () => provider.downloadFile('notebooks/nb1/manifest.json'),
            throwsA(isA<HandshakeException>()),
          );
        } finally {
          await fixture.server.close(force: true);
        }
      });

      test('succeeds on testConnection, upload, download, and file streaming when matching custom CA is configured', () async {
        final fixture = await _startHttpsWebDavServer();
        final tempDir = await Directory.systemTemp.createTemp('webdav_ca_ok_');
        try {
          final provider = WebDavSyncProvider(
            config: WebDavConfig(
              baseUrl: 'https://127.0.0.1:${fixture.server.port}/dav',
              remoteRootPath: 'InkNotes',
              customCaCertPem: _testCa1Pem,
            ),
          );

          final conn = await provider.testConnection();
          expect(conn.ok, isTrue, reason: 'Expected OK, got ${conn.message}');

          // Buffered upload + download
          final manifestBytes = Uint8List.fromList(
            utf8.encode('{"schemaVersion":1,"notebookId":"nb1"}'),
          );
          await provider.uploadFile(
            'notebooks/nb1/manifest.json',
            manifestBytes,
          );
          final downloaded = await provider.downloadFile(
            'notebooks/nb1/manifest.json',
          );
          expect(downloaded, equals(manifestBytes));

          // Streaming file-backed upload + download (WebDavStreamingHelper)
          final srcFile = File(p.join(tempDir.path, 'page.ink'));
          final dstFile = File(p.join(tempDir.path, 'page_downloaded.ink'));
          final streamPayload = Uint8List.fromList(
            List<int>.generate(128 * 1024, (i) => (i * 31) & 0xFF),
          );
          await srcFile.writeAsBytes(streamPayload, flush: true);

          await provider.uploadFileFromFile(
            'notebooks/nb1/pages/p1.ink',
            srcFile,
          );
          final found = await provider.downloadFileToFile(
            'notebooks/nb1/pages/p1.ink',
            dstFile,
          );
          expect(found, isTrue);
          expect(await dstFile.readAsBytes(), equals(streamPayload));
        } finally {
          await fixture.server.close(force: true);
          await _deleteTempDirSafely(tempDir);
        }
      });

      test('rejects self-hosted HTTPS server with HandshakeException when an unrelated custom CA is configured (TLS verification remains active)', () async {
        final fixture = await _startHttpsWebDavServer();
        try {
          final provider = WebDavSyncProvider(
            config: WebDavConfig(
              baseUrl: 'https://127.0.0.1:${fixture.server.port}/dav',
              remoteRootPath: 'InkNotes',
              customCaCertPem: _testUnrelatedCa2Pem,
            ),
          );

          final conn = await provider.testConnection();
          expect(conn.ok, isFalse);
          expect(conn.message, contains('HandshakeException'));

          await expectLater(
            () => provider.uploadFile(
              'notebooks/nb1/manifest.json',
              Uint8List.fromList(utf8.encode('{}')),
            ),
            throwsA(isA<HandshakeException>()),
          );
        } finally {
          await fixture.server.close(force: true);
        }
      });
    },
  );

  group('2. WebDavTlsContext PEM validation & atomic local storage', () {
    test('rejects empty, malformed, corrupt-base64, oversized (>256 KiB), and PRIVATE KEY files before saving', () async {
      final rootDir = await Directory.systemTemp.createTemp('webdav_pem_val_');
      try {
        final dirs = AppDirectories(overrideRootDir: rootDir);
        final storage = PageStorageService(directories: dirs);

        // 1. Empty
        expect(
          () => WebDavTlsContext.validatePem(Uint8List(0)),
          throwsA(
            isA<WebDavCustomCaException>().having(
              (e) => e.reason,
              'reason',
              WebDavCustomCaFailureReason.empty,
            ),
          ),
        );

        // 2. Malformed text
        expect(
          () => WebDavTlsContext.validatePem(
            Uint8List.fromList(utf8.encode('not a certificate')),
          ),
          throwsA(
            isA<WebDavCustomCaException>().having(
              (e) => e.reason,
              'reason',
              WebDavCustomCaFailureReason.invalidPem,
            ),
          ),
        );

        // 3. Corrupt PEM body
        const corruptPem =
            '-----BEGIN CERTIFICATE-----\nAAAA====\n-----END CERTIFICATE-----\n';
        expect(
          () => WebDavTlsContext.validatePem(
            Uint8List.fromList(utf8.encode(corruptPem)),
          ),
          throwsA(
            isA<WebDavCustomCaException>().having(
              (e) => e.reason,
              'reason',
              WebDavCustomCaFailureReason.invalidPem,
            ),
          ),
        );

        // 4. Oversized (> 256 KiB)
        final oversized = Uint8List(WebDavTlsContext.maxPemBytes + 1);
        expect(
          () => WebDavTlsContext.validatePem(oversized),
          throwsA(
            isA<WebDavCustomCaException>().having(
              (e) => e.reason,
              'reason',
              WebDavCustomCaFailureReason.tooLarge,
            ),
          ),
        );

        // 5. Private key (alone or combined with a valid certificate)
        final privKeyFile = File(p.join(rootDir.path, 'bad_bundle.pem'));
        await privKeyFile.writeAsString(
          '$_testCa1Pem\n$_testServer1KeyPem',
          flush: true,
        );
        await expectLater(
          () => WebDavTlsContext.importFromFile(
            directories: dirs,
            storage: storage,
            sourceFilePath: privKeyFile.path,
          ),
          throwsA(
            isA<WebDavCustomCaException>().having(
              (e) => e.reason,
              'reason',
              WebDavCustomCaFailureReason.containsPrivateKey,
            ),
          ),
        );

        // Ensure nothing was persisted under <root>/certs/.
        final persisted = await dirs.resolveRelativeFile(
          WebDavTlsContext.relativeCaPath,
        );
        expect(await persisted.exists(), isFalse);
      } finally {
        await _deleteTempDirSafely(rootDir);
      }
    });

    test('imports valid PEM atomically into <root>/certs/webdav_custom_ca.pem, reloads, and removes cleanly', () async {
      final rootDir = await Directory.systemTemp.createTemp('webdav_pem_save_');
      final externalDir = await Directory.systemTemp.createTemp('webdav_ext_');
      try {
        final dirs = AppDirectories(overrideRootDir: rootDir);
        final storage = PageStorageService(directories: dirs);
        final sourceFile = File(p.join(externalDir.path, 'homelab-ca.crt'));
        await sourceFile.writeAsString(_testCa1Pem, flush: true);

        final imported = await WebDavTlsContext.importFromFile(
          directories: dirs,
          storage: storage,
          sourceFilePath: sourceFile.path,
        );
        expect(imported.relativePath, WebDavTlsContext.relativeCaPath);
        expect(imported.fileName, 'homelab-ca.crt');
        expect(imported.sha256Fingerprint.length, 64);

        // Delete original external file to verify app uses its managed copy.
        await sourceFile.delete();

        final loadedPem = await WebDavTlsContext.loadPersistedPem(
          directories: dirs,
          storage: storage,
          relativePath: imported.relativePath,
        );
        expect(loadedPem, isNotNull);
        expect(loadedPem, contains('BEGIN CERTIFICATE'));

        await WebDavTlsContext.removePersisted(
          directories: dirs,
          relativePath: imported.relativePath,
        );
        expect(
          await WebDavTlsContext.loadPersistedPem(
            directories: dirs,
            storage: storage,
            relativePath: imported.relativePath,
          ),
          isNull,
        );
      } finally {
        await _deleteTempDirSafely(rootDir);
        await _deleteTempDirSafely(externalDir);
      }
    });
  });

  group('3. WebDavSyncSection & SyncSettingsDialog widget test (import, persist, remove)', () {
    testWidgets(
      'imports custom CA cert in SyncSettingsDialog, persists POSIX rel path without leaking source path, and removes cleanly (EN & IT)',
      (WidgetTester tester) async {
        late Directory rootDir;
        late Directory externalDir;
        late File caFile;
        late AppDirectories dirs;

        await tester.runAsync(() async {
          rootDir = await Directory.systemTemp.createTemp('webdav_ui_root_');
          externalDir = await Directory.systemTemp.createTemp('webdav_ui_ext_');
          caFile = File(p.join(externalDir.path, 'synology-root.pem'));
          await caFile.writeAsString(_testCa1Pem, flush: true);
          dirs = AppDirectories(overrideRootDir: rootDir);
        });
        addTearDown(() async {
          await _deleteTempDirSafely(rootDir);
          await _deleteTempDirSafely(externalDir);
        });

        final creds = InMemorySecureCredentialStore();
        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(dirs),
            secureCredentialStoreProvider.overrideWithValue(creds),
          ],
        );
        addTearDown(container.dispose);

        try {
          await tester.runAsync(() async {
            await container
                .read(syncPreferencesProvider.notifier)
                .ensureLoaded();
            await container
                .read(syncPreferencesProvider.notifier)
                .setMode(SyncMode.webdav);
          });

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                locale: const Locale('en'),
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: SyncSettingsDialog(
                    pickWebDavCaCertPath: () async => caFile.path,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final en = AppLocalizationsEn();
          expect(find.text(en.syncWebDavCustomCaNone), findsOneWidget);
          expect(
            find.byKey(const Key('sync_webdav_ca_import_button')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('sync_webdav_ca_remove_button')),
            findsNothing,
          );

          // Tap Import CA button
          await tester.ensureVisible(
            find.byKey(const Key('sync_webdav_ca_import_button')),
          );
          await tester.tap(
            find.byKey(const Key('sync_webdav_ca_import_button')),
          );
          for (var i = 0; i < 40; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await tester.pump();
            if (container.read(syncPreferencesProvider).hasWebDavCustomCa &&
                find.byType(LinearProgressIndicator).evaluate().isEmpty) {
              break;
            }
          }
          await tester.runAsync(
            () => container
                .read(syncPreferencesProvider.notifier)
                .flushPendingSaves(),
          );
          await tester.pump();

          expect(
            find.text(en.syncWebDavCustomCaConfigured('synology-root.pem')),
            findsOneWidget,
          );
          expect(
            find.text(en.syncWebDavCustomCaImportedStatus('synology-root.pem')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('sync_webdav_ca_remove_button')),
            findsOneWidget,
          );

          // Verify persisted JSON uses POSIX relative path (never external abs path)
          late String rawPrefsJson;
          late SyncPreferences reloadedPrefs;
          await tester.runAsync(() async {
            final prefsFile = await dirs.syncPreferencesFile();
            rawPrefsJson = await prefsFile.readAsString();
            final store = SyncPreferencesStore(directories: dirs);
            reloadedPrefs = await store.load();
          });
          expect(rawPrefsJson, isNot(contains(externalDir.path)));
          expect(
            reloadedPrefs.webdavCustomCaRelPath,
            WebDavTlsContext.relativeCaPath,
          );
          expect(reloadedPrefs.webdavCustomCaFileName, 'synology-root.pem');
          expect(reloadedPrefs.hasWebDavCustomCa, isTrue);

          // Verify Italian localization strings exist cleanly
          final it = AppLocalizationsIt();
          expect(it.syncWebDavCustomCaTitle, isNotEmpty);
          expect(it.syncWebDavCustomCaImportButton, isNotEmpty);
          expect(it.syncWebDavCustomCaRemoveButton, isNotEmpty);

          // Tap Remove CA button
          await tester.ensureVisible(
            find.byKey(const Key('sync_webdav_ca_remove_button')),
          );
          await tester.tap(
            find.byKey(const Key('sync_webdav_ca_remove_button')),
          );
          for (var i = 0; i < 40; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await tester.pump();
            if (!container.read(syncPreferencesProvider).hasWebDavCustomCa &&
                find.byType(LinearProgressIndicator).evaluate().isEmpty) {
              break;
            }
          }
          await tester.runAsync(
            () => container
                .read(syncPreferencesProvider.notifier)
                .flushPendingSaves(),
          );
          await tester.pump();

          expect(find.text(en.syncWebDavCustomCaNone), findsOneWidget);
          expect(
            find.byKey(const Key('sync_webdav_ca_remove_button')),
            findsNothing,
          );

          late bool certFileStillExists;
          await tester.runAsync(() async {
            final certFile = await dirs.resolveRelativeFile(
              WebDavTlsContext.relativeCaPath,
            );
            certFileStillExists = await certFile.exists();
          });
          expect(certFileStillExists, isFalse);
        } finally {
          await tester.runAsync(
            () => container
                .read(syncPreferencesProvider.notifier)
                .flushPendingSaves(),
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
      },
    );

    testWidgets(
      'SyncSettingsDialog shows localized error when user selects a file containing a PRIVATE KEY',
      (WidgetTester tester) async {
        late Directory rootDir;
        late File keyFile;
        late AppDirectories dirs;

        await tester.runAsync(() async {
          rootDir = await Directory.systemTemp.createTemp('webdav_ui_privkey_');
          keyFile = File(p.join(rootDir.path, 'leaked.key'));
          await keyFile.writeAsString(_testServer1KeyPem, flush: true);
          dirs = AppDirectories(overrideRootDir: rootDir);
        });
        addTearDown(() => _deleteTempDirSafely(rootDir));

        final container = ProviderContainer(
          overrides: [
            appDirectoriesProvider.overrideWithValue(dirs),
            secureCredentialStoreProvider.overrideWithValue(
              InMemorySecureCredentialStore(),
            ),
          ],
        );
        addTearDown(container.dispose);

        try {
          await tester.runAsync(() async {
            await container
                .read(syncPreferencesProvider.notifier)
                .ensureLoaded();
            await container
                .read(syncPreferencesProvider.notifier)
                .setMode(SyncMode.webdav);
          });

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                locale: const Locale('it'),
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: SyncSettingsDialog(
                    pickWebDavCaCertPath: () async => keyFile.path,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final it = AppLocalizationsIt();
          await tester.ensureVisible(
            find.byKey(const Key('sync_webdav_ca_import_button')),
          );
          await tester.tap(
            find.byKey(const Key('sync_webdav_ca_import_button')),
          );
          for (var i = 0; i < 30; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await tester.pump();
            if (find
                    .text(it.syncWebDavCustomCaErrorPrivateKey)
                    .evaluate()
                    .isNotEmpty &&
                find.byType(LinearProgressIndicator).evaluate().isEmpty) {
              break;
            }
          }

          expect(
            find.text(it.syncWebDavCustomCaErrorPrivateKey),
            findsOneWidget,
          );
          expect(
            container.read(syncPreferencesProvider).hasWebDavCustomCa,
            isFalse,
          );
        } finally {
          await tester.runAsync(
            () => container
                .read(syncPreferencesProvider.notifier)
                .flushPendingSaves(),
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
      },
    );
  });
}
