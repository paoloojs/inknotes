// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:path/path.dart' as p;

import '../logging/local_log_service.dart';

/// Supported file categories accepted through desktop file associations and
/// command-line / single-instance handoff.
enum IncomingDesktopFileKind { pdf, inkpack }

/// Validated local regular file staged for desktop import into InkNotes.
final class IncomingDesktopFile {
  const IncomingDesktopFile({required this.path, required this.kind});

  /// Normalized local filesystem path to an existing regular file.
  final String path;

  /// Detected supported file kind (`.pdf` or `.inkpack`).
  final IncomingDesktopFileKind kind;

  bool get isPdf => kind == IncomingDesktopFileKind.pdf;

  bool get isInkpack => kind == IncomingDesktopFileKind.inkpack;

  /// Base file name extracted without relying on host-specific separators.
  String get displayName => p.posix.basename(path.replaceAll('\\', '/'));

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is IncomingDesktopFile &&
        other.path == path &&
        other.kind == kind;
  }

  @override
  int get hashCode => Object.hash(path, kind);

  @override
  String toString() =>
      'IncomingDesktopFile(kind: ${kind.name}, path: '
      '${LocalLogService.redactSensitivePaths(path)})';
}

/// Callback resolving a filesystem path's entity type (overridable for tests).
typedef FileEntityTypeResolver = FileSystemEntityType Function(String path);

/// Pure-Dart parser and validator for desktop CLI arguments and `file://` URIs.
///
/// Accepts **only** existing regular files ending in `.pdf` or `.inkpack`
/// (case-insensitive). CLI flags (`--...`, `-...`), directories, missing files,
/// malformed URIs, and unsupported extensions are safely ignored and logged
/// via [LocalLogService] with path redaction.
final class IncomingFilePathParser {
  IncomingFilePathParser({
    FileEntityTypeResolver? entityTypeResolver,
    LocalLogService? logger,
    bool? isWindowsOverride,
  }) : _entityTypeResolver = entityTypeResolver ?? _defaultEntityTypeResolver,
       _logger = logger ?? LocalLogService.instance,
       _isWindows = isWindowsOverride ?? Platform.isWindows;

  static const Set<String> supportedExtensions = <String>{'.pdf', '.inkpack'};

  static final RegExp _windowsDriveUriPathPattern = RegExp(r'^/[A-Za-z]:/');

  final FileEntityTypeResolver _entityTypeResolver;
  final LocalLogService _logger;
  final bool _isWindows;

  /// Parses and validates a single raw CLI argument or `file://` URI.
  ///
  /// Returns `null` when [rawArg] is a CLI flag, empty, malformed, unsupported,
  /// a directory, or does not exist as a regular file on disk.
  IncomingDesktopFile? parseSingle(String rawArg) {
    final cleaned = _stripQuotes(rawArg.trim());
    if (cleaned.isEmpty) return null;

    // Ignore CLI switches such as `--verbose` or `-v`.
    if (cleaned.startsWith('-')) {
      return null;
    }

    if (cleaned.contains('\x00')) {
      _logger.log(
        'Rejected incoming desktop argument containing NUL byte.',
        level: LogLevel.warn,
        source: 'IncomingFilePathParser',
      );
      return null;
    }

    final decodedPath = _decodeFileUriIfNeeded(cleaned);
    if (decodedPath == null || decodedPath.isEmpty) {
      return null;
    }

    if (decodedPath.contains('\x00')) {
      _logger.log(
        'Rejected decoded desktop path containing NUL byte.',
        level: LogLevel.warn,
        source: 'IncomingFilePathParser',
      );
      return null;
    }

    final kind = _detectKind(decodedPath);
    if (kind == null) {
      _logger.log(
        'Rejected unsupported incoming file extension: '
        '${LocalLogService.redactSensitivePaths(decodedPath)}',
        level: LogLevel.info,
        source: 'IncomingFilePathParser',
      );
      return null;
    }

    final normalizedPath = _normalizePath(decodedPath);
    final FileSystemEntityType entityType;
    try {
      entityType = _entityTypeResolver(normalizedPath);
    } on FileSystemException catch (e, st) {
      _logger.recordError(
        LocalLogService.redactSensitivePaths(e.toString()),
        st,
        context: 'IncomingFilePathParser.entityType',
      );
      return null;
    }

    if (entityType != FileSystemEntityType.file) {
      _logger.log(
        'Rejected incoming path (type=$entityType): '
        '${LocalLogService.redactSensitivePaths(normalizedPath)}',
        level: LogLevel.info,
        source: 'IncomingFilePathParser',
      );
      return null;
    }

    return IncomingDesktopFile(path: normalizedPath, kind: kind);
  }

