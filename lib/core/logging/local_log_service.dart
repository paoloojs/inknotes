// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Severity level for entries written by [LocalLogService].
enum LogLevel {
  debug('DEBUG'),
  info('INFO'),
  warn('WARN'),
  error('ERROR'),
  fatal('FATAL');

  const LogLevel(this.label);

  final String label;
}

/// Offline-first, zero-telemetry local diagnostic logger with bounded rotation.
///
/// Logs are persisted under `<rootDir>/logs/`:
/// - `inknotes.log` (current active log file)
/// - `inknotes.log.1` (previous rotated log file)
///
/// At most [maxLogFiles] (2) files are kept, each bounded to [maxFileBytes]
/// (default 1 MiB = 1,048,576 bytes). All write operations are synchronous and
/// non-throwing so fatal error handlers can flush safely without ever crashing
/// the application.
class LocalLogService {
  LocalLogService({
    Directory? rootDirectory,
    this.maxFileBytes = defaultMaxFileBytes,
    DateTime Function()? clock,
  }) : assert(maxFileBytes > 0, 'maxFileBytes must be positive'),
       _clock = clock ?? DateTime.now {
    if (rootDirectory != null) {
      initializeSync(rootDirectory);
    }
  }

  /// Default per-file size limit: 1 MiB (1,048,576 bytes).
  static const int defaultMaxFileBytes = 1024 * 1024;

  /// Maximum number of log files retained on disk (`inknotes.log` + `.1`).
  static const int maxLogFiles = 2;

  /// Subdirectory under the app root directory where log files are stored.
  static const String logsSubdirectoryName = 'logs';

  /// Active log file name.
  static const String activeLogFileName = 'inknotes.log';

  /// Rotated backup log file name.
  static const String rotatedLogFileName = 'inknotes.log.1';

  /// Replacement token used when redacting user-identifying local paths.
  static const String redactedPathPlaceholder = '<redacted>';

  static const int _maxPendingPreInitEntries = 50;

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

  /// Redacts sensitive user-identifying local filesystem prefixes (Windows
  /// `<Drive>:\Users\<name>`, macOS `/Users/<name>`, Linux `/home/<name>`,
  /// Android `/data/user/<n>` and `/storage/emulated/<n>`) from [input]
  /// before exporting diagnostic logs.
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

  /// Shared application-wide default instance.
  static final LocalLogService instance = LocalLogService();

  /// Maximum size in bytes allowed for each individual log file.
  final int maxFileBytes;

  final DateTime Function() _clock;
  Directory? _logsDir;
  final List<String> _pendingEntries = <String>[];

  /// Whether this logger has been initialized with a storage directory.
  bool get isInitialized => _logsDir != null;

  /// Directory containing the rotated log files, or `null` before init.
  Directory? get logsDirectory => _logsDir;

  /// Current active log file (`inknotes.log`), or `null` before init.
  File? get activeLogFile =>
      _logsDir == null ? null : File(p.join(_logsDir!.path, activeLogFileName));

  /// Previous rotated log file (`inknotes.log.1`), or `null` before init.
  File? get rotatedLogFile => _logsDir == null
      ? null
      : File(p.join(_logsDir!.path, rotatedLogFileName));

  /// Initializes the log directory under `<rootDirectory>/logs` asynchronously
  /// and flushes any buffered pre-initialization log entries.
  Future<void> initialize(Directory rootDirectory) async {
    initializeSync(rootDirectory);
  }

  /// Initializes the log directory under `<rootDirectory>/logs` synchronously
  /// and flushes any buffered pre-initialization log entries.
  ///
  /// Never throws.
  void initializeSync(Directory rootDirectory) {
    try {
      final dir = Directory(p.join(rootDirectory.path, logsSubdirectoryName));
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      _logsDir = dir;
      if (_pendingEntries.isNotEmpty) {
        final buffered = List<String>.from(_pendingEntries);
        _pendingEntries.clear();
        for (final entry in buffered) {
          _writeEntrySync(entry);
        }
      }
    } catch (_) {
      // Logging initialization must never crash the application.
    }
  }

  /// Records a general diagnostic log message with timestamp and level tag.
  ///
  /// Never throws.
  void log(String message, {LogLevel level = LogLevel.info, String? source}) {
    try {
      final entry = _formatEntry(
        level: level,
        message: message,
        source: source,
      );
      _writeEntrySync(entry);
    } catch (_) {
      // Logging must never crash the application.
    }
  }

  /// Records an error and optional [StackTrace] with ISO-8601 timestamp.
  ///
  /// Uses [LogLevel.fatal] when [fatal] is `true`, otherwise [LogLevel.error].
  /// Never throws.
  void recordError(
    Object error,
    StackTrace? stack, {
    String? context,
    bool fatal = false,
  }) {
    try {
      final entry = _formatEntry(
        level: fatal ? LogLevel.fatal : LogLevel.error,
        message: error.toString(),
        source: context,
        stack: stack,
      );
      _writeEntrySync(entry);
    } catch (_) {
      // Error logging must never crash the application.
    }
  }

  /// Returns existing log files in chronological order (`[inknotes.log.1, inknotes.log]`).
  List<File> existingLogFiles() {
    final files = <File>[];
    try {
      final rotated = rotatedLogFile;
      if (rotated != null && rotated.existsSync()) {
        files.add(rotated);
      }
      final active = activeLogFile;
      if (active != null && active.existsSync()) {
        files.add(active);
      }
    } catch (_) {
      // Ignore I/O failures.
    }
    return files;
  }

