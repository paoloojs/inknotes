// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/library/domain/folder.dart';
import 'package:ink_notes/features/sync/data/inkpack/inkpack_manifest_validator.dart';
import 'package:ink_notes/features/sync/data/inkpack/inkpack_models.dart';
import 'package:ink_notes/features/sync/data/inkpack/inkpack_page_validator.dart';
import 'package:ink_notes/features/sync/data/inkpack/inkpack_security.dart';
import 'package:ink_notes/features/sync/data/inkpack/inkpack_streaming_io.dart';
import 'package:ink_notes/features/sync/data/inkpack_service.dart';
import 'package:path/path.dart' as p;

void main() {
  group('InkpackModels & InkpackException', () {
    test('InkpackException formats message clearly', () {
      const ex = InkpackException('corrupt archive');
      expect(ex.message, 'corrupt archive');
      expect(ex.toString(), 'InkpackException: corrupt archive');
    });

    test('InkpackService constants match InkpackFormatConstants', () {
      expect(
        InkpackService.formatVersion,
        InkpackFormatConstants.formatVersion,
      );
      expect(
        InkpackService.defaultMaxDecompressedBytes,
        InkpackFormatConstants.defaultMaxDecompressedBytes,
      );
    });
  });

  group('InkpackSecurity', () {
    test('validateImportArgs rejects non-positive cap and blank path', () {
      expect(
        () => InkpackSecurity.validateImportArgs(
          archiveFilePath: 'backup.inkpack',
          maxDecompressedBytes: 1024,
        ),
        returnsNormally,
      );
      expect(
        () => InkpackSecurity.validateImportArgs(
          archiveFilePath: 'backup.inkpack',
          maxDecompressedBytes: 0,
        ),
        throwsA(isA<InkpackException>()),
      );
      expect(
        () => InkpackSecurity.validateImportArgs(
          archiveFilePath: '   ',
          maxDecompressedBytes: 1024,
        ),
        throwsA(isA<InkpackException>()),
      );
    });

    test('isForbiddenSqlitePath and isIgnoredAssetFileName classify paths', () {
      expect(InkpackSecurity.isForbiddenSqlitePath('library.sqlite'), isTrue);
      expect(
        InkpackSecurity.isForbiddenSqlitePath('dir/BACKUP.SQLITE-wal'),
        isTrue,
      );
      expect(InkpackSecurity.isForbiddenSqlitePath('manifest.json'), isFalse);

      expect(InkpackSecurity.isIgnoredAssetFileName('photo.png'), isFalse);
      expect(InkpackSecurity.isIgnoredAssetFileName('photo.tmp'), isTrue);
      expect(InkpackSecurity.isIgnoredAssetFileName('photo.BAK'), isTrue);
      expect(
        InkpackSecurity.isIgnoredAssetFileName('img.corrupt.1700000000'),
        isTrue,
      );
    });

    test('validateSingleSegment accepts safe segments and rejects unsafe', () {
      for (final valid in const <String>[
        'nb-123',
        'page_01',
        'diagram.png',
        'a.b.c',
      ]) {
        expect(
          () => InkpackSecurity.validateSingleSegment(valid, 'id'),
          returnsNormally,
        );
      }

      for (final invalid in const <String>[
        '',
        '.',
        '..',
        'a/b',
        r'a\b',
        'bad\u0000id',
        '../escape',
      ]) {
        expect(
          () => InkpackSecurity.validateSingleSegment(invalid, 'id'),
          throwsA(isA<InkpackException>()),
          reason: 'Expected "$invalid" to be rejected',
        );
      }
    });

    test(
      'sanitizeSidecarForExport strips fallbackAbsPath and preserves metadata',
      () {
        const cleanImage = ImagePageObject(
          id: 'img-1',
          x: 10,
          y: 20,
          width: 200,
          height: 150,
          imageRelPath: r'notebooks\nb1\assets\fig.png',
          fallbackAbsPath: r'C:\Users\alice\Pictures\fig.png',
        );
        const unsafeImage = ImagePageObject(
          id: 'img-2',
          x: 0,
          y: 0,
          width: 50,
          height: 50,
          imageRelPath: '../../etc/passwd',
          fallbackAbsPath: '/etc/passwd',
        );
        const textObj = TextPageObject(
          id: 'txt-1',
          x: 30,
          y: 40,
          width: 120,
          height: 40,
          text: 'Euler identity',
        );

        const raw = PageSidecarData(
          objects: <PageObject>[cleanImage, unsafeImage, textObj],
          rotationQuarterTurns: 1,
          isBookmarked: true,
          outlineTitle: 'Chapter 1',
          isConflictCopy: true,
          conflictSourcePageIndex: 3,
        );

        final sanitized = InkpackSecurity.sanitizeSidecarForExport(raw);
        expect(sanitized.rotationQuarterTurns, 1);
        expect(sanitized.isBookmarked, isTrue);
        expect(sanitized.outlineTitle, 'Chapter 1');
        expect(sanitized.isConflictCopy, isTrue);
        expect(sanitized.conflictSourcePageIndex, 3);
        expect(sanitized.objects, hasLength(3));

        final outClean = sanitized.objects[0] as ImagePageObject;
        expect(outClean.imageRelPath, 'notebooks/nb1/assets/fig.png');
        expect(outClean.fallbackAbsPath, isNull);

        final outUnsafe = sanitized.objects[1] as ImagePageObject;
        expect(outUnsafe.imageRelPath, isEmpty);
        expect(outUnsafe.fallbackAbsPath, isNull);

        expect(sanitized.objects[2], same(textObj));
      },
    );

    test(
      'sha256Hex and verifySha256Digest validate digests case-insensitively',
      () {
        final digest = InkpackSecurity.sha256Hex(utf8.encode('inknotes'));
        expect(
          () => InkpackSecurity.verifySha256Digest(
            digest,
            digest.toUpperCase(),
            'inkpack.json',
          ),
          returnsNormally,
        );
        expect(
          () => InkpackSecurity.verifySha256Digest(
            digest,
            '0' * 64,
            'inkpack.json',
          ),
          throwsA(
            isA<InkpackException>().having(
              (e) => e.message,
              'message',
              contains('SHA-256 checksum mismatch'),
            ),
          ),
        );
      },
    );

    test('JSON field readers and timestamp parser validate strict types', () {
      final map = <String, Object?>{
        'count': 3,
        'wholeDouble': 4.0,
        'fraction': 4.5,
        'name': 'Calculus',
        'empty': '',
      };

      expect(InkpackSecurity.readRequiredInt(map, 'count', 'src'), 3);
      expect(InkpackSecurity.readRequiredInt(map, 'wholeDouble', 'src'), 4);
      expect(
        () => InkpackSecurity.readRequiredInt(map, 'fraction', 'src'),
        throwsA(isA<InkpackException>()),
      );
      expect(
        InkpackSecurity.readRequiredString(map, 'name', 'src'),
        'Calculus',
      );
      expect(
        () => InkpackSecurity.readRequiredString(map, 'empty', 'src'),
        throwsA(isA<InkpackException>()),
      );

      final parsed = InkpackSecurity.parseTimestamp(
        '2026-06-01T12:00:00.000Z',
        'updatedAt',
        'src',
      );
      expect(parsed, DateTime.utc(2026, 6, 1, 12));
      expect(
        InkpackSecurity.parseTimestamp(null, 'updatedAt', 'src').isUtc,
        isTrue,
      );
      expect(
        () => InkpackSecurity.parseTimestamp(12345, 'updatedAt', 'src'),
        throwsA(isA<InkpackException>()),
      );
      expect(
        () => InkpackSecurity.parseTimestamp('not-a-date', 'updatedAt', 'src'),
        throwsA(isA<InkpackException>()),
      );
    });

    test(
      'parseScope, parseNotebookIds, and parseFoldersList enforce schema',
      () {
        expect(InkpackSecurity.parseScope('notebook'), InkpackScope.notebook);
        expect(
          InkpackSecurity.parseScope('fullLibrary'),
          InkpackScope.fullLibrary,
        );
        expect(
          () => InkpackSecurity.parseScope('unknown'),
          throwsA(isA<InkpackException>()),
        );

        expect(
          InkpackSecurity.parseNotebookIds(<Object?>['nb-1', 'nb-2']),
          <String>['nb-1', 'nb-2'],
        );
        expect(
          () => InkpackSecurity.parseNotebookIds(<Object?>['nb-1', 'nb-1']),
          throwsA(isA<InkpackException>()),
        );
        expect(
          () => InkpackSecurity.parseNotebookIds(<Object?>['../evil']),
          throwsA(isA<InkpackException>()),
        );
        expect(
          () => InkpackSecurity.parseNotebookIds('not-a-list'),
          throwsA(isA<InkpackException>()),
        );

        expect(InkpackSecurity.parseFoldersList(null), isEmpty);
        final folders = InkpackSecurity.parseFoldersList(<Object?>[
          <String, Object?>{
            'id': 'f-root',
            'parentId': null,
            'name': '  STEM  ',
          },
          <String, Object?>{
            'id': 'f-child',
            'parentId': 'f-root',
            'name': 'Physics',
            'colorArgb': 0xFF10B981,
          },
        ]);
        expect(folders, hasLength(2));
        expect(folders[0].name, 'STEM');
        expect(folders[0].colorArgb, 0xFF3B82F6);
        expect(folders[1].parentId, 'f-root');
        expect(folders[1].colorArgb, 0xFF10B981);

        expect(
          () => InkpackSecurity.parseFoldersList(<Object?>[
            <String, Object?>{'id': 'f1', 'name': '   '},
          ]),
          throwsA(isA<InkpackException>()),
        );
      },
    );

    test(
      'sortDomainFoldersTopologically puts parents first and tolerates cycles',
      () {
        final ts = DateTime.utc(2026, 6, 1);
        Folder mk(String id, String? parentId) => Folder(
          id: id,
          parentId: parentId,
          name: id,
          createdAt: ts,
          updatedAt: ts,
        );

        final ordered = InkpackSecurity.sortDomainFoldersTopologically(<Folder>[
          mk('grandchild', 'child'),
          mk('child', 'root'),
          mk('root', null),
          mk('orphan', 'missing-parent'),
          mk('cycleA', 'cycleB'),
          mk('cycleB', 'cycleA'),
        ]);

        final ids = ordered.map((f) => f.id).toList();
        expect(ids.indexOf('root'), lessThan(ids.indexOf('child')));
        expect(ids.indexOf('child'), lessThan(ids.indexOf('grandchild')));
        expect(ids.toSet(), <String>{
          'root',
          'child',
          'grandchild',
          'orphan',
          'cycleA',
          'cycleB',
        });
      },
    );
  });

  group('BoundedHashingFileOutputStream', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('inkpack_stream_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'computes exact SHA-256 across write methods and enforces byte cap',
      () {
        final outPath = p.join(tempDir.path, 'entry.bin');
        final stream = BoundedHashingFileOutputStream(
          filePath: outPath,
          maxBytes: 12,
        );
        try {
          stream.writeByte(0x41); // 'A'
          stream.writeBytes(utf8.encode('BC'));
          stream.writeRange(Uint8List.fromList(utf8.encode('xxDEFyy')), 2, 5);
          final input = InputMemoryStream(utf8.encode('123456'));
          stream.writeStream(input);

          expect(stream.bytesWritten, 12);
          expect(
            () => stream.writeByte(0x21),
            throwsA(
              isA<InkpackException>().having(
                (e) => e.message,
                'message',
                contains('maximum allowed decompressed size'),
              ),
            ),
          );

          final actualDigest = stream.finishAndGetSha256Hex();
          final expectedDigest = InkpackSecurity.sha256Hex(
            utf8.encode('ABCDEF123456'),
          );
          expect(actualDigest, expectedDigest);
        } finally {
          stream.closeSync();
        }

        expect(File(outPath).readAsStringSync(), 'ABCDEF123456');
      },
    );
  });

  group('InkpackManifestValidator & InkpackPageValidator guards', () {
    test('rejects missing inkpack.json and invalid page arrays', () {
      expect(
        () => InkpackManifestValidator.validateStagedArchive(
          const <String, InkpackStagedArchiveEntry>{},
        ),
        throwsA(
          isA<InkpackException>().having(
            (e) => e.message,
            'message',
            contains('missing inkpack.json'),
          ),
        ),
      );

      expect(
        () => InkpackPageValidator.validatePages(
          notebookId: 'nb-1',
          manifestPath: 'notebooks/nb-1/manifest.json',
          rawPages: 'not-a-list',
          stagedByPath: const <String, InkpackStagedArchiveEntry>{},
        ),
        throwsA(isA<InkpackException>()),
      );

      expect(
        () => InkpackPageValidator.validatePages(
          notebookId: 'nb-1',
          manifestPath: 'notebooks/nb-1/manifest.json',
          rawPages: <Object?>[
            <String, Object?>{
              'id': 'p1',
              'pageIndex': -1,
              'widthPt': 595,
              'heightPt': 842,
            },
          ],
          stagedByPath: const <String, InkpackStagedArchiveEntry>{},
        ),
        throwsA(
          isA<InkpackException>().having(
            (e) => e.message,
            'message',
            contains('Negative pageIndex'),
          ),
        ),
      );

      expect(
        () => InkpackPageValidator.validatePages(
          notebookId: 'nb-1',
          manifestPath: 'notebooks/nb-1/manifest.json',
          rawPages: <Object?>[
            <String, Object?>{
              'id': 'p1',
              'pageIndex': 0,
              'widthPt': 0,
              'heightPt': 842,
            },
          ],
          stagedByPath: const <String, InkpackStagedArchiveEntry>{},
        ),
        throwsA(
          isA<InkpackException>().having(
            (e) => e.message,
            'message',
            contains('Invalid dimensions'),
          ),
        ),
      );
    });
  });
}
