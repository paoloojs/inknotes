// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';
import 'dart:math';

/// Shared helper that streams an [HttpClientResponse] directly to a temporary
/// file and atomically promotes it to [destinationFile] while enforcing a
/// maximum byte cap and per-chunk idle timeout.
///
/// Guarantees that any partial temporary file is removed on timeout, size-cap
/// violation, or mid-stream socket error.
abstract final class HttpFileStreamSink {
  static final Random _random = Random();

  static Future<void> writeResponseToFile({
    required HttpClientResponse response,
    required File destinationFile,
    required Uri diagnosticUri,
    required Duration receiveTimeout,
    required int maxBytes,
    required String providerLabel,
  }) async {
    final declaredLength = response.contentLength;
    if (declaredLength > 0 && declaredLength > maxBytes) {
      await cancelResponseStream(response);
      throw HttpException(
        '$providerLabel response Content-Length ($declaredLength bytes) '
        'exceeds maximum allowed size ($maxBytes bytes)',
        uri: diagnosticUri,
      );
    }

    final parent = destinationFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    final nonce = _random.nextInt(1 << 20).toRadixString(16);
    final tempFile = File(
      '${destinationFile.path}.${DateTime.now().microsecondsSinceEpoch}.$nonce.part',
    );

    final sink = tempFile.openWrite();
    var sinkClosed = false;
    var totalBytes = 0;
    var finished = false;
    final completer = Completer<void>();
    late final StreamSubscription<List<int>> subscription;
    Timer? idleTimer;

    Future<void> closeSinkSafely() async {
      if (sinkClosed) return;
      sinkClosed = true;
      try {
        await sink.close();
      } on Object {
        // Ignore close errors while tearing down an aborted file sink.
      }
    }

    Future<void> abortAndFail(Object error, [StackTrace? st]) async {
      if (finished) return;
      finished = true;
      idleTimer?.cancel();
      idleTimer = null;
      try {
        await subscription.cancel();
      } on Object {
        // Ignore cancellation errors when aborting stalled/oversized streams.
      }
      await closeSinkSafely();
      await deleteFileBestEffort(tempFile);
      if (!completer.isCompleted) {
        completer.completeError(error, st);
      }
    }

    void resetIdleTimer() {
      idleTimer?.cancel();
      idleTimer = Timer(receiveTimeout, () {
        unawaited(
          abortAndFail(
            TimeoutException(
              '$providerLabel response body timed out after '
              '${receiveTimeout.inMilliseconds}ms ($diagnosticUri)',
              receiveTimeout,
            ),
          ),
        );
      });
    }

    resetIdleTimer();
    subscription = response.listen(
      (chunk) {
        if (finished || chunk.isEmpty) return;
        if (totalBytes + chunk.length > maxBytes) {
          subscription.pause();
          unawaited(
            abortAndFail(
              HttpException(
                '$providerLabel response body exceeded maximum allowed size '
                '($maxBytes bytes)',
                uri: diagnosticUri,
              ),
            ),
          );
          return;
        }
        totalBytes += chunk.length;
        sink.add(chunk);
        resetIdleTimer();
      },
      onDone: () {
        if (finished) return;
        finished = true;
        idleTimer?.cancel();
        idleTimer = null;
        unawaited(() async {
          try {
            await sink.flush();
            await closeSinkSafely();
            await replaceAtomically(tempFile, destinationFile);
            if (!completer.isCompleted) completer.complete();
          } on Object catch (e, st) {
            await closeSinkSafely();
            await deleteFileBestEffort(tempFile);
            if (!completer.isCompleted) completer.completeError(e, st);
          }
        }());
      },
      onError: (Object error, StackTrace stackTrace) {
        unawaited(abortAndFail(error, stackTrace));
      },
      cancelOnError: true,
    );

    await completer.future;
  }

  static Future<void> cancelResponseStream(HttpClientResponse response) async {
    try {
      final sub = response.listen((_) {}, onError: (_) {}, cancelOnError: true);
      await sub.cancel();
    } on Object {
      // Ignore teardown errors on cancelled response streams.
    }
  }

  static Future<void> replaceAtomically(File tmpFile, File targetFile) async {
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
        await deleteFileBestEffort(tmpFile);
      }
    }
  }

  static Future<void> deleteFileBestEffort(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // Best-effort cleanup of temp/partial file.
    }
  }
}
