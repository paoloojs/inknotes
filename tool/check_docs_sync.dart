// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

const String _semver = r'[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?';

typedef _DocCheck = (
  String path,
  RegExp pattern,
  String expected,
  String label,
);

/// Verifies documentation versions, packaging versions, schema versions, and
/// ARB key/metadata/placeholder parity against source-of-truth values in the
/// codebase.
///
/// Usage: `dart run tool/check_docs_sync.dart`
void main() {
  final errors = checkDocsSync();
  if (errors.isNotEmpty) {
    stderr.writeln('check_docs_sync: FAILED (${errors.length} issue(s)):');
    for (final error in errors) {
      stderr.writeln('  - $error');
    }
    exitCode = 1;
    return;
  }

  stdout.writeln(
    'check_docs_sync: OK (versions, packaging, FILE_FORMAT schemas, and ARB parity in sync).',
  );
}

/// Runs all documentation, packaging, schema, and ARB sync checks under
/// [rootDir] (defaults to [Directory.current]) and returns any error messages.
List<String> checkDocsSync({Directory? rootDir}) {
  final root = rootDir ?? Directory.current;
  final errors = <String>[];
  final cache = <String, String?>{};
  String? read(String relPath) =>
      cache.putIfAbsent(relPath, () => _read(root, relPath, errors));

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
      for (final check in _versionChecks(semver, minor, full, build)) {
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

  final enRaw = read('lib/l10n/app_en.arb');
  final itRaw = read('lib/l10n/app_it.arb');
  if (enRaw != null && itRaw != null) {
    errors.addAll(
      checkArbParity(
        enPath: 'lib/l10n/app_en.arb',
        enRaw: enRaw,
        itPath: 'lib/l10n/app_it.arb',
        itRaw: itRaw,
      ),
    );
  }

  return errors;
}

List<_DocCheck> _versionChecks(
  String semver,
  String minor,
  String full,
  String? build,
) => [
  (
    'CHANGELOG.md',
    RegExp('^##\\s+\\[($_semver)\\]', multiLine: true),
    semver,
    'Latest CHANGELOG.md release section',
  ),
  (
    'packaging/windows/inknotes.iss',
    RegExp('^\\s*#define\\s+MyAppVersion\\s+"($_semver)"', multiLine: true),
    semver,
    'Inno Setup default MyAppVersion',
  ),
  (
    'packaging/fdroid/io.github.paoloojs.inknotes.yml',
    RegExp('^CurrentVersion:\\s*($_semver)\\s*\$', multiLine: true),
    semver,
    'F-Droid CurrentVersion',
  ),
  if (build != null)
    (
      'packaging/fdroid/io.github.paoloojs.inknotes.yml',
      RegExp(r'^CurrentVersionCode:\s*([0-9]+)\s*$', multiLine: true),
      build,
      'F-Droid CurrentVersionCode',
    ),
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

String? _read(Directory root, String relPath, List<String> errors) {
  final file = File(p.joinAll(<String>[root.path, ...relPath.split('/')]));
  if (!file.existsSync()) {
    errors.add('$relPath: file not found.');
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

/// Validates ARB key parity, `@key.description` coverage in [enRaw], and
/// ICU `{placeholder}` parity between [enRaw] and [itRaw].
List<String> checkArbParity({
  required String enPath,
  required String enRaw,
  required String itPath,
  required String itRaw,
}) {
  final errors = <String>[];
  final enMap = _decodeArbObject(enPath, enRaw, errors);
  final itMap = _decodeArbObject(itPath, itRaw, errors);
  if (enMap == null || itMap == null) return errors;

  final enKeys = enMap.keys.where((k) => !k.startsWith('@')).toSet();
  final itKeys = itMap.keys.where((k) => !k.startsWith('@')).toSet();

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

  final missingDescriptions = <String>[];
  final sortedEnKeys = enKeys.toList()..sort();
  for (final key in sortedEnKeys) {
    final meta = enMap['@$key'];
    final desc = meta is Map<String, Object?> ? meta['description'] : null;
    if (desc is! String || desc.trim().isEmpty) {
      missingDescriptions.add(key);
    }

    if (!itKeys.contains(key)) continue;
    final enVal = enMap[key];
    final itVal = itMap[key];
    if (enVal is! String || itVal is! String) continue;
    final enPlaceholders = extractArbPlaceholders(enVal);
    final itPlaceholders = extractArbPlaceholders(itVal);
    if (enPlaceholders.length != itPlaceholders.length ||
        !enPlaceholders.containsAll(itPlaceholders)) {
      final enList = enPlaceholders.toList()..sort();
      final itList = itPlaceholders.toList()..sort();
      errors.add(
        '$itPath: placeholder mismatch for `$key` — '
        '$enPath has {${enList.join(', ')}}, '
        '$itPath has {${itList.join(', ')}}.',
      );
    }
  }

  if (missingDescriptions.isNotEmpty) {
    final preview = missingDescriptions.take(20).join(', ');
    final suffix = missingDescriptions.length > 20
        ? ' (+${missingDescriptions.length - 20} more)'
        : '';
    errors.add(
      '$enPath: ${missingDescriptions.length} key(s) missing `@key.description`: '
      '$preview$suffix',
    );
  }

  return errors;
}

Map<String, Object?>? _decodeArbObject(
  String path,
  String raw,
  List<String> errors,
) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      errors.add('$path: top-level JSON value must be an object.');
      return null;
    }
    return decoded;
  } on FormatException catch (e) {
    errors.add('$path: invalid JSON (${e.message}).');
    return null;
  }
}

/// Extracts all ICU MessageFormat placeholder identifiers referenced by
/// [message], handling both simple `{name}` arguments and nested ICU
/// `plural` / `select` expressions without confusing branch texts for
/// placeholder names.
Set<String> extractArbPlaceholders(String message) {
  final placeholders = <String>{};
  _scanIcuMessage(message, 0, message.length, placeholders);
  return placeholders;
}

final RegExp _identifierRe = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

void _scanIcuMessage(String text, int start, int end, Set<String> out) {
  var i = start;
  var inQuote = false;
  while (i < end) {
    final ch = text.codeUnitAt(i);
    if (ch == 0x27 /* ' */ ) {
      if (i + 1 < end && text.codeUnitAt(i + 1) == 0x27) {
        i += 2;
        continue;
      }
      if (!inQuote &&
          i + 1 < end &&
          (text.codeUnitAt(i + 1) == 0x7B || text.codeUnitAt(i + 1) == 0x7D)) {
        inQuote = true;
        i++;
        continue;
      }
      if (inQuote) {
        inQuote = false;
        i++;
        continue;
      }
    }
    if (!inQuote && ch == 0x7B /* { */ ) {
      final closeIdx = _findMatchingBrace(text, i, end);
      if (closeIdx < 0) {
        i++;
        continue;
      }
      _parseIcuArgument(text, i + 1, closeIdx, out);
      i = closeIdx + 1;
      continue;
    }
    i++;
  }
}

int _findMatchingBrace(String text, int openIdx, int end) {
  var depth = 0;
  var inQuote = false;
  for (var i = openIdx; i < end; i++) {
    final ch = text.codeUnitAt(i);
    if (ch == 0x27 /* ' */ ) {
      if (i + 1 < end && text.codeUnitAt(i + 1) == 0x27) {
        i++;
        continue;
      }
      if (!inQuote &&
          i + 1 < end &&
          (text.codeUnitAt(i + 1) == 0x7B || text.codeUnitAt(i + 1) == 0x7D)) {
        inQuote = true;
        continue;
      }
      if (inQuote) {
        inQuote = false;
        continue;
      }
    }
    if (inQuote) continue;
    if (ch == 0x7B /* { */ ) {
      depth++;
    } else if (ch == 0x7D /* } */ ) {
      depth--;
      if (depth == 0) return i;
    }
  }
  return -1;
}

void _parseIcuArgument(String text, int start, int end, Set<String> out) {
  final firstComma = _findTopLevelComma(text, start, end);
  final rawName = text
      .substring(start, firstComma >= 0 ? firstComma : end)
      .trim();
  if (_identifierRe.hasMatch(rawName)) {
    out.add(rawName);
  }
  if (firstComma < 0) return;

  final secondComma = _findTopLevelComma(text, firstComma + 1, end);
  if (secondComma < 0) return;

  final argType = text.substring(firstComma + 1, secondComma).trim();
  if (argType != 'plural' &&
      argType != 'select' &&
      argType != 'selectordinal') {
    return;
  }

  // Walk each `<selector>{<branchMessage>}` inside plural/select body.
  var i = secondComma + 1;
  while (i < end) {
    if (text.codeUnitAt(i) == 0x7B /* { */ ) {
      final branchClose = _findMatchingBrace(text, i, end);
      if (branchClose < 0) break;
      _scanIcuMessage(text, i + 1, branchClose, out);
      i = branchClose + 1;
    } else {
      i++;
    }
  }
}

int _findTopLevelComma(String text, int start, int end) {
  var depth = 0;
  for (var i = start; i < end; i++) {
    final ch = text.codeUnitAt(i);
    if (ch == 0x7B) {
      depth++;
    } else if (ch == 0x7D) {
      depth--;
    } else if (ch == 0x2C /* , */ && depth == 0) {
      return i;
    }
  }
  return -1;
}
