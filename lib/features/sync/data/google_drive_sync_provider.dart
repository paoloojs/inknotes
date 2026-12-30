// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../../core/logging/local_log_service.dart';
import '../domain/sync_remote_provider.dart';
import 'google_drive/google_drive_folder_index.dart';
import 'google_drive/google_drive_http_client.dart';
import 'google_drive/google_drive_models.dart';
import 'google_drive/google_drive_protocol.dart';
import 'google_drive/google_drive_retry_policy.dart';
import 'google_drive/google_drive_transfer_client.dart';
import 'google_drive_conditional_helper.dart';
import 'google_drive_oauth_client.dart';
import 'google_drive_session_cache.dart';
import 'google_drive_streaming_helper.dart';

export 'google_drive/google_drive_models.dart' show GoogleDriveConfig;

/// Pure-Dart Google Drive REST v3 implementation of
/// [ConditionalSyncRemoteProvider] built directly on `dart:io` [HttpClient]
/// with zero proprietary Google SDKs.
///
/// Offline-first invariant: constructing [GoogleDriveSyncProvider] performs
/// zero network activity. Network requests occur strictly when methods are
/// explicitly invoked by the caller.
final class GoogleDriveSyncProvider
    implements
        ConditionalSyncRemoteProvider,
        StreamingSyncRemoteProvider,
        SyncSessionCacheAware {
  GoogleDriveSyncProvider({
    required this.config,
    required GoogleDriveTokens tokens,
    this._oauthClient,
    this._onTokensRefreshed,
    this._httpClient,
    this._httpClientFactory,
    LocalLogService? logger,
    this.maxRetries = defaultMaxRetries,
    this.initialBackoff = defaultInitialBackoff,
    this.maxBackoff = defaultMaxBackoff,
    Future<void> Function(Duration delay)? delayFn,
    DateTime Function()? clock,
    this.resumableUploadThresholdBytes = defaultResumableUploadThresholdBytes,
    this.resumableChunkSizeBytes = defaultResumableChunkSizeBytes,
    this.maxBinaryResponseBytes = defaultMaxBinaryResponseBytes,
    this.receiveTimeout = defaultReceiveTimeout,
  }) : assert(maxRetries >= 0, 'maxRetries must be non-negative'),
       assert(
         !initialBackoff.isNegative,
         'initialBackoff must be non-negative',
       ),
       assert(!maxBackoff.isNegative, 'maxBackoff must be non-negative'),
       assert(
         resumableUploadThresholdBytes >= 0,
         'resumableUploadThresholdBytes must be non-negative',
       ),
       assert(
         resumableChunkSizeBytes > 0,
         'resumableChunkSizeBytes must be positive',
       ),
       assert(
         maxBinaryResponseBytes > 0,
         'maxBinaryResponseBytes must be positive',
       ),
       assert(
         !receiveTimeout.isNegative,
         'receiveTimeout must be non-negative',
       ),
       _logger = logger ?? LocalLogService.instance,
       _delayFn = delayFn ?? _defaultDelay,
       _retryPolicy = GoogleDriveRetryPolicy(
         maxRetries: maxRetries,
         initialBackoff: initialBackoff,
         maxBackoff: maxBackoff,
         clock: clock,
       ),
       _initialTokens = tokens;

  /// Default maximum number of retries for transient HTTP/network failures.
  static const int defaultMaxRetries = GoogleDriveConstants.defaultMaxRetries;

  /// Default initial backoff duration before the first retry.
  static const Duration defaultInitialBackoff =
      GoogleDriveConstants.defaultInitialBackoff;

  /// Default upper bound applied to both exponential backoff and `Retry-After`.
  static const Duration defaultMaxBackoff =
      GoogleDriveConstants.defaultMaxBackoff;

  /// Payload size threshold (5 MiB) above which uploads switch from
  /// `uploadType=multipart` to Google Drive's `uploadType=resumable` protocol.
  static const int defaultResumableUploadThresholdBytes =
      GoogleDriveConstants.defaultResumableUploadThresholdBytes;

  /// Default chunk size (2 MiB, an exact multiple of Google Drive's 256 KiB
  /// chunk granularity) used when streaming resumable uploads.
  static const int defaultResumableChunkSizeBytes =
      GoogleDriveConstants.defaultResumableChunkSizeBytes;

  /// Default maximum size (256 MiB) for a streamed media download.
  static const int defaultMaxBinaryResponseBytes =
      GoogleDriveConstants.defaultMaxBinaryResponseBytes;

  /// Default idle/receive timeout for streaming media downloads.
  static const Duration defaultReceiveTimeout =
      GoogleDriveConstants.defaultReceiveTimeout;

  static Future<void> _defaultDelay(Duration delay) =>
      Future<void>.delayed(delay);

  /// Returns `true` when [error] is a transient [HttpException] caused by an
  /// abrupt socket or connection drop (for example, Android's
  /// `HttpException: Software caused connection abort`).
  static bool isTransientHttpException(HttpException error) =>
      GoogleDriveRetryPolicy.isTransientHttpException(error);

  /// Returns `true` when [error] is a transient transport or TLS handshake
  /// failure that is safe to retry for idempotent Google Drive requests.
  static bool isRetryableNetworkException(Object error) =>
      GoogleDriveRetryPolicy.isRetryableNetworkException(error);

  final GoogleDriveConfig config;
  final int maxRetries;
  final Duration initialBackoff;
  final Duration maxBackoff;
  final int resumableUploadThresholdBytes;
  final int resumableChunkSizeBytes;
  final int maxBinaryResponseBytes;
  final Duration receiveTimeout;

  final LocalLogService _logger;
  final Future<void> Function(Duration delay) _delayFn;
  final GoogleDriveRetryPolicy _retryPolicy;
  final GoogleDriveTokens _initialTokens;
  final GoogleDriveOAuthClient? _oauthClient;
  final void Function(GoogleDriveTokens refreshed)? _onTokensRefreshed;
  final HttpClient? _httpClient;
  final HttpClient Function()? _httpClientFactory;

  final GoogleDriveSessionCache _sessionCache = GoogleDriveSessionCache();

  late final GoogleDriveHttpClient _http = GoogleDriveHttpClient(
    tokens: _initialTokens,
    retryPolicy: _retryPolicy,
    oauthClient: _oauthClient,
    onTokensRefreshed: _onTokensRefreshed,
    httpClient: _httpClient,
    httpClientFactory: _httpClientFactory,
    logger: _logger,
    delayFn: _delayFn,
    receiveTimeout: receiveTimeout,
    maxResponseBytes: maxBinaryResponseBytes,
  );

  late final GoogleDriveFolderIndex _folderIndex = GoogleDriveFolderIndex(
    config: config,
    httpClient: _http,
    sessionCache: _sessionCache,
  );

  late final GoogleDriveConditionalHelper _conditionalHelper =
      GoogleDriveConditionalHelper(logger: _logger);

  late final GoogleDriveStreamingHelper
  _streamingHelper = GoogleDriveStreamingHelper(
    logger: _logger,
    maxDownloadBytes: maxBinaryResponseBytes,
    receiveTimeout: receiveTimeout,
    maxRetries: maxRetries,
    resumableUploadThresholdBytes: resumableUploadThresholdBytes,
    resumableChunkSizeBytes: resumableChunkSizeBytes,
    delayFn: _delayFn,
    computeRetryDelay: _retryPolicy.computeRetryDelay,
    ensureValidAccessToken: _http.ensureValidAccessToken,
    canRefreshToken: () => _http.canRefreshToken,
    isTransientHttpStatus: GoogleDriveRetryPolicy.isTransientHttpStatus,
    isRetryableNetworkException: isRetryableNetworkException,
    sanitizedUriForDiagnostics: GoogleDriveProtocol.sanitizedUriForDiagnostics,
    validatedResumableSessionUri: (candidate, uploadBaseUri) =>
        GoogleDriveProtocol.validatedResumableSessionUri(
          candidate,
          uploadBaseUri,
          allowInsecureHttp: config.allowInsecureHttp,
          logger: _logger,
        ),
    parseResumeRangeNextOffset: GoogleDriveProtocol.parseResumeRangeNextOffset,
  );

  late final GoogleDriveTransferClient _transferClient =
      GoogleDriveTransferClient(
        config: config,
        httpClient: _http,
        folderIndex: _folderIndex,
        sessionCache: _sessionCache,
        streamingHelper: _streamingHelper,
        logger: _logger,
        resumableUploadThresholdBytes: resumableUploadThresholdBytes,
        resumableChunkSizeBytes: resumableChunkSizeBytes,
      );

  @override
  void beginSyncSession() {
    _sessionCache.clear();
    _http.beginSession();
  }

  @override
  void endSyncSession() {
    _sessionCache.clear();
    _http.endSession();
  }

  /// Releases any pooled session [HttpClient].
  void dispose() => endSyncSession();

  @override
  String get providerId => 'google_drive';

  GoogleDriveTokens get currentTokens => _http.currentTokens;

  Uri _validatedApiBaseUri() => GoogleDriveProtocol.validatedBaseUri(
    config.apiBaseUrl,
    'API base URL',
    allowInsecureHttp: config.allowInsecureHttp,
  );

  Uri _validatedUploadBaseUri() => GoogleDriveProtocol.validatedBaseUri(
    config.uploadBaseUrl,
    'upload base URL',
    allowInsecureHttp: config.allowInsecureHttp,
  );

  @override
  Future<SyncConnectionResult> testConnection() async {
    try {
      final apiBaseUri = _validatedApiBaseUri();
      _validatedUploadBaseUri();
      return await _http.withClient(
        (client) => _folderIndex.probeConnection(client, apiBaseUri),
      );
    } catch (e) {
      return SyncConnectionResult(ok: false, message: '$e');
    }
  }

  @override
  Future<List<SyncRemoteFile>> listFiles({String prefix = ''}) async {
    final apiBaseUri = _validatedApiBaseUri();
    final normalizedPrefix = GoogleDriveProtocol.normalizeAndValidatePath(
      prefix,
      allowEmpty: true,
    );
    return _http.withClient(
      (client) => _folderIndex.listFiles(
        client,
        apiBaseUri,
        normalizedPrefix: normalizedPrefix,
      ),
    );
  }

  @override
  Future<Uint8List?> downloadFile(String relativePath) async {
    final apiBaseUri = _validatedApiBaseUri();
    final normalized = GoogleDriveProtocol.normalizeAndValidatePath(
      relativePath,
    );
    return _http.withClient(
      (client) => _transferClient.downloadFile(client, apiBaseUri, normalized),
    );
  }

  @override
  Future<bool> downloadFileToFile(
    String relativePath,
    File destinationFile,
  ) async {
    final apiBaseUri = _validatedApiBaseUri();
    final normalized = GoogleDriveProtocol.normalizeAndValidatePath(
      relativePath,
    );
    return _http.withClient(
      (client) => _transferClient.downloadFileToFile(
        client,
        apiBaseUri,
        normalized,
        destinationFile,
      ),
    );
  }

  @override
  Future<void> uploadFile(String relativePath, Uint8List bytes) async {
    final apiBaseUri = _validatedApiBaseUri();
    final uploadBaseUri = _validatedUploadBaseUri();
    final normalized = GoogleDriveProtocol.normalizeAndValidatePath(
      relativePath,
    );
    await _http.withClient(
      (client) => _transferClient.uploadFile(
        client,
        apiBaseUri,
        uploadBaseUri,
        normalized,
        bytes,
      ),
    );
  }

  @override
  Future<void> uploadFileFromFile(String relativePath, File sourceFile) async {
    final apiBaseUri = _validatedApiBaseUri();
    final uploadBaseUri = _validatedUploadBaseUri();
    final normalized = GoogleDriveProtocol.normalizeAndValidatePath(
      relativePath,
    );
    await _http.withClient(
      (client) => _transferClient.uploadFileFromFile(
        client,
        apiBaseUri,
        uploadBaseUri,
        normalized,
        sourceFile,
      ),
    );
  }

  @override
  Future<SyncRemoteObject?> downloadFileWithEtag(String relativePath) async {
    final apiBaseUri = _validatedApiBaseUri();
    final normalized = GoogleDriveProtocol.normalizeAndValidatePath(
      relativePath,
    );
    return _http.withClient((client) async {
      final parentId = await _folderIndex.ensureParentFolderId(
        client,
        apiBaseUri,
      );
      return _conditionalHelper.downloadFileWithEtag(
        client: client,
        apiBaseUri: apiBaseUri,
        parentId: parentId,
        normalizedPath: normalized,
        findMatchingFiles: _folderIndex.findMatchingFiles,
        buildEndpointUri: GoogleDriveProtocol.buildEndpointUri,
        sendAuthed: _http.sendAuthedReply,
      );
    });
  }

  @override
  Future<bool> uploadFileIfMatch(
    String relativePath,
    Uint8List bytes, {
    String? ifMatchEtag,
    bool ifNoneMatch = false,
  }) async {
    if (!ifNoneMatch && (ifMatchEtag == null || ifMatchEtag.trim().isEmpty)) {
      await uploadFile(relativePath, bytes);
      return true;
    }
    final apiBaseUri = _validatedApiBaseUri();
    final uploadBaseUri = _validatedUploadBaseUri();
    final normalized = GoogleDriveProtocol.normalizeAndValidatePath(
      relativePath,
    );
    return _http.withClient((client) async {
      final parentId = await _folderIndex.ensureParentFolderId(
        client,
        apiBaseUri,
      );
      final updated = await _conditionalHelper.uploadFileIfMatch(
        client: client,
        apiBaseUri: apiBaseUri,
        uploadBaseUri: uploadBaseUri,
        parentId: parentId,
        normalizedPath: normalized,
        bytes: bytes,
        ifMatchEtag: ifMatchEtag,
        ifNoneMatch: ifNoneMatch,
        findMatchingFiles: _folderIndex.findMatchingFiles,
        buildEndpointUri: GoogleDriveProtocol.buildEndpointUri,
        sendAuthed: _http.sendAuthedReply,
        deleteFileById: _folderIndex.deleteFileById,
        generateMultipartBoundary:
            GoogleDriveProtocol.generateMultipartBoundary,
        buildMultipartRelatedBody:
            GoogleDriveProtocol.buildMultipartRelatedBody,
      );
      if (updated) {
        _sessionCache.invalidate(normalized);
      }
      return updated;
    });
  }

  @override
  Future<void> deleteFile(String relativePath) async {
    final apiBaseUri = _validatedApiBaseUri();
    final normalized = GoogleDriveProtocol.normalizeAndValidatePath(
      relativePath,
    );
    await _http.withClient(
      (client) => _folderIndex.deleteFile(client, apiBaseUri, normalized),
    );
  }
}
