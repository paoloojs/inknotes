import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/app/app.dart';
import 'package:ink_notes/core/ink_engine/ink_engine.dart';
import 'package:ink_notes/core/widgets/custom_color_picker_dialog.dart';
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
import 'package:ink_notes/features/editor/rendering/page_stroke_cache.dart';
import 'package:ink_notes/features/library/data/library_repository.dart';
import 'package:ink_notes/features/library/data/local_database.dart'
    show LocalDatabase;
import 'package:ink_notes/features/library/data/page_storage_service.dart';
import 'package:ink_notes/features/library/domain/notebook.dart';
import 'package:ink_notes/features/library/presentation/library_screen.dart';
import 'package:ink_notes/features/library/presentation/widgets/create_notebook_dialog.dart';
import 'package:ink_notes/features/library/presentation/widgets/create_speed_dial_fab.dart';
import 'package:ink_notes/features/library/presentation/widgets/library_app_bar.dart';
import 'package:ink_notes/features/library/presentation/widgets/notebook_card.dart';
import 'package:ink_notes/features/library/state/library_providers.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/platform/app_directories.dart';
import 'package:ink_notes/shared/platform/screen_wakelock_service.dart';
import 'package:material_ui/material_ui.dart';

Stroke _makeStroke({
  required String id,
  required double startX,
  required double startY,
  required double endX,
  required double endY,
  int steps = 6,
  InkToolType toolType = InkToolType.ballpoint,
  int colorArgb = 0xFF1D4ED8,
  double baseWidth = 2.6,
  int zIndex = 0,
}) {
  final pts = <StrokePoint>[];
  for (var i = 0; i <= steps; i++) {
    final t = steps == 0 ? 0.0 : i / steps;
    pts.add(
      StrokePoint(
        x: startX + (endX - startX) * t,
        y: startY + (endY - startY) * t,
        pressure: 0.4 + 0.4 * t,
        timestampMicros: 10000 + i * 8000,
      ),
    );
  }
  return Stroke(
    id: id,
    style: StrokeStyle(
      toolType: toolType,
      colorArgb: colorArgb,
      baseWidth: baseWidth,
      pressureSensitivity: 0.7,
    ),
    points: pts,
    zIndex: zIndex,
  );
}

PageInkDocument _makeDenseDocument(int strokeCount) {
  final strokes = <Stroke>[];
  for (var i = 0; i < strokeCount; i++) {
    final row = i ~/ 10;
    final col = i % 10;
    final x0 = 24.0 + col * 52.0;
    final y0 = 24.0 + row * 38.0;
    strokes.add(
      _makeStroke(
        id: 'stroke_$i',
        startX: x0,
        startY: y0,
        endX: x0 + 36.0,
        endY: y0 + 22.0,
        toolType: i % 15 == 0 ? InkToolType.highlighter : InkToolType.ballpoint,
        colorArgb: i % 15 == 0 ? 0x66FACC15 : 0xFF0F172A,
        baseWidth: i % 15 == 0 ? 12.0 : 2.2,
        zIndex: i,
      ),
    );
  }
  return PageInkDocument(
    pageWidth: 595.0,
    pageHeight: 842.0,
    initialStrokes: strokes,
  );
}

