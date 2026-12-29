// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../../../../shared/platform/app_directories.dart';
import 'inkpack_models.dart';
import 'inkpack_security.dart';
import 'inkpack_streaming_io.dart';

/// Streams `.inkpack` ZIP entries directly to flat collision-free staging files
/// on disk while enforcing archive-level security invariants.
///
/// Enforced invariants:
/// - Anti-zip-slip POSIX normalization plus canonical containment check.
/// - Zero `.sqlite` files and zero symbolic links.
/// - Duplicate normalized entry rejection.
/// - Declared size and actual streaming decompressed byte caps.
/// - Incremental SHA-256 digest computation in constant memory.
abstract final class InkpackArchiveExtractor {
  /// Extracts and hashes all file entries from [archiveFilePath] into
  /// [stagingDirPath], returning a map of normalized POSIX entry paths to
  /// their staged disk metadata.
  static Map<String, InkpackStagedArchiveEntry> extractAndStage({
    required String archiveFilePath,
    required String stagingDirPath,
    required int maxDecompressedBytes,
    int maxEntryCount = InkpackFormatConstants.defaultMaxEntryCount,
  }) {
    if (maxDecompressedBytes <= 0) {
      throw const InkpackException(
        'maxDecompressedBytes must be a positive integer.',
      );
    }
    if (maxEntryCount <= 0) {
      throw const InkpackException('maxEntryCount must be a positive integer.');
    }

    final archiveFile = File(archiveFilePath);
    if (!archiveFile.existsSync()) {
      throw InkpackException('Archive file not found: $archiveFilePath');
    }
    if (archiveFile.lengthSync() <= 0) {
      throw const InkpackException('Archive payload is empty.');
    }

    final stagingRoot = Directory(stagingDirPath);
    if (!stagingRoot.existsSync()) {
      stagingRoot.createSync(recursive: true);
    }
    final canonicalStagingRoot = p.canonicalize(stagingRoot.path);
    final stagedByPath = <String, InkpackStagedArchiveEntry>{};

    final input = InputFileStream(
      archiveFilePath,
      bufferSize: InkpackFormatConstants.ioBufferSize,
    );
    try {
      final entriesToExtract = _readAndValidateZipEntries(
        input: input,
        maxDecompressedBytes: maxDecompressedBytes,
        maxEntryCount: maxEntryCount,
      );

      var actualTotalBytes = 0;
      var entryIndex = 0;

      for (final item in entriesToExtract) {
        final normalized = item.normalizedPath;
        final entry = item.entry;

        // Defense-in-depth: verify the logical POSIX path cannot escape
        // stagingRoot while writing to a flat collision-free staging file to
        // avoid OS reserved-name or case-insensitive overwrite hazards.
        final logicalPath = p.joinAll(<String>[
          stagingRoot.path,
          ...p.posix.split(normalized),
        ]);
        if (!p.isWithin(canonicalStagingRoot, p.canonicalize(logicalPath))) {
          throw InkpackException(
            'Unsafe archive entry path "${entry.name}": escapes staging root.',
          );
        }

        final stagedPath = p.join(
          stagingRoot.path,
          'entry_${entryIndex++}.bin',
        );
        final remainingBudget = maxDecompressedBytes - actualTotalBytes;
        final outStream = BoundedHashingFileOutputStream(
          filePath: stagedPath,
          maxBytes: remainingBudget,
          bufferSize: InkpackFormatConstants.ioBufferSize,
        );
        try {
          entry.writeContent(outStream, freeMemory: true);
          final digestHex = outStream.finishAndGetSha256Hex();
          final written = outStream.bytesWritten;
          actualTotalBytes += written;
          if (actualTotalBytes > maxDecompressedBytes) {
            throw const InkpackException(
              'Archive exceeds maximum allowed decompressed size',
            );
          }
          stagedByPath[normalized] = InkpackStagedArchiveEntry(
            diskPath: stagedPath,
            sha256Hex: digestHex,
            byteLength: written,
          );
        } on InkpackException {
          rethrow;
        } on ArchiveLimitException {
          throw const InkpackException(
            'Archive exceeds maximum allowed decompressed size',
          );
        } on Object catch (e) {
          throw InkpackException(
            'Failed to decompress archive entry "$normalized": $e',
          );
        } finally {
          outStream.closeSync();
        }
      }
    } finally {
      input.closeSync();
    }

    return stagedByPath;
  }

  static List<({String normalizedPath, ArchiveFile entry})>
  _readAndValidateZipEntries({
    required InputFileStream input,
    required int maxDecompressedBytes,
    int maxEntryCount = InkpackFormatConstants.defaultMaxEntryCount,
  }) {
    final entriesToExtract = <({String normalizedPath, ArchiveFile entry})>[];
    final seenNormalizedFilePaths = <String>{};
    var declaredTotalBytes = 0;
    var totalEntryCount = 0;

    try {
      ZipDecoder().decodeStream(
        input,
        verify: true,
        callback: (ArchiveFile entry) {
          totalEntryCount++;
          if (totalEntryCount > maxEntryCount) {
            throw InkpackException(
              'Archive exceeds maximum allowed entry count ($maxEntryCount).',
            );
          }

          final String normalized;
          try {
            normalized = AppDirectories.normalizeRelativePath(entry.name);
          } on FormatException catch (e) {
            throw InkpackException(
              'Unsafe archive entry path "${entry.name}": ${e.message}',
            );
          }

          if (InkpackSecurity.isForbiddenSqlitePath(normalized)) {
            throw InkpackException(
              'Archive must not contain SQLite database files: '
              '"${entry.name}"',
            );
          }

          if (entry.isSymbolicLink) {
            throw InkpackException(
              'Archive must not contain symbolic links: "${entry.name}"',
            );
          }

          if (!entry.isFile) {
            return;
          }

          if (normalized.isEmpty) {
            throw const InkpackException(
              'Archive contains a file entry with an empty path.',
            );
          }

          if (!seenNormalizedFilePaths.add(normalized)) {
            throw InkpackException(
              'Archive contains duplicate entry "$normalized".',
            );
          }

          if (entry.size < 0) {
            throw InkpackException(
              'Archive entry "$normalized" declares a negative size.',
            );
          }

          if (entry.size > maxDecompressedBytes - declaredTotalBytes) {
            throw const InkpackException(
              'Archive exceeds maximum allowed decompressed size',
            );
          }
          declaredTotalBytes += entry.size;

          entriesToExtract.add((normalizedPath: normalized, entry: entry));
        },
      );
    } on InkpackException {
      rethrow;
    } on Object catch (e) {
      throw InkpackException('Failed to decode .inkpack ZIP archive: $e');
    }

    return entriesToExtract;
  }
}
