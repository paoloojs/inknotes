// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../core/ink_engine/ink_engine.dart';
import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/atomic_file_io.dart';

/// Result of loading a page's `.ink` payload with orphan-temp recovery and
/// corrupt-file quarantine/backup restoration diagnostics.
final class PageInkLoadResult {
  const PageInkLoadResult({
    required this.strokes,
    this.recoveredFromTemp = false,
    this.quarantinedCorruptPath,
    this.restoredFromBackup = false,
    this.payloadTooLarge = false,
    this.maxAllowedBytes,
    this.unsupportedFormatVersion = false,
    this.unsupportedVersionFound,
    this.maxSupportedVersion,
  });

  final List<Stroke> strokes;
  final bool recoveredFromTemp;
  final String? quarantinedCorruptPath;
  final bool restoredFromBackup;
  final bool payloadTooLarge;
  final int? maxAllowedBytes;
  final bool unsupportedFormatVersion;
  final int? unsupportedVersionFound;
  final int? maxSupportedVersion;

  bool get wasCorrupted => quarantinedCorruptPath != null;
}

/// Recovery, quarantine, and isolate ZLib codec helpers used internally by
/// `PageStorageService`.
abstract final class PageStorageRecovery {
  static const int _inkZlibLevel = 6;
  static const String _logSource = 'PageStorageService';

  static Future<({bool recovered, String? quarantinedPath})>
  recoverOrphanTempFileUnlocked(
    File target, {
    bool Function(Uint8List bytes)? validator,
    int maxInkDecompressedBytes = InkBinaryCodec.maxDecompressedBytes,
  }) async {
    final candidates = await AtomicFileIo.listOrphanTempFiles(target);
    if (candidates.isEmpty) {
      return (recovered: false, quarantinedPath: null);
    }

    var recovered = false;
    String? lastQuarantinedPath;

    for (final tmp in candidates) {
      final validation = await _validateTempFile(
        tmp,
        target: target,
        validator: validator,
        maxInkDecompressedBytes: maxInkDecompressedBytes,
      );

      if (validation == _TempValidationResult.payloadTooLarge ||
          validation == _TempValidationResult.unsupportedFormatVersion) {
        // Never quarantine or promote oversized or newer-format payloads; leave untouched.
        continue;
      }

      if (validation == _TempValidationResult.invalid) {
        lastQuarantinedPath = await moveToQuarantine(tmp, target: target);
        LocalLogService.instance.log(
          'PageStorageService.recoverOrphanTempFile(${target.path}) '
          'quarantined corrupt temp file to $lastQuarantinedPath',
          level: LogLevel.warn,
          source: _logSource,
        );
        continue;
      }

      // Valid .tmp file: promote only when the primary target is missing so an
      // existing primary file is never silently overwritten.
      if (!recovered && !await target.exists()) {
        await AtomicFileIo.replaceFile(tmp, target);
        recovered = true;
      }
    }

    return (recovered: recovered, quarantinedPath: lastQuarantinedPath);
  }

  static Future<({String? quarantinedPath, bool restoredFromBackup})>
  quarantineCorruptFileUnlocked(
    File target, {
    FutureOr<bool> Function(List<int> bytes)? backupValidator,
  }) async {
    String? qPath;
    if (await target.exists()) {
      qPath = await moveToQuarantine(target, target: target);
    }

    final bak = File('${target.path}.bak');
    if (await bak.exists() && await bak.length() > 0) {
      try {
        final bakBytes = await bak.readAsBytes();
        if (backupValidator == null || await backupValidator(bakBytes)) {
          await bak.copy(target.path);
          return (quarantinedPath: qPath, restoredFromBackup: true);
        }
      } catch (e, st) {
        LocalLogService.instance.recordError(
          e,
          st,
          context: 'PageStorageService.quarantineCorruptFile(${target.path})',
        );
      }
    }

    return (quarantinedPath: qPath, restoredFromBackup: false);
  }

