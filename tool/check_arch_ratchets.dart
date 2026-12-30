// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:path/path.dart' as p;

import 'arch_ratchet_baseline.dart';
import 'arch_ratchet_directive_scanner.dart';

export 'arch_ratchet_baseline.dart';
export 'arch_ratchet_directive_scanner.dart';

/// Runs all architectural ratchet checks (LOC ceilings + import/export module
/// boundaries) against [rootDir] using [baseline].
ArchRatchetReport checkArchRatchets({
  required Directory rootDir,
  required ArchRatchetBaseline baseline,
  String baselinePathLabel = kDefaultBaselineRelativePath,
}) {
  final violations = <RatchetViolation>[];
  final libDir = Directory(p.join(rootDir.path, 'lib'));
  final dartFiles = _listLibDartFiles(rootDir, libDir);

  final observedNonGenPaths = <String>{};
  final tightenedLoc = <String, int>{};
  final observedLegacyImportEdges = <String, Set<String>>{};

  for (final (relPath, file) in dartFiles) {
    final content = file.readAsStringSync();
    final isGenerated = isGeneratedLibDartFile(relPath);

    if (!isGenerated) {
      observedNonGenPaths.add(relPath);
      _checkFileLoc(
        relPath: relPath,
        lines: countLines(content),
        baseline: baseline,
        violations: violations,
        tightenedLoc: tightenedLoc,
      );
    }

    _checkFileImports(
      relPath: relPath,
      content: content,
      baseline: baseline,
      violations: violations,
      observedLegacyImportEdges: observedLegacyImportEdges,
    );
  }

  _checkStaleLocBaseline(
    baseline: baseline,
    observedNonGenPaths: observedNonGenPaths,
    baselinePathLabel: baselinePathLabel,
    violations: violations,
  );
  _checkStaleImportBaseline(
    baseline: baseline,
    observedLegacyImportEdges: observedLegacyImportEdges,
    baselinePathLabel: baselinePathLabel,
    violations: violations,
  );

  final tightenedImports = <String, List<String>>{};
  for (final entry in observedLegacyImportEdges.entries) {
    if (entry.value.isNotEmpty) {
      tightenedImports[entry.key] = entry.value.toList()..sort();
    }
  }

  final activeImportEdges = tightenedImports.values.fold<int>(
    0,
    (sum, targets) => sum + targets.length,
  );

  return ArchRatchetReport(
    checkedFiles: observedNonGenPaths.length,
    activeLocBaselineCount: tightenedLoc.length,
    activeImportBaselineEdgeCount: activeImportEdges,
    violations: violations,
    tightenedBaseline: ArchRatchetBaseline(
      legacyLoc: tightenedLoc,
      legacyImports: tightenedImports,
    ),
  );
}

