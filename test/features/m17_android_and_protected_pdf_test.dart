import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/platform/android_intent_service.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/editor_screen.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/data/pdf_password_store.dart';
import 'package:ink_notes/features/library/presentation/widgets/pdf_password_dialog.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/desktop_shortcut_platform.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// Valid 1x1 RGBA PNG payload (67 bytes) for deterministic image import tests.
const List<int> _kTinyPngBytes = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
  0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54,
  0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01,
  0x0D, 0x0A, 0x2D, 0xB4,
  0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44,
  0xAE, 0x42, 0x60, 0x82,
];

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
  group(
    'Group 1: Static Android Packaging & Security Configuration',
    () {
      test(
        'AndroidManifest.xml declares fragile user data, large heap, split view, and VIEW/SEND/SEND_MULTIPLE filters',
        () async {
          final manifestFile = File('android/app/src/main/AndroidManifest.xml');
          expect(await manifestFile.exists(), isTrue);
          final manifest = await manifestFile.readAsString();

          expect(manifest, contains('android:hasFragileUserData="true"'));
          expect(manifest, contains('android:largeHeap="true"'));
          expect(manifest, contains('android:resizeableActivity="true"'));
          expect(manifest, contains('android.intent.action.VIEW'));
          expect(manifest, contains('android.intent.action.SEND'));
          expect(manifest, contains('android.intent.action.SEND_MULTIPLE'));
          expect(manifest, contains('application/pdf'));
          expect(manifest, contains('image/*'));
        },
      );

      test(
        '.gitignore excludes Android signing secrets (key.properties, *.jks, *.keystore)',
        () async {
          final gitignoreFile = File('.gitignore');
          expect(await gitignoreFile.exists(), isTrue);
          final lines = (await gitignoreFile.readAsLines())
              .map((line) => line.trim())
              .toSet();

          expect(lines, contains('android/key.properties'));
          expect(lines, contains('*.jks'));
          expect(lines, contains('*.keystore'));
        },
      );

      test(
        'android/app/build.gradle.kts loads key.properties with safe fallback to debug signing',
        () async {
          final gradleFile = File('android/app/build.gradle.kts');
          expect(await gradleFile.exists(), isTrue);
          final gradle = await gradleFile.readAsString();

          expect(gradle, contains('key.properties'));
          expect(gradle, contains('signingConfigs'));
          expect(gradle, contains('signingConfigs.getByName("debug")'));
          expect(gradle, contains('release'));
        },
      );
    },
  );

  group(
    'Group 2: Android Intent Bridge (AndroidIntentService)',
    () {
      test(
        'IncomingIntentPayload.fromMap parses VIEW PDF, SEND image, SEND_MULTIPLE images, and rejects malformed input',
        () {
          // 1. VIEW PDF payload (full Android action prefix normalized to VIEW).
          final pdfPayload = IncomingIntentPayload.fromMap(<String, Object?>{
            'action': 'android.intent.action.VIEW',
            'files': <Map<String, Object?>>[
              <String, Object?>{
                'path': '/cache/incoming/thermodynamics.pdf',
                'mimeType': 'application/pdf',
                'displayName': 'thermodynamics.pdf',
              },
            ],
          });
          expect(pdfPayload, isNotNull);
          expect(pdfPayload!.action, 'VIEW');
          expect(pdfPayload.kind, IncomingIntentKind.pdf);
          expect(pdfPayload.isEmpty, isFalse);
          expect(pdfPayload.files.length, 1);
          expect(
            pdfPayload.files.single.path,
            '/cache/incoming/thermodynamics.pdf',
          );
          expect(pdfPayload.files.single.mimeType, 'application/pdf');
          expect(pdfPayload.files.single.displayName, 'thermodynamics.pdf');
          expect(pdfPayload.files.single.isPdf, isTrue);
          expect(pdfPayload.files.single.isImage, isFalse);

          // 2. SEND single image payload.
          final singleImagePayload =
              IncomingIntentPayload.fromMap(<String, Object?>{
            'action': 'SEND',
            'files': <Map<String, Object?>>[
              <String, Object?>{
                'path': '/cache/incoming/board_photo.jpg',
                'mimeType': 'image/jpeg',
                'displayName': 'board_photo.jpg',
              },
            ],
          });
          expect(singleImagePayload, isNotNull);
          expect(singleImagePayload!.action, 'SEND');
          expect(singleImagePayload.kind, IncomingIntentKind.images);
          expect(singleImagePayload.isEmpty, isFalse);
          expect(singleImagePayload.files.length, 1);
          expect(singleImagePayload.files.single.isImage, isTrue);
          expect(singleImagePayload.files.single.isPdf, isFalse);

          // 3. SEND_MULTIPLE multi-image payload.
          final multiImagePayload =
              IncomingIntentPayload.fromMap(<String, Object?>{
            'action': 'android.intent.action.SEND_MULTIPLE',
            'files': <Map<String, Object?>>[
              <String, Object?>{
                'path': '/cache/incoming/slide_1.png',
                'mimeType': 'image/png',
                'displayName': 'slide_1.png',
              },
              <String, Object?>{
                'path': '/cache/incoming/slide_2.jpg',
                'mimeType': 'image/jpeg',
                'displayName': 'slide_2.jpg',
              },
            ],
          });
          expect(multiImagePayload, isNotNull);
          expect(multiImagePayload!.action, 'SEND_MULTIPLE');
          expect(multiImagePayload.kind, IncomingIntentKind.images);
          expect(multiImagePayload.files.length, 2);
          expect(
            multiImagePayload.files.every((f) => f.isImage && !f.isPdf),
            isTrue,
          );

          // 4. Empty, null, and malformed payloads safely return null.
          expect(IncomingIntentPayload.fromMap(null), isNull);
          expect(IncomingIntentPayload.fromMap('malformed'), isNull);
          expect(IncomingIntentPayload.fromMap(<String, Object?>{}), isNull);
          expect(
            IncomingIntentPayload.fromMap(<String, Object?>{
              'action': 'VIEW',
              'files': <Object?>[],
            }),
            isNull,
          );
          expect(
            IncomingIntentPayload.fromMap(<String, Object?>{
              'action': 'SEND',
              'files': 'not-a-list',
            }),
            isNull,
          );
          expect(
            IncomingIntentPayload.fromMap(<String, Object?>{
              'action': 'VIEW',
              'files': <Map<String, Object?>>[
                <String, Object?>{
                  'path': '   ',
                  'mimeType': 'application/pdf',
                  'displayName': 'empty.pdf',
                },
              ],
            }),
            isNull,
          );
          expect(
            IncomingIntentPayload.fromMap(<String, Object?>{
              'action': 'SEND',
              'files': <Map<String, Object?>>[
                <String, Object?>{
                  'path': '/cache/incoming/readme.txt',
                  'mimeType': 'text/plain',
                  'displayName': 'readme.txt',
                },
              ],
            }),
            isNull,
          );
          expect(IncomingIntentFile.fromMap(null), isNull);
          expect(
            IncomingIntentFile.fromMap(<String, Object?>{'path': ''}),
            isNull,
          );
        },
      );

      test(
        'AndroidIntentService acts as a safe no-op on non-Android platforms',
        () async {
          TestWidgetsFlutterBinding.ensureInitialized();
          const testChannel = MethodChannel('inknotes/test_intents_noop');
          var channelCalls = 0;

          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(testChannel, (MethodCall call) async {
            channelCalls++;
            return null;
          });
          addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(testChannel, null);
          });

          final service = AndroidIntentService(
            channel: testChannel,
            isAndroidOverride: false,
          );
          addTearDown(service.dispose);

          expect(service.isSupported, isFalse);
          service.startListening();
          final initial = await service.getInitialIntent();
          expect(initial, isNull);
          expect(channelCalls, 0);
        },
      );

      test(
        'AndroidIntentService reads getInitialIntent and streams live onNewIntent pushes on Android',
        () async {
          TestWidgetsFlutterBinding.ensureInitialized();
          const channel = MethodChannel(kAndroidIntentsChannelName);

          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, (MethodCall call) async {
            if (call.method == 'getInitialIntent') {
              return <String, Object?>{
                'action': 'VIEW',
                'files': <Map<String, Object?>>[
                  <String, Object?>{
                    'path': '/cache/incoming/exam_sheet.pdf',
                    'mimeType': 'application/pdf',
                    'displayName': 'exam_sheet.pdf',
                  },
                ],
              };
            }
            return null;
          });
          addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(channel, null);
          });

          final service = AndroidIntentService(
            channel: channel,
            isAndroidOverride: true,
          );
          addTearDown(service.dispose);

          expect(service.isSupported, isTrue);

          final initial = await service.getInitialIntent();
          expect(initial, isNotNull);
          expect(initial!.action, 'VIEW');
          expect(initial.kind, IncomingIntentKind.pdf);
          expect(initial.files.single.displayName, 'exam_sheet.pdf');

          service.startListening();
          final liveFuture = service.incomingIntents.first;

          final encodedCall = const StandardMethodCodec().encodeMethodCall(
            const MethodCall(
              'onNewIntent',
              <String, Object?>{
                'action': 'SEND',
                'files': <Map<String, Object?>>[
                  <String, Object?>{
                    'path': '/cache/incoming/circuit.png',
                    'mimeType': 'image/png',
                    'displayName': 'circuit.png',
                  },
                ],
              },
            ),
          );

          await TestDefaultBinaryMessengerBinding
              .instance.defaultBinaryMessenger
              .handlePlatformMessage(
            kAndroidIntentsChannelName,
            encodedCall,
            null,
          );

          final livePayload = await liveFuture.timeout(
            const Duration(seconds: 2),
          );
          expect(livePayload.action, 'SEND');
          expect(livePayload.kind, IncomingIntentKind.images);
          expect(livePayload.files.single.path, '/cache/incoming/circuit.png');
          expect(livePayload.files.single.displayName, 'circuit.png');
        },
      );

      test(
        'importPayload with multiple images creates a notebook with one ImagePageObject per page',
        () async {
          final tempRoot = await Directory.systemTemp.createTemp(
            'ink_notes_m17_intent_import_',
          );
          addTearDown(() => _deleteTempDirSafely(tempRoot));

          final stagingDir = Directory(p.join(tempRoot.path, 'staging'));
          await stagingDir.create(recursive: true);
          final image1 = File(p.join(stagingDir.path, 'board_1.png'));
          final image2 = File(p.join(stagingDir.path, 'board_2.png'));
          await image1.writeAsBytes(_kTinyPngBytes, flush: true);
          await image2.writeAsBytes(_kTinyPngBytes, flush: true);

          final appRoot = Directory(p.join(tempRoot.path, 'app_data'));
          final dirs = AppDirectories(overrideRootDir: appRoot);
          final db = LocalDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final storage = PageStorageService(directories: dirs);
          final repo = LibraryRepository(database: db, storage: storage);

          final service = AndroidIntentService(isAndroidOverride: true);
          addTearDown(service.dispose);

          final payload = IncomingIntentPayload(
            action: 'SEND_MULTIPLE',
            kind: IncomingIntentKind.images,
            files: <IncomingIntentFile>[
              IncomingIntentFile(
                path: image1.path,
                mimeType: 'image/png',
                displayName: 'board_1.png',
              ),
              IncomingIntentFile(
                path: image2.path,
                mimeType: 'image/png',
                displayName: 'board_2.png',
              ),
            ],
          );

          final result = await service.importPayload(
            payload: payload,
            repository: repo,
            defaultImagesNotebookTitle: 'Shared Board Photos',
          );

          expect(result, isNotNull);
          expect(result!.kind, IncomingIntentKind.images);
          expect(result.importedCount, 2);
          expect(result.notebooks.length, 1);
          expect(result.primaryNotebook, isNotNull);
          expect(result.primaryNotebook!.title, 'Shared Board Photos');

          final notebooks = await repo.watchNotebooks(allFolders: true).first;
          expect(notebooks.length, 1);
          final notebook = notebooks.single;
          expect(notebook.id, result.primaryNotebook!.id);

          final pages = await repo.getActivePages(notebook.id);
          expect(pages.length, 2);

          for (final page in pages) {
            final sidecar = await repo.loadPageSidecar(
              notebookId: notebook.id,
              pageId: page.id,
            );
            final imageObjects =
                sidecar.objects.whereType<ImagePageObject>().toList();
            expect(imageObjects.length, 1);

            final copiedAsset = await storage.resolveImageFile(
              imageObjects.single,
            );
            expect(copiedAsset, isNotNull);
            expect(await copiedAsset!.exists(), isTrue);
          }
        },
      );
    },
  );

  group(
    'Group 3: Password-Protected PDF (PdfPasswordStore & PdfPasswordDialog)',
    () {
      test(
        'PdfPasswordStore remember/get/invalidate/clear normalizes Windows and POSIX paths',
        () {
          final store = PdfPasswordStore();

          expect(store.cachedCount, 0);
          expect(store.get('/missing/doc.pdf'), isNull);

          store.remember(r'C:\Notes\Physics\quantum.pdf', 'planck-1900');
          expect(store.cachedCount, 1);
          expect(store.get('C:/Notes/Physics/quantum.pdf'), 'planck-1900');
          expect(store.get(r'C:\Notes\Physics\quantum.pdf'), 'planck-1900');

          store.invalidate('C:/Notes/Physics/quantum.pdf');
          expect(store.get(r'C:\Notes\Physics\quantum.pdf'), isNull);
          expect(store.cachedCount, 0);

          store.remember('/docs/a.pdf', 'alpha');
          store.remember('/docs/b.pdf', 'beta');
          expect(store.cachedCount, 2);

          store.clear();
          expect(store.cachedCount, 0);
          expect(store.get('/docs/a.pdf'), isNull);
          expect(store.get('/docs/b.pdf'), isNull);
        },
      );

      test(
        'createPasswordProvider tries cache first, evicts stale entries, retries with isRetry, handles cancel & aliasPath',
        () async {
          final store = PdfPasswordStore();
          store.remember('/docs/encrypted.pdf', 'stale-pw');

          final requests = <PdfPasswordRequest>[];
          final queuedResponses = <String?>['wrong-pw', 'correct-pw'];

          final provider = store.createPasswordProvider(
            filePath: '/docs/encrypted.pdf',
            documentTitle: 'Encrypted Lecture',
            promptOverride: (PdfPasswordRequest req) async {
              requests.add(req);
              return queuedResponses.removeAt(0);
            },
          );

          // 1. Returns cached password without invoking prompt callback.
          expect(await provider(), 'stale-pw');
          expect(requests, isEmpty);

          // 2. Stale cached password failed -> evicted and user prompted (isRetry: false).
          expect(await provider(), 'wrong-pw');
          expect(requests.length, 1);
          expect(requests.last.filePath, '/docs/encrypted.pdf');
          expect(requests.last.documentTitle, 'Encrypted Lecture');
          expect(requests.last.isRetry, isFalse);
          expect(store.get('/docs/encrypted.pdf'), 'wrong-pw');

          // 3. Wrong user password failed -> evicted and re-prompted (isRetry: true).
          expect(await provider(), 'correct-pw');
          expect(requests.length, 2);
          expect(requests.last.isRetry, isTrue);
          expect(store.get('/docs/encrypted.pdf'), 'correct-pw');

          // 4. Cancellation (null) returns null without caching.
          final cancelStore = PdfPasswordStore();
          final cancelProvider = cancelStore.createPasswordProvider(
            filePath: '/docs/cancelled.pdf',
            documentTitle: 'Cancelled PDF',
            promptOverride: (_) async => null,
          );
          expect(await cancelProvider(), isNull);
          expect(cancelStore.get('/docs/cancelled.pdf'), isNull);
          expect(cancelStore.cachedCount, 0);

          // 5. Caches password under both filePath and aliasPath when supplied,
          //    and respects global setPromptCallback / clearPromptCallback.
          final aliasStore = PdfPasswordStore();
          Future<String?> globalPrompt(PdfPasswordRequest req) async =>
              'shared-secret';
          aliasStore.setPromptCallback(globalPrompt);

          final aliasProvider = aliasStore.createPasswordProvider(
            filePath: r'C:\staging\imported.pdf',
            aliasPath: 'notebooks/nb-42/source.pdf',
            documentTitle: 'Imported PDF',
          );
          expect(await aliasProvider(), 'shared-secret');
          expect(aliasStore.get('C:/staging/imported.pdf'), 'shared-secret');
          expect(
            aliasStore.get('notebooks/nb-42/source.pdf'),
            'shared-secret',
          );

          aliasStore.clearPromptCallback(globalPrompt);
          final noPromptProvider = aliasStore.createPasswordProvider(
            filePath: '/docs/unprompted.pdf',
          );
          expect(await noPromptProvider(), isNull);
        },
      );

      testWidgets(
        'PdfPasswordDialog toggles visibility and submits entered password',
        (WidgetTester tester) async {
          await tester.binding.setSurfaceSize(const Size(1280, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final tempDir = await tester.runAsync(
            () => Directory.systemTemp.createTemp('ink_notes_m17_dialog_sub_'),
          );
          addTearDown(() => _deleteTempDirSafely(tempDir!));
          final dirs = AppDirectories(overrideRootDir: tempDir);

          String? poppedResult = '__unset__';
          const openBtnKey = Key('open_pdf_password_dialog');

          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
              child: InkNotesApp(
                home: Scaffold(
                  body: Center(
                    child: Builder(
                      builder: (BuildContext context) {
                        return FilledButton(
                          key: openBtnKey,
                          onPressed: () async {
                            poppedResult = await showPdfPasswordDialog(
                              context,
                              documentTitle: 'Linear Algebra.pdf',
                            );
                          },
                          child: const Text('Open'),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(openBtnKey));
          await tester.pumpAndSettle();

          final inputFinder = find.byKey(const Key('pdf_password_input'));
          final toggleFinder =
              find.byKey(const Key('pdf_password_visibility_toggle'));
          final cancelFinder = find.byKey(const Key('pdf_password_cancel'));
          final submitFinder = find.byKey(const Key('pdf_password_submit'));

          expect(find.byType(PdfPasswordDialog), findsOneWidget);
          expect(inputFinder, findsOneWidget);
          expect(toggleFinder, findsOneWidget);
          expect(cancelFinder, findsOneWidget);
          expect(submitFinder, findsOneWidget);

          final l10n = AppLocalizations.of(
            tester.element(find.byType(PdfPasswordDialog)),
          )!;
          expect(find.text(l10n.pdfPasswordIncorrectError), findsNothing);

          // Starts obscured, toggles to visible and back to obscured.
          expect(tester.widget<TextField>(inputFinder).obscureText, isTrue);

          await tester.tap(toggleFinder);
          await tester.pump();
          expect(tester.widget<TextField>(inputFinder).obscureText, isFalse);

          await tester.tap(toggleFinder);
          await tester.pump();
          expect(tester.widget<TextField>(inputFinder).obscureText, isTrue);

          // Enter password and submit.
          await tester.enterText(inputFinder, 'Euler-1748!');
          await tester.pump();
          await tester.tap(submitFinder);
          await tester.pumpAndSettle();

          expect(find.byType(PdfPasswordDialog), findsNothing);
          expect(poppedResult, 'Euler-1748!');

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        },
      );

      testWidgets(
        'PdfPasswordDialog shows incorrect-password error on retry and pops null on cancel',
        (WidgetTester tester) async {
          await tester.binding.setSurfaceSize(const Size(1280, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final tempDir = await tester.runAsync(
            () => Directory.systemTemp.createTemp('ink_notes_m17_dialog_can_'),
          );
          addTearDown(() => _deleteTempDirSafely(tempDir!));
          final dirs = AppDirectories(overrideRootDir: tempDir);

          String? poppedResult = '__unset__';
          const openBtnKey = Key('open_pdf_password_dialog_retry');

          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
              child: InkNotesApp(
                home: Scaffold(
                  body: Center(
                    child: Builder(
                      builder: (BuildContext context) {
                        return FilledButton(
                          key: openBtnKey,
                          onPressed: () async {
                            poppedResult = await showPdfPasswordDialog(
                              context,
                              documentTitle: 'Calculus.pdf',
                              isRetry: true,
                            );
                          },
                          child: const Text('Open Retry'),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(openBtnKey));
          await tester.pumpAndSettle();

          expect(find.byType(PdfPasswordDialog), findsOneWidget);
          final l10n = AppLocalizations.of(
            tester.element(find.byType(PdfPasswordDialog)),
          )!;
          expect(find.text(l10n.pdfPasswordIncorrectError), findsOneWidget);

          await tester.tap(find.byKey(const Key('pdf_password_cancel')));
          await tester.pumpAndSettle();

          expect(find.byType(PdfPasswordDialog), findsNothing);
          expect(poppedResult, isNull);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        },
      );
    },
  );

  group(
    'Group 4: Android Split-Screen 2-Row Toolbar & Mobile Tooltip Polish',
    () {
      testWidgets(
        'renders 2-row compact toolbar at 420x800 without overflow, keeps tools scrollable, and clamps popovers',
        (WidgetTester tester) async {
          await tester.binding.setSurfaceSize(const Size(420, 800));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final tempDir = await tester.runAsync(
            () => Directory.systemTemp.createTemp('ink_notes_m17_split_'),
          );
          addTearDown(() => _deleteTempDirSafely(tempDir!));
          final dirs = AppDirectories(overrideRootDir: tempDir);

          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
              child: const InkNotesApp(home: EditorScreen()),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);

          // Narrow split-screen viewport switches to the 2-row compact toolbar.
          expect(
            find.byKey(const Key('editor_toolbar_compact_two_row')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('editor_toolbar_compact_top_row')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('editor_toolbar_compact_tools_row')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('toolbar_compact_overflow_menu')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('toolbar_undo_button')), findsOneWidget);
          expect(find.byKey(const Key('toolbar_redo_button')), findsOneWidget);

          // Bottom tool strip occupies the full compact toolbar width and scrolls cleanly.
          final topRect = tester.getRect(
            find.byKey(const Key('editor_toolbar_compact_top_row')),
          );
          final toolsRect = tester.getRect(
            find.byKey(const Key('editor_toolbar_compact_tools_row')),
          );
          expect(toolsRect.top, greaterThanOrEqualTo(topRect.bottom));
          expect(toolsRect.width, closeTo(topRect.width, 1.0));
          expect(toolsRect.width, greaterThan(350.0));

          final toolsScroll = find.descendant(
            of: find.byKey(const Key('editor_toolbar_compact_tools_row')),
            matching: find.byType(SingleChildScrollView),
          );
          expect(toolsScroll, findsOneWidget);
          await tester.drag(toolsScroll, const Offset(-180, 0));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Scroll back to start and open Pen, Eraser, and Shape popovers:
          // all must fit cleanly within (420 - 24) = 396 px without overflow.
          await tester.drag(toolsScroll, const Offset(220, 0));
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('toolbar_pen_slot_1')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('pen_settings_popover')), findsOneWidget);
          expect(
            tester.getSize(find.byKey(const Key('pen_settings_popover'))).width,
            lessThanOrEqualTo(396.0),
          );
          expect(tester.takeException(), isNull);

          final eraserBtn = find.byKey(const Key('toolbar_eraser_button'));
          await tester.ensureVisible(eraserBtn);
          await tester.pumpAndSettle();
          await tester.tap(eraserBtn);
          await tester.pumpAndSettle();
          await tester.tap(eraserBtn);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('eraser_settings_popover')),
            findsOneWidget,
          );
          expect(
            tester
                .getSize(find.byKey(const Key('eraser_settings_popover')))
                .width,
            lessThanOrEqualTo(396.0),
          );
          expect(tester.takeException(), isNull);

          final shapeBtn = find.byKey(const Key('toolbar_shape_button'));
          await tester.ensureVisible(shapeBtn);
          await tester.pumpAndSettle();
          await tester.tap(shapeBtn);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('shape_settings_popover')),
            findsOneWidget,
          );
          expect(
            tester
                .getSize(find.byKey(const Key('shape_settings_popover')))
                .width,
            lessThanOrEqualTo(396.0),
          );
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        },
      );

      testWidgets(
        'hides keyboard shortcut hints (Ctrl+, etc.) and ? button on TargetPlatform.android',
        (WidgetTester tester) async {
          expect(isDesktopShortcutPlatform(TargetPlatform.windows), isTrue);
          expect(isDesktopShortcutPlatform(TargetPlatform.linux), isTrue);
          expect(isDesktopShortcutPlatform(TargetPlatform.macOS), isTrue);
          expect(isDesktopShortcutPlatform(TargetPlatform.android), isFalse);
          expect(isDesktopShortcutPlatform(TargetPlatform.iOS), isFalse);

          await tester.binding.setSurfaceSize(const Size(1280, 800));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final tempDir = await tester.runAsync(
            () => Directory.systemTemp.createTemp('ink_notes_m17_android_tt_'),
          );
          addTearDown(() => _deleteTempDirSafely(tempDir!));
          final dirs = AppDirectories(overrideRootDir: tempDir);

          // 1. On TargetPlatform.android: no Tooltip contains 'Ctrl+' and '?' button is hidden.
          debugDefaultTargetPlatformOverride = TargetPlatform.android;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);

          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
              child: const InkNotesApp(home: EditorScreen()),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('toolbar_shortcuts_button')),
            findsNothing,
          );

          final androidTooltips = tester
              .widgetList<Tooltip>(find.byType(Tooltip))
              .map((t) => t.message ?? '')
              .toList();
          expect(androidTooltips, isNotEmpty);
          for (final msg in androidTooltips) {
            expect(
              msg.contains('Ctrl+'),
              isFalse,
              reason: 'Android tooltip should not contain Ctrl+: "$msg"',
            );
          }

          // 2. On TargetPlatform.windows: '?' button is shown and Ctrl+ tooltips are preserved.
          debugDefaultTargetPlatformOverride = TargetPlatform.windows;
          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDirectoriesProvider.overrideWithValue(dirs)],
              child: const InkNotesApp(home: EditorScreen()),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('toolbar_shortcuts_button')),
            findsOneWidget,
          );
          final desktopTooltips = tester
              .widgetList<Tooltip>(find.byType(Tooltip))
              .map((t) => t.message ?? '')
              .toList();
          expect(
            desktopTooltips.any((m) => m.contains('Ctrl+Z')),
            isTrue,
          );

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          debugDefaultTargetPlatformOverride = null;
        },
      );
    },
  );
}
