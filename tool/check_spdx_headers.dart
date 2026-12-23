// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

const String _dartSpdxHeader = '// SPDX-License-Identifier: MPL-2.0';
const String _scriptSpdxHeader = '# SPDX-License-Identifier: MPL-2.0';
const int _maxHeaderScanLines = 3;

const List<String> _dartRoots = <String>[
  'lib',
  'test',
  'integration_test',
  'tool',
];

const List<String> _kotlinRoots = <String>[
  'android/app/src/main/kotlin/io/github/paoloojs/inknotes',
  'android/app/src/test/kotlin/io/github/paoloojs/inknotes',
];

const List<String> _scriptRoots = <String>['packaging', 'tool'];

/// Verifies that all manually authored Dart, Kotlin, and shell/PowerShell
/// source files include the required `SPDX-License-Identifier: MPL-2.0` header
/// within the first three lines.
///
/// Usage: `dart run tool/check_spdx_headers.dart`
void main() {
  final missing = <String>[];
  var checkedDart = 0;
  var checkedKotlin = 0;
  var checkedScripts = 0;

  for (final root in _dartRoots) {
    for (final file in _listFiles(root, _isManualDartFile)) {
      checkedDart++;
      if (!_hasSpdxHeader(file, _dartSpdxHeader)) {
        missing.add(_normalizePath(file.path));
      }
    }
  }

  for (final root in _kotlinRoots) {
    for (final file in _listFiles(root, (path) => path.endsWith('.kt'))) {
      checkedKotlin++;
      if (!_hasSpdxHeader(file, _dartSpdxHeader)) {
        missing.add(_normalizePath(file.path));
      }
    }
  }

  for (final root in _scriptRoots) {
    for (final file in _listFiles(
      root,
      (path) => path.endsWith('.sh') || path.endsWith('.ps1'),
    )) {
      checkedScripts++;
      if (!_hasSpdxHeader(file, _scriptSpdxHeader)) {
        missing.add(_normalizePath(file.path));
      }
    }
  }

  if (missing.isNotEmpty) {
    missing.sort();
    stderr.writeln(
      'check_spdx_headers: FAILED (${missing.length} file(s) missing SPDX header):',
    );
    for (final path in missing) {
      stderr.writeln('  - $path');
    }
    stderr.writeln(
      'Expected `$_dartSpdxHeader` (or `$_scriptSpdxHeader` for scripts) '
      'within the first $_maxHeaderScanLines lines.',
    );
    exitCode = 1;
    return;
  }

  final total = checkedDart + checkedKotlin + checkedScripts;
  stdout.writeln(
    'check_spdx_headers: OK ($total files verified: '
    '$checkedDart Dart, $checkedKotlin Kotlin, $checkedScripts scripts).',
  );
}

List<File> _listFiles(String rootPath, bool Function(String path) predicate) {
  final dir = Directory(rootPath);
  if (!dir.existsSync()) {
    return const <File>[];
  }
  final results = <File>[];
  for (final entity in dir.listSync(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final normalized = _normalizePath(entity.path);
    if (predicate(normalized)) {
      results.add(entity);
    }
  }
  results.sort(
    (a, b) => _normalizePath(a.path).compareTo(_normalizePath(b.path)),
  );
  return results;
}

bool _isManualDartFile(String normalizedPath) {
  if (!normalizedPath.endsWith('.dart')) return false;
  if (normalizedPath.endsWith('.g.dart')) return false;
  if (normalizedPath.endsWith('.freezed.dart')) return false;
  if (normalizedPath.startsWith('lib/l10n/app_localizations')) return false;
  if (normalizedPath.contains('/generated_plugin_registrant.')) return false;
  return true;
}

bool _hasSpdxHeader(File file, String expectedLine) {
  final lines = file.readAsLinesSync();
  final limit = lines.length < _maxHeaderScanLines
      ? lines.length
      : _maxHeaderScanLines;
  for (var i = 0; i < limit; i++) {
    if (lines[i].trim() == expectedLine) {
      return true;
    }
  }
  return false;
}

String _normalizePath(String path) =>
    path.replaceAll('\\', '/').replaceFirst(RegExp(r'^\./'), '');
