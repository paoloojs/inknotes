// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Scoped test configuration for `test/golden/`.
///
/// Deterministically loads InkNotes' bundled math font (`InkNotesMath` from
/// `assets/fonts/STIXTwoMath-Regular.ttf`) and, when available on the host
/// Flutter SDK, loads `Roboto` and `MaterialIcons` so golden snapshots render
/// real typography and icons offline with zero network traffic and zero side
/// effects on the rest of the test suite outside `test/golden/`.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await _loadGoldenFonts();
  await testMain();
}

Future<void> _loadGoldenFonts() async {
  // 1. Always load the bundled STEM math font declared in pubspec.yaml.
  await _loadFontFamilyFromFiles('InkNotesMath', <File>[
    _resolveRepoAsset('assets/fonts/STIXTwoMath-Regular.ttf'),
  ]);

  // 2. Load Flutter SDK's bundled Roboto & MaterialIcons if accessible on disk
  //    (falls back gracefully when absent so tests remain 100% deterministic
  //    and offline).
  final materialFontsDir = _findFlutterMaterialFontsDir();
  if (materialFontsDir == null) return;

  await _loadFontFamilyFromFiles('Roboto', <File>[
    File(p.join(materialFontsDir.path, 'roboto-regular.ttf')),
    File(p.join(materialFontsDir.path, 'roboto-medium.ttf')),
    File(p.join(materialFontsDir.path, 'roboto-bold.ttf')),
    File(p.join(materialFontsDir.path, 'roboto-light.ttf')),
    File(p.join(materialFontsDir.path, 'roboto-italic.ttf')),
    File(p.join(materialFontsDir.path, 'roboto-bolditalic.ttf')),
    File(p.join(materialFontsDir.path, 'roboto-mediumitalic.ttf')),
  ]);

  await _loadFontFamilyFromFiles('MaterialIcons', <File>[
    File(p.join(materialFontsDir.path, 'materialicons-regular.otf')),
  ]);
}

File _resolveRepoAsset(String relativePosixPath) {
  final parts = relativePosixPath.split('/');
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    final candidate = File(p.joinAll(<String>[dir.path, ...parts]));
    if (candidate.existsSync()) return candidate;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return File(p.joinAll(<String>[Directory.current.path, ...parts]));
}

Directory? _findFlutterMaterialFontsDir() {
  final candidates = <Directory>[];

  final envRoot = Platform.environment['FLUTTER_ROOT'];
  if (envRoot != null && envRoot.trim().isNotEmpty) {
    candidates.add(
      Directory(p.join(envRoot, 'bin', 'cache', 'artifacts', 'material_fonts')),
    );
  }

  // Walk upward from Platform.resolvedExecutable (e.g. flutter_tester or dart
  // inside <flutterRoot>/bin/cache/...).
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8; i++) {
    candidates.add(
      Directory(
        p.join(dir.path, 'bin', 'cache', 'artifacts', 'material_fonts'),
      ),
    );
    candidates.add(Directory(p.join(dir.path, 'artifacts', 'material_fonts')));
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }

  for (final candidate in candidates) {
    if (candidate.existsSync()) return candidate;
  }
  return null;
}

Future<void> _loadFontFamilyFromFiles(String family, List<File> files) async {
  final existing = <File>[
    for (final file in files)
      if (file.existsSync()) file,
  ];
  if (existing.isEmpty) return;

  final loader = FontLoader(family);
  for (final file in existing) {
    final bytes = await file.readAsBytes();
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}