  /// Whether any non-empty diagnostic log file currently exists on disk.
  Future<bool> hasLogs() async {
    return hasLogsSync();
  }

  /// Synchronous variant of [hasLogs].
  bool hasLogsSync() {
    try {
      for (final file in existingLogFiles()) {
        if (file.lengthSync() > 0) {
          return true;
        }
      }
    } catch (_) {
      // Ignore I/O failures.
    }
    return false;
  }

  /// Reads all stored diagnostic logs in chronological order (rotated `.1`
  /// first, followed by active `.log`).
  ///
  /// When [redactPaths] is `true` (default), sensitive local user paths are
  /// redacted via [redactSensitivePaths] so exported diagnostics never leak OS
  /// usernames or home directories.
  ///
  /// Returns an empty string if no logs exist or if the service is not
  /// initialized.
  Future<String> readLogs({bool redactPaths = true}) async {
    return readLogsSync(redactPaths: redactPaths);
  }

  /// Synchronous variant of [readLogs].
  String readLogsSync({bool redactPaths = true}) {
    try {
      final files = existingLogFiles();
      if (files.isEmpty) return '';
      final buffer = StringBuffer();
      for (final file in files) {
        final bytes = file.readAsBytesSync();
        if (bytes.isEmpty) continue;
        buffer.write(utf8.decode(bytes, allowMalformed: true));
      }
      final combined = buffer.toString();
      return redactPaths ? redactSensitivePaths(combined) : combined;
    } catch (_) {
      return '';
    }
  }

  /// Encodes the combined diagnostic logs (with sensitive local paths redacted)
  /// as UTF-8 bytes for file export.
  Future<Uint8List> exportLogsBytes() async {
    final combined = await readLogs(redactPaths: true);
    return Uint8List.fromList(utf8.encode(combined));
  }

  /// Writes the combined diagnostic logs (with sensitive local paths redacted)
  /// in chronological order to [targetFile].
  ///
  /// Creates parent directories if they do not exist and returns [targetFile].
  Future<File> exportLogsTo(File targetFile) async {
    final combined = await readLogs(redactPaths: true);
    final parent = targetFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    await targetFile.writeAsString(combined, flush: true);
    return targetFile;
  }

  /// Generates a safe, filesystem-friendly filename for exported logs.
  String suggestedExportFileName() {
    final now = _clock().toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}${two(now.second)}';
    return 'inknotes_logs_$stamp.log';
  }

  /// Removes all stored log files cleanly. Never throws.
  Future<void> clearLogs() async {
    try {
      _pendingEntries.clear();
      for (final file in existingLogFiles()) {
        if (await file.exists()) {
          await file.delete();
        }
      }
    } catch (_) {
      // Ignore cleanup failures.
    }
  }

  String _formatEntry({
    required LogLevel level,
    required String message,
    String? source,
    StackTrace? stack,
  }) {
    final timestamp = _clock().toUtc().toIso8601String();
    final trimmedSource = source?.trim();
    final sourceTag = (trimmedSource != null && trimmedSource.isNotEmpty)
        ? ' [$trimmedSource]'
        : '';
    final buffer = StringBuffer()
      ..writeln('$timestamp [${level.label}]$sourceTag $message');
    if (stack != null) {
      final stackText = stack.toString().trimRight();
      if (stackText.isNotEmpty) {
        buffer.writeln(stackText);
      }
    }
    return buffer.toString();
  }

  void _writeEntrySync(String entry) {
    final dir = _logsDir;
    if (dir == null) {
      if (_pendingEntries.length >= _maxPendingPreInitEntries) {
        _pendingEntries.removeAt(0);
      }
      _pendingEntries.add(entry);
      return;
    }

    try {
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      final active = activeLogFile!;
      final rotated = rotatedLogFile!;
      List<int> bytes = utf8.encode(entry);
      if (bytes.length > maxFileBytes) {
        bytes = _truncateUtf8Bytes(bytes, maxFileBytes);
      }

      final currentSize = active.existsSync() ? active.lengthSync() : 0;
      if (currentSize > 0 &&
          (currentSize >= maxFileBytes ||
              currentSize + bytes.length > maxFileBytes)) {
        _rotateFilesSync(active: active, rotated: rotated);
      }

      active.writeAsBytesSync(bytes, mode: FileMode.append, flush: true);
    } catch (_) {
      // Never allow log writes or rotation to crash the app.
    }
  }

  void _rotateFilesSync({required File active, required File rotated}) {
    if (rotated.existsSync()) {
      rotated.deleteSync();
    }
    if (active.existsSync()) {
      active.renameSync(rotated.path);
    }
  }

  static List<int> _truncateUtf8Bytes(List<int> bytes, int limit) {
    if (bytes.length <= limit) return bytes;
    const suffix = '\n...[truncated]\n';
    final suffixBytes = utf8.encode(suffix);
    if (limit <= suffixBytes.length) {
      var end = limit;
      while (end > 0 && (bytes[end] & 0xC0) == 0x80) {
        end--;
      }
      return bytes.sublist(0, end);
    }
    var end = limit - suffixBytes.length;
    while (end > 0 && (bytes[end] & 0xC0) == 0x80) {
      end--;
    }
    return <int>[...bytes.sublist(0, end), ...suffixBytes];
  }
}
