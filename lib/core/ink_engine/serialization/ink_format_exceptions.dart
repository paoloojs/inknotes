// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Thrown when a serialized InkNotes payload (such as an `INK1` `.ink` file or
/// a sync manifest) declares a format/reader version newer than this app build
/// supports.
///
/// Intentionally does **not** extend [FormatException] so storage, hydration,
/// integrity checks, and sync engines can distinguish newer-app formats from
/// corrupt/truncated payloads without quarantining or overwriting valid user
/// files from `.bak` backups.
final class UnsupportedFormatVersionException implements Exception {
  const UnsupportedFormatVersionException({
    required this.foundVersion,
    required this.maxSupportedVersion,
    this.formatName = 'INK1',
  });

  /// The format or minimum reader version declared by the payload.
  final int foundVersion;

  /// The highest format or reader version supported by this InkNotes build.
  final int maxSupportedVersion;

  /// Short identifier of the format (e.g. `'INK1'`, `'NotebookManifest'`).
  final String formatName;

  @override
  String toString() =>
      'UnsupportedFormatVersionException: $formatName format version '
      '$foundVersion is newer than maximum supported version '
      '$maxSupportedVersion.';
}
