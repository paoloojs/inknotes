// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors

/// Redacts sensitive user-identifying local filesystem prefixes from
/// diagnostic log strings before exporting.
abstract final class LogPathRedactor {
  /// Replacement token used when redacting user-identifying local paths.
  static const String redactedPathPlaceholder = '<redacted>';

  // Windows user home paths with escaped double backslashes (`C:\\Users\\name`).
  static final RegExp _windowsEscapedUserPathPattern = RegExp(
    r'(?<=^|[\s\x27"`(\[{=,;:]|file:///|\\\\\?\\)'
    r'[A-Za-z]:\\\\Users\\\\'
    r'(?:[^\s\\/\x27"<>|:,;)\]]+(?: [^\s\\/\x27"<>|:,;)\]]+){0,2}?(?=\\\\)|[^\s\\/\x27"<>|:,;)\]]+)',
    caseSensitive: false,
  );

  // Windows user home paths with backslashes (`C:\Users\name`).
  static final RegExp _windowsBackslashUserPathPattern = RegExp(
    r'(?<=^|[\s\x27"`(\[{=,;:]|file:///|\\\\\?\\)'
    r'[A-Za-z]:\\Users\\'
    r'(?:[^\s\\/\x27"<>|:,;)\]]+(?: [^\s\\/\x27"<>|:,;)\]]+){0,2}?(?=\\)|[^\s\\/\x27"<>|:,;)\]]+)',
    caseSensitive: false,
  );

  // Windows user home paths with forward slashes (`C:/Users/name` or `file:///C:/Users/name`).
  static final RegExp _windowsSlashUserPathPattern = RegExp(
    r'(?<=^|[\s\x27"`(\[{=,;:]|file:///)'
    r'[A-Za-z]:/Users/'
    r'(?:[^\s\\/\x27"<>|:,;)\]]+(?: [^\s\\/\x27"<>|:,;)\]]+){0,2}?(?=/)|[^\s\\/\x27"<>|:,;)\]]+)',
    caseSensitive: false,
  );

  // macOS user home paths (`/Users/name`).
  static final RegExp _macOsUserPathPattern = RegExp(
    r'(?<=^|[\s\x27"`(\[{=,;:]|file://)'
    r'/Users/'
    r'(?:[^\s\\/\x27"<>|:,;)\]]+(?: [^\s\\/\x27"<>|:,;)\]]+){0,2}?(?=/)|[^\s\\/\x27"<>|:,;)\]]+)',
  );

  // Linux user home paths (`/home/name`).
  static final RegExp _linuxUserPathPattern = RegExp(
    r'(?<=^|[\s\x27"`(\[{=,;:]|file://)'
    r'/home/'
    r'(?:[^\s\\/\x27"<>|:,;)\]]+(?: [^\s\\/\x27"<>|:,;)\]]+){0,2}?(?=/)|[^\s\\/\x27"<>|:,;)\]]+)',
  );

  // Android app data user profile paths (`/data/user/<n>`).
  static final RegExp _androidDataUserPathPattern = RegExp(
    r'(?<=^|[\s\x27"`(\[{=,;:]|file://)'
    r'/data/user/\d+(?=/|[\s\x27"`)\]},;:]|$)',
  );

  // Android external storage user profile paths (`/storage/emulated/<n>`).
  static final RegExp _androidStorageUserPathPattern = RegExp(
    r'(?<=^|[\s\x27"`(\[{=,;:]|file://)'
    r'/storage/emulated/\d+(?=/|[\s\x27"`)\]},;:]|$)',
  );

  static String redactSensitivePaths(String input) {
    if (input.isEmpty) return input;
    return input
        .replaceAll(_windowsEscapedUserPathPattern, redactedPathPlaceholder)
        .replaceAll(_windowsBackslashUserPathPattern, redactedPathPlaceholder)
        .replaceAll(_windowsSlashUserPathPattern, redactedPathPlaceholder)
        .replaceAll(_macOsUserPathPattern, redactedPathPlaceholder)
        .replaceAll(_linuxUserPathPattern, redactedPathPlaceholder)
        .replaceAll(_androidDataUserPathPattern, redactedPathPlaceholder)
        .replaceAll(_androidStorageUserPathPattern, redactedPathPlaceholder);
  }
}
