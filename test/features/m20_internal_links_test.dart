// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/advanced_lasso.dart';
import 'package:ink_notes/features/editor/domain/notebook_navigation.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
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

final class _TestStorageEnv {
  _TestStorageEnv._({
    required this.tempDir,
    required this.directories,
    required this.db,
    required this.storage,
    required this.repo,
  });

  final Directory tempDir;
  final AppDirectories directories;
  final LocalDatabase db;
  final PageStorageService storage;
  final LibraryRepository repo;

  static Future<_TestStorageEnv> create(String prefix) async {
    final tempDir = await Directory.systemTemp.createTemp(prefix);
    final directories = AppDirectories(overrideRootDir: tempDir);
    final db = LocalDatabase.forTesting(NativeDatabase.memory());
    final storage = PageStorageService(directories: directories);
    final repo = LibraryRepository(database: db, storage: storage);
    return _TestStorageEnv._(
      tempDir: tempDir,
      directories: directories,
      db: db,
      storage: storage,
      repo: repo,
    );
  }

  Future<void> dispose() async {
    await db.close();
    await _deleteTempDirSafely(tempDir);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('InternalLinkPageObject domain & JSON compatibility', () {
    test('round-trips same-notebook and cross-notebook links cleanly', () {
      const sameLink = InternalLinkPageObject(
        id: 'link-same',
        x: 64.5,
        y: 120.25,
        width: 180.0,
        height: 40.0,
        zIndex: 3,
        isLocked: true,
        rotationRadians: 0.25,
        targetPageId: 'page-42',
        targetPageIndex: 5,
        label: 'Theorem 3',
      );

      final sameJson = sameLink.toJson();
      expect(sameJson['type'], 'internal_link');
      expect(sameJson.containsKey('targetNotebookId'), isFalse);
      expect(sameJson.containsKey('targetNotebookTitle'), isFalse);
      expect(sameJson['colorArgb'], InternalLinkPageObject.defaultColorArgb);
      expect(sameLink.isSameNotebook(null), isTrue);
      expect(sameLink.isSameNotebook('nb-1'), isTrue);

      final decodedSame = PageObject.fromJson(sameJson);
      expect(decodedSame, isA<InternalLinkPageObject>());
      final parsedSame = decodedSame! as InternalLinkPageObject;
      expect(parsedSame.id, 'link-same');
      expect(parsedSame.x, 64.5);
      expect(parsedSame.y, 120.25);
      expect(parsedSame.width, 180.0);
      expect(parsedSame.height, 40.0);
      expect(parsedSame.zIndex, 3);
      expect(parsedSame.isLocked, isTrue);
      expect(parsedSame.rotationRadians, 0.25);
      expect(parsedSame.targetNotebookId, isNull);
      expect(parsedSame.targetPageId, 'page-42');
      expect(parsedSame.targetPageIndex, 5);
      expect(parsedSame.label, 'Theorem 3');
      expect(parsedSame.colorArgb, InternalLinkPageObject.defaultColorArgb);
      expect(parsedSame.targetNotebookTitle, isNull);

      final crossLink = InternalLinkPageObject(
        id: 'link-cross',
        x: 12.0,
        y: 28.0,
        width: 220.0,
        height: 44.0,
        targetNotebookId: 'nb-calculus',
        targetPageId: 'page-9',
        label: 'Integral Table',
        colorArgb: InternalLinkPageObject.palette[1],
        targetNotebookTitle: 'Calculus II',
      );

      expect(crossLink.isSameNotebook('nb-algebra'), isFalse);
      expect(crossLink.isSameNotebook('nb-calculus'), isTrue);
      expect(crossLink.isSameNotebook(null), isFalse);

      final crossJson = crossLink.toJson();
      expect(crossJson.containsKey('targetPageIndex'), isFalse);
      expect(crossJson['targetNotebookId'], 'nb-calculus');
      expect(crossJson['targetNotebookTitle'], 'Calculus II');

      final parsedCross =
          PageObject.fromJson(crossJson)! as InternalLinkPageObject;
      expect(parsedCross.targetNotebookId, 'nb-calculus');
      expect(parsedCross.targetPageId, 'page-9');
      expect(parsedCross.targetPageIndex, isNull);
      expect(parsedCross.label, 'Integral Table');
      expect(parsedCross.colorArgb, InternalLinkPageObject.palette[1]);
      expect(parsedCross.targetNotebookTitle, 'Calculus II');
    });

    test('copyWith helpers and clear flags work as expected', () {
      const original = InternalLinkPageObject(
        id: 'link-1',
        x: 10.0,
        y: 20.0,
        width: 160.0,
        height: 36.0,
        targetNotebookId: 'nb-a',
        targetPageId: 'pg-a',
        targetPageIndex: 2,
        label: 'Ref A',
        targetNotebookTitle: 'Notebook A',
      );

      final cleared = original.copyWith(
        clearTargetNotebookId: true,
        clearTargetPageId: true,
        clearTargetPageIndex: true,
        clearTargetNotebookTitle: true,
        label: 'Unlinked',
      );
      expect(cleared.targetNotebookId, isNull);
      expect(cleared.targetPageId, isNull);
      expect(cleared.targetPageIndex, isNull);
      expect(cleared.targetNotebookTitle, isNull);
      expect(cleared.label, 'Unlinked');

      final moved = original.copyWithRect(x: 30, y: 40, width: 200, height: 50);
      expect(moved.x, 30);
      expect(moved.y, 40);
      expect(moved.width, 200);
      expect(moved.height, 50);
      expect(original.copyWithId('link-2').id, 'link-2');
      expect(original.copyWithLocked(true).isLocked, isTrue);
      expect(original.copyWithRotation(1.25).rotationRadians, 1.25);
    });

    test('fromJson validates non-finite/negative values defensively', () {
      final parsed =
          PageObject.fromJson(<String, Object?>{
                'type': 'internal_link',
                'id': 'link-sanitized',
                'x': double.nan,
                'y': double.infinity,
                'width': -20.0,
                'height': 0.0,
                'rotationRadians': double.negativeInfinity,
                'targetNotebookId': '   ',
                'targetPageId': '',
                'targetPageIndex': -3,
                'targetNotebookTitle': '  ',
              })!
              as InternalLinkPageObject;

      expect(parsed.x, 40.0);
      expect(parsed.y, 40.0);
      expect(parsed.width, 160.0);
      expect(parsed.height, 36.0);
      expect(parsed.rotationRadians, 0.0);
      expect(parsed.targetNotebookId, isNull);
      expect(parsed.targetPageId, isNull);
      expect(parsed.targetPageIndex, isNull);
      expect(parsed.targetNotebookTitle, isNull);
      expect(parsed.label, '');
      expect(parsed.colorArgb, InternalLinkPageObject.defaultColorArgb);
    });

    test('preserves v0.8.x PageSidecarData backwards compatibility', () {
      final legacyRaw = jsonEncode(<String, Object?>{
        'version': 1,
        'rotationQuarterTurns': 1,
        'isBookmarked': true,
        'outlineTitle': 'Chapter 2',
        'objects': <Object?>[
          <String, Object?>{
            'type': 'shape',
            'id': 'sh-1',
            'x': 20.0,
            'y': 30.0,
            'width': 100.0,
            'height': 80.0,
            'shapeKind': 'circle',
            'strokeColorArgb': 0xFF2563EB,
            'strokeWidth': 2.0,
          },
          <String, Object?>{
            'type': 'text',
            'id': 'tx-1',
            'x': 50.0,
            'y': 60.0,
            'width': 150.0,
            'height': 40.0,
            'text': 'Hello InkNotes',
          },
          <String, Object?>{
            'type': 'equation',
            'id': 'eq-1',
            'x': 80.0,
            'y': 90.0,
            'width': 140.0,
            'height': 50.0,
            'latex': r'E = mc^2',
          },
          <String, Object?>{
            'type': 'tape',
            'id': 'tp-1',
            'x': 10.0,
            'y': 10.0,
            'width': 120.0,
            'height': 24.0,
            'isRevealed': true,
            'label': 'Hint',
          },
          <String, Object?>{
            'type': 'unknown_future_object',
            'id': 'future-1',
            'x': 0.0,
            'y': 0.0,
            'width': 50.0,
            'height': 50.0,
          },
        ],
      });

      final decoded = PageSidecarData.decodeJson(legacyRaw);
      expect(decoded.rotationQuarterTurns, 1);
      expect(decoded.isBookmarked, isTrue);
      expect(decoded.outlineTitle, 'Chapter 2');
      expect(decoded.objects.length, 4);
      expect(decoded.objects[0], isA<ShapePageObject>());
      expect(decoded.objects[1], isA<TextPageObject>());
      expect(decoded.objects[2], isA<EquationPageObject>());
      expect(decoded.objects[3], isA<TapePageObject>());

      // Adding an InternalLinkPageObject into sidecar round-trips cleanly.
      final withLink = PageSidecarData(
        objects: <PageObject>[
          ...decoded.objects,
          const InternalLinkPageObject(
            id: 'lnk-1',
            x: 100.0,
            y: 200.0,
            width: 140.0,
            height: 36.0,
            targetPageId: 'page-7',
            label: 'See Proof',
          ),
        ],
        rotationQuarterTurns: decoded.rotationQuarterTurns,
        isBookmarked: decoded.isBookmarked,
        outlineTitle: decoded.outlineTitle,
      );
      final roundTripped = PageSidecarData.decodeJson(withLink.encodeJson());
      expect(roundTripped.objects.length, 5);
      final linkObj = roundTripped.objects.last as InternalLinkPageObject;
      expect(linkObj.id, 'lnk-1');
      expect(linkObj.targetPageId, 'page-7');
      expect(linkObj.label, 'See Proof');
    });

    test('AdvancedLasso filter & transform support InternalLinkPageObject', () {
      const link = InternalLinkPageObject(
        id: 'lnk-lasso',
        x: 100.0,
        y: 100.0,
        width: 120.0,
        height: 40.0,
        targetPageId: 'p-2',
        label: 'Appendix',
      );

      expect(
        const LassoFilterConfig(
          includeText: true,
          includeShapes: false,
        ).matchesObject(link),
        isTrue,
      );
      expect(
        const LassoFilterConfig(
          includeText: false,
          includeShapes: true,
        ).matchesObject(link),
        isTrue,
      );
      expect(
        const LassoFilterConfig(
          includeText: false,
          includeShapes: false,
        ).matchesObject(link),
        isFalse,
      );

      final transformed = AdvancedLassoEngine.transformPageObject(
        link,
        Transform2D.translation(25.0, -15.0),
      );
      expect(transformed, isA<InternalLinkPageObject>());
      expect(transformed.x, closeTo(125.0, 1e-6));
      expect(transformed.y, closeTo(85.0, 1e-6));
    });
  });

  group('Same-notebook jumps & navigation back-stack', () {
    test('jumps by targetPageId even after movePage reordering', () async {
      final controller = NotebookEditorController(title: 'Linear Algebra');
      addTearDown(controller.dispose);

      final page0 = controller.pages[0];
      controller.setPageOutlineTitle(0, 'Intro');
      final page1 = controller.addBlankPage();
      controller.setPageOutlineTitle(1, 'Eigenvalues');
      final page2 = controller.addBlankPage();
      controller.setPageOutlineTitle(2, 'SVD');

      // Reorder page2 to index 1 so order becomes: [page0, page2, page1].
      controller.movePage(2, 1);
      controller.selectPage(0);

      final linkToPage1 = InternalLinkPageObject(
        id: 'lnk-eigen',
        x: 40,
        y: 40,
        width: 140,
        height: 36,
        targetPageId: page1.id,
        targetPageIndex: 1, // stale index before movePage
        label: 'Eigenvalues',
      );

      final result = await controller.followInternalLink(linkToPage1);
      expect(result, isA<InternalLinkSameNotebookJump>());
      final jump = result as InternalLinkSameNotebookJump;
      expect(jump.targetPageId, page1.id);
      expect(jump.targetPageIndex, 2);
      expect(controller.currentPageIndex, 2);
      expect(controller.currentPage.id, page1.id);

      // Back-stack recorded page0.
      expect(controller.canNavigateBack, isTrue);
      expect(controller.navigationHistory.length, 1);
      expect(controller.lastNavigationEntry?.pageId, page0.id);
      expect(controller.lastNavigationEntry?.pageIndex, 0);
      expect(controller.lastNavigationEntry?.label, 'Intro');

      // Jumping by fallback targetPageIndex (no targetPageId).
      const indexLink = InternalLinkPageObject(
        id: 'lnk-idx',
        x: 40,
        y: 80,
        width: 120,
        height: 36,
        targetPageIndex: 1,
        label: 'Page 2',
      );
      final idxResult = await controller.followInternalLink(indexLink);
      expect(idxResult, isA<InternalLinkSameNotebookJump>());
      expect(
        (idxResult as InternalLinkSameNotebookJump).targetPageId,
        page2.id,
      );
      expect(controller.currentPageIndex, 1);
      expect(controller.navigationHistory.length, 2);
    });

    test(
      'chained jumps, LIFO navigateBack, deletion resilience & cap',
      () async {
        final controller = NotebookEditorController(title: 'Physics');
        addTearDown(controller.dispose);

        final p0 = controller.pages[0];
        final p1 = controller.addBlankPage();
        final p2 = controller.addBlankPage();
        final p3 = controller.addBlankPage();
        controller.selectPage(0);

        // Jump 0 -> 1 -> 2 -> 3.
        await controller.followInternalLink(
          InternalLinkPageObject(
            id: 'l1',
            x: 0,
            y: 0,
            width: 100,
            height: 30,
            targetPageId: p1.id,
          ),
        );
        await controller.followInternalLink(
          InternalLinkPageObject(
            id: 'l2',
            x: 0,
            y: 0,
            width: 100,
            height: 30,
            targetPageId: p2.id,
          ),
        );
        await controller.followInternalLink(
          InternalLinkPageObject(
            id: 'l3',
            x: 0,
            y: 0,
            width: 100,
            height: 30,
            targetPageId: p3.id,
          ),
        );
        expect(controller.currentPage.id, p3.id);
        expect(
          controller.navigationHistory.map((e) => e.pageId).toList(),
          <String>[p0.id, p1.id, p2.id],
        );

        // Jumping to current page does NOT push to back-stack.
        final selfJump = await controller.followInternalLink(
          InternalLinkPageObject(
            id: 'l-self',
            x: 0,
            y: 0,
            width: 100,
            height: 30,
            targetPageId: p3.id,
          ),
        );
        expect(selfJump, isA<InternalLinkSameNotebookJump>());
        expect(controller.navigationHistory.length, 3);

        // Delete p2 (top of back-stack), then navigateBack -> should skip p2 and land on p1.
        controller.deletePage(2);
        expect(controller.navigateBack(), isTrue);
        expect(controller.currentPage.id, p1.id);
        expect(controller.navigationHistory.length, 1);

        // Navigate back again -> lands on p0 without pushing p1.
        expect(controller.navigateBack(), isTrue);
        expect(controller.currentPage.id, p0.id);
        expect(controller.canNavigateBack, isFalse);
        expect(controller.navigateBack(), isFalse);

        // Test stack cap at maxNavigationHistoryLength (50).
        for (var i = 0; i < 60; i++) {
          final target = i.isEven ? p1.id : p0.id;
          await controller.followInternalLink(
            InternalLinkPageObject(
              id: 'cap-$i',
              x: 0,
              y: 0,
              width: 100,
              height: 30,
              targetPageId: target,
            ),
          );
        }
        expect(
          controller.navigationHistory.length,
          NotebookEditorController.maxNavigationHistoryLength,
        );

        controller.clearNavigationHistory();
        expect(controller.canNavigateBack, isFalse);
        expect(controller.navigationHistory, isEmpty);
      },
    );
  });

  group('Cross-notebook resolution, initialPageId & broken links', () {
    test('resolves cross-notebook links with Drift DB, flushes saves, and opens directly on initialPageId', () async {
      final env = await _TestStorageEnv.create('inknotes_m20_cross_');
      addTearDown(env.dispose);

      final sourceNb = await env.repo.createNotebook(title: 'Signals');
      final targetNb = await env.repo.createNotebook(
        title: 'Transforms',
        notebookType: NotebookType.notebook,
      );
      final targetPage0 = (await env.repo.getActivePages(targetNb.id)).first;
      final targetPage1 = await env.repo.insertPage(
        notebookId: targetNb.id,
        pageIndex: 1,
      );
      final targetPage2 = await env.repo.insertPage(
        notebookId: targetNb.id,
        pageIndex: 2,
      );
      // Save sidecar content on targetPage2 to confirm hydration on open.
      await env.repo.savePageSidecar(
        notebookId: targetNb.id,
        pageId: targetPage2.id,
        data: const PageSidecarData(
          outlineTitle: 'Laplace Table',
          isBookmarked: true,
        ),
      );
      // Reorder target notebook pages so targetPage2 sits at index 1.
      await env.repo.updatePageOrder(targetNb.id, <String>[
        targetPage0.id,
        targetPage2.id,
        targetPage1.id,
      ]);

      final sourceController = NotebookEditorController(
        notebookId: sourceNb.id,
        title: sourceNb.title,
        repository: env.repo,
      );
      addTearDown(sourceController.dispose);
      await sourceController.loadPersistedNotebook();

      // Make a dirty edit on source notebook to verify followInternalLink flushes saves.
      sourceController.setPageOutlineTitle(0, 'Source Heading');
      expect(sourceController.hasDirtyPages, isTrue);

      final crossLink = InternalLinkPageObject(
        id: 'lnk-laplace',
        x: 50,
        y: 50,
        width: 180,
        height: 40,
        targetNotebookId: targetNb.id,
        targetPageId: targetPage2.id,
        targetNotebookTitle: targetNb.title,
        label: 'Laplace Table',
      );

      final res = await sourceController.followInternalLink(crossLink);
      expect(res, isA<InternalLinkCrossNotebookJump>());
      final crossJump = res as InternalLinkCrossNotebookJump;
      expect(crossJump.targetNotebookId, targetNb.id);
      expect(crossJump.targetNotebookTitle, 'Transforms');
      expect(crossJump.targetNotebookType, NotebookType.notebook);
      expect(crossJump.targetPageId, targetPage2.id);
      expect(crossJump.targetPageIndex, 1);
      expect(sourceController.hasDirtyPages, isFalse);

      // Verify persisted sidecar was flushed.
      final flushedSidecar = await env.repo.loadPageSidecar(
        notebookId: sourceNb.id,
        pageId: sourceController.pages.first.id,
      );
      expect(flushedSidecar.outlineTitle, 'Source Heading');

      // Open target notebook directly on initialPageId.
      final targetController = NotebookEditorController(
        notebookId: targetNb.id,
        title: targetNb.title,
        repository: env.repo,
      );
      addTearDown(targetController.dispose);
      await targetController.loadPersistedNotebook(
        initialPageId: crossJump.targetPageId,
      );
      expect(targetController.currentPageIndex, 1);
      expect(targetController.currentPage.id, targetPage2.id);
      expect(targetController.currentPage.isHydrated, isTrue);
      expect(targetController.currentPage.outlineTitle, 'Laplace Table');
      expect(targetController.currentPage.isBookmarked, isTrue);

      // Also verify cross-notebook fallback resolution by targetPageIndex.
      final crossIdxRes = await InternalLinkResolver.resolve(
        link: InternalLinkPageObject(
          id: 'lnk-cross-idx',
          x: 0,
          y: 0,
          width: 100,
          height: 30,
          targetNotebookId: targetNb.id,
          targetPageIndex: 2,
          label: 'Page 3',
        ),
        currentNotebookId: sourceNb.id,
        currentPages: sourceController.pages,
        repository: env.repo,
      );
      expect(crossIdxRes, isA<InternalLinkCrossNotebookJump>());
      final idxJump = crossIdxRes as InternalLinkCrossNotebookJump;
      expect(idxJump.targetPageId, targetPage1.id);
      expect(idxJump.targetPageIndex, 2);
    });

    test('detects all broken link failure reasons cleanly', () async {
      final env = await _TestStorageEnv.create('inknotes_m20_broken_');
      addTearDown(env.dispose);

      final nbA = await env.repo.createNotebook(title: 'Notebook A');
      final nbAPage1 = await env.repo.insertPage(
        notebookId: nbA.id,
        pageIndex: 1,
      );
      final nbB = await env.repo.createNotebook(title: 'Notebook B');
      final nbBPage1 = await env.repo.insertPage(
        notebookId: nbB.id,
        pageIndex: 1,
      );
      final nbTrashed = await env.repo.createNotebook(title: 'Old Notes');
      final nbTrashedPage0 = (await env.repo.getActivePages(nbTrashed.id))
          .first;
      await env.repo.softDeleteNotebook(nbTrashed.id);

      // Soft-delete nbAPage1 and nbBPage1.
      await env.repo.softDeletePage(nbAPage1.id, nbA.id);
      await env.repo.softDeletePage(nbBPage1.id, nbB.id);

      final controllerA = NotebookEditorController(
        notebookId: nbA.id,
        title: nbA.title,
        repository: env.repo,
      );
      addTearDown(controllerA.dispose);
      await controllerA.loadPersistedNotebook();

      // 1. Invalid empty target.
      final invalidRes = await controllerA.followInternalLink(
        const InternalLinkPageObject(
          id: 'b-invalid',
          x: 0,
          y: 0,
          width: 100,
          height: 30,
          label: 'Empty',
        ),
      );
      expect(invalidRes, isA<InternalLinkBroken>());
      expect(
        (invalidRes as InternalLinkBroken).reason,
        InternalLinkFailureReason.invalidTarget,
      );

      // 2. Same-notebook missing page ID.
      final missingSameRes = await controllerA.followInternalLink(
        const InternalLinkPageObject(
          id: 'b-missing-same',
          x: 0,
          y: 0,
          width: 100,
          height: 30,
          targetPageId: 'non-existent-page',
        ),
      );
      expect(missingSameRes, isA<InternalLinkBroken>());
      expect(
        (missingSameRes as InternalLinkBroken).reason,
        InternalLinkFailureReason.pageNotFound,
      );

      // 3. Same-notebook out-of-bounds page index.
      final oobSameRes = await controllerA.followInternalLink(
        const InternalLinkPageObject(
          id: 'b-oob-same',
          x: 0,
          y: 0,
          width: 100,
          height: 30,
          targetPageIndex: 99,
        ),
      );
      expect(oobSameRes, isA<InternalLinkBroken>());
      expect(
        (oobSameRes as InternalLinkBroken).reason,
        InternalLinkFailureReason.pageNotFound,
      );

      // 4. Same-notebook soft-deleted page in Trash.
      final trashedSameRes = await controllerA.followInternalLink(
        InternalLinkPageObject(
          id: 'b-trashed-same',
          x: 0,
          y: 0,
          width: 100,
          height: 30,
          targetPageId: nbAPage1.id,
        ),
      );
      expect(trashedSameRes, isA<InternalLinkBroken>());
      expect(
        (trashedSameRes as InternalLinkBroken).reason,
        InternalLinkFailureReason.pageInTrash,
      );

      // 5. Cross-notebook missing notebook.
      final missingNbRes = await controllerA.followInternalLink(
        const InternalLinkPageObject(
          id: 'b-missing-nb',
          x: 0,
          y: 0,
          width: 100,
          height: 30,
          targetNotebookId: 'no-such-notebook',
          targetPageId: 'any-page',
        ),
      );
      expect(missingNbRes, isA<InternalLinkBroken>());
      expect(
        (missingNbRes as InternalLinkBroken).reason,
        InternalLinkFailureReason.notebookNotFound,
      );

      // 6. Cross-notebook soft-deleted notebook in Trash.
      final trashedNbRes = await controllerA.followInternalLink(
        InternalLinkPageObject(
          id: 'b-trashed-nb',
          x: 0,
          y: 0,
          width: 100,
          height: 30,
          targetNotebookId: nbTrashed.id,
          targetPageId: nbTrashedPage0.id,
        ),
      );
      expect(trashedNbRes, isA<InternalLinkBroken>());
      expect(
        (trashedNbRes as InternalLinkBroken).reason,
        InternalLinkFailureReason.notebookInTrash,
      );

      // 7. Cross-notebook soft-deleted page in active target notebook.
      final trashedCrossPageRes = await controllerA.followInternalLink(
        InternalLinkPageObject(
          id: 'b-trashed-cross-page',
          x: 0,
          y: 0,
          width: 100,
          height: 30,
          targetNotebookId: nbB.id,
          targetPageId: nbBPage1.id,
        ),
      );
      expect(trashedCrossPageRes, isA<InternalLinkBroken>());
      expect(
        (trashedCrossPageRes as InternalLinkBroken).reason,
        InternalLinkFailureReason.pageInTrash,
      );

      // 8. Cross-notebook missing page in active target notebook.
      final missingCrossPageRes = await controllerA.followInternalLink(
        InternalLinkPageObject(
          id: 'b-missing-cross-page',
          x: 0,
          y: 0,
          width: 100,
          height: 30,
          targetNotebookId: nbB.id,
          targetPageId: 'missing-page-id',
        ),
      );
      expect(missingCrossPageRes, isA<InternalLinkBroken>());
      expect(
        (missingCrossPageRes as InternalLinkBroken).reason,
        InternalLinkFailureReason.pageNotFound,
      );

      // None of the broken links mutated current page or back-stack.
      expect(controllerA.currentPageIndex, 0);
      expect(controllerA.canNavigateBack, isFalse);
    });
  });
}
