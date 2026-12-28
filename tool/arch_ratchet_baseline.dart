// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';

/// Default path to the frozen ratchet baseline file relative to repository root.
const String kDefaultBaselineRelativePath = 'tool/arch_ratchet_baseline.json';

/// Fixed non-negotiable LOC ceiling for `CanvasController` (`AGENTS.md` §7.1).
const String kCanvasControllerPath =
    'lib/features/editor/state/canvas_controller.dart';
const int kCanvasControllerMaxLines = 400;

/// Standard LOC ceiling for all other non-generated Dart files under `lib/`.
const int kDefaultMaxLines = 450;

/// Categories of architectural ratchet violations.
enum RatchetViolationCategory {
  locCeiling,
  locBaselineStale,
  importBoundary,
  importBaselineStale,
  baselineFormat,
}

/// Single architectural ratchet violation with location and actionable message.
final class RatchetViolation {
  const RatchetViolation({
    required this.category,
    required this.filePath,
    required this.message,
    this.line,
  });

  final RatchetViolationCategory category;
  final String filePath;
  final int? line;
  final String message;

  String format() {
    final loc = line == null ? filePath : '$filePath:$line';
    return '$loc: $message';
  }
}

/// Formats a grouped human-readable failure report for [violations].
String formatRatchetFailureReport(List<RatchetViolation> violations) {
  final buffer = StringBuffer()
    ..writeln(
      'check_arch_ratchets: FAILED (${violations.length} violation(s)):',
    );
  for (final category in RatchetViolationCategory.values) {
    final items = violations.where((v) => v.category == category).toList();
    if (items.isEmpty) continue;
    buffer.writeln('  [${_categoryTitle(category)}] (${items.length}):');
    for (final item in items) {
      buffer.writeln('    - ${item.format()}');
    }
  }
  return buffer.toString();
}

String _categoryTitle(RatchetViolationCategory category) => switch (category) {
  RatchetViolationCategory.locCeiling => 'LOC ceiling',
  RatchetViolationCategory.locBaselineStale => 'Stale LOC baseline',
  RatchetViolationCategory.importBoundary => 'Import boundary',
  RatchetViolationCategory.importBaselineStale => 'Stale import baseline',
  RatchetViolationCategory.baselineFormat => 'Baseline format',
};

/// Frozen legacy ratchet baseline parsed from `tool/arch_ratchet_baseline.json`.
final class ArchRatchetBaseline {
  const ArchRatchetBaseline({
    required this.legacyLoc,
    required this.legacyImports,
  });

  const ArchRatchetBaseline.empty()
    : legacyLoc = const <String, int>{},
      legacyImports = const <String, List<String>>{};

  /// Map of canonical POSIX `lib/...` path -> maximum frozen line count (> 450).
  final Map<String, int> legacyLoc;

  /// Map of canonical POSIX `lib/...` source path -> sorted list of frozen
  /// canonical POSIX `lib/...` forbidden import/export targets.
  final Map<String, List<String>> legacyImports;

  /// Encodes this baseline as canonical, alphabetically-sorted pretty JSON.
  String toCanonicalJson() {
    final sortedLocKeys = legacyLoc.keys.toList()..sort();
    final sortedLoc = <String, int>{
      for (final key in sortedLocKeys) key: legacyLoc[key]!,
    };

    final sortedImportKeys = legacyImports.keys.toList()..sort();
    final sortedImports = <String, List<String>>{};
    for (final key in sortedImportKeys) {
      final targets = legacyImports[key]!.toSet().toList()..sort();
      if (targets.isNotEmpty) {
        sortedImports[key] = targets;
      }
    }

    const encoder = JsonEncoder.withIndent('  ');
    return '${encoder.convert(<String, Object?>{'schemaVersion': 1, 'maxLinesDefault': kDefaultMaxLines, 'canvasControllerMaxLines': kCanvasControllerMaxLines, 'legacyLoc': sortedLoc, 'legacyImports': sortedImports})}\n';
  }
}

/// Summary and violation report produced by `checkArchRatchets`.
final class ArchRatchetReport {
  const ArchRatchetReport({
    required this.checkedFiles,
    required this.activeLocBaselineCount,
    required this.activeImportBaselineEdgeCount,
    required this.violations,
    required this.tightenedBaseline,
  });

  final int checkedFiles;
  final int activeLocBaselineCount;
  final int activeImportBaselineEdgeCount;
  final List<RatchetViolation> violations;
  final ArchRatchetBaseline tightenedBaseline;

  bool get isClean => violations.isEmpty;
}

/// Counts lines identically on Windows (`\r\n`), Unix (`\n`), and classic Mac
/// (`\r`), without counting an extra phantom line for a trailing line break.
int countLines(String content) => LineSplitter.split(content).length;

