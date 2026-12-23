// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/document_model/document_model.dart';
import '../../../../core/ink_engine/ink_engine.dart';
import '../../domain/page_record.dart';
import '../local_database.dart' as db;
import '../page_storage_service.dart';
import 'library_record_mapper.dart';

/// Focused Drift + atomic storage store for `Pages`: streams, queries,
/// transactional insertion/reordering/reindexing, style updates, soft-delete,
/// restore, purge, and `.ink` / sidecar `.json` / image asset persistence.
final class LibraryPageStore {
  const LibraryPageStore({
    required db.LocalDatabase database,
    required this._storage,
    required this._uuid,
  }) : _db = database;

  final db.LocalDatabase _db;
  final PageStorageService _storage;
  final Uuid _uuid;

  Stream<List<PageRecord>> watchPages(String notebookId) {
    final query = _db.select(_db.pages)
      ..where((pg) => pg.notebookId.equals(notebookId) & pg.deletedAt.isNull())
      ..orderBy([(pg) => OrderingTerm.asc(pg.pageIndex)]);
    return query.watch().map(
      (rows) => rows.map(LibraryRecordMapper.mapPage).toList(),
    );
  }

  /// Returns all page rows (both active and soft-deleted in Trash).
  Future<List<PageRecord>> getAllPagesIncludingTrashed() async {
    final rows = await _db.select(_db.pages).get();
    return rows.map(LibraryRecordMapper.mapPage).toList();
  }

  Future<List<PageRecord>> getActivePages(String notebookId) async {
    final rows =
        await (_db.select(_db.pages)
              ..where(
                (pg) =>
                    pg.notebookId.equals(notebookId) & pg.deletedAt.isNull(),
              )
              ..orderBy([(pg) => OrderingTerm.asc(pg.pageIndex)]))
            .get();
    return rows.map(LibraryRecordMapper.mapPage).toList();
  }

  Future<Map<String, int>> getActivePageCountsByNotebook() async {
    final rows = await (_db.select(
      _db.pages,
    )..where((pg) => pg.deletedAt.isNull())).get();
    final counts = <String, int>{};
    for (final r in rows) {
      counts[r.notebookId] = (counts[r.notebookId] ?? 0) + 1;
    }
    return counts;
  }

  /// Upserts a [PageRecord] row with its explicit ID (used by `.inkpack`
  /// restore and offline-first sync reconciliation).
  Future<void> upsertPageRecord(PageRecord page) async {
    await _db
        .into(_db.pages)
        .insertOnConflictUpdate(LibraryRecordMapper.pageUpsertCompanion(page));
  }

  /// Deletes a single page row in SQLite without deleting files (used during
  /// sync reconciliation when files are managed separately).
  Future<void> deletePageRecordOnly(String pageId) async {
    await (_db.delete(_db.pages)..where((pg) => pg.id.equals(pageId))).go();
  }

  /// Deletes all page rows belonging to [notebookId] in SQLite without touching
  /// files on disk (used inside transactional `.inkpack` overwrite commits).
  Future<void> deletePagesForNotebookRecordsOnly(String notebookId) async {
    await (_db.delete(
      _db.pages,
    )..where((pg) => pg.notebookId.equals(notebookId))).go();
  }