Widget _wrapApp(
  Widget child, {
  required AppDirectories dirs,
  LocalDatabase? db,
  LibraryRepository? repo,
}) {
  return ProviderScope(
    overrides: [
      appDirectoriesProvider.overrideWithValue(dirs),
      autoBackupTriggerProvider.overrideWith((ref) async => null),
      screenWakeLockServiceProvider.overrideWithValue(
        const NoopScreenWakeLockService(),
      ),
      if (db != null) localDatabaseProvider.overrideWithValue(db),
      if (repo != null) libraryRepositoryProvider.overrideWithValue(repo),
    ],
    child: InkNotesApp(
      localeOverride: const Locale('en'),
      home: child,
    ),
  );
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
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('Group 1: PageStrokeCache (Zoom Cap, Invalidation & Disposal)', () {
    const a4Size = ui.Size(595.0, 842.0);
    const a4Bounds = ui.Rect.fromLTWH(0.0, 0.0, 595.0, 842.0);

    test(
      'computeTargetPixelSize caps longest side to <= 2048px at 500% zoom while preserving A4 aspect ratio',
      () {
        final cache = PageStrokeCache();
        addTearDown(cache.dispose);

        final target = cache.computeTargetPixelSize(
          logicalSize: a4Size,
          zoomScale: 5.0,
          devicePixelRatio: 3.0,
        );

        expect(target.widthPx, greaterThan(0));
        expect(target.heightPx, greaterThan(0));
        expect(target.widthPx, lessThanOrEqualTo(2048));
        expect(target.heightPx, lessThanOrEqualTo(2048));
        expect(
          target.widthPx / target.heightPx,
          closeTo(a4Size.width / a4Size.height, 0.02),
        );
      },
    );

    test(
      'bakeNow rasterizes 200 dense committed strokes within 2048px texture cap',
      () async {
        final cache = PageStrokeCache();
        addTearDown(cache.dispose);
        final doc = _makeDenseDocument(200);

        final baked = await cache.bakeNow(
          document: doc,
          logicalBounds: a4Bounds,
          zoomScale: 5.0,
          devicePixelRatio: 2.0,
        );

        expect(baked, isNotNull);
        expect(cache.hasCachedImages, isTrue);
        expect(cache.rebuildCount, 1);
        expect(cache.cachedPixelWidth, greaterThan(0));
        expect(cache.cachedPixelHeight, greaterThan(0));
        expect(cache.cachedPixelWidth, lessThanOrEqualTo(2048));
        expect(cache.cachedPixelHeight, lessThanOrEqualTo(2048));
      },
    );

    test(
      'obtainOrSchedule serves existing cached images without rebuilding during active zoom interaction',
      () async {
        final cache = PageStrokeCache();
        addTearDown(cache.dispose);
        final doc = _makeDenseDocument(40);

        final initial = await cache.bakeNow(
          document: doc,
          logicalBounds: a4Bounds,
          zoomScale: 1.0,
          devicePixelRatio: 1.0,
        );
        expect(initial, isNotNull);
        expect(cache.rebuildCount, 1);

        final duringZoom1 = cache.obtainOrSchedule(
          document: doc,
          logicalBounds: a4Bounds,
          zoomScale: 2.2,
          devicePixelRatio: 1.0,
          isViewportInteracting: true,
        );
        final duringZoom2 = cache.obtainOrSchedule(
          document: doc,
          logicalBounds: a4Bounds,
          zoomScale: 4.5,
          devicePixelRatio: 1.0,
          isViewportInteracting: true,
        );

        expect(duringZoom1, isNotNull);
        expect(duringZoom2, isNotNull);
        expect(cache.rebuildCount, 1);
      },
    );

    test(
      'adding a new stroke invalidates stale cache on obtainOrSchedule and bakeNow updates cleanly',
      () async {
        final cache = PageStrokeCache();
        addTearDown(cache.dispose);
        final doc = _makeDenseDocument(25);

        final initial = await cache.bakeNow(
          document: doc,
          logicalBounds: a4Bounds,
          zoomScale: 1.0,
          devicePixelRatio: 1.0,
        );
        expect(initial, isNotNull);
        expect(cache.rebuildCount, 1);

        doc.addStroke(
          _makeStroke(
            id: 'stroke_added',
            startX: 100.0,
            startY: 120.0,
            endX: 260.0,
            endY: 220.0,
          ),
        );

        final stale = cache.obtainOrSchedule(
          document: doc,
          logicalBounds: a4Bounds,
          zoomScale: 1.0,
          devicePixelRatio: 1.0,
        );
        expect(stale, isNull);

        final rebaked = await cache.bakeNow(
          document: doc,
          logicalBounds: a4Bounds,
          zoomScale: 1.0,
          devicePixelRatio: 1.0,
        );
        expect(rebaked, isNotNull);
        expect(cache.hasCachedImages, isTrue);
        expect(cache.rebuildCount, 2);
      },
    );

    test(
      'dispose marks isDisposed, clears hasCachedImages, and releases resources cleanly',
      () async {
        final cache = PageStrokeCache();
        final doc = _makeDenseDocument(12);

        await cache.bakeNow(
          document: doc,
          logicalBounds: a4Bounds,
          zoomScale: 1.5,
          devicePixelRatio: 1.0,
        );
        expect(cache.isDisposed, isFalse);
        expect(cache.hasCachedImages, isTrue);

        cache.dispose();
        expect(cache.isDisposed, isTrue);
        expect(cache.hasCachedImages, isFalse);

        // Calling dispose again must be a safe no-op.
        expect(cache.dispose, returnsNormally);
      },
    );
  });

  group('Group 2: Speed-Dial FAB & Dedicated Create Dialogs', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('inknotes_speed_dial_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async {
      await _deleteTempDirSafely(tempDir);
    });

    testWidgets(
      'expands/collapses speed-dial menu and opens dedicated Notebook and Whiteboard dialogs',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = LocalDatabase.forTesting(NativeDatabase.memory());

        await tester.pumpWidget(
          _wrapApp(const LibraryScreen(), dirs: dirs, db: db),
        );
        await tester.pumpAndSettle();

        // FAB is visible and speed-dial items are initially hidden.
        expect(find.byType(CreateSpeedDialFab), findsOneWidget);
        expect(find.byKey(const Key('speed_dial_fab_button')), findsOneWidget);
        expect(find.byKey(const Key('speed_dial_new_notebook')), findsNothing);
        expect(
          find.byKey(const Key('speed_dial_new_whiteboard')),
          findsNothing,
        );
        expect(find.byKey(const Key('speed_dial_import_pdf')), findsNothing);

        // Open speed-dial menu -> all 3 action items appear.
        await tester.tap(find.byKey(const Key('speed_dial_fab_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('speed_dial_new_notebook')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('speed_dial_new_whiteboard')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('speed_dial_import_pdf')), findsOneWidget);

        // Tapping backdrop collapses the menu.
        await tester.tap(find.byKey(const Key('speed_dial_backdrop')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('speed_dial_new_notebook')), findsNothing);
        expect(
          find.byKey(const Key('speed_dial_new_whiteboard')),
          findsNothing,
        );
        expect(find.byKey(const Key('speed_dial_import_pdf')), findsNothing);

        // Re-open speed-dial and tap "New notebook" -> dedicated Notebook dialog.
        await tester.tap(find.byKey(const Key('speed_dial_fab_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('speed_dial_new_notebook')));
        await tester.pumpAndSettle();

        expect(find.byType(CreateNotebookDialog), findsOneWidget);
        expect(find.byKey(const Key('page_size_chip_a4')), findsOneWidget);
        expect(
          find.byKey(const Key('orientation_chip_portrait')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('cover_color_custom_picker_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('notebook_type_chip_whiteboard')),
          findsNothing,
        );

        final nbL10n = AppLocalizations.of(
          tester.element(find.byType(CreateNotebookDialog)),
        )!;
        await tester.tap(find.text(nbL10n.commonCancel));
        await tester.pumpAndSettle();
        expect(find.byType(CreateNotebookDialog), findsNothing);

        // Re-open speed-dial and tap "New infinite whiteboard" -> dedicated Whiteboard dialog.
        await tester.tap(find.byKey(const Key('speed_dial_fab_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('speed_dial_new_whiteboard')));
        await tester.pumpAndSettle();

        expect(find.byType(CreateNotebookDialog), findsOneWidget);
        expect(
          find.byKey(const Key('cover_color_custom_picker_button')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('page_size_chip_a4')), findsNothing);
        expect(
          find.byKey(const Key('orientation_chip_portrait')),
          findsNothing,
        );

        final wbL10n = AppLocalizations.of(
          tester.element(find.byType(CreateNotebookDialog)),
        )!;
        await tester.tap(find.text(wbL10n.commonCancel));
        await tester.pumpAndSettle();
        expect(find.byType(CreateNotebookDialog), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(db.close);
      },
    );
  });

  group('Group 3: Library File-Type Sorting (LibrarySortOption.typeAsc)', () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('inknotes_type_sort_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async {
      await _deleteTempDirSafely(tempDir);
    });

    test(
      'orders Notebook, then Infinite Whiteboard, then PDF deterministically regardless of title',
      () async {
        final db = LocalDatabase.forTesting(NativeDatabase.memory());
        final repo = LibraryRepository(
          database: db,
          storage: PageStorageService(directories: dirs),
        );

        try {
          final now = DateTime(2026, 6, 1, 12, 0);

          // Deliberately choose titles in reverse order (Alpha=PDF, Beta=Whiteboard, Zeta=Notebook)
          // to guarantee file-type grouping takes precedence over alphabetical title sorting.
          final pdfNotebook = Notebook(
            id: 'nb_pdf_alpha',
            title: 'Alpha Research Paper',
            notebookType: NotebookType.notebook,
            sourcePdfRelPath: 'notebooks/nb_pdf_alpha/source.pdf',
            createdAt: now,
            updatedAt: now,
          );
          await repo.upsertNotebookRecord(pdfNotebook);

          final whiteboard = await repo.createNotebook(
            title: 'Beta System Diagram',
            notebookType: NotebookType.whiteboard,
          );

          final standard = await repo.createNotebook(
            title: 'Zeta Lecture Notes',
            notebookType: NotebookType.notebook,
          );

          final sorted = await repo
              .watchNotebooks(
                allFolders: true,
                sort: LibrarySortOption.typeAsc,
              )
              .first;

          expect(
            sorted.map((n) => n.id).toList(),
            <String>[standard.id, whiteboard.id, pdfNotebook.id],
          );
        } finally {
          await db.close();
        }
      },
    );
  });

  group(
    'Group 4: Custom Cover Color Persistence, Rendering & Adaptive Contrast',
    () {
      late Directory tempDir;
      late AppDirectories dirs;

      setUp(() {
        tempDir = Directory.systemTemp.createTempSync('inknotes_custom_cover_');
        dirs = AppDirectories(overrideRootDir: tempDir);
      });

      tearDown(() async {
        await _deleteTempDirSafely(tempDir);
      });

      test(
        'adaptiveForegroundOnColor returns dark foreground on light colors and white on dark colors',
        () {
          final onYellow = adaptiveForegroundOnColor(const Color(0xFFFDE047));
          final onNearWhite =
              adaptiveForegroundOnColor(const Color(0xFFF8FAFC));
          final onDarkSlate =
              adaptiveForegroundOnColor(const Color(0xFF0F172A));

          expect(onYellow.computeLuminance(), lessThan(0.25));
          expect(onNearWhite.computeLuminance(), lessThan(0.25));
          expect(onDarkSlate, Colors.white);
        },
      );

      test(
        'LibraryRepository persists and reloads arbitrary non-preset coverColorArgb',
        () async {
          final db = LocalDatabase.forTesting(NativeDatabase.memory());
          final repo = LibraryRepository(
            database: db,
            storage: PageStorageService(directories: dirs),
          );

          try {
            const hotPinkArgb = 0xFFEC4899;
            final created = await repo.createNotebook(
              title: 'Pink Physics',
              coverColorArgb: hotPinkArgb,
            );
            expect(created.coverColorArgb, hotPinkArgb);

            final reloaded = await repo.getNotebook(created.id);
            expect(reloaded, isNotNull);
            expect(reloaded!.coverColorArgb, hotPinkArgb);
          } finally {
            await db.close();
          }
        },
      );

      testWidgets(
        'NotebookCard renders custom cover gradient color and file-type badge',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(800, 600));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          const hotPinkArgb = 0xFFEC4899;
          final now = DateTime(2026, 6, 1, 10, 0);
          final notebook = Notebook(
            id: 'nb_pink_physics',
            title: 'Pink Physics',
            notebookType: NotebookType.notebook,
            coverColorArgb: hotPinkArgb,
            defaultTemplate: PaperTemplate.grid,
            defaultBackground: PageBackground.white,
            createdAt: now,
            updatedAt: now,
          );

          await tester.pumpWidget(
            _wrapApp(
              Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 240,
                    height: 260,
                    child: NotebookCard(
                      notebook: notebook,
                      templateLabel: 'Grid',
                      updatedLabel: 'Today',
                      onOpen: () {},
                      onToggleFavorite: () {},
                      onMove: () {},
                      onRename: () {},
                      onExportPdf: () {},
                      onMoveToTrash: () {},
                    ),
                  ),
                ),
              ),
              dirs: dirs,
            ),
          );
          await tester.pumpAndSettle();

          final coverFinder =
              find.byKey(Key('notebook_cover_${notebook.id}'));
          expect(coverFinder, findsOneWidget);

          final coverContainer = tester.widget<Container>(coverFinder);
          final decoration = coverContainer.decoration! as BoxDecoration;
          final gradient = decoration.gradient! as LinearGradient;
          expect(gradient.colors.first, const Color(hotPinkArgb));

          expect(
            find.byKey(Key('notebook_type_badge_${notebook.id}')),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'CreateNotebookDialog picks custom hex color via color picker and returns coverColorArgb',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(1280, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          CreateNotebookResult? result;
          await tester.pumpWidget(
            _wrapApp(
              Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () async {
                        result = await showDialog<CreateNotebookResult>(
                          context: context,
                          builder: (_) => const CreateNotebookDialog(
                            initialType: NotebookType.notebook,
                            lockType: true,
                          ),
                        );
                      },
                      child: const Text('Open Create Dialog'),
                    ),
                  ),
                ),
              ),
              dirs: dirs,
            ),
          );

          await tester.tap(find.text('Open Create Dialog'));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('notebook_type_chip_whiteboard')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('cover_color_custom_picker_button')),
            findsOneWidget,
          );

          // Open custom color picker dialog.
          await tester.tap(
            find.byKey(const Key('cover_color_custom_picker_button')),
          );
          await tester.pumpAndSettle();

          final hexField = find.byKey(const Key('custom_color_hex_field'));
          expect(hexField, findsOneWidget);
          await tester.enterText(hexField, 'EC4899');
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('custom_color_apply_button')),
          );
          await tester.pumpAndSettle();

          // Custom color swatch appears selected in CreateNotebookDialog.
          expect(
            find.byKey(const Key('cover_color_custom_swatch')),
            findsOneWidget,
          );

          final l10n = AppLocalizations.of(
            tester.element(find.byType(CreateNotebookDialog)),
          )!;
          await tester.tap(find.text(l10n.commonCreate));
          await tester.pumpAndSettle();

          expect(result, isNotNull);
          expect(result!.notebookType, NotebookType.notebook);
          expect(result!.coverColorArgb, 0xFFEC4899);
        },
      );

      testWidgets(
        'LibraryScreen Speed-Dial FAB, expanded menu, and scroll clearance stay above Android tablet bottom taskbar inset',
        (tester) async {
          const tabletSize = Size(1280, 800);
          const taskbarHeight = 64.0;
          await tester.binding.setSurfaceSize(tabletSize);
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final db = LocalDatabase.forTesting(NativeDatabase.memory());
          final storage = PageStorageService(directories: dirs);
          final repo = LibraryRepository(database: db, storage: storage);

          try {
            await tester.runAsync(() async {
              final nb = await repo.createNotebook(title: 'Tablet Notes');
              final trashed = await repo.createNotebook(title: 'Trashed Notes');
              await repo.softDeleteNotebook(trashed.id);
              expect(nb.id, isNotEmpty);
            });

            // Mount LibraryScreen with a 64px persistent bottom taskbar inset.
            await tester.pumpWidget(
              _wrapApp(
                Builder(
                  builder: (context) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      padding: const EdgeInsets.only(bottom: taskbarHeight),
                    ),
                    child: const LibraryScreen(),
                  ),
                ),
                dirs: dirs,
                db: db,
                repo: repo,
              ),
            );
            await tester.pumpAndSettle();

            final safeBottomLimit = tabletSize.height - taskbarHeight;
            final fabFinder = find.byKey(const Key('speed_dial_fab_button'));
            expect(fabFinder, findsOneWidget);
            final fabRect = tester.getRect(fabFinder);
            expect(
              fabRect.bottom,
              lessThanOrEqualTo(safeBottomLimit),
              reason:
                  'Main Speed-Dial FAB must sit entirely above the 64px bottom taskbar',
            );
            expect(fabRect.bottom, closeTo(safeBottomLimit - 16.0, 0.5));

            // Verify bottom scroll spacer includes taskbar clearance (96 + 64).
            final spacerFinder = find.byKey(const Key('library_bottom_spacer'));
            expect(spacerFinder, findsOneWidget);
            final spacerBox = tester.widget<SizedBox>(spacerFinder);
            expect(spacerBox.height, closeTo(96.0 + taskbarHeight, 0.5));

            // Expand the Speed-Dial menu and verify every pill stays above the taskbar.
            await tester.tap(fabFinder);
            await tester.pumpAndSettle();

            const pillKeys = <Key>[
              Key('speed_dial_new_notebook'),
              Key('speed_dial_new_whiteboard'),
              Key('speed_dial_import_pdf'),
              Key('speed_dial_import_inkpack'),
            ];
            for (final key in pillKeys) {
              final pillFinder = find.byKey(key);
              expect(pillFinder, findsOneWidget);
              final pillRect = tester.getRect(pillFinder);
              expect(
                pillRect.bottom,
                lessThanOrEqualTo(safeBottomLimit),
                reason:
                    'Speed-dial item $key must stay above the 64px taskbar',
              );
              expect(
                pillRect.bottom,
                lessThanOrEqualTo(fabRect.top),
                reason: 'Speed-dial item $key must sit above the main FAB',
              );
              expect(pillRect.top, greaterThanOrEqualTo(0));
            }

            // Close speed-dial and switch to Trash view to verify bottom padding.
            await tester.tap(find.byKey(const Key('speed_dial_backdrop')));
            await tester.pumpAndSettle();

            final l10n = AppLocalizations.of(
              tester.element(find.byType(LibraryScreen)),
            )!;
            await tester.tap(find.text(l10n.libraryTrashCount(1)));
            await tester.pumpAndSettle();

            final trashListFinder = find.byKey(const Key('trash_list_view'));
            expect(trashListFinder, findsOneWidget);
            final trashList = tester.widget<ListView>(trashListFinder);
            final resolvedPadding =
                trashList.padding!.resolve(TextDirection.ltr);
            expect(resolvedPadding.bottom, closeTo(24.0 + taskbarHeight, 0.5));
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 50));
            await tester.runAsync(db.close);
          }
        },
      );

      testWidgets(
        'CreateSpeedDialFab respects both bottom and lateral (right) system insets',
        (tester) async {
          const tabletSize = Size(1280, 800);
          const taskbarHeight = 64.0;
          const rightInset = 24.0;
          await tester.binding.setSurfaceSize(tabletSize);
          addTearDown(() => tester.binding.setSurfaceSize(null));

          await tester.pumpWidget(
            _wrapApp(
              Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    padding: const EdgeInsets.only(
                      bottom: taskbarHeight,
                      right: rightInset,
                    ),
                  ),
                  child: Scaffold(
                    body: CreateSpeedDialFab(
                      isBusy: false,
                      onCreateNotebook: () {},
                      onCreateWhiteboard: () {},
                      onImportPdf: () {},
                      onImportInkpack: () {},
                    ),
                  ),
                ),
              ),
              dirs: dirs,
            ),
          );
          await tester.pumpAndSettle();

          final safeBottomLimit = tabletSize.height - taskbarHeight;
          final safeRightLimit = tabletSize.width - rightInset;
          final fabFinder = find.byKey(const Key('speed_dial_fab_button'));
          final fabRect = tester.getRect(fabFinder);
          expect(fabRect.bottom, lessThanOrEqualTo(safeBottomLimit));
          expect(fabRect.right, lessThanOrEqualTo(safeRightLimit));

          await tester.tap(fabFinder);
          await tester.pumpAndSettle();
          const pillKeys = <Key>[
            Key('speed_dial_new_notebook'),
            Key('speed_dial_new_whiteboard'),
            Key('speed_dial_import_pdf'),
            Key('speed_dial_import_inkpack'),
          ];
          for (final key in pillKeys) {
            final pillRect = tester.getRect(find.byKey(key));
            expect(pillRect.bottom, lessThanOrEqualTo(safeBottomLimit));
            expect(pillRect.right, lessThanOrEqualTo(safeRightLimit));
          }
        },
      );
    },
  );

  group('Group 5: Library Accessibility Semantics (NotebookCard & LibraryAppBar)',
      () {
    late Directory tempDir;
    late AppDirectories dirs;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('inknotes_semantics_');
      dirs = AppDirectories(overrideRootDir: tempDir);
    });

    tearDown(() async {
      await _deleteTempDirSafely(tempDir);
    });

    testWidgets(
      'NotebookCard exposes semantic button label with title and favorite toggle state',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.binding.setSurfaceSize(const Size(800, 600));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final now = DateTime(2026, 6, 1, 10, 0);
          final favoriteNotebook = Notebook(
            id: 'nb_sem_fav',
            title: 'Linear Algebra',
            notebookType: NotebookType.notebook,
            defaultTemplate: PaperTemplate.grid,
            defaultBackground: PageBackground.white,
            isFavorite: true,
            isPinned: true,
            createdAt: now,
            updatedAt: now,
          );

          await tester.pumpWidget(
            _wrapApp(
              Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 240,
                    height: 260,
                    child: NotebookCard(
                      notebook: favoriteNotebook,
                      templateLabel: 'Grid',
                      updatedLabel: 'Today',
                      onOpen: () {},
                      onToggleFavorite: () {},
                      onTogglePinned: () {},
                      onMove: () {},
                      onRename: () {},
                      onExportPdf: () {},
                      onMoveToTrash: () {},
                    ),
                  ),
                ),
              ),
              dirs: dirs,
            ),
          );
          await tester.pumpAndSettle();

          final l10n = AppLocalizations.of(
            tester.element(find.byType(NotebookCard)),
          )!;

          // Main NotebookCard exposes a semantic button node with readable title & metadata.
          final cardNode = tester.getSemantics(find.byType(NotebookCard));
          expect(cardNode.label, contains('Linear Algebra'));
          expect(cardNode.label, contains('Grid'));
          expect(cardNode.label, contains('Today'));
          expect(
            cardNode,
            matchesSemantics(
              isButton: true,
              label: cardNode.label,
            ),
          );

          // Favorite toggle exposes semantic button + selected state + localized label.
          final favFinder = find.byTooltip(l10n.notebookCardRemoveFavorite);
          expect(favFinder, findsOneWidget);
          expect(
            tester.getSemantics(favFinder),
            matchesSemantics(
              isButton: true,
              isSelected: true,
              hasSelectedState: true,
              hasTapAction: true,
              label: l10n.notebookCardRemoveFavorite,
              tooltip: l10n.notebookCardRemoveFavorite,
            ),
          );

          // Visual Text(notebook.title) remains findable in the widget tree.
          expect(find.text('Linear Algebra'), findsOneWidget);
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'LibraryAppBar exposes semantic buttons and localized labels for primary actions',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.binding.setSurfaceSize(const Size(1280, 800));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final searchController = TextEditingController();
          addTearDown(searchController.dispose);

          await tester.pumpWidget(
            _wrapApp(
              Scaffold(
                appBar: LibraryAppBar(
                  searchController: searchController,
                  showingTrash: false,
                  isBusy: false,
                  trashCount: 2,
                  viewMode: LibraryViewMode.grid,
                  keepFoldersOnTop: true,
                  selectionMode: true,
                  onSearchChanged: (_) {},
                  onClearSearch: () {},
                  onShowSettings: () {},
                  onShowBackups: () {},
                  onToggleTrash: () {},
                  onToggleViewMode: () {},
                  onToggleKeepFoldersOnTop: () {},
                  onToggleSelectionMode: () {},
                ),
                body: const SizedBox.shrink(),
              ),
              dirs: dirs,
            ),
          );
          await tester.pumpAndSettle();

          final l10n = AppLocalizations.of(
            tester.element(find.byType(LibraryAppBar)),
          )!;

          // Keep folders on top toggle
          expect(
            tester.getSemantics(
              find.byKey(const Key('library_keep_folders_on_top_toggle')),
            ),
            matchesSemantics(
              isButton: true,
              isSelected: true,
              hasSelectedState: true,
              isEnabled: true,
              hasEnabledState: true,
              hasTapAction: true,
              hasFocusAction: true,
              isFocusable: true,
              label: l10n.libraryKeepFoldersOnTop,
            ),
          );

          // View mode toggle
          expect(
            tester.getSemantics(
              find.byKey(const Key('library_view_mode_toggle')),
            ),
            matchesSemantics(
              isButton: true,
              isSelected: false,
              hasSelectedState: true,
              isEnabled: true,
              hasEnabledState: true,
              hasTapAction: true,
              hasFocusAction: true,
              isFocusable: true,
              label: l10n.libraryViewListTooltip,
            ),
          );

          // Selection mode toggle
          expect(
            tester.getSemantics(
              find.byKey(const Key('library_select_mode_button')),
            ),
            matchesSemantics(
              isButton: true,
              isSelected: true,
              hasSelectedState: true,
              isEnabled: true,
              hasEnabledState: true,
              hasTapAction: true,
              hasFocusAction: true,
              isFocusable: true,
              label: l10n.librarySelectModeTooltip,
            ),
          );

          // Settings button
          final settingsButton = find.descendant(
            of: find.byTooltip(l10n.librarySettingsTooltip),
            matching: find.byType(IconButton),
          );
          expect(settingsButton, findsOneWidget);
          expect(
            tester.getSemantics(settingsButton),
            matchesSemantics(
              isButton: true,
              isEnabled: true,
              hasEnabledState: true,
              hasTapAction: true,
              hasFocusAction: true,
              isFocusable: true,
              label: l10n.librarySettingsTooltip,
            ),
          );

          // Backups button
          final backupsButton = find.descendant(
            of: find.byTooltip(l10n.libraryBackupsTooltip),
            matching: find.byType(IconButton),
          );
          expect(backupsButton, findsOneWidget);
          expect(
            tester.getSemantics(backupsButton),
            matchesSemantics(
              isButton: true,
              isEnabled: true,
              hasEnabledState: true,
              hasTapAction: true,
              hasFocusAction: true,
              isFocusable: true,
              label: l10n.libraryBackupsTooltip,
            ),
          );

          // Trash toggle button
          final trashButton = find.byType(TextButton);
          expect(trashButton, findsOneWidget);
          expect(
            tester.getSemantics(trashButton),
            matchesSemantics(
              isButton: true,
              isSelected: false,
              hasSelectedState: true,
              isEnabled: true,
              hasEnabledState: true,
              hasTapAction: true,
              hasFocusAction: true,
              isFocusable: true,
              label: l10n.libraryTrashCount(2),
            ),
          );
        } finally {
          handle.dispose();
        }
      },
    );
  });
}
