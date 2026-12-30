// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/core/platform/desktop_file_open_service.dart';
import 'package:ink_notes/core/platform/incoming_file_path_parser.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/features/sync/data/inkpack_service.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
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

Future<void> _dispatchChannelCall(String channelName, MethodCall call) async {
  final encoded = const StandardMethodCodec().encodeMethodCall(call);
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(channelName, encoded, null);
}

void main() {
  group('Group 1: IncomingFilePathParser (CLI & URI parsing)', () {
    late Directory tempDir;
    late LocalLogService logger;
    late IncomingFilePathParser parser;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('inknotes_parser_test_');
      logger = LocalLogService(rootDirectory: tempDir);
      parser = IncomingFilePathParser(logger: logger);
    });

    tearDown(() async {
      await _deleteTempDirSafely(tempDir);
    });

    test('accepts .pdf/.PDF and .inkpack/.INKPACK regular files, quoted paths, and file:// URIs with %20 and Unicode', () async {
      final pdfLower = File(p.join(tempDir.path, 'lecture.pdf'))
        ..writeAsBytesSync(<int>[0x25, 0x50, 0x44, 0x46]);
      final pdfUpper = File(p.join(tempDir.path, 'SLIDES.PDF'))
        ..writeAsBytesSync(<int>[0x25, 0x50, 0x44, 0x46]);
      final packLower = File(p.join(tempDir.path, 'backup.inkpack'))
        ..writeAsBytesSync(<int>[0x50, 0x4B, 0x03, 0x04]);
      final packUpper = File(p.join(tempDir.path, 'LIBRARY.INKPACK'))
        ..writeAsBytesSync(<int>[0x50, 0x4B, 0x03, 0x04]);
      final unicodeSpaced = File(
        p.join(tempDir.path, 'appunti università — fisica 2.pdf'),
      )..writeAsBytesSync(<int>[0x25, 0x50, 0x44, 0x46]);

      final parsedLowerPdf = parser.parseSingle(pdfLower.path);
      expect(parsedLowerPdf, isNotNull);
      expect(parsedLowerPdf!.kind, IncomingDesktopFileKind.pdf);
      expect(parsedLowerPdf.isPdf, isTrue);

      final parsedUpperPdf = parser.parseSingle('"${pdfUpper.path}"');
      expect(parsedUpperPdf, isNotNull);
      expect(parsedUpperPdf!.kind, IncomingDesktopFileKind.pdf);
      expect(parsedUpperPdf.path, p.normalize(pdfUpper.path));

      final parsedLowerPack = parser.parseSingle("'${packLower.path}'");
      expect(parsedLowerPack, isNotNull);
      expect(parsedLowerPack!.kind, IncomingDesktopFileKind.inkpack);
      expect(parsedLowerPack.isInkpack, isTrue);

      final parsedUpperPack = parser.parseSingle(packUpper.path);
      expect(parsedUpperPack, isNotNull);
      expect(parsedUpperPack!.kind, IncomingDesktopFileKind.inkpack);

      final fileUri = Uri.file(unicodeSpaced.path).toString();
      expect(fileUri, contains('%20'));
      final parsedUri = parser.parseSingle(fileUri);
      expect(parsedUri, isNotNull);
      expect(parsedUri!.kind, IncomingDesktopFileKind.pdf);
      expect(parsedUri.path, p.normalize(unicodeSpaced.path));

      final quotedUri = parser.parseSingle('"$fileUri"');
      expect(quotedUri, isNotNull);
      expect(quotedUri!.path, p.normalize(unicodeSpaced.path));
    });

    test('filters CLI flags, unsupported extensions, missing files, and directories safely', () async {
      final txtFile = File(p.join(tempDir.path, 'notes.txt'))
        ..writeAsStringSync('hello');
      final exeFile = File(p.join(tempDir.path, 'tool.exe'))
        ..writeAsBytesSync(<int>[0x4D, 0x5A]);
      final sqliteFile = File(p.join(tempDir.path, 'library.sqlite'))
        ..writeAsBytesSync(<int>[0x53, 0x51]);
      final disguisedDir = Directory(p.join(tempDir.path, 'sneaky.pdf'))
        ..createSync();
      final disguisedPackDir = Directory(p.join(tempDir.path, 'folder.inkpack'))
        ..createSync();
      final missingPdf = p.join(tempDir.path, 'does_not_exist.pdf');

      expect(parser.parseSingle('--verbose'), isNull);
      expect(parser.parseSingle('-v'), isNull);
      expect(parser.parseSingle('""'), isNull);
      expect(parser.parseSingle('   '), isNull);
      expect(parser.parseSingle(txtFile.path), isNull);
      expect(parser.parseSingle(exeFile.path), isNull);
      expect(parser.parseSingle(sqliteFile.path), isNull);
      expect(parser.parseSingle(disguisedDir.path), isNull);
      expect(parser.parseSingle(disguisedPackDir.path), isNull);
      expect(parser.parseSingle(missingPdf), isNull);
      expect(parser.parseSingle('file://[invalid-uri'), isNull);
      expect(parser.parseSingle('bad\x00path.pdf'), isNull);

      final batch = parser.parseAll(<String>[
        '--enable-something',
        txtFile.path,
        missingPdf,
        disguisedDir.path,
      ]);
      expect(batch, isEmpty);
      expect(logger.hasLogsSync(), isTrue);
    });

    test(
      'parseAll deduplicates repeated paths within the same batch',
      () async {
        final pdfFile = File(p.join(tempDir.path, 'dedupe.pdf'))
          ..writeAsBytesSync(<int>[0x25, 0x50, 0x44, 0x46]);

        final results = parser.parseAll(<String>[
          pdfFile.path,
          '"${pdfFile.path}"',
          Uri.file(pdfFile.path).toString(),
        ]);
        expect(results, hasLength(1));
        expect(results.single.path, p.normalize(pdfFile.path));
      },
    );

    test('supports RFC 8089 file://localhost/... URIs on Windows, Linux, and macOS', () {
      final existingFiles = <String>{
        r'C:\Users\alice\lecture notes.pdf',
        '/home/alice/lecture notes.pdf',
        '/Users/alice/archive.inkpack',
      };

      final winParser = IncomingFilePathParser(
        entityTypeResolver: (path) => existingFiles.contains(path)
            ? FileSystemEntityType.file
            : FileSystemEntityType.notFound,
        isWindowsOverride: true,
        logger: logger,
      );
      final winLocalhost = winParser.parseSingle(
        'file://localhost/C:/Users/alice/lecture%20notes.pdf',
      );
      expect(winLocalhost, isNotNull);
      expect(winLocalhost!.kind, IncomingDesktopFileKind.pdf);
      expect(winLocalhost.path, r'C:\Users\alice\lecture notes.pdf');

      final winUpperLocalhost = winParser.parseSingle(
        'file://LOCALHOST/C:/Users/alice/lecture%20notes.pdf',
      );
      expect(winUpperLocalhost, isNotNull);
      expect(winUpperLocalhost!.path, r'C:\Users\alice\lecture notes.pdf');

      final posixParser = IncomingFilePathParser(
        entityTypeResolver: (path) => existingFiles.contains(path)
            ? FileSystemEntityType.file
            : FileSystemEntityType.notFound,
        isWindowsOverride: false,
        logger: logger,
      );
      final linuxLocalhost = posixParser.parseSingle(
        'file://localhost/home/alice/lecture%20notes.pdf',
      );
      expect(linuxLocalhost, isNotNull);
      expect(linuxLocalhost!.path, '/home/alice/lecture notes.pdf');

      final macLocalhost = posixParser.parseSingle(
        'file://LOCALHOST/Users/alice/archive.inkpack',
      );
      expect(macLocalhost, isNotNull);
      expect(macLocalhost!.kind, IncomingDesktopFileKind.inkpack);
      expect(macLocalhost.path, '/Users/alice/archive.inkpack');
    });
  });

  group('Group 2: DesktopFileOpenService (Cold-Start & Warm-Start)', () {
    late Directory tempDir;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = await Directory.systemTemp.createTemp('inknotes_service_test_');
    });

    tearDown(() async {
      await _deleteTempDirSafely(tempDir);
    });

    test('buffers cold-start arguments and drains deterministically when a handler attaches', () async {
      final pdfFile = File(p.join(tempDir.path, 'cold.pdf'))
        ..writeAsBytesSync(<int>[0x25, 0x50, 0x44, 0x46]);
      final packFile = File(p.join(tempDir.path, 'cold.inkpack'))
        ..writeAsBytesSync(<int>[0x50, 0x4B, 0x03, 0x04]);

      final logger = LocalLogService(rootDirectory: tempDir);
      final service = DesktopFileOpenService(
        channel: const MethodChannel('inknotes/test_cold_start'),
        isSupportedOverride: true,
        logger: logger,
      );
      addTearDown(service.dispose);

      service.seedInitialArgs(<String>[
        '--ignored-flag',
        pdfFile.path,
        packFile.path,
        p.join(tempDir.path, 'missing.pdf'),
      ]);
      expect(service.pendingFiles, hasLength(2));

      final received = <IncomingDesktopFile>[];
      service.attachHandler((file) async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        received.add(file);
      });
      await service.flush();

      expect(received, hasLength(2));
      expect(received[0].kind, IncomingDesktopFileKind.pdf);
      expect(received[0].path, p.normalize(pdfFile.path));
      expect(received[1].kind, IncomingDesktopFileKind.inkpack);
      expect(received[1].path, p.normalize(packFile.path));
      expect(service.pendingFiles, isEmpty);
    });

    test('handles warm-start MethodChannel single path, list, rapid deduplication, and malformed payloads', () async {
      const testChannelName = 'inknotes/test_warm_start';
      final pdfA = File(p.join(tempDir.path, 'warm_a.pdf'))
        ..writeAsBytesSync(<int>[0x25, 0x50, 0x44, 0x46]);
      final packB = File(p.join(tempDir.path, 'warm_b.inkpack'))
        ..writeAsBytesSync(<int>[0x50, 0x4B, 0x03, 0x04]);

      var now = DateTime.utc(2026, 12, 27, 12, 0, 0);
      final logger = LocalLogService(rootDirectory: tempDir);
      final service = DesktopFileOpenService(
        channel: const MethodChannel(testChannelName),
        isSupportedOverride: true,
        dedupeWindow: const Duration(seconds: 2),
        clock: () => now,
        logger: logger,
      );
      addTearDown(service.dispose);

      final received = <IncomingDesktopFile>[];
      service.startListening();
      service.attachHandler(received.add);

      // 1. Single String payload.
      await _dispatchChannelCall(
        testChannelName,
        MethodCall(kDesktopFileOpenMethodName, pdfA.path),
      );
      await service.flush();
      expect(received, hasLength(1));
      expect(received.single.path, p.normalize(pdfA.path));

      // 2. Rapid duplicate within dedupeWindow is suppressed.
      now = now.add(const Duration(milliseconds: 500));
      await _dispatchChannelCall(
        testChannelName,
        MethodCall(kDesktopFileOpenMethodName, <String>[pdfA.path]),
      );
      await service.flush();
      expect(received, hasLength(1));

      // 3. List payload after advancing past dedupeWindow delivers both.
      now = now.add(const Duration(seconds: 3));
      await _dispatchChannelCall(
        testChannelName,
        MethodCall(kDesktopFileOpenMethodName, <Object?>[
          null,
          42,
          pdfA.path,
          packB.path,
        ]),
      );
      await service.flush();
      expect(received, hasLength(3));
      expect(received[1].path, p.normalize(pdfA.path));
      expect(received[2].path, p.normalize(packB.path));

      // 4. Malformed payloads & unknown method names do not throw.
      await _dispatchChannelCall(
        testChannelName,
        const MethodCall(kDesktopFileOpenMethodName, null),
      );
      await _dispatchChannelCall(
        testChannelName,
        const MethodCall(kDesktopFileOpenMethodName, 12345),
      );
      await _dispatchChannelCall(
        testChannelName,
        const MethodCall(kDesktopFileOpenMethodName, <String, Object?>{
          'unexpected': true,
        }),
      );
      await _dispatchChannelCall(
        testChannelName,
        MethodCall('unknownMethod', pdfA.path),
      );
      await service.flush();
      expect(received, hasLength(3));
    });

    test('acts as a safe no-op when isSupportedOverride is false', () async {
      final pdfFile = File(p.join(tempDir.path, 'noop.pdf'))
        ..writeAsBytesSync(<int>[0x25, 0x50, 0x44, 0x46]);
      final service = DesktopFileOpenService(
        channel: const MethodChannel('inknotes/test_noop'),
        isSupportedOverride: false,
      );
      addTearDown(service.dispose);

      final received = <IncomingDesktopFile>[];
      service.seedInitialArgs(<String>[pdfFile.path]);
      service.startListening();
      service.attachHandler(received.add);
      await service.flush();

      expect(service.isSupported, isFalse);
      expect(service.pendingFiles, isEmpty);
      expect(received, isEmpty);
    });

    test('startListening drains native cold-start buffered files via getPendingFiles and deduplicates', () async {
      const channelName = 'inknotes/test_native_cold_buffer';
      const channel = MethodChannel(channelName);
      final pdf1 = File(p.join(tempDir.path, 'cold_1.pdf'))
        ..writeAsBytesSync(<int>[0x25, 0x50, 0x44, 0x46]);
      final pdf2 = File(p.join(tempDir.path, 'cold_2.pdf'))
        ..writeAsBytesSync(<int>[0x25, 0x50, 0x44, 0x46]);

      var getPendingCalls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            if (call.method == kDesktopFileOpenGetPendingMethodName) {
              getPendingCalls++;
              return <String>[pdf1.path, pdf2.path];
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final service = DesktopFileOpenService(
        channel: channel,
        isSupportedOverride: true,
      );
      addTearDown(service.dispose);

      // Pre-seed pdf1 via CLI args; native getPendingFiles returns [pdf1, pdf2].
      service.seedInitialArgs(<String>[pdf1.path]);
      service.startListening();

      final received = <IncomingDesktopFile>[];
      service.attachHandler(received.add);
      await service.flush();

      expect(getPendingCalls, 1);
      expect(received.map((f) => f.path).toList(), <String>[
        p.normalize(pdf1.path),
        p.normalize(pdf2.path),
      ]);
    });
  });

  group('Group 3: App & Library Handoff Integration (.pdf & .inkpack)', () {
    testWidgets(
      'routes .pdf handoff to importPdfAsNotebook and opens the created notebook without overwriting existing data',
      (WidgetTester tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_app_pdf_handoff_'),
        );
        expect(tempDir, isNotNull);
        addTearDown(() => _deleteTempDirSafely(tempDir!));

        final dirs = AppDirectories(overrideRootDir: tempDir);
        final db = LocalDatabase.forTesting(NativeDatabase.memory());

        final storage = PageStorageService(directories: dirs);
        final repo = LibraryRepository(database: db, storage: storage);

        final existing = await tester.runAsync(
          () => repo.createNotebook(title: 'Existing Notes'),
        );
        expect(existing, isNotNull);

        final pdfFile = await tester.runAsync(() async {
          final f = File(p.join(tempDir!.path, 'Thermodynamics.pdf'));
          await f.writeAsBytes(<int>[0x25, 0x50, 0x44, 0x46]);
          return f;
        });

        final fileOpenService = DesktopFileOpenService(
          channel: const MethodChannel('inknotes/test_app_pdf'),
          isSupportedOverride: true,
        );
        addTearDown(fileOpenService.dispose);
        fileOpenService.seedInitialArgs(<String>[pdfFile!.path]);

        final importedPdfPaths = <String>[];
        final openedNotebooks = <Notebook>[];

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
                    importedPdfPaths.add(sourcePdfPath);
                    return repo.createNotebook(
                      title: p.basenameWithoutExtension(sourcePdfPath),
                      folderId: folderId,
                    );
                  },
              onDesktopOpenNotebook: (_, notebook) async {
                openedNotebooks.add(notebook);
              },
            ),
          ),
        );

        final pdfDeadline = Stopwatch()..start();
        while (pdfDeadline.elapsed < const Duration(seconds: 15)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (!fileOpenService.isProcessing &&
              fileOpenService.pendingFiles.isEmpty &&
              openedNotebooks.isNotEmpty) {
            break;
          }
        }

        expect(importedPdfPaths, <String>[p.normalize(pdfFile.path)]);
        expect(openedNotebooks, hasLength(1));
        expect(openedNotebooks.single.title, 'Thermodynamics');

        final allNotebooks = await tester.runAsync(
          () => repo.getAllActiveNotebooks(),
        );
        expect(allNotebooks!.map((n) => n.id), contains(existing!.id));
        expect(allNotebooks, hasLength(2));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(db.close);
      },
    );

    testWidgets(
      'prompts confirmation before importing fresh .inkpack and collision dialog before importing colliding .inkpack (never silent overwrite)',
      (WidgetTester tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('inknotes_app_pack_handoff_'),
        );
        expect(tempDir, isNotNull);
        addTearDown(() => _deleteTempDirSafely(tempDir!));

        // 1. Export a real .inkpack archive from an isolated source repository.
        final exportDir = Directory(p.join(tempDir!.path, 'source_root'))
          ..createSync();
        final exportDirs = AppDirectories(overrideRootDir: exportDir);
        final exportDb = LocalDatabase.forTesting(NativeDatabase.memory());
        final exportStorage = PageStorageService(directories: exportDirs);
        final exportRepo = LibraryRepository(
          database: exportDb,
          storage: exportStorage,
        );
        final exportInkpack = InkpackService(
          repository: exportRepo,
          storage: exportStorage,
        );

        final archivePath = p.join(tempDir.path, 'calculus.inkpack');
        final exportedNotebook = await tester.runAsync(() async {
          final nb = await exportRepo.createNotebook(title: 'Calculus Archive');
          await exportInkpack.exportNotebookToInkpack(
            notebookId: nb.id,
            destinationFilePath: archivePath,
          );
          await exportDb.close();
          return nb;
        });
        expect(exportedNotebook, isNotNull);

        // 2. Mount InkNotesApp with a fresh empty target repository.
        final targetDir = Directory(p.join(tempDir.path, 'target_root'))
          ..createSync();
        final targetDirs = AppDirectories(overrideRootDir: targetDir);
        final targetDb = LocalDatabase.forTesting(NativeDatabase.memory());
        final targetStorage = PageStorageService(directories: targetDirs);
        final targetRepo = LibraryRepository(
          database: targetDb,
          storage: targetStorage,
        );

        var now = DateTime.utc(2026, 12, 27, 14, 0, 0);
        const channelName = 'inknotes/test_app_inkpack';
        final fileOpenService = DesktopFileOpenService(
          channel: const MethodChannel(channelName),
          isSupportedOverride: true,
          clock: () => now,
        );
        addTearDown(fileOpenService.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDirectoriesProvider.overrideWithValue(targetDirs),
              localDatabaseProvider.overrideWithValue(targetDb),
              pageStorageServiceProvider.overrideWithValue(targetStorage),
              libraryRepositoryProvider.overrideWithValue(targetRepo),
              desktopFileOpenServiceProvider.overrideWithValue(fileOpenService),
              autoBackupTriggerProvider.overrideWith((ref) async => null),
            ],
            child: const InkNotesApp(
              localeOverride: Locale('en'),
              home: Scaffold(body: SizedBox.shrink()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Future<void> waitUntil(bool Function() condition) async {
          final deadline = Stopwatch()..start();
          while (deadline.elapsed < const Duration(seconds: 15)) {
            if (condition()) return;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await tester.pump();
          }
        }

        // 3. Deliver fresh .inkpack -> confirmation dialog appears; Cancel keeps DB empty.
        await _dispatchChannelCall(
          channelName,
          MethodCall(kDesktopFileOpenMethodName, archivePath),
        );
        await waitUntil(
          () => find
              .byKey(const Key('desktop_inkpack_confirm_dialog'))
              .evaluate()
              .isNotEmpty,
        );

        expect(
          find.byKey(const Key('desktop_inkpack_confirm_dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('desktop_inkpack_cancel_button')),
        );
        await tester.pumpAndSettle();
        await waitUntil(
          () =>
              !fileOpenService.isProcessing &&
              fileOpenService.pendingFiles.isEmpty,
        );

        final afterCancel = await tester.runAsync(
          () => targetRepo.getAllActiveNotebooks(),
        );
        expect(afterCancel, isEmpty);

        // 4. Deliver again after dedupe window -> Confirm imports the notebook.
        now = now.add(const Duration(seconds: 5));
        await _dispatchChannelCall(
          channelName,
          MethodCall(kDesktopFileOpenMethodName, archivePath),
        );
        await waitUntil(
          () => find
              .byKey(const Key('desktop_inkpack_confirm_dialog'))
              .evaluate()
              .isNotEmpty,
        );

        expect(
          find.byKey(const Key('desktop_inkpack_confirm_dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('desktop_inkpack_confirm_button')),
        );
        await tester.pumpAndSettle();
        await waitUntil(
          () =>
              !fileOpenService.isProcessing &&
              fileOpenService.pendingFiles.isEmpty,
        );

        final afterConfirm = await tester.runAsync(
          () => targetRepo.getAllActiveNotebooks(),
        );
        expect(afterConfirm, hasLength(1));
        expect(afterConfirm!.single.id, exportedNotebook!.id);

        // Rename local copy to prove collision never silently overwrites it.
        await tester.runAsync(
          () => targetRepo.renameNotebook(
            exportedNotebook.id,
            'Local Edited Calculus',
          ),
        );

        // 5. Deliver the same .inkpack again -> collision dialog appears; confirm default (copy).
        now = now.add(const Duration(seconds: 5));
        await _dispatchChannelCall(
          channelName,
          MethodCall(kDesktopFileOpenMethodName, archivePath),
        );
        await waitUntil(
          () => find
              .byKey(const Key('inkpack_collision_dialog'))
              .evaluate()
              .isNotEmpty,
        );

        expect(
          find.byKey(const Key('inkpack_collision_dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('inkpack_collision_confirm_button')),
        );
        await tester.pumpAndSettle();
        await waitUntil(
          () =>
              !fileOpenService.isProcessing &&
              fileOpenService.pendingFiles.isEmpty,
        );

        final afterCollision = await tester.runAsync(
          () => targetRepo.getAllActiveNotebooks(),
        );
        expect(afterCollision, hasLength(2));
        final originalPreserved = afterCollision!.firstWhere(
          (n) => n.id == exportedNotebook.id,
        );
        expect(originalPreserved.title, 'Local Edited Calculus');
        final importedCopy = afterCollision.firstWhere(
          (n) => n.id != exportedNotebook.id,
        );
        expect(importedCopy.isImportedCopy, isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(targetDb.close);
      },
    );
  });

  group('Group 4: Desktop Packaging & Native Metadata Integrity', () {
    test(
      'Linux .desktop and Shared MIME Info XML declare .pdf and .inkpack',
      () async {
        final desktopFile = File(
          'packaging/linux/io.github.paoloojs.inknotes.desktop',
        );
        expect(await desktopFile.exists(), isTrue);
        final desktop = await desktopFile.readAsString();
        expect(desktop, contains('Exec=ink_notes %U'));
        expect(
          desktop,
          contains('MimeType=application/pdf;application/x-inknotes-inkpack;'),
        );
        expect(desktop, contains('SingleMainWindow=true'));

        final mimeFile = File(
          'packaging/linux/io.github.paoloojs.inknotes.xml',
        );
        expect(await mimeFile.exists(), isTrue);
        final mime = await mimeFile.readAsString();
        expect(mime, contains('application/x-inknotes-inkpack'));
        expect(mime, contains('<sub-class-of type="application/zip"/>'));
        expect(mime, contains('<glob pattern="*.inkpack"/>'));

        final linuxRunner = await File('linux/runner/my_application.cc')
            .readAsString();
        expect(linuxRunner, contains('G_APPLICATION_HANDLES_OPEN'));
        expect(linuxRunner, isNot(contains('G_APPLICATION_NON_UNIQUE')));
        expect(linuxRunner, contains('gtk_window_present'));
        expect(linuxRunner, contains(kDesktopFileOpenChannelName));
      },
    );

    test('Windows Inno Setup registers InkNotes.InkPack and optional .pdf OpenWithProgids without hijacking .pdf default', () async {
      final issFile = File('packaging/windows/inknotes.iss');
      expect(await issFile.exists(), isTrue);
      final iss = await issFile.readAsString();

      expect(iss, contains('ChangesAssociations=yes'));
      expect(iss, contains('InkNotes.InkPack'));
      expect(iss, contains('application/x-inknotes-inkpack'));
      expect(iss, contains(r'Software\Classes\.pdf\OpenWithProgids'));
      expect(iss, contains(r'SupportedTypes'));
      // Never overwrite the user's default PDF viewer on Software\Classes\.pdf.
      expect(
        iss,
        isNot(
          contains(
            r'Subkey: "Software\Classes\.pdf"; ValueType: string; ValueName: ""',
          ),
        ),
      );

      final winSingleInstance = await File('windows/runner/single_instance.h')
          .readAsString();
      expect(
        winSingleInstance,
        contains(r'Local\\InkNotes_SingleInstance_Mutex'),
      );
      expect(winSingleInstance, contains('64 * 1024'));
      expect(winSingleInstance, contains(kDesktopFileOpenChannelName));

      final winWindow = await File('windows/runner/flutter_window.cpp')
          .readAsString();
      expect(winWindow, contains('WM_COPYDATA'));
    });
  });
}