  Future<PageRecord> insertPage({
    required String notebookId,
    String? pageId,
    required int pageIndex,
    double widthPt = 595.0,
    double heightPt = 842.0,
    PageStyle style = const PageStyle(),
    int? pdfPageNumber,
  }) async {
    final now = DateTime.now();
    final id = pageId ?? _uuid.v4();
    final relPath = PageStorageService.relativeInkPath(notebookId, id);

    await _db.transaction(() async {
      // Shift following pages forward so `pageIndex` stays densely ordered.
      final existing =
          await (_db.select(_db.pages)
                ..where(
                  (pg) =>
                      pg.notebookId.equals(notebookId) &
                      pg.deletedAt.isNull() &
                      pg.pageIndex.isBiggerOrEqualValue(pageIndex),
                )
                ..orderBy([(pg) => OrderingTerm.desc(pg.pageIndex)]))
              .get();

      for (final pg in existing) {
        await (_db.update(_db.pages)..where((p0) => p0.id.equals(pg.id))).write(
          db.PagesCompanion(pageIndex: Value(pg.pageIndex + 1)),
        );
      }

      await _db
          .into(_db.pages)
          .insert(
            db.PagesCompanion.insert(
              id: id,
              notebookId: notebookId,
              pageIndex: pageIndex,
              widthPt: Value(widthPt),
              heightPt: Value(heightPt),
              templateType: Value(style.template.name),
              backgroundType: Value(style.background.name),
              pdfPageNumber: Value(pdfPageNumber),
              inkFileRelPath: relPath,
              createdAt: now,
              updatedAt: now,
            ),
          );

      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });

    return PageRecord(
      id: id,
      notebookId: notebookId,
      pageIndex: pageIndex,
      widthPt: widthPt,
      heightPt: heightPt,
      style: style,
      pdfPageNumber: pdfPageNumber,
      inkFileRelPath: relPath,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> updatePageStyle(
    String pageId,
    String notebookId,
    PageStyle style,
  ) async {
    final now = DateTime.now();
    await _db.transaction(() async {
      await (_db.update(_db.pages)..where((pg) => pg.id.equals(pageId))).write(
        db.PagesCompanion(
          templateType: Value(style.template.name),
          backgroundType: Value(style.background.name),
          updatedAt: Value(now),
        ),
      );
      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });
  }

  Future<void> updatePageOrder(
    String notebookId,
    List<String> orderedPageIds,
  ) async {
    final now = DateTime.now();
    await _db.transaction(() async {
      for (var i = 0; i < orderedPageIds.length; i++) {
        await (_db.update(_db.pages)
              ..where((pg) => pg.id.equals(orderedPageIds[i])))
            .write(db.PagesCompanion(pageIndex: Value(i)));
      }
      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });
  }

  Future<void> softDeletePage(String pageId, String notebookId) async {
    final now = DateTime.now();
    await _db.transaction(() async {
      await (_db.update(_db.pages)..where((pg) => pg.id.equals(pageId))).write(
        db.PagesCompanion(deletedAt: Value(now), updatedAt: Value(now)),
      );
      await _reindexActivePages(notebookId);
      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });
  }

  Future<void> restorePage(String pageId) async {
    final row = await (_db.select(
      _db.pages,
    )..where((pg) => pg.id.equals(pageId))).getSingleOrNull();
    if (row == null) return;

    final now = DateTime.now();
    await _db.transaction(() async {
      final activeCount =
          (await (_db.select(_db.pages)..where(
                    (pg) =>
                        pg.notebookId.equals(row.notebookId) &
                        pg.deletedAt.isNull(),
                  ))
                  .get())
              .length;
      await (_db.update(_db.pages)..where((pg) => pg.id.equals(pageId))).write(
        db.PagesCompanion(
          deletedAt: const Value(null),
          pageIndex: Value(activeCount),
          updatedAt: Value(now),
        ),
      );
      await (_db.update(_db.notebooks)
            ..where((n) => n.id.equals(row.notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });
  }

  Future<void> purgePage(String pageId) async {
    final row = await (_db.select(
      _db.pages,
    )..where((pg) => pg.id.equals(pageId))).getSingleOrNull();
    if (row == null) return;

    await (_db.delete(_db.pages)..where((pg) => pg.id.equals(pageId))).go();
    await _storage.deletePageFile(row.inkFileRelPath);
  }

  /// Atomically writes a page's strokes to its `.ink` file and bumps timestamps.
  Future<void> savePageInk({
    required String notebookId,
    required String pageId,
    required List<Stroke> strokes,
  }) async {
    final relPath = await _storage.savePageStrokes(
      notebookId: notebookId,
      pageId: pageId,
      strokes: strokes,
    );
    final now = DateTime.now();
    await _db.transaction(() async {
      await (_db.update(_db.pages)..where((pg) => pg.id.equals(pageId))).write(
        db.PagesCompanion(
          inkFileRelPath: Value(relPath),
          updatedAt: Value(now),
        ),
      );
      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });
  }

  Future<List<Stroke>> loadPageInk(PageRecord page) =>
      _storage.loadPageStrokes(page.inkFileRelPath);

  Future<void> savePageSidecar({
    required String notebookId,
    required String pageId,
    required PageSidecarData data,
  }) async {
    await _storage.savePageSidecar(
      notebookId: notebookId,
      pageId: pageId,
      data: data,
    );
    final now = DateTime.now();
    await _db.transaction(() async {
      await (_db.update(_db.pages)..where((pg) => pg.id.equals(pageId))).write(
        db.PagesCompanion(updatedAt: Value(now)),
      );
      await (_db.update(_db.notebooks)..where((n) => n.id.equals(notebookId)))
          .write(db.NotebooksCompanion(updatedAt: Value(now)));
    });
  }

  Future<PageSidecarData> loadPageSidecar({
    required String notebookId,
    required String pageId,
  }) => _storage.loadPageSidecar(notebookId: notebookId, pageId: pageId);

  Future<String> copyImageForNotebook({
    required String notebookId,
    required String sourceImagePath,
  }) => _storage.copyImageAsset(
    notebookId: notebookId,
    sourceFilePath: sourceImagePath,
  );

  Future<void> _reindexActivePages(String notebookId) async {
    final active =
        await (_db.select(_db.pages)
              ..where(
                (pg) =>
                    pg.notebookId.equals(notebookId) & pg.deletedAt.isNull(),
              )
              ..orderBy([(pg) => OrderingTerm.asc(pg.pageIndex)]))
            .get();
    for (var i = 0; i < active.length; i++) {
      if (active[i].pageIndex != i) {
        await (_db.update(_db.pages)..where((pg) => pg.id.equals(active[i].id)))
            .write(db.PagesCompanion(pageIndex: Value(i)));
      }
    }
  }
}
