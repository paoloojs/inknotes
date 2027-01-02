// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/platform/android_intent_service.dart';
import 'package:ink_notes/core/platform/desktop_file_open_service.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../integration_test/support/e2e_fakes.dart';
import '../../../tool/check_docs_sync.dart';

Future<void> _dispatchChannelCall(String channelName, MethodCall call) async {
  final encoded = const StandardMethodCodec().encodeMethodCall(call);
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(channelName, encoded, null);
}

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

void main() {
  group('PR-H5 Block 1: AndroidIntentService FIFO pre-listen buffering', () {
    setUp(TestWidgetsFlutterBinding.ensureInitialized);

    test('buffers onNewIntent events emitted before listen() and delivers them in FIFO order', () async {
      const channelName = 'inknotes/test_pr_h5_android_intents_fifo';
      final service = AndroidIntentService(
        channel: const MethodChannel(channelName),
        isAndroidOverride: true,
      );
      addTearDown(service.dispose);

      service.startListening();

      // Emit two warm intents BEFORE any listener subscribes to incomingIntents.
      await _dispatchChannelCall(
        channelName,
        const MethodCall('onNewIntent', <String, Object?>{
          'action': 'VIEW',
          'files': <Map<String, Object?>>[
            <String, Object?>{
              'path': '/cache/incoming/first.pdf',
              'mimeType': 'application/pdf',
              'displayName': 'first.pdf',
            },
          ],
        }),
      );
      await _dispatchChannelCall(
        channelName,
        const MethodCall('onNewIntent', <String, Object?>{
          'action': 'SEND',
          'files': <Map<String, Object?>>[
            <String, Object?>{
              'path': '/cache/incoming/second.png',
              'mimeType': 'image/png',
              'displayName': 'second.png',
            },
          ],
        }),
      );

      final received = <IncomingIntentPayload>[];
      final completer = Completer<void>();
      final sub = service.incomingIntents.listen((payload) {
        received.add(payload);
        if (received.length == 2 && !completer.isCompleted) {
          completer.complete();
        }
      });
      addTearDown(sub.cancel);

      await completer.future.timeout(const Duration(seconds: 2));
      expect(received, hasLength(2));
      expect(received[0].files.single.displayName, 'first.pdf');
      expect(received[0].kind, IncomingIntentKind.pdf);
      expect(received[1].files.single.displayName, 'second.png');
      expect(received[1].kind, IncomingIntentKind.images);
    });

    test('preserves remaining buffered intents when a first subscriber cancels after one item', () async {
      const channelName = 'inknotes/test_pr_h5_android_intents_partial';
      final service = AndroidIntentService(
        channel: const MethodChannel(channelName),
        isAndroidOverride: true,
      );
      addTearDown(service.dispose);

      service.startListening();

      for (final name in const <String>['alpha.pdf', 'beta.pdf']) {
        await _dispatchChannelCall(
          channelName,
          MethodCall('onNewIntent', <String, Object?>{
            'action': 'SEND',
            'files': <Map<String, Object?>>[
              <String, Object?>{
                'path': '/cache/incoming/$name',
                'mimeType': 'application/pdf',
                'displayName': name,
              },
            ],
          }),
        );
      }

      final first = await service.incomingIntents.first.timeout(
        const Duration(seconds: 2),
      );
      expect(first.files.single.displayName, 'alpha.pdf');

      final second = await service.incomingIntents.first.timeout(
        const Duration(seconds: 2),
      );
      expect(second.files.single.displayName, 'beta.pdf');
    });
  });

  group('PR-H5 Block 2: DesktopFileOpenCoordinator non-blocking queue', () {
    testWidgets(
      'default PDF notebook open does not block subsequent queued files while EditorScreen stays open',
      (WidgetTester tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_pr_h5_nonblock_'),
        );
        expect(tempDir, isNotNull);
        addTearDown(() => _deleteTempDirSafely(tempDir!));

        final dirs = AppDirectories(overrideRootDir: tempDir);
        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);

        final pdf1 = await tester.runAsync(() async {
          final f = File(p.join(tempDir!.path, 'first_queued.pdf'));
          await f.writeAsBytes(<int>[0x25, 0x50, 0x44, 0x46]);
          return f;
        });
        final pdf2 = await tester.runAsync(() async {
          final f = File(p.join(tempDir!.path, 'second_queued.pdf'));
          await f.writeAsBytes(<int>[0x25, 0x50, 0x44, 0x46]);
          return f;
        });

        final fileOpenService = DesktopFileOpenService(
          channel: const MethodChannel('inknotes/test_pr_h5_nonblock_queue'),
          isSupportedOverride: true,
        );
        addTearDown(fileOpenService.dispose);
        fileOpenService.seedInitialArgs(<String>[pdf1!.path, pdf2!.path]);

        final importedTitles = <String>[];

        // Omit onDesktopOpenNotebook so the real _defaultOpenNotebook pushes
        // EditorScreen onto the Navigator without awaiting route pop.
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(dirs),
              localDatabaseProvider.overrideWithValue(db),
              pageStorageServiceProvider.overrideWithValue(storage),
              libraryRepositoryProvider.overrideWithValue(repo),
              desktopFileOpenServiceProvider.overrideWithValue(fileOpenService),
              autoBackupTriggerProvider.overrideWith((ref) async => null),
            ],
            child: InkNotesApp(
              localeOverride: const Locale('en'),
              home: const Scaffold(body: SizedBox.shrink()),
              onDesktopImportPdf:
                  ({required String sourcePdfPath, String? folderId}) async {
                    final title = p.basenameWithoutExtension(sourcePdfPath);
                    importedTitles.add(title);
                    return repo.createNotebook(
                      title: title,
                      folderId: folderId,
                    );
                  },
            ),
          ),
        );

        final deadline = Stopwatch()..start();
        while (deadline.elapsed < const Duration(seconds: 15)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (importedTitles.length == 2 &&
              !fileOpenService.isProcessing &&
              fileOpenService.pendingFiles.isEmpty) {
            break;
          }
        }

        // Both queued PDFs must be processed even though EditorScreen was never popped.
        await tester.pump(const Duration(milliseconds: 300));
        expect(importedTitles, <String>['first_queued', 'second_queued']);
        expect(find.byType(EditorScreen), findsAtLeastNWidgets(1));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(db.close);
      },
    );
  });

  group('PR-H5 Block 3: check_docs_sync, ARB metadata & placeholders', () {
    test('passes cleanly on the current InkNotes repository', () {
      final errors = checkDocsSync(rootDir: Directory.current);
      expect(errors, isEmpty, reason: errors.join('\n'));
    });

    test('extractArbPlaceholders handles simple args, ICU plural/select, and escaped braces', () {
      expect(extractArbPlaceholders('Plain label'), isEmpty);
      expect(
        extractArbPlaceholders('Imported {count} of {total} pages'),
        equals(<String>{'count', 'total'}),
      );
      expect(
        extractArbPlaceholders(
          '{count, plural, =1{page} other{{count} pages in {title}}}',
        ),
        equals(<String>{'count', 'title'}),
      );
      expect(
        extractArbPlaceholders("Literal '{notAPlaceholder}' and {realArg}"),
        equals(<String>{'realArg'}),
      );
    });

    test('checkArbParity detects missing @key.description and placeholder mismatches', () {
      const enRaw = '''
{
  "@@locale": "en",
  "goodKey": "Hello {name}",
  "@goodKey": {
    "description": "Greeting shown to user."
  },
  "missingDescKey": "Count: {count}",
  "mismatchKey": "{count, plural, =1{1 page in {title}} other{{count} pages in {title}}}",
  "@mismatchKey": {
    "description": "Page count summary."
  }
}
''';
      const itRaw = '''
{
  "@@locale": "it",
  "goodKey": "Ciao {name}",
  "missingDescKey": "Conteggio: {count}",
  "mismatchKey": "{count, plural, =1{1 pagina} other{{count} pagine}}"
}
''';
      final errors = checkArbParity(
        enPath: 'lib/l10n/app_en.arb',
        enRaw: enRaw,
        itPath: 'lib/l10n/app_it.arb',
        itRaw: itRaw,
      );
      expect(
        errors.any(
          (e) =>
              e.contains('missing `@key.description`') &&
              e.contains('missingDescKey'),
        ),
        isTrue,
        reason: 'Expected missing description error, got: $errors',
      );
      expect(
        errors.any((e) => e.contains('placeholder mismatch for `mismatchKey`')),
        isTrue,
        reason: 'Expected placeholder mismatch error, got: $errors',
      );
    });

    test(
      'checkDocsSync detects CHANGELOG, Inno Setup, and F-Droid version drift',
      () {
        final dir = Directory.systemTemp.createTempSync('inknotes_docs_sync_');
        addTearDown(() => _deleteTempDirSafely(dir));

        void write(String relPath, String content) {
          final file = File(
            p.joinAll(<String>[dir.path, ...relPath.split('/')]),
          );
          file.parent.createSync(recursive: true);
          file.writeAsStringSync(content);
        }

        write('pubspec.yaml', 'name: ink_notes\nversion: 1.2.3+45\n');
        write('CHANGELOG.md', '# Changelog\n\n## [1.2.2] - 2026-12-01\n');
        write(
          'packaging/windows/inknotes.iss',
          '#define MyAppVersion "1.2.2"\n',
        );
        write(
          'packaging/fdroid/io.github.paoloojs.inknotes.yml',
          'CurrentVersion: 1.2.2\nCurrentVersionCode: 44\n',
        );
        write(
          'README.md',
          'badge/Release-v1.2.3-\nreleases/tag/v1.2.3\n'
              'Implemented through **Milestone M1 (`v1.2.3`)**\n'
              '[**ROADMAP.md**](ROADMAP.md) through `v1.2.3`\n',
        );
        write('ROADMAP.md', '## Next / Planned (Post-`v1.2.3`)\n');
        write(
          'SECURITY.md',
          '| `1.2.x` | Yes |\nAffected InkNotes version (e.g., `1.2.3+45`)\n',
        );
        write('PRIVACY.md', '*Last updated: Dec 2026 (InkNotes v1.2.3)*\n');
        write(
          'docs/FILE_FORMAT.md',
          '`currentVersion = 4`\n### 6.1 Drift Schema (`schemaVersion = 4`)\n',
        );
        write(
          'lib/core/ink_engine/serialization/ink_binary_codec.dart',
          'static const int currentVersion = 4;\n',
        );
        write(
          'lib/features/library/data/local_database.dart',
          'int get schemaVersion => 4;\n',
        );
        write(
          'lib/l10n/app_en.arb',
          '{"@@locale":"en","ok":"OK","@ok":{"description":"OK button."}}\n',
        );
        write('lib/l10n/app_it.arb', '{"@@locale":"it","ok":"OK"}\n');

        final errors = checkDocsSync(rootDir: dir);
        expect(errors.any((e) => e.contains('CHANGELOG.md')), isTrue);
        expect(errors.any((e) => e.contains('inknotes.iss')), isTrue);
        expect(
          errors.any(
            (e) => e.contains('CurrentVersion') && e.contains('1.2.2'),
          ),
          isTrue,
        );
        expect(
          errors.any(
            (e) => e.contains('CurrentVersionCode') && e.contains('44'),
          ),
          isTrue,
        );
      },
    );
  });

  group('PR-H5 Native, Packaging, CI/CD & E2E Hardening Contracts', () {
    test('Android manifest & MainActivity prevent multi-instance corruption and re-import', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect(
        manifest,
        contains(
          'android:name="android.window.PROPERTY_SUPPORTS_MULTI_INSTANCE_SYSTEM_UI"',
        ),
      );
      expect(manifest, contains('android:value="false"'));
      expect(manifest, contains('android:launchMode="singleTask"'));
      expect(manifest, isNot(contains('android:launchMode="singleTop"')));

      final mainActivity = File(
        'android/app/src/main/kotlin/io/github/paoloojs/inknotes/MainActivity.kt',
      ).readAsStringSync();
      expect(mainActivity, contains('savedInstanceState == null'));
      expect(mainActivity, contains('onSaveInstanceState'));
    });

    test(
      'Desktop native runners, packaging & metadata satisfy PR-H5 hardening',
      () {
        final singleInstanceCpp = File('windows/runner/single_instance.cpp')
            .readAsStringSync();
        expect(
          singleInstanceCpp,
          isNot(contains('ChangeWindowMessageFilterEx')),
        );
        expect(singleInstanceCpp, contains('5000'));

        final flutterWindowCpp = File('windows/runner/flutter_window.cpp')
            .readAsStringSync();
        expect(
          flutterWindowCpp,
          contains('if (flutter_controller_ && flutter_controller_->engine())'),
        );
        expect(
          flutterWindowCpp,
          contains('kDesktopFileOpenGetPendingMethodName'),
        );

        final win32WindowCpp = File('windows/runner/win32_window.cpp')
            .readAsStringSync();
        expect(win32WindowCpp, contains('const HWND handle = window_handle_;'));

        final runnerRc = File('windows/runner/Runner.rc').readAsStringSync();
        expect(runnerRc, contains('"InkNotes Contributors"'));
        expect(runnerRc, contains('"ProductName", "InkNotes"'));
        expect(runnerRc, contains('"FileDescription", "InkNotes"'));
        expect(runnerRc, isNot(contains('com.personal.inknotes')));

        final linuxCmake = File('linux/CMakeLists.txt').readAsStringSync();
        expect(
          linuxCmake,
          contains('set(APPLICATION_ID "io.github.paoloojs.inknotes")'),
        );
        final linuxDesktop = File(
          'packaging/linux/io.github.paoloojs.inknotes.desktop',
        ).readAsStringSync();
        expect(
          linuxDesktop,
          contains('StartupWMClass=io.github.paoloojs.inknotes'),
        );

        final linuxApp = File('linux/runner/my_application.cc')
            .readAsStringSync();
        expect(linuxApp, contains('getPendingFiles'));
        expect(linuxApp, contains('file_open_channel_ready'));

        final iss = File('packaging/windows/inknotes.iss').readAsStringSync();
        expect(iss, contains('uninsdeletevalue uninsdeletekeyifempty'));

        final macConfig = File('macos/Runner/Configs/AppInfo.xcconfig')
            .readAsStringSync();
        expect(
          macConfig,
          contains('PRODUCT_BUNDLE_IDENTIFIER = io.github.paoloojs.inknotes'),
        );
        final macMenu = File('macos/Runner/Base.lproj/MainMenu.xib')
            .readAsStringSync();
        expect(macMenu, isNot(contains('APP_NAME')));
        final macScheme = File(
          'macos/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme',
        ).readAsStringSync();
        expect(macScheme, contains('BuildableName = "InkNotes.app"'));
        expect(macScheme, isNot(contains('ink_notes.app')));
        final macPbx = File('macos/Runner.xcodeproj/project.pbxproj')
            .readAsStringSync();
        expect(macPbx, contains('InkNotes.app'));
        expect(macPbx, isNot(contains('ink_notes.app')));
        expect(macPbx, isNot(contains('com.personal.inknotes')));
      },
    );

    test('CI, Release, package_linux, tool scripts, REUSE & E2E fake schema satisfy PR-H5', () {
      final packageLinux = File('packaging/linux/package_linux.sh')
          .readAsStringSync();
      expect(
        packageLinux,
        contains(
          'ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0',
        ),
      );
      expect(packageLinux, contains('sha256sum -c -'));

      final ciYml = File('.github/workflows/ci.yml').readAsStringSync();
      expect(ciYml, isNot(contains('continue-on-error:')));
      expect(ciYml, contains('flutter test -j 2'));

      final releaseYml = File('.github/workflows/release.yml')
          .readAsStringSync();
      expect(releaseYml, contains('dart run tool/check_spdx_headers.dart'));
      expect(releaseYml, contains('dart run tool/check_arch_ratchets.dart'));
      expect(
        releaseYml,
        contains(
          'dart format --output=none --set-exit-if-changed lib test tool integration_test',
        ),
      );
      expect(releaseYml, contains('./gradlew :app:testDebugUnitTest'));
      final testGateEnd = releaseYml.indexOf('\n  build-windows:');
      expect(testGateEnd, greaterThan(0));
      final testGateSection = releaseYml.substring(0, testGateEnd);
      final bootstrapIdx = testGateSection.indexOf(
        'flutter build apk --debug --config-only --no-pub',
      );
      final kotlinTestIdx = testGateSection.indexOf(
        './gradlew :app:testDebugUnitTest',
      );
      final androidWorkDirIdx = testGateSection.indexOf(
        'working-directory: android',
      );
      expect(
        bootstrapIdx,
        greaterThan(-1),
        reason: 'release.yml test-gate must bootstrap gitignored Android Gradle wrapper via --config-only before Kotlin unit tests',
      );
      expect(
        androidWorkDirIdx,
        greaterThan(bootstrapIdx),
        reason: 'working-directory: android must be configured for the Kotlin unit test step after bootstrap',
      );
      expect(
        kotlinTestIdx,
        greaterThan(androidWorkDirIdx),
        reason: 'Android Gradle wrapper bootstrap must run before :app:testDebugUnitTest',
      );
      expect(releaseYml, contains('android_release_signed'));
      expect(releaseYml, contains('def escape_prop('));
      expect(
        releaseYml,
        contains(
          "if: github.ref_type == 'tag' && needs.build-android.outputs.android_release_signed == 'true'",
        ),
      );

      final verifyPs1 = File('tool/verify.ps1').readAsStringSync();
      expect(verifyPs1, contains('tool/check_spdx_headers.dart'));
      expect(verifyPs1, contains('tool/check_docs_sync.dart'));

      final verifySh = File('tool/verify.sh').readAsStringSync();
      expect(verifySh, contains('tool/check_spdx_headers.dart'));
      expect(verifySh, contains('tool/check_docs_sync.dart'));

      final wtPs1 = File('tool/wt.ps1').readAsStringSync();
      expect(wtPs1, contains(r'$LASTEXITCODE -ne 0'));

      final reuseToml = File('REUSE.toml').readAsStringSync();
      expect(reuseToml, contains('"tool/arch_ratchet_baseline.json"'));

      // Verify E2E fake schema validator matches IncomingIntentParser.kt short action names.
      expect(
        () => FakeAndroidIntentBinaryMessenger.assertValidKotlinBridgePayload(
          const <String, Object?>{
            'action': 'VIEW',
            'files': <Map<String, Object?>>[
              <String, Object?>{
                'path': '/tmp/doc.pdf',
                'mimeType': 'application/pdf',
                'displayName': 'doc.pdf',
              },
            ],
          },
        ),
        returnsNormally,
      );
      expect(
        () => FakeAndroidIntentBinaryMessenger.assertValidKotlinBridgePayload(
          const <String, Object?>{
            'action': 'android.intent.action.VIEW',
            'files': <Map<String, Object?>>[],
          },
        ),
        throwsArgumentError,
      );
    });
  });
}