  /// Parses [rawArgs] in order and deduplicates repeated paths within the batch.
  List<IncomingDesktopFile> parseAll(Iterable<String> rawArgs) {
    final results = <IncomingDesktopFile>[];
    final seenKeys = <String>{};
    for (final rawArg in rawArgs) {
      final parsed = parseSingle(rawArg);
      if (parsed == null) continue;
      final key = canonicalKey(parsed.path);
      if (seenKeys.add(key)) {
        results.add(parsed);
      }
    }
    return List<IncomingDesktopFile>.unmodifiable(results);
  }

  /// Computes a normalized deduplication key for [path].
  String canonicalKey(String path) {
    final normalized = _normalizePath(path);
    return _isWindows ? normalized.toLowerCase() : normalized;
  }

  String? _decodeFileUriIfNeeded(String candidate) {
    if (candidate.length < 7 ||
        candidate.substring(0, 7).toLowerCase() != 'file://') {
      return candidate;
    }

    var uri =
        Uri.tryParse(candidate) ??
        Uri.tryParse(candidate.replaceAll(' ', '%20'));
    if (uri == null || !uri.isScheme('file')) {
      _logger.log(
        'Rejected malformed file URI: '
        '${LocalLogService.redactSensitivePaths(candidate)}',
        level: LogLevel.warn,
        source: 'IncomingFilePathParser',
      );
      return null;
    }

    // RFC 8089: `file://localhost/...` refers to the local filesystem.
    if (uri.host.toLowerCase() == 'localhost') {
      uri = uri.replace(host: '');
    }

    final useWindowsStyle =
        _windowsDriveUriPathPattern.hasMatch(uri.path) ||
        (_isWindows && uri.host.isNotEmpty);

    try {
      return uri.toFilePath(windows: useWindowsStyle);
    } on UnsupportedError catch (e, st) {
      _logger.recordError(
        LocalLogService.redactSensitivePaths(e.toString()),
        st,
        context: 'IncomingFilePathParser.toFilePath',
      );
      return null;
    } on ArgumentError catch (e, st) {
      _logger.recordError(
        LocalLogService.redactSensitivePaths(e.toString()),
        st,
        context: 'IncomingFilePathParser.toFilePath',
      );
      return null;
    }
  }

  static IncomingDesktopFileKind? _detectKind(String path) {
    final ext = p.posix.extension(path.replaceAll('\\', '/')).toLowerCase();
    return switch (ext) {
      '.pdf' => IncomingDesktopFileKind.pdf,
      '.inkpack' => IncomingDesktopFileKind.inkpack,
      _ => null,
    };
  }

  String _normalizePath(String path) {
    final context = _isWindows ? p.windows : p.posix;
    return context.normalize(path);
  }

  static String _stripQuotes(String value) {
    var current = value;
    while (current.length >= 2) {
      final first = current.codeUnitAt(0);
      final last = current.codeUnitAt(current.length - 1);
      final isMatchingDoubleQuote = first == 0x22 && last == 0x22;
      final isMatchingSingleQuote = first == 0x27 && last == 0x27;
      if (!isMatchingDoubleQuote && !isMatchingSingleQuote) {
        break;
      }
      current = current.substring(1, current.length - 1).trim();
    }
    return current;
  }

  static FileSystemEntityType _defaultEntityTypeResolver(String path) =>
      FileSystemEntity.typeSync(path, followLinks: true);
}
