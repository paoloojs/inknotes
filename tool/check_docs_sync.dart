// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

const String _semver = r'[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?';

typedef _DocCheck = (
  String path,
  RegExp pattern,
  String expected,
  String label,
);

/// Verifies documentation versions, schema versions, and ARB key parity against
/// source-of-truth values in the codebase.
///
/// Usage: `dart run tool/check_docs_sync.dart`
void main() {
  final errors = <String>[];
  final cache = <String, String?>{};
  String? read(String path) =>
      cache.putIfAbsent(path, () => _read(path, errors));

  final pubspec = read('pubspec.yaml');
  if (pubspec != null) {
    final m = RegExp(
      '^version:\\s*($_semver)(?:\\+([0-9]+))?\\s*\$',
      multiLine: true,
    ).firstMatch(pubspec);
    if (m == null) {
      errors.add('pubspec.yaml: could not parse `version:` field.');
    } else {
      final semver = m.group(1)!;
      final build = m.group(2);
      final full = build == null ? semver : '$semver+$build';
      final minor = semver.split('.').take(2).join('.');
      for (final check in _versionChecks(semver, minor, full)) {
        final content = read(check.$1);
        if (content != null) _expect(check, content, errors);
      }
    }
  }

  final fileFormat = read('docs/FILE_FORMAT.md');
  if (fileFormat != null) {
    _checkSchema(
      srcPath: 'lib/core/ink_engine/serialization/ink_binary_codec.dart',
      srcContent: read(
        'lib/core/ink_engine/serialization/ink_binary_codec.dart',
      ),
      srcPattern: RegExp(
        r'static\s+const\s+int\s+currentVersion\s*=\s*(\d+)\s*;',
      ),
      docContent: fileFormat,
      docPattern: RegExp(r'`currentVersion\s*=\s*(\d+)`'),
      label: 'InkBinaryCodec.currentVersion',
      errors: errors,
    );
    _checkSchema(
      srcPath: 'lib/features/library/data/local_database.dart',
      srcContent: read('lib/features/library/data/local_database.dart'),
      srcPattern: RegExp(r'int\s+get\s+schemaVersion\s*=>\s*(\d+)\s*;'),
      docContent: fileFormat,
      docPattern: RegExp(
        r'^###\s+6\.1\s+Drift Schema\s+\(`schemaVersion\s*=\s*(\d+)`\)',
        multiLine: true,
      ),
      label: 'LocalDatabase.schemaVersion',
      errors: errors,
    );
  }

  _checkArbParity(
    'lib/l10n/app_en.arb',
    read('lib/l10n/app_en.arb'),
    'lib/l10n/app_it.arb',
    read('lib/l10n/app_it.arb'),
    errors,
  );

  if (errors.isNotEmpty) {
    stderr.writeln('check_docs_sync: FAILED (${errors.length} issue(s)):');
    for (final error in errors) {
      stderr.writeln('  - $error');
    }
    exitCode = 1;
    return;
  }

  stdout.writeln(
    'check_docs_sync: OK (versions, FILE_FORMAT schemas, and ARB keys in sync).',
  );
}

List<_DocCheck> _versionChecks(String semver, String minor, String full) => [
  (
    'README.md',
    RegExp('badge/Release-v($_semver)-'),
    semver,
    'Release badge version',
  ),
  (
    'README.md',
    RegExp('releases/tag/v($_semver)'),
    semver,
    'Release badge tag link',
  ),
  (
    'README.md',
    RegExp(
      'Implemented through \\*\\*Milestone M\\d+ \\(`v($_semver)`\\)\\*\\*',
    ),
    semver,
    'Features header version',
  ),
  (
    'README.md',
    RegExp(
      '\\[\\*\\*ROADMAP\\.md\\*\\*\\]\\(ROADMAP\\.md\\)[^\\n]*through `v($_semver)`',
    ),
    semver,
    'Project Documentation ROADMAP version',
  ),
  (
    'ROADMAP.md',
    RegExp('^## Next / Planned \\(Post-`v($_semver)`', multiLine: true),
    semver,
    'Next / Planned section version',
  ),
  (
    'SECURITY.md',
    RegExp(r'\|\s*`([0-9]+\.[0-9]+)\.x`\s*\|\s*Yes\s*\|'),
    minor,
    'Supported Versions minor series',
  ),
  (
    'SECURITY.md',
    RegExp(
      'Affected InkNotes version \\(e\\.g\\., `($_semver(?:\\+[0-9]+)?)`\\)',
    ),
    full,
    'Vulnerability report example version',
  ),
  (
    'PRIVACY.md',
    RegExp(
      '^\\*Last updated:[^\\n]*\\(InkNotes v($_semver)\\)\\*',
      multiLine: true,
    ),
    semver,
    'Last updated header version',
  ),
];

String? _read(String path, List<String> errors) {
  final file = File(path);
  if (!file.existsSync()) {
    errors.add('$path: file not found.');
    return null;
  }
  return file.readAsStringSync();
}

void _expect(_DocCheck check, String content, List<String> errors) {
  final (path, pattern, expected, label) = check;
  final match = pattern.firstMatch(content);
  if (match == null || match.groupCount < 1) {
    errors.add('$path: missing expected $label (expected `$expected`).');
    return;
  }
  final actual = match.group(1)!;
  if (actual != expected) {
    errors.add(
      '$path: $label mismatch — found `$actual`, expected `$expected`.',
    );
  }
}

void _checkSchema({
  required String srcPath,
  required String? srcContent,
  required RegExp srcPattern,
  required String docContent,
  required RegExp docPattern,
  required String label,
  required List<String> errors,
}) {
  if (srcContent == null) return;
  final match = srcPattern.firstMatch(srcContent);
  if (match == null) {
    errors.add('$srcPath: could not parse `$label`.');
    return;
  }
  _expect(
    ('docs/FILE_FORMAT.md', docPattern, match.group(1)!, label),
    docContent,
    errors,
  );
}

void _checkArbParity(
  String enPath,
  String? enRaw,
  String itPath,
  String? itRaw,
  List<String> errors,
) {
  if (enRaw == null || itRaw == null) return;
  final enKeys = _arbKeys(enPath, enRaw, errors);
  final itKeys = _arbKeys(itPath, itRaw, errors);
  if (enKeys == null || itKeys == null) return;

  final missingInIt = enKeys.difference(itKeys).toList()..sort();
  final extraInIt = itKeys.difference(enKeys).toList()..sort();
  if (missingInIt.isNotEmpty) {
    errors.add(
      '$itPath: missing ${missingInIt.length} key(s) from $enPath: '
      '${missingInIt.join(', ')}',
    );
  }
  if (extraInIt.isNotEmpty) {
    errors.add(
      '$itPath: ${extraInIt.length} extra key(s) not in $enPath: '
      '${extraInIt.join(', ')}',
    );
  }
}

Set<String>? _arbKeys(String path, String raw, List<String> errors) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      errors.add('$path: top-level JSON value must be an object.');
      return null;
    }
    return decoded.keys.where((k) => !k.startsWith('@')).toSet();
  } on FormatException catch (e) {
    errors.add('$path: invalid JSON (${e.message}).');
    return null;
  }
}