/// Normalizes a relative file path to POSIX `/` separators without leading `./`.
String normalizePosixPath(String path) =>
    path.replaceAll('\\', '/').replaceFirst(RegExp(r'^\./'), '');

/// Returns `true` when [normalizedLibPath] is a generated Dart file excluded
/// from the `450 LOC` ceiling (`AGENTS.md` §7.1).
bool isGeneratedLibDartFile(String normalizedLibPath) {
  if (normalizedLibPath.endsWith('.g.dart')) return true;
  if (normalizedLibPath.endsWith('.freezed.dart')) return true;
  if (normalizedLibPath.startsWith('lib/l10n/app_localizations') &&
      normalizedLibPath.endsWith('.dart')) {
    return true;
  }
  return false;
}

/// Parses [ArchRatchetBaseline] from JSON content, recording any schema issues
/// into [violations].
ArchRatchetBaseline parseBaselineJson(
  String rawJson,
  String baselinePathLabel,
  List<RatchetViolation> violations,
) {
  final Object? decoded;
  try {
    decoded = jsonDecode(rawJson);
  } on FormatException catch (e) {
    violations.add(
      RatchetViolation(
        category: RatchetViolationCategory.baselineFormat,
        filePath: baselinePathLabel,
        message: 'invalid JSON (${e.message}).',
      ),
    );
    return const ArchRatchetBaseline.empty();
  }

  if (decoded is! Map<String, Object?>) {
    violations.add(
      RatchetViolation(
        category: RatchetViolationCategory.baselineFormat,
        filePath: baselinePathLabel,
        message: 'top-level JSON value must be an object.',
      ),
    );
    return const ArchRatchetBaseline.empty();
  }

  final legacyLoc = _parseLegacyLoc(
    decoded['legacyLoc'],
    baselinePathLabel,
    violations,
  );
  final legacyImports = _parseLegacyImports(
    decoded['legacyImports'],
    baselinePathLabel,
    violations,
  );
  return ArchRatchetBaseline(
    legacyLoc: legacyLoc,
    legacyImports: legacyImports,
  );
}

Map<String, int> _parseLegacyLoc(
  Object? rawLoc,
  String baselinePathLabel,
  List<RatchetViolation> violations,
) {
  final legacyLoc = <String, int>{};
  if (rawLoc == null) return legacyLoc;
  if (rawLoc is! Map<String, Object?>) {
    violations.add(
      RatchetViolation(
        category: RatchetViolationCategory.baselineFormat,
        filePath: baselinePathLabel,
        message: '`legacyLoc` must be a JSON object mapping path -> int.',
      ),
    );
    return legacyLoc;
  }
  for (final entry in rawLoc.entries) {
    final key = normalizePosixPath(entry.key);
    final val = entry.value;
    if (val is! int || val <= 0) {
      violations.add(
        RatchetViolation(
          category: RatchetViolationCategory.baselineFormat,
          filePath: baselinePathLabel,
          message: '`legacyLoc["$key"]` must be a positive integer.',
        ),
      );
      continue;
    }
    legacyLoc[key] = val;
  }
  return legacyLoc;
}

Map<String, List<String>> _parseLegacyImports(
  Object? rawImports,
  String baselinePathLabel,
  List<RatchetViolation> violations,
) {
  final legacyImports = <String, List<String>>{};
  if (rawImports == null) return legacyImports;
  if (rawImports is! Map<String, Object?>) {
    violations.add(
      RatchetViolation(
        category: RatchetViolationCategory.baselineFormat,
        filePath: baselinePathLabel,
        message: '`legacyImports` must be a JSON object mapping source -> [targets].',
      ),
    );
    return legacyImports;
  }
  for (final entry in rawImports.entries) {
    final source = normalizePosixPath(entry.key);
    final rawList = entry.value;
    if (rawList is! List<Object?>) {
      violations.add(
        RatchetViolation(
          category: RatchetViolationCategory.baselineFormat,
          filePath: baselinePathLabel,
          message:
              '`legacyImports["$source"]` must be a JSON array of strings.',
        ),
      );
      continue;
    }
    final targets = <String>[];
    for (final item in rawList) {
      if (item is! String || item.trim().isEmpty) {
        violations.add(
          RatchetViolation(
            category: RatchetViolationCategory.baselineFormat,
            filePath: baselinePathLabel,
            message: '`legacyImports["$source"]` contains a non-string target.',
          ),
        );
        continue;
      }
      targets.add(normalizePosixPath(item));
    }
    legacyImports[source] = targets;
  }
  return legacyImports;
}
