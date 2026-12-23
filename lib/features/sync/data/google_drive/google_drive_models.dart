// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:typed_data';

import '../google_drive_oauth_client.dart';

/// Raw HTTP response projection returned by `GoogleDriveHttpClient`.
typedef DriveHttpResponse = ({
  int statusCode,
  Uint8List body,
  String? retryAfter,
  String? location,
  String? range,
  String? etag,
});

/// Result of a single Drive upload attempt (multipart or resumable).
typedef DriveUploadOutcome = ({String? fileId, bool staleExistingId});

/// Configuration for `GoogleDriveSyncProvider`.
final class GoogleDriveConfig {
  const GoogleDriveConfig({
    this.scope = GoogleDriveScope.appDataFolder,
    this.rootFolderName = 'InkNotes',
    this.apiBaseUrl = 'https://www.googleapis.com/drive/v3',
    this.uploadBaseUrl = 'https://www.googleapis.com/upload/drive/v3',
    this.allowInsecureHttp = false,
  });

  final GoogleDriveScope scope;
  final String rootFolderName;
  final String apiBaseUrl;
  final String uploadBaseUrl;
  final bool allowInsecureHttp;
}

/// Shared protocol and default tuning constants for Google Drive sync.
abstract final class GoogleDriveConstants {
  /// Default maximum number of retries for transient HTTP/network failures.
  static const int defaultMaxRetries = 4;

  /// Default initial backoff duration before the first retry.
  static const Duration defaultInitialBackoff = Duration(milliseconds: 500);

  /// Default upper bound applied to both exponential backoff and `Retry-After`.
  static const Duration defaultMaxBackoff = Duration(seconds: 30);

  /// Payload size threshold (5 MiB) above which uploads switch from
  /// `uploadType=multipart` to Google Drive's `uploadType=resumable` protocol.
  static const int defaultResumableUploadThresholdBytes = 5 * 1024 * 1024;

  /// Default chunk size (2 MiB, an exact multiple of Google Drive's 256 KiB
  /// chunk granularity) used when streaming resumable uploads.
  static const int defaultResumableChunkSizeBytes = 2 * 1024 * 1024;

  /// Default maximum size (256 MiB) for a streamed media download.
  static const int defaultMaxBinaryResponseBytes = 256 * 1024 * 1024;

  /// Default idle/receive timeout for streaming media downloads.
  static const Duration defaultReceiveTimeout = Duration(seconds: 60);

  static const Duration connectionTimeout = Duration(seconds: 20);
  static const String folderMimeType = 'application/vnd.google-apps.folder';
  static const String appDataFolderParentId = 'appDataFolder';
  static const String inknotesPathProperty = 'inknotesPath';
  static const String logSource = 'GoogleDriveSyncProvider';
  static const int statusTooManyRequests = 429;
  static const int statusResumeIncomplete = 308;
}
