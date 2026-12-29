// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../core/ink_engine/ink_engine.dart';
import '../../../shared/platform/atomic_file_io.dart';
import 'page_storage_service.dart';

/// Result of validating an `.ink` file on disk during an integrity scan.
final class InkFileValidationResult {
  const InkFileValidationResult._({
    required this.isValid,
    this.isPayloadTooLarge = false,
    this.isUnsupportedFormatVersion = false,
    this.reason,
  });

  const InkFileValidationResult.valid() : this._(isValid: true);

  const InkFileValidationResult.invalid(String reason)
    : this._(isValid: false, reason: reason);

  const InkFileValidationResult.payloadTooLarge(String reason)
    : this._(isValid: false, isPayloadTooLarge: true, reason: reason);

  const InkFileValidationResult.unsupportedFormatVersion(String reason)
    : this._(isValid: false, isUnsupportedFormatVersion: true, reason: reason);

  final bool isValid;
  final bool isPayloadTooLarge;
  final bool isUnsupportedFormatVersion;
  final String? reason;
}

/// Companion-file classification, `INK1` validation, and quarantine filesystem
/// helpers used internally by `LibraryIntegrityService`.
abstract final class LibraryIntegrityHelpers {
  static String pathKey(String filePath) =>
      AtomicFileIo.canonicalPathKey(filePath);

  static Future<bool> hasValidInkTemp(
    File inkFile, {
    required int maxInkDecompressedBytes,
  }) async {
    final temps = await AtomicFileIo.listOrphanTempFiles(inkFile);
    for (final tmp in temps) {
      final validation = await validateInkFile(
        tmp,
        maxInkDecompressedBytes: maxInkDecompressedBytes,
      );
      if (validation.isValid ||
          validation.isPayloadTooLarge ||
          validation.isUnsupportedFormatVersion) {
        return true;
      }
    }
    return false;
  }

  static Future<bool> hasInkHistoryCompanion(File inkFile) async {
    if (await PageStorageService.backupFileFor(inkFile).exists()) {
      return true;
    }
    final parent = inkFile.parent;
    if (!await parent.exists()) return false;
    final corruptPrefix = '${p.basename(inkFile.path)}.corrupt.';
    await for (final entity in parent.list(followLinks: false)) {
      if (entity is File && p.basename(entity.path).startsWith(corruptPrefix)) {
        return true;
      }
    }
    return false;
  }

  static bool isLegitimateCompanion(
    String filePath,
    Set<String> referencedPathKeys,
  ) {
    final lower = filePath.toLowerCase();

    // Companion `.bak` (e.g. `<page>.ink.bak`, `source.pdf.bak`).
    if (lower.endsWith('.bak')) {
      final base = filePath.substring(0, filePath.length - 4);
      if (referencedPathKeys.contains(pathKey(base))) {
        return true;
      }
    }

    // Companion `.tmp` (legacy `<target>.tmp`, unique `<target>.<nonce>.tmp`,
    // or `<target>.bak.<nonce>.tmp`).
    if (lower.endsWith('.tmp')) {
      final withoutTmp = filePath.substring(0, filePath.length - 4);
      if (_isReferencedBaseOrBackup(withoutTmp, referencedPathKeys)) {
        return true;
      }
      final lastDot = withoutTmp.lastIndexOf('.');
      final lastSep = math.max(
        withoutTmp.lastIndexOf('/'),
        withoutTmp.lastIndexOf(r'\'),
      );
      if (lastDot > lastSep + 1) {
        final withoutNonce = withoutTmp.substring(0, lastDot);
        if (_isReferencedBaseOrBackup(withoutNonce, referencedPathKeys)) {
          return true;
        }
      }
    }

    // Companion `.corrupt.<timestamp>` quarantine file created by recovery.
    final corruptIdx = lower.indexOf('.corrupt.');
    if (corruptIdx > 0) {
      final base = filePath.substring(0, corruptIdx);
      if (referencedPathKeys.contains(pathKey(base))) {
        return true;
      }
    }

    return false;
  }

  static bool _isReferencedBaseOrBackup(
    String candidate,
    Set<String> referencedPathKeys,
  ) {
    if (referencedPathKeys.contains(pathKey(candidate))) {
      return true;
    }
    if (candidate.toLowerCase().endsWith('.bak')) {
      final base = candidate.substring(0, candidate.length - 4);
      if (referencedPathKeys.contains(pathKey(base))) {
        return true;
      }
    }
    return false;
  }

  static Future<InkFileValidationResult> validateInkFile(
    File file, {
    required int maxInkDecompressedBytes,
  }) async {
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException catch (e) {
      return InkFileValidationResult.invalid('Read failed: ${e.message}');
    }

    if (bytes.isEmpty) {
      return const InkFileValidationResult.invalid('Empty .ink file (0 bytes)');
    }

    try {
      await _runValidateInkBytes(bytes, maxBytes: maxInkDecompressedBytes);
      return const InkFileValidationResult.valid();
    } on InkPayloadTooLargeException catch (e) {
      return InkFileValidationResult.payloadTooLarge(
        'Payload exceeds maximum size (${e.maxBytes} bytes)',
      );
    } on UnsupportedFormatVersionException catch (e) {
      return InkFileValidationResult.unsupportedFormatVersion(
        'Newer ${e.formatName} format v${e.foundVersion} '
        '(max supported v${e.maxSupportedVersion})',
      );
    } on FormatException catch (e) {
      return InkFileValidationResult.invalid(e.message);
    } on RangeError catch (e) {
      return InkFileValidationResult.invalid('Truncated INK1 data: $e');
    } on Object catch (e) {
      return InkFileValidationResult.invalid('Decode failed: $e');
    }
  }

  static Future<bool> validateInkBytesBool(
    List<int> bytes, {
    required int maxInkDecompressedBytes,
    required void Function(String message) onWarning,
  }) async {
    if (bytes.isEmpty) return false;
    try {
      final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      await _runValidateInkBytes(data, maxBytes: maxInkDecompressedBytes);
      return true;
    } catch (e) {
      onWarning('Backup .ink validation failed: $e');
      return false;
    }
  }

  static Future<Directory> createQuarantineBatchDir(
    Directory root,
    DateTime now,
  ) async {
    final utc = now.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${utc.year}${two(utc.month)}${two(utc.day)}_'
        '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}_'
        '${utc.millisecond.toString().padLeft(3, '0')}';
    var dir = Directory(p.join(root.path, 'quarantine', 'orphans_$stamp'));
    var suffix = 1;
    while (await dir.exists()) {
      dir = Directory(
        p.join(root.path, 'quarantine', 'orphans_${stamp}_$suffix'),
      );
      suffix++;
    }
    await dir.create(recursive: true);
    return dir;
  }

  static Future<void> moveFileSafely(File source, File destination) async {
    try {
      await source.rename(destination.path);
    } on FileSystemException {
      await source.copy(destination.path);
      if (await destination.exists()) {
        await source.delete();
      }
    }
  }

  static void _validateInkIsolate(({Uint8List compressed, int maxBytes}) args) {
    InkBinaryCodec.decodeZlib(args.compressed, maxBytes: args.maxBytes);
  }

  static Future<void> _runValidateInkBytes(
    Uint8List compressed, {
    required int maxBytes,
  }) {
    final args = (compressed: compressed, maxBytes: maxBytes);
    return Isolate.run(() => _validateInkIsolate(args));
  }
}
