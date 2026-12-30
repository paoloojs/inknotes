// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../../core/logging/local_log_service.dart';
import 'webdav_tls_context.dart';

/// Session-scoped connection & `MKCOL` directory cache for [WebDavSyncProvider].
///
/// Reuses a single [HttpClient] (with its TLS [SecurityContext]) across an
/// entire `beginSyncSession()`..`endSyncSession()` window and remembers remote
/// directory paths already verified/created via `MKCOL` to eliminate redundant
/// TCP/TLS handshakes and `MKCOL` round-trips during multi-file syncs.
final class WebDavSessionState {
  WebDavSessionState({
    required this.customCaCertPem,
    required this.connectionTimeout,
    this.externalClient,
    this.clientFactory,
  });

  /// Default maximum number of remote directories visited during Depth:1 BFS
  /// traversal (guards against server-side symlink cycles).
  static const int defaultMaxBfsDirectories = 5000;

  /// Default maximum directory nesting depth during Depth:1 BFS traversal.
  static const int defaultMaxBfsDepth = 16;

  final String? customCaCertPem;
  final Duration connectionTimeout;
  final HttpClient? externalClient;
  final HttpClient Function()? clientFactory;

  bool _sessionActive = false;
  HttpClient? _sessionClient;
  final Set<String> _ensuredDirKeys = <String>{};

  bool get isSessionActive => _sessionActive;

  void beginSession() {
    _closeSessionClient();
    _ensuredDirKeys.clear();
    _sessionActive = true;
  }

  void endSession() {
    _sessionActive = false;
    _ensuredDirKeys.clear();
    _closeSessionClient();
  }

  void dispose() => endSession();

  bool isDirEnsured(String canonicalKey) =>
      _sessionActive && _ensuredDirKeys.contains(canonicalKey);

  void markDirEnsured(String canonicalKey) {
    if (_sessionActive) {
      _ensuredDirKeys.add(canonicalKey);
    }
  }

  HttpClient _createClient() =>
      clientFactory?.call() ??
      WebDavTlsContext.createHttpClient(
        customCaCertPem: customCaCertPem,
        connectionTimeout: connectionTimeout,
      );

  Future<T> withClient<T>(Future<T> Function(HttpClient client) action) async {
    if (externalClient != null) {
      return action(externalClient!);
    }
    if (_sessionActive) {
      final client = _sessionClient ??= _createClient();
      return action(client);
    }
    final client = _createClient();
    try {
      return await action(client);
    } finally {
      client.close(force: true);
    }
  }

  void _closeSessionClient() {
    final client = _sessionClient;
    _sessionClient = null;
    client?.close(force: true);
  }

  /// Safely drains/cancels a rejected WebDAV response stream.
  static Future<void> cancelResponseStream(HttpClientResponse response) async {
    try {
      final subscription = response.listen(
        (_) {},
        onError: (_) {},
        cancelOnError: true,
      );
      await subscription.cancel();
    } catch (e) {
      LocalLogService.instance.log(
        'WebDAV response stream cancel warning (${e.runtimeType}).',
        level: LogLevel.warn,
        source: 'WebDavSyncProvider',
      );
    }
  }

  /// Reads up to [maxBytes] from [response] with per-chunk [receiveTimeout].
  static Future<Uint8List> readResponseBytes(
    HttpClientResponse response, {
    required int maxBytes,
    required Uri uri,
    required Duration receiveTimeout,
  }) async {
    final declaredLength = response.contentLength;
    if (declaredLength > 0 && declaredLength > maxBytes) {
      await cancelResponseStream(response);
      throw HttpException(
        'WebDAV response Content-Length ($declaredLength bytes) exceeds '
        'maximum allowed size ($maxBytes bytes)',
        uri: uri,
      );
    }

    final builder = BytesBuilder(copy: false);
    var totalBytes = 0;
    var finished = false;
    final completer = Completer<Uint8List>();
    late final StreamSubscription<List<int>> subscription;
    Timer? idleTimer;

    void cancelTimer() {
      idleTimer?.cancel();
      idleTimer = null;
    }

    Future<void> abortAndFail(Object error) async {
      if (finished) return;
      finished = true;
      cancelTimer();
      try {
        await subscription.cancel();
      } catch (cancelErr) {
        LocalLogService.instance.log(
          'WebDAV abort stream cancel warning (${cancelErr.runtimeType}).',
          level: LogLevel.warn,
          source: 'WebDavSyncProvider',
        );
      }
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }

    void resetIdleTimer() {
      idleTimer?.cancel();
      idleTimer = Timer(receiveTimeout, () {
        unawaited(
          abortAndFail(
            TimeoutException(
              'WebDAV response body timed out after '
              '${receiveTimeout.inMilliseconds}ms ($uri)',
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
                'WebDAV response body exceeded maximum allowed size '
                '($maxBytes bytes)',
                uri: uri,
              ),
            ),
          );
          return;
        }
        totalBytes += chunk.length;
        builder.add(chunk);
        resetIdleTimer();
      },
      onDone: () {
        if (finished) return;
        finished = true;
        cancelTimer();
        if (!completer.isCompleted) {
          completer.complete(builder.takeBytes());
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (finished) return;
        finished = true;
        cancelTimer();
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
      cancelOnError: true,
    );

    return completer.future;
  }
}