  static Future<String> moveToQuarantine(
    File source, {
    required File target,
  }) async {
    final ts = DateTime.now().millisecondsSinceEpoch;
    var candidate = '${target.path}.corrupt.$ts';
    var suffix = 1;
    while (await File(candidate).exists()) {
      candidate = '${target.path}.corrupt.$ts.$suffix';
      suffix++;
    }
    try {
      await source.rename(candidate);
    } on FileSystemException {
      await source.copy(candidate);
      if (await source.exists()) {
        try {
          await source.delete();
        } on FileSystemException catch (e) {
          LocalLogService.instance.log(
            'PageStorageRecovery.moveToQuarantine copied to $candidate but '
            'could not delete source ${source.path}: $e',
            level: LogLevel.warn,
            source: _logSource,
          );
        }
      }
    }
    return candidate;
  }

  static Future<Uint8List> compressInkZlib(
    TransferableTypedData rawTransferable,
  ) => Isolate.run(() => _compressInkZlibIsolate(rawTransferable));

  static Future<List<Stroke>> decodeStrokesZlib(
    Uint8List compressed, {
    int maxBytes = InkBinaryCodec.maxDecompressedBytes,
  }) {
    final args = (compressed: compressed, maxBytes: maxBytes);
    return Isolate.run(() => _decodeStrokesZlibIsolate(args));
  }

  static Future<void> validateInkZlib(
    Uint8List compressed, {
    int maxBytes = InkBinaryCodec.maxDecompressedBytes,
  }) {
    final args = (compressed: compressed, maxBytes: maxBytes);
    return Isolate.run(() => _validateInkZlibIsolate(args));
  }

  static Future<_TempValidationResult> _validateTempFile(
    File tmp, {
    required File target,
    bool Function(Uint8List bytes)? validator,
    int maxInkDecompressedBytes = InkBinaryCodec.maxDecompressedBytes,
  }) async {
    final Uint8List bytes;
    try {
      bytes = await tmp.readAsBytes();
    } on FileSystemException {
      return _TempValidationResult.invalid;
    }

    if (bytes.isEmpty) {
      return _TempValidationResult.invalid;
    }

    if (validator != null) {
      try {
        return validator(bytes)
            ? _TempValidationResult.valid
            : _TempValidationResult.invalid;
      } on InkPayloadTooLargeException {
        return _TempValidationResult.payloadTooLarge;
      } on UnsupportedFormatVersionException {
        return _TempValidationResult.unsupportedFormatVersion;
      } on FormatException {
        return _TempValidationResult.invalid;
      } on RangeError {
        return _TempValidationResult.invalid;
      }
    }

    final ext = p.extension(target.path).toLowerCase();
    if (ext == '.ink') {
      try {
        await validateInkZlib(bytes, maxBytes: maxInkDecompressedBytes);
        return _TempValidationResult.valid;
      } on InkPayloadTooLargeException {
        return _TempValidationResult.payloadTooLarge;
      } on UnsupportedFormatVersionException {
        return _TempValidationResult.unsupportedFormatVersion;
      } on FormatException {
        return _TempValidationResult.invalid;
      } on RangeError {
        return _TempValidationResult.invalid;
      }
    }

    if (ext == '.json') {
      try {
        final raw = utf8.decode(bytes);
        if (raw.trim().isEmpty) {
          return _TempValidationResult.invalid;
        }
        final decoded = jsonDecode(raw);
        if (decoded is Map || decoded is List) {
          return _TempValidationResult.valid;
        }
        return _TempValidationResult.invalid;
      } on FormatException {
        return _TempValidationResult.invalid;
      }
    }

    return _TempValidationResult.valid;
  }

  static Uint8List _compressInkZlibIsolate(
    TransferableTypedData rawTransferable,
  ) {
    final raw = rawTransferable.materialize().asUint8List();
    final encoded = ZLibCodec(level: _inkZlibLevel).encode(raw);
    return encoded is Uint8List ? encoded : Uint8List.fromList(encoded);
  }

  static List<Stroke> _decodeStrokesZlibIsolate(
    ({Uint8List compressed, int maxBytes}) args,
  ) {
    return InkBinaryCodec.decodeZlib(args.compressed, maxBytes: args.maxBytes);
  }

  static void _validateInkZlibIsolate(
    ({Uint8List compressed, int maxBytes}) args,
  ) {
    InkBinaryCodec.decodeZlib(args.compressed, maxBytes: args.maxBytes);
  }
}

enum _TempValidationResult {
  valid,
  invalid,
  payloadTooLarge,
  unsupportedFormatVersion,
}
