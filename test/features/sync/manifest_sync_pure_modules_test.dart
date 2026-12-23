// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/sync/data/manifest_sync/manifest_sync_models.dart';
import 'package:ink_notes/features/sync/data/manifest_sync/manifest_sync_planner.dart';
import 'package:ink_notes/features/sync/data/manifest_sync/manifest_sync_security.dart';
import 'package:ink_notes/features/sync/domain/notebook_manifest.dart';
import 'package:ink_notes/features/sync/domain/notebook_tombstone.dart';

NotebookManifest _sampleManifest({
  String notebookId = 'nb-1',
  String title = 'Calculus',
  List<ManifestPageEntry>? pages,
  DateTime? updatedAt,
  HlcTimestamp? hlc,
  int? revision,
  int minReaderVersion = NotebookManifest.currentReaderVersion,
}) {
  final ts = updatedAt ?? DateTime.utc(2026, 6, 1, 12);
  return NotebookManifest(
    schemaVersion: NotebookManifest.currentSchemaVersion,
    minReaderVersion: minReaderVersion,
    notebookId: notebookId,
    title: title,
    folderPath: const <String>['STEM'],
    notebookType: 'standard',
    coverColorArgb: 0xFF1565C0,
    defaultTemplate: 'grid',
    defaultBackground: 'white',
    isFavorite: false,
    isPinned: false,
    createdAt: DateTime.utc(2026, 6, 1, 10),
    updatedAt: ts,
    hlc: hlc,
    revision: revision,
    pages:
        pages ??
        <ManifestPageEntry>[
          ManifestPageEntry(
            id: 'p1',
            pageIndex: 0,
            widthPt: 595,
            heightPt: 842,
            templateType: 'grid',
            backgroundType: 'white',
            inkSha256: 'aaa',
            updatedAt: ts,
          ),
        ],
    assetHashes: const <String, String>{'img1.png': 'hash1'},
  );
}

