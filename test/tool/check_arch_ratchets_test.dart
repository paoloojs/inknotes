// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/check_arch_ratchets.dart';

Directory _createTempRepo() {
  final dir = Directory.systemTemp.createTempSync('inknotes_arch_ratchet_');
  addTearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });
  return dir;
}

void _writeRepoFile(Directory root, String posixRelPath, String content) {
  final file = File(p.joinAll(<String>[root.path, ...posixRelPath.split('/')]));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

String _linesOfCode(int count, {String eol = '\n', bool trailingEol = true}) {
  if (count <= 0) return '';
  final lines = List<String>.generate(count, (i) => '// line ${i + 1}');
  return lines.join(eol) + (trailingEol ? eol : '');
}

void main() {
  group('countLines cross-platform parity', () {
    test(
      'returns identical counts for LF and CRLF with/without trailing EOL',
      () {
        expect(countLines(''), 0);
        expect(countLines(_linesOfCode(1, eol: '\n', trailingEol: false)), 1);
        expect(countLines(_linesOfCode(1, eol: '\n', trailingEol: true)), 1);
        expect(countLines(_linesOfCode(1, eol: '\r\n', trailingEol: false)), 1);
        expect(countLines(_linesOfCode(1, eol: '\r\n', trailingEol: true)), 1);

        final lfWithTrailing = _linesOfCode(450, eol: '\n', trailingEol: true);
        final lfNoTrailing = _linesOfCode(450, eol: '\n', trailingEol: false);
        final crlfWithTrailing = _linesOfCode(
          450,
          eol: '\r\n',
          trailingEol: true,
        );
        final crlfNoTrailing = _linesOfCode(
          450,
          eol: '\r\n',
          trailingEol: false,
        );

        expect(countLines(lfWithTrailing), 450);
        expect(countLines(lfNoTrailing), 450);
        expect(countLines(crlfWithTrailing), 450);
        expect(countLines(crlfNoTrailing), 450);
      },
    );
  });

  group('LOC ratchet', () {
    test('passes on clean tree (<= 450 LOC, canvas_controller <= 400 LOC)', () {
      final root = _createTempRepo();
      _writeRepoFile(root, kCanvasControllerPath, _linesOfCode(400));
      _writeRepoFile(
        root,
        'lib/features/library/domain/clean_file.dart',
        _linesOfCode(450),
      );

      final report = checkArchRatchets(
        rootDir: root,
        baseline: const ArchRatchetBaseline.empty(),
      );

      expect(report.isClean, isTrue, reason: '${report.violations}');
      expect(report.checkedFiles, 2);
    });

    test('fails when a new file not in baseline reaches 451 LOC', () {
      final root = _createTempRepo();
      _writeRepoFile(
        root,
        'lib/features/editor/domain/oversized.dart',
        _linesOfCode(451),
      );

      final report = checkArchRatchets(
        rootDir: root,
        baseline: const ArchRatchetBaseline.empty(),
      );

      expect(report.isClean, isFalse);
      expect(report.violations, hasLength(1));
      expect(
        report.violations.single.category,
        RatchetViolationCategory.locCeiling,
      );
      expect(
        report.violations.single.filePath,
        'lib/features/editor/domain/oversized.dart',
      );
    });

    test(
      'fails when canvas_controller.dart reaches 401 LOC even if in baseline',
      () {
        final root = _createTempRepo();
        _writeRepoFile(root, kCanvasControllerPath, _linesOfCode(401));

        final report = checkArchRatchets(
          rootDir: root,
          baseline: const ArchRatchetBaseline(
            legacyLoc: <String, int>{kCanvasControllerPath: 500},
            legacyImports: <String, List<String>>{},
          ),
        );

        expect(report.isClean, isFalse);
        expect(
          report.violations.any(
            (v) =>
                v.category == RatchetViolationCategory.locCeiling &&
                v.filePath == kCanvasControllerPath,
          ),
          isTrue,
        );
        expect(
          report.violations.any(
            (v) => v.category == RatchetViolationCategory.locBaselineStale,
          ),
          isTrue,
        );
      },
    );

    test('legacy file in baseline passes at <= baseline (equal or reduced) and fails at baseline + 1', () {
      final root = _createTempRepo();
      const legacyPath = 'lib/features/editor/presentation/legacy_view.dart';
      const baseline = ArchRatchetBaseline(
        legacyLoc: <String, int>{legacyPath: 600},
        legacyImports: <String, List<String>>{},
      );

      // Equal to baseline -> PASS
      _writeRepoFile(root, legacyPath, _linesOfCode(600));
      var report = checkArchRatchets(rootDir: root, baseline: baseline);
      expect(report.isClean, isTrue);
      expect(report.activeLocBaselineCount, 1);

      // Reduced while still > 450 -> PASS and tightened baseline records 550
      _writeRepoFile(root, legacyPath, _linesOfCode(550));
      report = checkArchRatchets(rootDir: root, baseline: baseline);
      expect(report.isClean, isTrue);
      expect(report.tightenedBaseline.legacyLoc[legacyPath], 550);

      // Baseline + 1 -> FAIL
      _writeRepoFile(root, legacyPath, _linesOfCode(601));
      report = checkArchRatchets(rootDir: root, baseline: baseline);
      expect(report.isClean, isFalse);
      expect(report.violations, hasLength(1));
      expect(
        report.violations.single.category,
        RatchetViolationCategory.locCeiling,
      );
    });

    test('fails on stale LOC baseline entries (deleted or dropped <= 450)', () {
      final root = _createTempRepo();
      const droppedPath = 'lib/features/library/data/shrunk.dart';
      const deletedPath = 'lib/features/library/data/deleted.dart';
      _writeRepoFile(root, droppedPath, _linesOfCode(450));

      final report = checkArchRatchets(
        rootDir: root,
        baseline: const ArchRatchetBaseline(
          legacyLoc: <String, int>{droppedPath: 520, deletedPath: 610},
          legacyImports: <String, List<String>>{},
        ),
      );

      expect(report.isClean, isFalse);
      expect(report.violations, hasLength(2));
      expect(
        report.violations.every(
          (v) => v.category == RatchetViolationCategory.locBaselineStale,
        ),
        isTrue,
      );
      expect(report.tightenedBaseline.legacyLoc, isEmpty);
    });

    test(
      'excludes generated files (l10n, .g.dart, .freezed.dart) from 450 LOC',
      () {
        final root = _createTempRepo();
        _writeRepoFile(
          root,
          'lib/l10n/app_localizations_en.dart',
          _linesOfCode(900),
        );
        _writeRepoFile(
          root,
          'lib/features/library/data/local_database.g.dart',
          _linesOfCode(1200),
        );
        _writeRepoFile(
          root,
          'lib/features/sync/domain/model.freezed.dart',
          _linesOfCode(800),
        );

        final report = checkArchRatchets(
          rootDir: root,
          baseline: const ArchRatchetBaseline.empty(),
        );

        expect(report.isClean, isTrue);
        expect(report.checkedFiles, 0);
      },
    );
  });

  group('Import / export module boundaries', () {
    test('fails when features/library imports or exports features/editor (package, relative, export, conditional)', () {
      final root = _createTempRepo();
      _writeRepoFile(root, 'lib/features/library/data/bad_library.dart', '''
import 'package:ink_notes/features/editor/domain/page_model.dart';
import '../../editor/presentation/editor_screen.dart';
export 'package:ink_notes/features/editor/state/editor_providers.dart';
import 'safe.dart' if (dart.library.io) '../../editor/domain/other.dart';
''');

      final report = checkArchRatchets(
        rootDir: root,
        baseline: const ArchRatchetBaseline.empty(),
      );

      expect(report.isClean, isFalse);
      expect(report.violations, hasLength(4));
      expect(
        report.violations.every(
          (v) => v.category == RatchetViolationCategory.importBoundary,
        ),
        isTrue,
      );
      expect(report.violations.map((v) => v.line).toList(), <int>[1, 2, 3, 4]);
    });

    test('fails when features/sync imports or exports features/editor', () {
      final root = _createTempRepo();
      _writeRepoFile(root, 'lib/features/sync/data/bad_sync.dart', '''
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
export '../../editor/domain/page_model.dart';
''');

      final report = checkArchRatchets(
        rootDir: root,
        baseline: const ArchRatchetBaseline.empty(),
      );

      expect(report.isClean, isFalse);
      expect(report.violations, hasLength(2));
      expect(
        report.violations.every(
          (v) => v.category == RatchetViolationCategory.importBoundary,
        ),
        isTrue,
      );
    });

    test('fails when core/ink_engine imports Flutter UI, dart:ui, features, widgets, shared, app, or l10n (even if listed in baseline)', () {
      final root = _createTempRepo();
      const engineFile = 'lib/core/ink_engine/models/bad_engine.dart';
      _writeRepoFile(root, engineFile, '''
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import '../../../features/editor/domain/page_model.dart';
import '../../widgets/custom_color_picker_dialog.dart';
import '../../../shared/theme/app_theme.dart';
import '../../../app/app.dart';
import '../../../l10n/app_localizations.dart';
''');

      final report = checkArchRatchets(
        rootDir: root,
        baseline: const ArchRatchetBaseline(
          legacyLoc: <String, int>{},
          legacyImports: <String, List<String>>{
            engineFile: <String>['lib/features/editor/domain/page_model.dart'],
          },
        ),
      );

      expect(report.isClean, isFalse);
      final boundaryViolations = report.violations
          .where((v) => v.category == RatchetViolationCategory.importBoundary)
          .toList();
      expect(boundaryViolations, hasLength(9));
      expect(
        report.violations.any(
          (v) => v.category == RatchetViolationCategory.importBaselineStale,
        ),
        isTrue,
      );
    });

    test('enforces core -> features boundary and detects stale legacy import entries', () {
      final root = _createTempRepo();
      const coreFile = 'lib/core/platform/bad_bridge.dart';
      _writeRepoFile(root, coreFile, '''
import '../../features/library/data/library_repository.dart';
''');

      // Without baseline -> FAIL
      var report = checkArchRatchets(
        rootDir: root,
        baseline: const ArchRatchetBaseline.empty(),
      );
      expect(report.isClean, isFalse);
      expect(
        report.violations.single.category,
        RatchetViolationCategory.importBoundary,
      );

      // Frozen in legacyImports -> PASS
      const baseline = ArchRatchetBaseline(
        legacyLoc: <String, int>{},
        legacyImports: <String, List<String>>{
          coreFile: <String>[
            'lib/features/library/data/library_repository.dart',
          ],
        },
      );
      report = checkArchRatchets(rootDir: root, baseline: baseline);
      expect(report.isClean, isTrue);
      expect(report.activeImportBaselineEdgeCount, 1);

      // Once the legacy import is removed -> FAIL as stale baseline entry
      _writeRepoFile(root, coreFile, 'const int clean = 1;\n');
      report = checkArchRatchets(rootDir: root, baseline: baseline);
      expect(report.isClean, isFalse);
      expect(
        report.violations.single.category,
        RatchetViolationCategory.importBaselineStale,
      );
      expect(report.tightenedBaseline.legacyImports, isEmpty);
    });

    test('ignores import/export strings inside comments, nested block comments, and string literals', () {
      final root = _createTempRepo();
      _writeRepoFile(root, 'lib/features/library/domain/doc_examples.dart', r'''
// import 'package:ink_notes/features/editor/domain/page_model.dart';
/// export '../../editor/presentation/editor_screen.dart';
/*
 * import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
 * /* nested block comment:
 * export 'package:ink_notes/features/editor/state/editor_providers.dart';
 * */
 * import '../../editor/domain/page_model.dart';
 */
const String singleQuoted =
    "import 'package:ink_notes/features/editor/domain/page_model.dart';";
const String doubleQuoted =
    'export "../../editor/presentation/editor_screen.dart";';
const String rawTriple = r"""
import 'package:ink_notes/features/editor/domain/editor_tool_state.dart';
export '../../editor/domain/page_model.dart';
""";
const String import = 'not a directive';
void export() {}
''');

      final report = checkArchRatchets(
        rootDir: root,
        baseline: const ArchRatchetBaseline.empty(),
      );

      expect(report.isClean, isTrue, reason: '${report.violations}');
    });
  });

  group('Real repository smoke test', () {
    test('passes with zero violations on current InkNotes repository', () {
      final baselineFile = File(kDefaultBaselineRelativePath);
      expect(baselineFile.existsSync(), isTrue);

      final parseViolations = <RatchetViolation>[];
      final baseline = parseBaselineJson(
        baselineFile.readAsStringSync(),
        kDefaultBaselineRelativePath,
        parseViolations,
      );
      expect(parseViolations, isEmpty);

      final report = checkArchRatchets(
        rootDir: Directory.current,
        baseline: baseline,
      );

      expect(
        report.isClean,
        isTrue,
        reason: formatRatchetFailureReport(report.violations),
      );
      expect(report.checkedFiles, greaterThan(300));
      expect(
        baseline.toCanonicalJson(),
        report.tightenedBaseline.toCanonicalJson(),
      );
    });
  });
}
