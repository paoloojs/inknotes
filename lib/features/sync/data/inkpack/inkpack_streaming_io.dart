// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../../../core/logging/local_log_service.dart';
import 'inkpack_models.dart';

/// Creates a [BoundedHashingFileOutputStream] backed by a caller-provided
/// [OutputFileStream] for deterministic unit testing of write bounds and error
/// logging.
@visibleForTesting
OutputStream createBoundedHashingOutputStreamForTest({
  required OutputFileStream fileOut,
  required int maxBytes,
}) => BoundedHashingFileOutputStream(
  filePath: '',
  maxBytes: maxBytes,
  fileOutOverride: fileOut,
);

/// Low-level streaming I/O, hashing, ZIP entry, and atomic file helpers shared
/// by the `.inkpack` export, extraction, and service facade layers.
abstract final class InkpackFileIo {
  /// Ensures [archiveFilePath] exists and has a positive byte length.
  static Future<void> ensureArchiveExistsAndNonEmpty(
    String archiveFilePath,
  ) async {
    final archiveFile = File(archiveFilePath);
    if (!await archiveFile.exists()) {
      throw InkpackException('Archive file not found: $archiveFilePath');
    }

    final int archiveLength;
    try {
      archiveLength = await archiveFile.length();
    } on FileSystemException catch (e) {
      throw InkpackException(
        'Failed to inspect archive "$archiveFilePath": ${e.message}',
      );
    }
    if (archiveLength <= 0) {
      throw const InkpackException('Archive payload is empty.');
    }
  }

  /// Creates a temporary directory under [baseDir] (or [Directory.systemTemp]).
  static Future<Directory> createTempDirectory(
    String prefix, {
    Directory? baseDir,
  }) async {
    final base = baseDir ?? Directory.systemTemp;
    if (!await base.exists()) {
      await base.create(recursive: true);
    }
    return base.createTemp(prefix);
  }

  /// Atomically replaces [targetFile] with [tmpFile], falling back to
  /// delete-then-rename or copy-then-delete across filesystems.
  static Future<void> replaceFileAtomically(
    File tmpFile,
    File targetFile,
  ) async {
    try {
      await tmpFile.rename(targetFile.path);
    } on FileSystemException {
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      try {
        await tmpFile.rename(targetFile.path);
      } on FileSystemException {
        await tmpFile.copy(targetFile.path);
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      }
    }
  }

  /// Best-effort asynchronous deletion of a temporary file.
  static Future<void> deleteFileSafely(File file) async {
    if (!await file.exists()) return;
    try {
      await file.delete();
    } on FileSystemException {
      // Best-effort cleanup of transient staging/export file.
    }
  }

  /// Best-effort synchronous deletion of a temporary file inside an isolate.
  static void tryDeleteFileSync(File file) {
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
    } on FileSystemException {
      // Best-effort cleanup of failed temporary archive output.
    }
  }

  /// Best-effort recursive deletion of a temporary staging directory with
  /// brief retries to tolerate transient Windows handle release delays.
  static Future<void> deleteDirectorySafely(Directory dir) async {
    if (!await dir.exists()) return;
    for (var attempt = 0; attempt < 5; attempt++) {
      try {
        await dir.delete(recursive: true);
        return;
      } on FileSystemException {
        // Best-effort cleanup; retry briefly for transient Windows locks.
        if (attempt == 4) return;
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }
  }

  /// Streams a UTF-8 string entry into [encoder].
  static void addUtf8Entry(
    ZipEncoder encoder,
    String posixPath,
    String content,
  ) {
    final bytes = Uint8List.fromList(utf8.encode(content));
    addBytesEntry(encoder, posixPath, bytes);
  }

  /// Streams an in-memory byte entry into [encoder].
  static void addBytesEntry(
    ZipEncoder encoder,
    String posixPath,
    Uint8List bytes,
  ) {
    encoder.add(ArchiveFile.bytes(posixPath, bytes));
  }

  /// Streams [diskFile] directly into [encoder] in constant memory.
  static void addDiskFileEntry(
    ZipEncoder encoder,
    File diskFile,
    String posixPath,
  ) {
    final input = InputFileStream(
      diskFile.path,
      bufferSize: InkpackFormatConstants.ioBufferSize,
    );
    try {
      final entry = ArchiveFile.stream(posixPath, input);
      encoder.add(entry, autoClose: false);
    } finally {
      input.closeSync();
    }
  }

  /// Computes the lowercase hex SHA-256 digest of [file] in constant memory.
  static String sha256FileSync(File file) {
    final digestSink = _SingleDigestSink();
    final hashSink = sha256.startChunkedConversion(digestSink);
    final raf = file.openSync(mode: FileMode.read);
    try {
      final buffer = Uint8List(InkpackFormatConstants.ioBufferSize);
      while (true) {
        final bytesRead = raf.readIntoSync(buffer);
        if (bytesRead <= 0) break;
        hashSink.addSlice(buffer, 0, bytesRead, false);
      }
    } finally {
      raf.closeSync();
    }
    hashSink.close();
    return digestSink.digest.toString();
  }

  /// Reads and decodes a UTF-8 JSON object from [diskPath].
  static Map<String, Object?> decodeJsonMapFromFile(
    String diskPath,
    String source,
  ) {
    try {
      final bytes = File(diskPath).readAsBytesSync();
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, Object?>) {
        throw InkpackException('$source must contain a JSON object.');
      }
      return decoded;
    } on InkpackException {
      rethrow;
    } on Object catch (e) {
      throw InkpackException('Failed to parse JSON in $source: $e');
    }
  }
}

