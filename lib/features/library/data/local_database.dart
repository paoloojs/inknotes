// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';

part 'local_database.g.dart';

/// Nested folders table with soft-delete support (`deletedAt`).
class Folders extends Table {
  TextColumn get id => text()();
  TextColumn get parentId =>
      text().nullable().references(Folders, #id, onDelete: KeyAction.setNull)();
  TextColumn get name => text()();
  IntColumn get colorArgb =>
      integer().withDefault(const Constant(0xFF3B82F6))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Notebooks table storing metadata, `notebookType` (`notebook` / `whiteboard`),
/// default [PageStyle], optional local `source.pdf` relative path, and
/// soft-delete timestamp (`deletedAt`).
class Notebooks extends Table {
  TextColumn get id => text()();
  TextColumn get folderId =>
      text().nullable().references(Folders, #id, onDelete: KeyAction.setNull)();
  TextColumn get title => text()();
  TextColumn get notebookType =>
      text().withDefault(const Constant('notebook'))();
  IntColumn get coverColorArgb =>
      integer().withDefault(const Constant(0xFF1E293B))();
  TextColumn get defaultTemplate =>
      text().withDefault(const Constant('dotted'))();
  TextColumn get defaultBackground =>
      text().withDefault(const Constant('white'))();
  TextColumn get sourcePdfRelPath => text().nullable()();
  BoolColumn get isFavorite => boolean().withDefault(const Constant(false))();
  BoolColumn get isPinned => boolean().withDefault(const Constant(false))();
  BoolColumn get isImportedCopy =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Pages table linked to a notebook, storing logical dimensions, `PageStyle`
/// (`templateType` + `backgroundType`), optional 1-based `pdfPageNumber`,
/// relative `.ink` file path, and soft-delete timestamp (`deletedAt`).
class Pages extends Table {
  TextColumn get id => text()();
  TextColumn get notebookId =>
      text().references(Notebooks, #id, onDelete: KeyAction.cascade)();
  IntColumn get pageIndex => integer()();
  RealColumn get widthPt => real().withDefault(const Constant(595.0))();
  RealColumn get heightPt => real().withDefault(const Constant(842.0))();
  TextColumn get templateType => text().withDefault(const Constant('dotted'))();
  TextColumn get backgroundType =>
      text().withDefault(const Constant('white'))();
  IntColumn get pdfPageNumber => integer().nullable()();
  TextColumn get inkFileRelPath => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(tables: [Folders, Notebooks, Pages])
final class LocalDatabase extends _$LocalDatabase {
  LocalDatabase({required AppDirectories directories})
    : super(
        driftDatabase(
          name: 'library',
          native: DriftNativeOptions(
            databasePath: () async => (await directories.databaseFile()).path,
          ),
        ),
      );

  /// Constructor for unit/widget tests using an in-memory or custom executor.
  LocalDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 5;

  Future<void> _ensureIndexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_pages_notebook_order '
      'ON pages (notebook_id, page_index);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_notebooks_folder '
      'ON notebooks (folder_id, updated_at);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_folders_parent '
      'ON folders (parent_id);',
    );
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _ensureIndexes();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(notebooks, notebooks.notebookType);
      }
      if (from < 3) {
        await m.addColumn(notebooks, notebooks.isPinned);
      }
      if (from < 4) {
        // Sanitize any pre-existing dangling references from v1-v3 schemas
        // (which lacked foreign key constraints) before rebuilding tables.
        await customStatement(
          'UPDATE folders SET parent_id = NULL '
          'WHERE parent_id IS NOT NULL '
          'AND parent_id NOT IN (SELECT id FROM folders);',
        );
        await customStatement(
          'UPDATE notebooks SET folder_id = NULL '
          'WHERE folder_id IS NOT NULL '
          'AND folder_id NOT IN (SELECT id FROM folders);',
        );
        // Remove orphan page rows whose parent notebook no longer exists in
        // SQLite. Any on-disk files remain untouched for non-destructive
        // inspection/quarantine via LibraryIntegrityService.
        await customStatement(
          'DELETE FROM pages '
          'WHERE notebook_id NOT IN (SELECT id FROM notebooks);',
        );

        // Rebuild tables in topological parent-first order so SQLite
        // persists the real REFERENCES / ON DELETE constraints.
        await m.alterTable(TableMigration(folders));
        await m.alterTable(
          TableMigration(notebooks, newColumns: [notebooks.isImportedCopy]),
        );
        await m.alterTable(TableMigration(pages));
      } else if (from < 5) {
        await m.addColumn(notebooks, notebooks.isImportedCopy);
      }
      await _ensureIndexes();
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON;');
      if (details.hadUpgrade) {
        final violations = await customSelect('PRAGMA foreign_key_check;')
            .get();
        if (violations.isNotEmpty) {
          LocalLogService.instance.log(
            'Foreign key check reported ${violations.length} violation(s) '
            'after database upgrade from v${details.versionBefore} '
            'to v${details.versionNow}.',
            level: LogLevel.warn,
            source: 'LocalDatabase',
          );
        }
      }
    },
  );
}
