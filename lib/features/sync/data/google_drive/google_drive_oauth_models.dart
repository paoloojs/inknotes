// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors

/// Google Drive OAuth 2.0 scope choices supported by InkNotes.
enum GoogleDriveScope {
  /// Hidden application-private folder (`appDataFolder`).
  appDataFolder('https://www.googleapis.com/auth/drive.appdata'),

  /// Per-file access limited to folders and files created or opened by InkNotes.
  driveFile('https://www.googleapis.com/auth/drive.file');

  const GoogleDriveScope(this.scopeUri);

  final String scopeUri;

  /// Resolves a stored scope identifier back to a [GoogleDriveScope], defaulting
  /// to [GoogleDriveScope.appDataFolder] for unknown or missing values.
  static GoogleDriveScope fromStorageName(String? value) {
    if (value == null) return GoogleDriveScope.appDataFolder;
    for (final scope in GoogleDriveScope.values) {
      if (scope.name == value || scope.scopeUri == value) {
        return scope;
      }
    }
    return GoogleDriveScope.appDataFolder;
  }
}

/// OAuth 2.0 credentials returned by `GoogleDriveOAuthClient`.
///
/// Secrets ([accessToken], [refreshToken]) are intentionally omitted from
/// [toString] so credentials are never leaked into logs or crash reports.
final class GoogleDriveTokens {
  const GoogleDriveTokens({
    required this.accessToken,
    this.refreshToken,
    required this.expiresAtUtc,
    required this.scope,
  });

  final String accessToken;
  final String? refreshToken;
  final DateTime expiresAtUtc;
  final GoogleDriveScope scope;

  /// Returns `true` when [accessToken] is expired or within [skew] of expiry.
  bool isExpired({Duration skew = const Duration(minutes: 2)}) =>
      DateTime.now().toUtc().add(skew).isAfter(expiresAtUtc);

  GoogleDriveTokens copyWith({
    String? accessToken,
    String? refreshToken,
    DateTime? expiresAtUtc,
    GoogleDriveScope? scope,
  }) {
    return GoogleDriveTokens(
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      expiresAtUtc: expiresAtUtc ?? this.expiresAtUtc,
      scope: scope ?? this.scope,
    );
  }

  @override
  String toString() =>
      'GoogleDriveTokens(scope: ${scope.name}, '
      'expiresAtUtc: ${expiresAtUtc.toUtc().toIso8601String()}, '
      'hasRefreshToken: ${refreshToken != null && refreshToken!.isNotEmpty})';
}

/// Exception thrown when an OAuth 2.0 PKCE authorization or token operation fails.
final class GoogleDriveOAuthException implements Exception {
  const GoogleDriveOAuthException(this.message);

  final String message;

  @override
  String toString() => 'GoogleDriveOAuthException: $message';
}