final class _SingleDigestSink implements Sink<Digest> {
  Digest? _digest;

  Digest get digest {
    final value = _digest;
    if (value == null) {
      throw StateError('SHA-256 digest has not been finalized yet.');
    }
    return value;
  }

  @override
  void add(Digest data) {
    _digest = data;
  }

  @override
  void close() {}
}

/// An [OutputStream] backed by an [OutputFileStream] that simultaneously
/// enforces a strict byte cap BEFORE writing past [maxBytes] and computes an
/// incremental SHA-256 digest in constant memory.
final class BoundedHashingFileOutputStream extends OutputStream {
  BoundedHashingFileOutputStream({
    required String filePath,
    required this.maxBytes,
    int bufferSize = InkpackFormatConstants.ioBufferSize,
    OutputFileStream? fileOutOverride,
  }) : _fileOut =
           fileOutOverride ??
           OutputFileStream(filePath, bufferSize: bufferSize),
       _digestSink = _SingleDigestSink(),
       super(byteOrder: ByteOrder.littleEndian) {
    _hashSink = sha256.startChunkedConversion(_digestSink);
  }

  final OutputFileStream _fileOut;
  final int maxBytes;
  final _SingleDigestSink _digestSink;
  late final ByteConversionSink _hashSink;
  final Uint8List _singleByte = Uint8List(1);
  int _bytesWritten = 0;
  bool _hashClosed = false;

  int get bytesWritten => _bytesWritten;

  void _checkBudget(int additionalBytes) {
    if (additionalBytes < 0) {
      throw const InkpackException('Negative write length during extraction.');
    }
    if (additionalBytes > maxBytes - _bytesWritten) {
      throw const InkpackException(
        'Archive exceeds maximum allowed decompressed size',
      );
    }
  }

  String finishAndGetSha256Hex() {
    flush();
    if (!_hashClosed) {
      _hashClosed = true;
      _hashSink.close();
    }
    return _digestSink.digest.toString();
  }

  @override
  int get length => _bytesWritten;

  @override
  bool get isOpen => _fileOut.isOpen;

  @override
  void clear() {
    try {
      unawaited(
        _fileOut.clear().catchError((Object e, StackTrace st) {
          LocalLogService.instance.recordError(
            e,
            st,
            context: 'InkpackService._BoundedHashingFileOutputStream.clear',
          );
        }),
      );
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'InkpackService._BoundedHashingFileOutputStream.clear',
      );
    }
  }

  @override
  void flush() {
    _fileOut.flush();
  }

  @override
  Future<void> close() => _fileOut.close();

  @override
  void closeSync() {
    _fileOut.closeSync();
  }

  @override
  void writeByte(int value) {
    _checkBudget(1);
    final b = value & 0xff;
    _singleByte[0] = b;
    _hashSink.addSlice(_singleByte, 0, 1, false);
    _fileOut.writeByte(b);
    _bytesWritten += 1;
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    final count = length ?? bytes.length;
    if (count <= 0) return;
    _checkBudget(count);
    _hashSink.addSlice(bytes, 0, count, false);
    _fileOut.writeBytes(bytes, length: count);
    _bytesWritten += count;
  }

  @override
  void writeRange(Uint8List bytes, int start, int end) {
    final count = end - start;
    if (count <= 0) return;
    _checkBudget(count);
    _hashSink.addSlice(bytes, start, end, false);
    _fileOut.writeRange(bytes, start, end);
    _bytesWritten += count;
  }

  @override
  void writeStream(InputStream stream) {
    final held = stream.position;
    try {
      final chunk = Uint8List(InkpackFormatConstants.ioBufferSize);
      while (!stream.isEOS) {
        final got = stream.readInto(chunk, 0, chunk.length);
        if (got <= 0) break;
        writeBytes(chunk, length: got);
      }
    } finally {
      stream.setPosition(held);
    }
  }

  @override
  Uint8List subset(int start, [int? end]) => _fileOut.subset(start, end);
}
