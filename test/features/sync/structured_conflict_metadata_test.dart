// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:drift/native.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/document_model/page_conflict_metadata.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/features/editor/domain/page_objects.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_conflict_label.dart';
import 'package:ink_notes/features/editor/presentation/widgets/page_thumbnails_drawer.dart';
import 'package:ink_notes/features/editor/presentation/widgets/sidebar_outline_view.dart';
import 'package:ink_notes/features/editor/state/notebook_editor_controller.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart';
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/sync/data/local_folder_sync_provider.dart';
import 'package:ink_notes/features/sync/data/manifest_sync_engine.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/l10n/app_localizations_en.dart';
import 'package:ink_notes/l10n/app_localizations_it.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Stroke _makeStroke(String id, {double x = 20, double y = 30}) => Stroke(
  id: id,
  style: const StrokeStyle(
    toolType: InkToolType.ballpoint,
    colorArgb: 0xFF1E293B,
    baseWidth: 2.0,
  ),
  points: [
    StrokePoint(x: x, y: y, pressure: 0.5),
    StrokePoint(x: x + 50, y: y + 25, pressure: 0.6),
  ],
);

Widget _localizedApp(Locale locale, Widget child) => MaterialApp(
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: Scaffold(body: child),
);

void main() {
  group('Structured conflict metadata, convergence & EN/IT UI', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp(
        'inknotes_conflict_meta_test_',
      );
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('1. 3-way merge stores structured conflict metadata without hardcoded [Conflict] or Page N and converges A <-> B', () async {
      final remoteDir = Directory(p.join(tempRoot.path, 'remote'));
      final provider = LocalFolderSyncProvider(rootDirectory: remoteDir);

      final dirA = AppDirectories(
        overrideRootDir: Directory(p.join(tempRoot.path, 'devA')),
      );
      final dbA = LocalDatabase.forTesting(NativeDatabase.memory());
      final storageA = PageStorageService(directories: dirA);
      final repoA = LibraryRepository(database: dbA, storage: storageA);
      final engineA = ManifestSyncEngine(repository: repoA, storage: storageA);

      final dirB = AppDirectories(
        overrideRootDir: Directory(p.join(tempRoot.path, 'devB')),
      );
      final dbB = LocalDatabase.forTesting(NativeDatabase.memory());
      final storageB = PageStorageService(directories: dirB);
      final repoB = LibraryRepository(database: dbB, storage: storageB);
      final engineB = ManifestSyncEngine(repository: repoB, storage: storageB);

      // Initial shared baseline on A (2 pages: page 0 untitled, page 1 titled).
      final nb = await repoA.createNotebook(title: 'Thermodynamics');
      final page0 = (await repoA.getActivePages(nb.id)).single;
      final page1 = await repoA.insertPage(notebookId: nb.id, pageIndex: 1);
      await repoA.savePageInk(
        notebookId: nb.id,
        pageId: page0.id,
        strokes: [_makeStroke('s-base-0')],
      );
      await repoA.savePageInk(
        notebookId: nb.id,
        pageId: page1.id,
        strokes: [_makeStroke('s-base-1')],
      );
      await repoA.savePageSidecar(
        notebookId: nb.id,
        pageId: page1.id,
        data: const PageSidecarData(outlineTitle: 'Entropy'),
      );
      await engineA.syncWith(provider);
      await engineB.syncWith(provider);

      // Concurrent offline edits on BOTH pages from A and B.
      await repoA.savePageInk(
        notebookId: nb.id,
        pageId: page0.id,
        strokes: [_makeStroke('s-base-0'), _makeStroke('s-a-0', x: 80)],
      );
      await repoA.savePageInk(
        notebookId: nb.id,
        pageId: page1.id,
        strokes: [_makeStroke('s-base-1'), _makeStroke('s-a-1', x: 90)],
      );
      await engineA.syncWith(provider);

      await repoB.savePageInk(
        notebookId: nb.id,
        pageId: page0.id,
        strokes: [_makeStroke('s-base-0'), _makeStroke('s-b-0', x: 140)],
      );
      await repoB.savePageInk(
        notebookId: nb.id,
        pageId: page1.id,
        strokes: [_makeStroke('s-base-1'), _makeStroke('s-b-1', x: 150)],
      );

      final reportB = await engineB.syncWith(provider);
      expect(reportB.hasErrors, isFalse);
      expect(reportB.conflictsCreated, hasLength(2));

      final c0 = reportB.conflictsCreated.firstWhere(
        (c) => c.originalPageId == page0.id,
      );
      expect(c0.originalPageIndex, 0);
      expect(c0.originalOutlineTitle, isNull);

      final c1 = reportB.conflictsCreated.firstWhere(
        (c) => c.originalPageId == page1.id,
      );
      expect(c1.originalPageIndex, 1);
      expect(c1.originalOutlineTitle, 'Entropy');

      // Verify raw JSON on disk contains structured fields and zero raw tokens.
      final sidecar0File = await storageB.resolveFile(
        PageStorageService.relativeSidecarPath(nb.id, c0.conflictPageId),
      );
      final raw0 =
          jsonDecode(await sidecar0File.readAsString()) as Map<String, Object?>;
      expect(raw0['isConflictCopy'], isTrue);
      expect(raw0['conflictSourcePageIndex'], 0);
      expect(raw0.containsKey('outlineTitle'), isFalse);

      final sidecar1 = await repoB.loadPageSidecar(
        notebookId: nb.id,
        pageId: c1.conflictPageId,
      );
      expect(sidecar1.isConflictCopy, isTrue);
      expect(sidecar1.conflictSourcePageIndex, 1);
      expect(sidecar1.outlineTitle, 'Entropy');

      // Sync back to A -> bilateral convergence preserves identical structured metadata.
      final reportA2 = await engineA.syncWith(provider);
      expect(reportA2.hasErrors, isFalse);
      final sidecar0OnA = await repoA.loadPageSidecar(
        notebookId: nb.id,
        pageId: c0.conflictPageId,
      );
      expect(sidecar0OnA.isConflictCopy, isTrue);
      expect(sidecar0OnA.conflictSourcePageIndex, 0);
      expect(sidecar0OnA.outlineTitle, isNull);

      final sidecar1OnA = await repoA.loadPageSidecar(
        notebookId: nb.id,
        pageId: c1.conflictPageId,
      );
      expect(sidecar1OnA.isConflictCopy, isTrue);
      expect(sidecar1OnA.conflictSourcePageIndex, 1);
      expect(sidecar1OnA.outlineTitle, 'Entropy');

      await dbA.close();
      await dbB.close();
    });

    test('2. Backwards compatibility: legacy "[Conflict] ..." sidecars parse and localize in EN and IT', () {
      final en = AppLocalizationsEn();
      final it = AppLocalizationsIt();

      // Legacy untitled conflict sidecar from v0.9.5
      final legacyPage = PageSidecarData.decodeJson(
        jsonEncode({'version': 1, 'outlineTitle': '[Conflict] Page 3'}),
      );
      expect(
        PageConflictMetadata.isEffectiveConflict(
          isConflictCopy: legacyPage.isConflictCopy,
          rawOutlineTitle: legacyPage.outlineTitle,
        ),
        isTrue,
      );
      expect(
        PageConflictMetadata.cleanOutlineTitle(
          isConflictCopy: legacyPage.isConflictCopy,
          rawOutlineTitle: legacyPage.outlineTitle,
        ),
        isNull,
      );
      expect(
        PageConflictMetadata.effectiveSourcePageIndex(
          isConflictCopy: legacyPage.isConflictCopy,
          conflictSourcePageIndex: legacyPage.conflictSourcePageIndex,
          rawOutlineTitle: legacyPage.outlineTitle,
        ),
        2,
      );
      expect(
        PageConflictLabelFormatter.formatHeading(
          en,
          pageIndex: 5,
          isConflictCopy: legacyPage.isConflictCopy,
          conflictSourcePageIndex: legacyPage.conflictSourcePageIndex,
          rawOutlineTitle: legacyPage.outlineTitle,
        ),
        'Conflict — Page 3',
      );
      expect(
        PageConflictLabelFormatter.formatHeading(
          it,
          pageIndex: 5,
          isConflictCopy: legacyPage.isConflictCopy,
          conflictSourcePageIndex: legacyPage.conflictSourcePageIndex,
          rawOutlineTitle: legacyPage.outlineTitle,
        ),
        'Conflitto — Pagina 3',
      );

      // Legacy titled conflict sidecar from v0.9.5
      final legacyTitled = PageSidecarData.decodeJson(
        jsonEncode({'version': 1, 'outlineTitle': '[Conflict] Kinematics'}),
      );
      expect(
        PageConflictLabelFormatter.formatHeading(
          en,
          pageIndex: 1,
          isConflictCopy: legacyTitled.isConflictCopy,
          rawOutlineTitle: legacyTitled.outlineTitle,
        ),
        'Conflict — Kinematics',
      );
      expect(
        PageConflictLabelFormatter.formatHeading(
          it,
          pageIndex: 1,
          isConflictCopy: legacyTitled.isConflictCopy,
          rawOutlineTitle: legacyTitled.outlineTitle,
        ),
        'Conflitto — Kinematics',
      );

      // Italian sync summary must not contain raw English [Conflict] token.
      expect(it.syncCompletedSummary(1, 2, 1), isNot(contains('[Conflict]')));
      expect(
        it.syncCompletedSummaryWithDeletes(1, 2, 1, 1),
        isNot(contains('[Conflict]')),
      );
    });

    testWidgets(
      '3. Thumbnails drawer & Outline sidebar render localized Conflict badge and headings in EN and IT',
      (tester) async {
        final ctrl = NotebookEditorController();
        addTearDown(ctrl.dispose);
        ctrl.addPageAfter(0);
        ctrl.addPageAfter(1);
        ctrl.addPageAfter(2);

        ctrl.pages[0].outlineTitle = 'Introduction';
        ctrl.pages[1]
          ..isConflictCopy = true
          ..conflictSourcePageIndex = 0;
        ctrl.pages[2]
          ..outlineTitle = 'Maxwell'
          ..isConflictCopy = true
          ..conflictSourcePageIndex = 2;
        ctrl.pages[3].outlineTitle = '[Conflict] Page 4';

        final idNormal = ctrl.pages[0].id;
        final idConflictUntitled = ctrl.pages[1].id;
        final idConflictTitled = ctrl.pages[2].id;

        for (final locale in const [Locale('en'), Locale('it')]) {
          await tester.pumpWidget(
            _localizedApp(
              locale,
              Row(
                children: [
                  SizedBox(
                    width: 280,
                    height: 600,
                    child: PageThumbnailsDrawer(
                      key: ValueKey('drawer_${locale.languageCode}'),
                      notebookController: ctrl,
                      resolveImageFile: (_) async => null,
                      onImportPdf: () {},
                      onEditPageTemplate: (_) {},
                      onExportSinglePagePdf: (_) {},
                      onClose: () {},
                    ),
                  ),
                  SizedBox(
                    width: 260,
                    height: 600,
                    child: SidebarOutlineView(
                      notebookController: ctrl,
                      isDark: false,
                      titleColor: const Color(0xFF0F172A),
                      subColor: const Color(0xFF64748B),
                      borderColor: const Color(0xFFE2E8F0),
                      onEditHeading: (_) {},
                    ),
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();

          final l10n = AppLocalizations.of(
            tester.element(find.byType(SidebarOutlineView)),
          )!;

          // Thumbnails drawer shows conflict badge for structured & legacy conflict pages.
          expect(find.byKey(Key('conflict_badge_$idNormal')), findsNothing);
          expect(
            find.byKey(Key('conflict_badge_$idConflictUntitled')),
            findsOneWidget,
          );
          await tester.scrollUntilVisible(
            find.byKey(Key('conflict_badge_$idConflictTitled')),
            180,
            scrollable: find
                .descendant(
                  of: find.byType(PageThumbnailsDrawer),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(Key('conflict_badge_$idConflictTitled')),
            findsOneWidget,
          );
          expect(find.text(l10n.pageConflictBadge), findsAtLeast(1));

          // Outline sidebar shows localized headings without raw [Conflict].
          expect(find.text(l10n.pageConflictLabelPage(1)), findsOneWidget);
          expect(
            find.text(l10n.pageConflictLabelWithTitle('Maxwell')),
            findsOneWidget,
          );
          expect(find.text(l10n.pageConflictLabelPage(4)), findsOneWidget);
          expect(find.textContaining('[Conflict]'), findsNothing);
        }
      },
    );
  });
}