void main() {
  group('ManifestSyncSecurity', () {
    test('validates single path segments and rejects traversal or sqlite', () {
      expect(ManifestSyncSecurity.isValidSingleId('nb-123_abc'), isTrue);
      expect(ManifestSyncSecurity.isValidSingleId('photo.png'), isTrue);

      for (final invalid in <String>[
        '',
        '.',
        '..',
        'a/b',
        r'a\b',
        'bad\u0000id',
        'library.sqlite',
        'BACKUP.SQLITE-wal',
      ]) {
        expect(
          ManifestSyncSecurity.isValidSingleId(invalid),
          isFalse,
          reason: 'Expected "$invalid" to be rejected',
        );
        expect(
          () => ManifestSyncSecurity.validateSingleId(invalid, 'id'),
          throwsFormatException,
        );
      }
    });

    test('extractSafeAssetFileName confines asset keys to notebook assets', () {
      expect(
        ManifestSyncSecurity.extractSafeAssetFileName('nb1', 'pic.png'),
        'pic.png',
      );
      expect(
        ManifestSyncSecurity.extractSafeAssetFileName('nb1', 'assets/pic.png'),
        'pic.png',
      );
      expect(
        ManifestSyncSecurity.extractSafeAssetFileName(
          'nb1',
          'notebooks/nb1/assets/pic.png',
        ),
        'pic.png',
      );

      expect(
        () => ManifestSyncSecurity.extractSafeAssetFileName(
          'nb1',
          'notebooks/other/assets/pic.png',
        ),
        throwsFormatException,
      );
      expect(
        () => ManifestSyncSecurity.extractSafeAssetFileName(
          'nb1',
          '../secrets.txt',
        ),
        throwsFormatException,
      );
    });

    test('sanitizeSidecar strips fallbackAbsPath and confines image path', () {
      const cleanObj = ImagePageObject(
        id: 'img-clean',
        x: 0,
        y: 0,
        width: 100,
        height: 100,
        imageRelPath: 'notebooks/nb1/assets/diagram.png',
      );
      final cleanResult = ManifestSyncSecurity.sanitizeSidecar(
        'nb1',
        const PageSidecarData(objects: <PageObject>[cleanObj]),
      );
      expect(cleanResult.modified, isFalse);

      const dirtyObj = ImagePageObject(
        id: 'img-dirty',
        x: 10,
        y: 20,
        width: 100,
        height: 100,
        imageRelPath: r'..\..\other\assets\diagram.png',
        fallbackAbsPath: r'C:\Users\secret\diagram.png',
      );
      final dirtyResult = ManifestSyncSecurity.sanitizeSidecar(
        'nb1',
        const PageSidecarData(
          objects: <PageObject>[dirtyObj],
          isBookmarked: true,
          outlineTitle: 'Figure 1',
        ),
      );
      expect(dirtyResult.modified, isTrue);
      final sanitized = dirtyResult.data.objects.single as ImagePageObject;
      expect(sanitized.imageRelPath, 'notebooks/nb1/assets/diagram.png');
      expect(sanitized.fallbackAbsPath, isNull);
      expect(dirtyResult.data.isBookmarked, isTrue);
      expect(dirtyResult.data.outlineTitle, 'Figure 1');
    });

    test('shouldIgnoreSyncAssetFile filters transient and database files', () {
      expect(
        ManifestSyncSecurity.shouldIgnoreSyncAssetFile('img.png'),
        isFalse,
      );
      expect(
        ManifestSyncSecurity.shouldIgnoreSyncAssetFile('.syncthing.x'),
        isTrue,
      );
      expect(ManifestSyncSecurity.shouldIgnoreSyncAssetFile('a.tmp'), isTrue);
      expect(ManifestSyncSecurity.shouldIgnoreSyncAssetFile('a.bak'), isTrue);
      expect(
        ManifestSyncSecurity.shouldIgnoreSyncAssetFile('x.corrupt.1'),
        isTrue,
      );
      expect(
        ManifestSyncSecurity.shouldIgnoreSyncAssetFile('db.sqlite'),
        isTrue,
      );
    });
  });

  group('ManifestSyncPlanner', () {
    test(
      'estimateTotalPages unions overlapping page IDs without double count',
      () {
        final ts = DateTime.utc(2026, 6, 1);
        final local = _sampleManifest(
          notebookId: 'nb1',
          pages: <ManifestPageEntry>[
            ManifestPageEntry(
              id: 'p1',
              pageIndex: 0,
              widthPt: 100,
              heightPt: 100,
              templateType: 'blank',
              backgroundType: 'white',
              updatedAt: ts,
            ),
            ManifestPageEntry(
              id: 'p2',
              pageIndex: 1,
              widthPt: 100,
              heightPt: 100,
              templateType: 'blank',
              backgroundType: 'white',
              updatedAt: ts,
            ),
          ],
        );
        final remote = _sampleManifest(
          notebookId: 'nb1',
          pages: <ManifestPageEntry>[
            ManifestPageEntry(
              id: 'p2',
              pageIndex: 0,
              widthPt: 100,
              heightPt: 100,
              templateType: 'blank',
              backgroundType: 'white',
              updatedAt: ts,
            ),
            ManifestPageEntry(
              id: 'p3',
              pageIndex: 1,
              widthPt: 100,
              heightPt: 100,
              templateType: 'blank',
              backgroundType: 'white',
              updatedAt: ts,
            ),
          ],
        );
        final total = ManifestSyncPlanner.estimateTotalPages(
          allNotebookIds: const <String>['nb1', 'nb2'],
          localManifests: <String, NotebookManifest>{
            'nb1': local,
            'nb2': _sampleManifest(notebookId: 'nb2'),
          },
          remoteManifests: <String, NotebookManifest>{'nb1': remote},
        );
        expect(total, 4);
      },
    );

    test('stampLocalManifest preserves HLC/revision when unchanged and ticks on change', () {
      final baseTs = DateTime.utc(2026, 6, 1, 12);
      final base = _sampleManifest(
        updatedAt: baseTs,
        hlc: HlcTimestamp(
          physicalMs: baseTs.millisecondsSinceEpoch,
          logical: 2,
          nodeId: 'dev-a',
        ),
        revision: 4,
      );

      final unchanged = ManifestSyncPlanner.stampLocalManifest(
        _sampleManifest(updatedAt: baseTs),
        base: base,
        nodeId: 'dev-a',
      );
      expect(unchanged.revision, 4);
      expect(unchanged.hlc, base.hlc);

      final modified = ManifestSyncPlanner.stampLocalManifest(
        _sampleManifest(title: 'Calculus II', updatedAt: baseTs),
        base: base,
        nodeId: 'dev-a',
      );
      expect(modified.revision, 5);
      expect(modified.hlc!.compareTo(base.hlc!), greaterThan(0));
    });

    test('inspectRemoteGuards flags future clock skew and unsupported reader version', () {
      final nowUtc = DateTime.utc(2026, 6, 1, 12);
      final futureUtc = nowUtc.add(const Duration(minutes: 15));

      final remote = _sampleManifest(
        updatedAt: futureUtc,
        minReaderVersion: NotebookManifest.currentReaderVersion + 2,
      );
      final tombstone = NotebookTombstone(
        notebookId: 'nb-1',
        deletedAtUtcMs: futureUtc.millisecondsSinceEpoch,
        deviceId: 'dev-future',
      );

      final inspection = ManifestSyncPlanner.inspectRemoteGuards(
        notebookId: 'nb-1',
        remote: remote,
        remoteTombstone: tombstone,
        nowUtc: nowUtc,
        maxClockSkew: const Duration(minutes: 5),
      );

      expect(inspection.remoteTombstoneSkewed, isTrue);
      expect(inspection.remoteManifestSkewed, isTrue);
      expect(inspection.unsupportedFormat, isTrue);
      expect(inspection.warnings.map((w) => w.kind).toList(), <SyncWarningKind>[
        SyncWarningKind.clockSkewTombstone,
        SyncWarningKind.clockSkewManifest,
        SyncWarningKind.unsupportedFormatVersion,
      ]);
      expect(inspection.logMessages, hasLength(3));
    });

    test('clampTimestamp and formatSkewDuration behave deterministically', () {
      final now = DateTime.utc(2026, 6, 1, 12);
      final future = now.add(const Duration(minutes: 10));
      expect(ManifestSyncPlanner.clampTimestamp(future, now, clamp: true), now);
      expect(
        ManifestSyncPlanner.clampTimestamp(future, now, clamp: false),
        future,
      );
      expect(
        ManifestSyncPlanner.formatSkewDuration(const Duration(seconds: 42)),
        '42s',
      );
      expect(
        ManifestSyncPlanner.formatSkewDuration(const Duration(minutes: 3)),
        '3m',
      );
      expect(
        ManifestSyncPlanner.formatSkewDuration(
          const Duration(minutes: 2, seconds: 5),
        ),
        '2m 5s',
      );
    });
  });
}
