// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings_dialog.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/updates/state/update_checker_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('inknotes_log_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('LocalLogService', () {
    test('defaults to 1 MiB per file and max 2 rotated files', () {
      expect(LocalLogService.defaultMaxFileBytes, 1024 * 1024);
      expect(LocalLogService.maxLogFiles, 2);

      final service = LocalLogService();
      expect(service.maxFileBytes, 1024 * 1024);
      expect(service.isInitialized, isFalse);
      expect(service.readLogsSync(), isEmpty);
      expect(service.hasLogsSync(), isFalse);
    });

    test(
      'writes ISO-8601 timestamps, levels, sources, errors, and stack traces',
      () async {
        var tick = 0;
        final service = LocalLogService(
          clock: () => DateTime.utc(2026, 12, 6, 21, 0, tick++),
        );
        await service.initialize(tempDir);

        expect(service.isInitialized, isTrue);
        expect(service.activeLogFile, isNotNull);
        expect(
          p.basename(service.activeLogFile!.path),
          LocalLogService.activeLogFileName,
        );

        service.log('App booted', level: LogLevel.info, source: 'Startup');
        service.log('Low memory hint', level: LogLevel.warn);
        service.recordError(
          StateError('Render failure'),
          StackTrace.fromString('#0 build (package:ink_notes/test.dart:12:5)'),
          context: 'FlutterError',
          fatal: false,
        );
        service.recordError(
          ArgumentError('Uncaught platform bug'),
          StackTrace.fromString(
            '#0 asyncOp (package:ink_notes/test.dart:42:9)',
          ),
          context: 'PlatformDispatcher',
          fatal: true,
        );

        expect(await service.hasLogs(), isTrue);
        final logs = await service.readLogs();
        expect(
          logs,
          contains('2026-12-06T21:00:00.000Z [INFO] [Startup] App booted'),
        );
        expect(
          logs,
          contains('2026-12-06T21:00:01.000Z [WARN] Low memory hint'),
        );
        expect(
          logs,
          contains(
            '2026-12-06T21:00:02.000Z [ERROR] [FlutterError] Bad state: Render failure',
          ),
        );
        expect(logs, contains('#0 build (package:ink_notes/test.dart:12:5)'));
        expect(
          logs,
          contains(
            '2026-12-06T21:00:03.000Z [FATAL] [PlatformDispatcher] Invalid argument(s): Uncaught platform bug',
          ),
        );
        expect(logs, contains('#0 asyncOp (package:ink_notes/test.dart:42:9)'));
      },
    );

    test(
      'buffers pre-initialization logs safely and flushes upon initialize',
      () async {
        final service = LocalLogService(
          clock: () => DateTime.utc(2026, 12, 6, 21, 15, 0),
        );

        // Must not throw before initialize.
        service.log('Early boot message', source: 'Boot');
        service.recordError(Exception('Early error'), null, context: 'PreInit');
        expect(await service.hasLogs(), isFalse);

        await service.initialize(tempDir);

        final logs = await service.readLogs();
        expect(logs, contains('[INFO] [Boot] Early boot message'));
        expect(logs, contains('[ERROR] [PreInit] Exception: Early error'));
      },
    );

    test('rotates cleanly at maxFileBytes, keeps at most 2 files, and drops oldest on 3rd rotation', () async {
      var seq = 0;
      final service = LocalLogService(
        rootDirectory: tempDir,
        maxFileBytes: 320,
        clock: () => DateTime.utc(2026, 12, 6, 22, 0, seq++),
      );

      // Each entry is ~100 bytes; 3 entries fit inside 320 bytes, 4th triggers rotation #1.
      final payload = 'X' * 55;
      service.log('GEN1-ENTRY-1 $payload');
      service.log('GEN1-ENTRY-2 $payload');
      service.log('GEN1-ENTRY-3 $payload');

      expect(service.activeLogFile!.existsSync(), isTrue);
      expect(service.rotatedLogFile!.existsSync(), isFalse);
      expect(service.activeLogFile!.lengthSync(), lessThanOrEqualTo(320));

      // Rotation #1: GEN1 moves to inknotes.log.1, GEN2 starts in inknotes.log.
      service.log('GEN2-ENTRY-1 $payload');
      expect(service.activeLogFile!.existsSync(), isTrue);
      expect(service.rotatedLogFile!.existsSync(), isTrue);
      expect(service.activeLogFile!.lengthSync(), lessThanOrEqualTo(320));
      expect(service.rotatedLogFile!.lengthSync(), lessThanOrEqualTo(320));

      final afterFirstRotation = await service.readLogs();
      final idxGen1 = afterFirstRotation.indexOf('GEN1-ENTRY-1');
      final idxGen2 = afterFirstRotation.indexOf('GEN2-ENTRY-1');
      expect(idxGen1, isNonNegative);
      expect(idxGen2, greaterThan(idxGen1));

      // Fill GEN2, then trigger Rotation #2 (GEN1 dropped, GEN2 -> .1, GEN3 -> .log).
      service.log('GEN2-ENTRY-2 $payload');
      service.log('GEN2-ENTRY-3 $payload');
      service.log('GEN3-ENTRY-1 $payload');

      final logDirFiles =
          service.logsDirectory!
              .listSync()
              .whereType<File>()
              .map((f) => p.basename(f.path))
              .toList()
            ..sort();
      expect(
        logDirFiles,
        equals(<String>[
          LocalLogService.activeLogFileName,
          LocalLogService.rotatedLogFileName,
        ]),
      );
      expect(service.activeLogFile!.lengthSync(), lessThanOrEqualTo(320));
      expect(service.rotatedLogFile!.lengthSync(), lessThanOrEqualTo(320));

      final combined = await service.readLogs();
      expect(combined, isNot(contains('GEN1-ENTRY-1')));
      expect(combined, contains('GEN2-ENTRY-1'));
      expect(combined, contains('GEN3-ENTRY-1'));
      expect(
        combined.indexOf('GEN2-ENTRY-1'),
        lessThan(combined.indexOf('GEN3-ENTRY-1')),
      );
    });

    test('truncates oversized single entry safely on UTF-8 boundary', () async {
      final service = LocalLogService(
        rootDirectory: tempDir,
        maxFileBytes: 128,
        clock: () => DateTime.utc(2026, 12, 6, 22, 30, 0),
      );

      // Multi-byte Unicode characters exceeding 128 bytes.
      service.log('Diagnostica: ${'€' * 100}');

      expect(service.activeLogFile!.existsSync(), isTrue);
      expect(service.activeLogFile!.lengthSync(), lessThanOrEqualTo(128));

      // Must decode cleanly as valid UTF-8.
      final rawBytes = await service.activeLogFile!.readAsBytes();
      final decoded = utf8.decode(rawBytes);
      expect(decoded, contains('...[truncated]'));
    });

    test('exports combined logs in chronological order and clears cleanly', () async {
      var seq = 0;
      final service = LocalLogService(
        rootDirectory: tempDir,
        maxFileBytes: 220,
        clock: () => DateTime.utc(2026, 12, 6, 23, 0, seq++),
      );

      final pad = 'A' * 60;
      service.log('OLD-LOG-1 $pad');
      service.log('OLD-LOG-2 $pad');
      // Triggers rotation so OLD-LOG-1/2 move to .1 and NEW-LOG-3 goes to .log.
      service.log('NEW-LOG-3 $pad');

      final exportFile = File(
        p.join(tempDir.path, 'exports', 'diagnostic_export.log'),
      );
      final written = await service.exportLogsTo(exportFile);
      expect(written.path, exportFile.path);
      expect(await exportFile.exists(), isTrue);

      final exportedContent = await exportFile.readAsString();
      final expectedContent = await service.readLogs();
      expect(exportedContent, equals(expectedContent));
      expect(
        exportedContent.indexOf('OLD-LOG-1'),
        lessThan(exportedContent.indexOf('NEW-LOG-3')),
      );

      final exportedBytes = await service.exportLogsBytes();
      expect(utf8.decode(exportedBytes), equals(expectedContent));

      await service.clearLogs();
      expect(await service.hasLogs(), isFalse);
      expect(await service.readLogs(), isEmpty);
    });

    test('redactSensitivePaths masks Windows, macOS, Linux, and Android user paths while preserving relative details', () {
      expect(LocalLogService.redactSensitivePaths(''), isEmpty);

      // Windows backslash, lowercase, escaped JSON backslashes, forward slashes, file:// URI, spaces in username.
      final winInput = [
        r"PathNotFoundException: path = 'C:\Users\alice\AppData\Local\inknotes\library.sqlite'",
        r'D:\users\bob.smith\Documents\InkNotes\page1.ink',
        r'{"file":"C:\\Users\\charlie\\Downloads\\note.ink"}',
        'file:///C:/Users/diana/Downloads/InkNotes/lib/main.dart:42:5',
        r'Error reading C:\Users\Jane Doe\Documents\lecture.pdf',
        r'Home dir: C:\Users\eve',
      ].join('\n');
      final winRedacted = LocalLogService.redactSensitivePaths(winInput);
      expect(winRedacted, isNot(contains('alice')));
      expect(winRedacted, isNot(contains('bob.smith')));
      expect(winRedacted, isNot(contains('charlie')));
      expect(winRedacted, isNot(contains('diana')));
      expect(winRedacted, isNot(contains('Jane Doe')));
      expect(winRedacted, isNot(contains('eve')));
      expect(winRedacted, isNot(contains(r'C:\Users')));
      expect(winRedacted, isNot(contains(r'D:\users')));
      expect(winRedacted, isNot(contains('C:/Users')));
      expect(
        winRedacted,
        contains(r"'<redacted>\AppData\Local\inknotes\library.sqlite'"),
      );
      expect(winRedacted, contains(r'<redacted>\Documents\InkNotes\page1.ink'));
      expect(
        winRedacted,
        contains(r'{"file":"<redacted>\\Downloads\\note.ink"}'),
      );
      expect(
        winRedacted,
        contains('file:///<redacted>/Downloads/InkNotes/lib/main.dart:42:5'),
      );
      expect(winRedacted, contains(r'<redacted>\Documents\lecture.pdf'));
      expect(winRedacted, contains('Home dir: <redacted>'));

      // macOS /Users/<name>
      const macInput =
          'Cannot open "/Users/maria/Library/Application Support/InkNotes/library.sqlite" '
          'or file:///Users/John Doe/Desktop/notes.pdf';
      final macRedacted = LocalLogService.redactSensitivePaths(macInput);
      expect(macRedacted, isNot(contains('maria')));
      expect(macRedacted, isNot(contains('John Doe')));
      expect(macRedacted, isNot(contains('/Users/')));
      expect(
        macRedacted,
        contains(
          '"<redacted>/Library/Application Support/InkNotes/library.sqlite"',
        ),
      );
      expect(macRedacted, contains('file://<redacted>/Desktop/notes.pdf'));

      // Linux /home/<name>
      const linuxInput =
          'Failed writing /home/marco/.local/share/inknotes/page.ink (root=/home/marco)';
      final linuxRedacted = LocalLogService.redactSensitivePaths(linuxInput);
      expect(linuxRedacted, isNot(contains('marco')));
      expect(linuxRedacted, isNot(contains('/home/')));
      expect(
        linuxRedacted,
        contains('<redacted>/.local/share/inknotes/page.ink'),
      );
      expect(linuxRedacted, contains('(root=<redacted>)'));

      // Android /data/user/<n> and /storage/emulated/<n>
      const androidInput =
          'SQLite error at /data/user/0/org.inknotes.app/app_flutter/library.sqlite '
          'and /data/user/10/org.inknotes.app/files/logs/inknotes.log '
          'export=/storage/emulated/0/Download/paper.pdf';
      final androidRedacted = LocalLogService.redactSensitivePaths(
        androidInput,
      );
      expect(androidRedacted, isNot(contains('/data/user/0')));
      expect(androidRedacted, isNot(contains('/data/user/10')));
      expect(androidRedacted, isNot(contains('/storage/emulated/0')));
      expect(
        androidRedacted,
        contains('<redacted>/org.inknotes.app/app_flutter/library.sqlite'),
      );
      expect(
        androidRedacted,
        contains('<redacted>/org.inknotes.app/files/logs/inknotes.log'),
      );
      expect(androidRedacted, contains('export=<redacted>/Download/paper.pdf'));

      // Non-sensitive package URIs and web URLs must remain untouched.
      const safeInput =
          '#0 HomeScreen.build (package:ink_notes/features/home/home_screen.dart:42:5)\n'
          'Sync URL: https://cloud.example.com/home/dav';
      expect(
        LocalLogService.redactSensitivePaths(safeInput),
        equals(safeInput),
      );
    });

    test('exportLogsTo, exportLogsBytes, and readLogs automatically redact sensitive paths across rotated files', () async {
      var seq = 0;
      final service = LocalLogService(
        rootDirectory: tempDir,
        maxFileBytes: 350,
        clock: () => DateTime.utc(2026, 12, 14, 13, 30, seq++),
      );

      service.log(
        r'Windows error at C:\Users\secretwin\AppData\Local\inknotes\library.sqlite',
        level: LogLevel.error,
        source: 'Storage',
      );
      service.log(
        'macOS error at /Users/secretmac/Library/Application Support/InkNotes/p1.ink',
        level: LogLevel.error,
        source: 'Storage',
      );
      service.recordError(
        Exception(
          'Linux /home/secretlinux/.local/share/inknotes/p2.ink '
          'Android /data/user/0/org.inknotes.app/app_flutter/db.sqlite '
          'Ext /storage/emulated/0/Download/doc.pdf',
        ),
        StackTrace.fromString(
          '#0 open (package:ink_notes/features/home/home_screen.dart:10:2)',
        ),
        context: 'Sync',
      );

      expect(service.rotatedLogFile!.existsSync(), isTrue);

      final exportFile = File(
        p.join(tempDir.path, 'exports', 'redacted_export.log'),
      );
      await service.exportLogsTo(exportFile);
      final exportedText = await exportFile.readAsString();
      final exportedBytesText = utf8.decode(await service.exportLogsBytes());
      final readText = await service.readLogs();

      expect(exportedText, equals(exportedBytesText));
      expect(exportedText, equals(readText));

      for (final forbidden in const <String>[
        'secretwin',
        'secretmac',
        'secretlinux',
        r'C:\Users\',
        '/Users/secretmac',
        '/home/secretlinux',
        '/data/user/0',
        '/storage/emulated/0',
      ]) {
        expect(
          exportedText,
          isNot(contains(forbidden)),
          reason: 'Exported log leaked sensitive substring: $forbidden',
        );
      }

      expect(exportedText, contains('<redacted>'));
      expect(exportedText, contains('db.sqlite'));
      expect(exportedText, contains('doc.pdf'));
      expect(
        exportedText,
        contains('package:ink_notes/features/home/home_screen.dart:10:2'),
      );
    });
  });

  group('SettingsDialog diagnostic logs export', () {
    testWidgets(
      'handles empty logs, cancellation, and successful export gracefully',
      (WidgetTester tester) async {
        final logService = LocalLogService(
          rootDirectory: tempDir,
          clock: () => DateTime.utc(2026, 12, 6, 23, 15, 0),
        );
        final appDirs = AppDirectories(overrideRootDir: tempDir);
        final capturedExports = <(Uint8List, String)>[];
        String? nextExportReturnPath;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(appDirs),
              autoBackupTriggerProvider.overrideWith((ref) async => null),
              appVersionProvider.overrideWith((ref) async => '0.8.0'),
            ],
            child: InkNotesApp(
              localeOverride: const Locale('en'),
              home: Scaffold(
                body: Center(
                  child: SettingsDialog(
                    onOpenBackups: () {},
                    logService: logService,
                    onExportLogs: (bytes, suggestedName) async {
                      capturedExports.add((bytes, suggestedName));
                      return nextExportReturnPath;
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(SettingsDialog)),
        )!;
        final exportBtn = find.byKey(const Key('settings_export_logs_button'));
        expect(exportBtn, findsOneWidget);
        await tester.ensureVisible(exportBtn);
        await tester.pumpAndSettle();

        Future<void> flushAsyncLogIo() async {
          for (var i = 0; i < 40; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
            if (tester.widget<ButtonStyleButton>(exportBtn).onPressed != null) {
              break;
            }
          }
          await tester.pumpAndSettle();
        }

        // 1. Empty logs: displays localized empty notice and skips picker.
        await tester.tap(exportBtn);
        await flushAsyncLogIo();
        expect(capturedExports, isEmpty);
        expect(find.text(l10n.settingsLogsEmptyMessage), findsOneWidget);

        // 2. Write a log entry and simulate user cancelling export (returns null).
        await tester.runAsync(() async {
          logService.log('Sample diagnostic event', source: 'Test');
        });
        nextExportReturnPath = null;

        await tester.tap(exportBtn);
        await flushAsyncLogIo();
        expect(capturedExports.length, 1);
        expect(
          find.byKey(const Key('settings_export_logs_status_banner')),
          findsNothing,
        );

        // 3. Successful export displays localized path banner and valid log payload.
        nextExportReturnPath = '/exports/inknotes_logs.log';
        await tester.tap(exportBtn);
        await flushAsyncLogIo();

        expect(capturedExports.length, 2);
        expect(
          utf8.decode(capturedExports.last.$1),
          contains('[INFO] [Test] Sample diagnostic event'),
        );
        expect(
          capturedExports.last.$2,
          equals('inknotes_logs_20261206_231500.log'),
        );
        expect(
          find.text(
            l10n.settingsLogsExportedMessage('/exports/inknotes_logs.log'),
          ),
          findsOneWidget,
        );
      },
    );
  });
}