List<(String, File)> _listLibDartFiles(Directory rootDir, Directory libDir) {
  if (!libDir.existsSync()) return const <(String, File)>[];
  final results = <(String, File)>[];
  for (final entity in libDir.listSync(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final rel = normalizePosixPath(p.relative(entity.path, from: rootDir.path));
    if (rel.endsWith('.dart')) {
      results.add((rel, entity));
    }
  }
  results.sort((a, b) => a.$1.compareTo(b.$1));
  return results;
}

void _checkFileLoc({
  required String relPath,
  required int lines,
  required ArchRatchetBaseline baseline,
  required List<RatchetViolation> violations,
  required Map<String, int> tightenedLoc,
}) {
  if (relPath == kCanvasControllerPath) {
    if (lines > kCanvasControllerMaxLines) {
      violations.add(
        RatchetViolation(
          category: RatchetViolationCategory.locCeiling,
          filePath: relPath,
          message:
              'has $lines LOC (fixed limit <= $kCanvasControllerMaxLines LOC; '
              'CanvasController must stay a thin facade).',
        ),
      );
    }
    return;
  }

  final frozenMax = baseline.legacyLoc[relPath];
  if (frozenMax == null) {
    if (lines > kDefaultMaxLines) {
      violations.add(
        RatchetViolation(
          category: RatchetViolationCategory.locCeiling,
          filePath: relPath,
          message:
              'has $lines LOC (limit <= $kDefaultMaxLines LOC). '
              'Extract a focused sub-module.',
        ),
      );
    }
    return;
  }

  if (frozenMax <= kDefaultMaxLines) {
    violations.add(
      RatchetViolation(
        category: RatchetViolationCategory.locBaselineStale,
        filePath: relPath,
        message:
            'baseline ceiling ($frozenMax LOC) is <= $kDefaultMaxLines LOC; '
            'remove stale entry from baseline.',
      ),
    );
    return;
  }

  if (lines > frozenMax) {
    violations.add(
      RatchetViolation(
        category: RatchetViolationCategory.locCeiling,
        filePath: relPath,
        message:
            'grew to $lines LOC (frozen baseline: $frozenMax LOC). '
            'Extract a focused sub-module instead of growing a legacy file.',
      ),
    );
    tightenedLoc[relPath] = frozenMax;
    return;
  }

  if (lines <= kDefaultMaxLines) {
    violations.add(
      RatchetViolation(
        category: RatchetViolationCategory.locBaselineStale,
        filePath: relPath,
        message:
            'dropped to $lines LOC (<= $kDefaultMaxLines LOC). '
            'Remove obsolete baseline entry (or run --tighten-baseline).',
      ),
    );
    return;
  }

  tightenedLoc[relPath] = lines;
}

void _checkStaleLocBaseline({
  required ArchRatchetBaseline baseline,
  required Set<String> observedNonGenPaths,
  required String baselinePathLabel,
  required List<RatchetViolation> violations,
}) {
  final keys = baseline.legacyLoc.keys.toList()..sort();
  for (final key in keys) {
    if (key == kCanvasControllerPath) {
      violations.add(
        RatchetViolation(
          category: RatchetViolationCategory.locBaselineStale,
          filePath: baselinePathLabel,
          message:
              '`$kCanvasControllerPath` cannot be listed in `legacyLoc` '
              '(fixed ceiling <= $kCanvasControllerMaxLines LOC).',
        ),
      );
      continue;
    }
    if (!observedNonGenPaths.contains(key)) {
      violations.add(
        RatchetViolation(
          category: RatchetViolationCategory.locBaselineStale,
          filePath: baselinePathLabel,
          message:
              'stale `legacyLoc` entry `$key` (file deleted or generated). '
              'Remove it (or run --tighten-baseline).',
        ),
      );
    }
  }
}

void _checkFileImports({
  required String relPath,
  required String content,
  required ArchRatchetBaseline baseline,
  required List<RatchetViolation> violations,
  required Map<String, Set<String>> observedLegacyImportEdges,
}) {
  final isInkEngine = relPath.startsWith('lib/core/ink_engine/');
  final isCore = relPath.startsWith('lib/core/');
  final isLibrary = relPath.startsWith('lib/features/library/');
  final isSync = relPath.startsWith('lib/features/sync/');
  if (!isCore && !isLibrary && !isSync) return;

  final allowedLegacyTargets = baseline.legacyImports[relPath]?.toSet();
  final directives = scanDartDirectives(content);

  for (final directive in directives) {
    final uri = directive.uri.trim();
    final resolved = resolveInternalLibPath(relPath, uri);

    if (isInkEngine) {
      if (_isForbiddenInkEngineUri(uri, resolved)) {
        violations.add(
          RatchetViolation(
            category: RatchetViolationCategory.importBoundary,
            filePath: relPath,
            line: directive.line,
            message:
                'forbidden ${directive.keyword} `$uri` in pure-Dart '
                '`lib/core/ink_engine/` (zero Flutter UI / feature deps).',
          ),
        );
      }
      continue;
    }

    String? ruleLabel;
    if (isLibrary &&
        resolved != null &&
        resolved.startsWith('lib/features/editor/')) {
      ruleLabel = 'features/library -> features/editor';
    } else if (isSync &&
        resolved != null &&
        resolved.startsWith('lib/features/editor/')) {
      ruleLabel = 'features/sync -> features/editor';
    } else if (isCore &&
        resolved != null &&
        resolved.startsWith('lib/features/')) {
      ruleLabel = 'core -> features';
    }

    if (ruleLabel == null || resolved == null) continue;

    if (allowedLegacyTargets != null &&
        allowedLegacyTargets.contains(resolved)) {
      observedLegacyImportEdges
          .putIfAbsent(relPath, () => <String>{})
          .add(resolved);
      continue;
    }

    violations.add(
      RatchetViolation(
        category: RatchetViolationCategory.importBoundary,
        filePath: relPath,
        line: directive.line,
        message:
            'forbidden ${directive.keyword} `$uri` -> `$resolved` '
            '(violates $ruleLabel boundary; AGENTS.md §7.1).',
      ),
    );
  }
}

bool _isForbiddenInkEngineUri(String uri, String? resolved) {
  if (uri == 'dart:ui' || uri.startsWith('dart:ui/')) return true;
  if (uri.startsWith('package:flutter/') ||
      uri.startsWith('package:flutter_') ||
      uri.startsWith('package:material_ui/') ||
      uri.startsWith('package:cupertino_ui/')) {
    return true;
  }
  if (resolved == null) return false;
  return resolved.startsWith('lib/features/') ||
      resolved.startsWith('lib/core/widgets/') ||
      resolved.startsWith('lib/shared/') ||
      resolved.startsWith('lib/app/') ||
      resolved.startsWith('lib/l10n/');
}

void _checkStaleImportBaseline({
  required ArchRatchetBaseline baseline,
  required Map<String, Set<String>> observedLegacyImportEdges,
  required String baselinePathLabel,
  required List<RatchetViolation> violations,
}) {
  final sources = baseline.legacyImports.keys.toList()..sort();
  for (final source in sources) {
    if (source.startsWith('lib/core/ink_engine/')) {
      violations.add(
        RatchetViolation(
          category: RatchetViolationCategory.importBaselineStale,
          filePath: baselinePathLabel,
          message:
              '`$source` cannot be exempted in `legacyImports` '
              '(`lib/core/ink_engine/` must remain 100% pure-Dart).',
        ),
      );
      continue;
    }
    final observedTargets =
        observedLegacyImportEdges[source] ?? const <String>{};
    final sortedTargets = baseline.legacyImports[source]!.toSet().toList()
      ..sort();
    for (final target in sortedTargets) {
      if (!observedTargets.contains(target)) {
        violations.add(
          RatchetViolation(
            category: RatchetViolationCategory.importBaselineStale,
            filePath: baselinePathLabel,
            message:
                'stale `legacyImports` entry `$source` -> `$target` '
                '(no longer imported; remove it or run --tighten-baseline).',
          ),
        );
      }
    }
  }
}

/// CLI entrypoint: `dart run tool/check_arch_ratchets.dart [--tighten-baseline]`.
void main(List<String> args) {
  var rootPath = '.';
  var baselineRelPath = kDefaultBaselineRelativePath;
  var tighten = false;

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--tighten-baseline') {
      tighten = true;
    } else if (arg == '--root' && i + 1 < args.length) {
      rootPath = args[++i];
    } else if (arg == '--baseline' && i + 1 < args.length) {
      baselineRelPath = args[++i];
    } else {
      stderr.writeln(
        'Usage: dart run tool/check_arch_ratchets.dart '
        '[--root <dir>] [--baseline <file>] [--tighten-baseline]',
      );
      exitCode = 2;
      return;
    }
  }

  final rootDir = Directory(rootPath);
  final baselineFile = File(
    p.isAbsolute(baselineRelPath)
        ? baselineRelPath
        : p.join(rootDir.path, baselineRelPath),
  );
  final baselineLabel = normalizePosixPath(baselineRelPath);

  if (!baselineFile.existsSync()) {
    stderr.writeln(
      'check_arch_ratchets: FAILED (missing baseline file `$baselineLabel`).',
    );
    exitCode = 1;
    return;
  }

  final parseViolations = <RatchetViolation>[];
  final baseline = parseBaselineJson(
    baselineFile.readAsStringSync(),
    baselineLabel,
    parseViolations,
  );
  final report = checkArchRatchets(
    rootDir: rootDir,
    baseline: baseline,
    baselinePathLabel: baselineLabel,
  );
  final allViolations = <RatchetViolation>[
    ...parseViolations,
    ...report.violations,
  ];

  if (tighten) {
    final nonStale = allViolations
        .where(
          (v) =>
              v.category != RatchetViolationCategory.locBaselineStale &&
              v.category != RatchetViolationCategory.importBaselineStale,
        )
        .toList();
    if (nonStale.isEmpty) {
      baselineFile.writeAsStringSync(
        report.tightenedBaseline.toCanonicalJson(),
      );
      stdout.writeln(
        'check_arch_ratchets: OK (tightened `$baselineLabel`: '
        '${report.tightenedBaseline.legacyLoc.length} LOC entries, '
        '${report.activeImportBaselineEdgeCount} legacy import edges).',
      );
      return;
    }
    stderr.write(formatRatchetFailureReport(nonStale));
    exitCode = 1;
    return;
  }

  if (allViolations.isNotEmpty) {
    stderr.write(formatRatchetFailureReport(allViolations));
    exitCode = 1;
    return;
  }

  stdout.writeln(
    'check_arch_ratchets: OK (${report.checkedFiles} files verified, '
    '${report.activeLocBaselineCount} LOC baseline entries, '
    '${report.activeImportBaselineEdgeCount} legacy import edges, '
    '0 violations).',
  );
}
