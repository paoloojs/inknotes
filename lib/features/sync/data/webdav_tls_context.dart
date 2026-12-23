// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../../library/data/page_storage_service.dart';

/// Structured validation failure reason for a user-supplied custom CA PEM/CRT
/// file. Formatted in the presentation layer via `AppLocalizations`.
enum WebDavCustomCaFailureReason {
  empty,
  tooLarge,
  containsPrivateKey,
  invalidPem,
}

/// Exception thrown when a custom WebDAV CA certificate fails validation or
/// cannot be loaded into a TLS [SecurityContext].
final class WebDavCustomCaException implements Exception {
  const WebDavCustomCaException({required this.reason, required this.message});

  final WebDavCustomCaFailureReason reason;
  final String message;

  @override
  String toString() => 'WebDavCustomCaException(${reason.name}): $message';
}

/// Metadata returned after validating and storing a custom WebDAV CA PEM copy
/// inside `<rootDir>/certs/webdav_custom_ca.pem`.
final class WebDavCustomCaImportResult {
  const WebDavCustomCaImportResult({
    required this.relativePath,
    required this.fileName,
    required this.sha256Fingerprint,
  });

  final String relativePath;
  final String fileName;
  final String sha256Fingerprint;
}

/// Safe custom CA certificate validation, local atomic storage, and isolated
/// per-request [SecurityContext] builder for self-hosted WebDAV servers
/// (Nextcloud, ownCloud, Synology NAS, Caddy, Step-CA, etc.).
///
/// Security invariants:
/// - Never mutates [SecurityContext.defaultContext] (process-global).
/// - Never installs a permissive `badCertificateCallback`.
/// - Always keeps TLS certificate-chain and hostname verification active.
/// - Explicitly rejects files containing private key PEM blocks so users cannot
///   accidentally import server/client private keys as trusted roots.
abstract final class WebDavTlsContext {
  /// Maximum allowed CA bundle file size (256 KiB).
  static const int maxPemBytes = 256 * 1024;

  /// Canonical POSIX relative path under `<rootDir>` where the validated CA
  /// copy is persisted atomically.
  static const String relativeCaPath = 'certs/webdav_custom_ca.pem';

  static final RegExp _privateKeyHeaderPattern = RegExp(
    r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----',
  );
  static const String _certBeginMarker = '-----BEGIN CERTIFICATE-----';
  static const String _certEndMarker = '-----END CERTIFICATE-----';

  /// Validates [rawBytes] as a non-empty, bounded PEM/CRT certificate bundle
  /// containing no private key blocks and accepted by Dart's BoringSSL
  /// [SecurityContext.setTrustedCertificatesBytes].
  ///
  /// Returns the normalized UTF-8 PEM text (`\n` line endings).
  static String validatePem(Uint8List rawBytes) {
    if (rawBytes.isEmpty) {
      throw const WebDavCustomCaException(
        reason: WebDavCustomCaFailureReason.empty,
        message: 'CA certificate file is empty.',
      );
    }
    if (rawBytes.length > maxPemBytes) {
      throw const WebDavCustomCaException(
        reason: WebDavCustomCaFailureReason.tooLarge,
        message: 'CA certificate file exceeds the 256 KiB safety limit.',
      );
    }

    final String decoded;
    try {
      decoded = utf8.decode(rawBytes);
    } on FormatException catch (e) {
      throw WebDavCustomCaException(
        reason: WebDavCustomCaFailureReason.invalidPem,
        message: 'CA certificate must be UTF-8 PEM text: ${e.message}',
      );
    }

    final stripped = decoded
        .replaceFirst('\uFEFF', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .trim();
    if (stripped.isEmpty) {
      throw const WebDavCustomCaException(
        reason: WebDavCustomCaFailureReason.empty,
        message: 'CA certificate file contains only whitespace.',
      );
    }

    if (_privateKeyHeaderPattern.hasMatch(stripped)) {
      throw const WebDavCustomCaException(
        reason: WebDavCustomCaFailureReason.containsPrivateKey,
        message:
            'File contains a PRIVATE KEY block; import only public CA '
            'certificate(s).',
      );
    }

    if (!stripped.contains(_certBeginMarker) ||
        !stripped.contains(_certEndMarker)) {
      throw const WebDavCustomCaException(
        reason: WebDavCustomCaFailureReason.invalidPem,
        message: 'File does not contain a valid PEM CERTIFICATE block.',
      );
    }

    final normalized = '$stripped\n';
    _buildSecurityContext(normalized);
    return normalized;
  }

  /// Creates an isolated [HttpClient] configured with [connectionTimeout] and,
  /// when [customCaCertPem] is provided, a fresh
  /// `SecurityContext(withTrustedRoots: true)` trusting the custom CA in
  /// addition to system roots.
  static HttpClient createHttpClient({
    String? customCaCertPem,
    required Duration connectionTimeout,
  }) {
    final trimmed = customCaCertPem?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return HttpClient()..connectionTimeout = connectionTimeout;
    }
    final normalized = validatePem(Uint8List.fromList(utf8.encode(trimmed)));
    final context = _buildSecurityContext(normalized);
    return HttpClient(context: context)..connectionTimeout = connectionTimeout;
  }

  static SecurityContext _buildSecurityContext(String normalizedPem) {
    final context = SecurityContext(withTrustedRoots: true);
    try {
      context.setTrustedCertificatesBytes(utf8.encode(normalizedPem));
      return context;
    } on TlsException catch (e) {
      throw WebDavCustomCaException(
        reason: WebDavCustomCaFailureReason.invalidPem,
        message: 'TLS rejected CA certificate PEM: ${e.message}',
      );
    } on Object catch (e) {
      throw WebDavCustomCaException(
        reason: WebDavCustomCaFailureReason.invalidPem,
        message: 'Failed to parse CA certificate PEM: $e',
      );
    }
  }

  /// Validates [sourceFilePath] and atomically copies the normalized CA PEM
  /// into `<rootDir>/certs/webdav_custom_ca.pem`.
  static Future<WebDavCustomCaImportResult> importFromFile({
    required AppDirectories directories,
    required PageStorageService storage,
    required String sourceFilePath,
  }) async {
    final source = File(sourceFilePath);
    if (!await source.exists()) {
      throw const WebDavCustomCaException(
        reason: WebDavCustomCaFailureReason.empty,
        message: 'Selected CA certificate file does not exist.',
      );
    }
    final fileSize = await source.length();
    if (fileSize == 0) {
      throw const WebDavCustomCaException(
        reason: WebDavCustomCaFailureReason.empty,
        message: 'Selected CA certificate file is empty.',
      );
    }
    if (fileSize > maxPemBytes) {
      throw const WebDavCustomCaException(
        reason: WebDavCustomCaFailureReason.tooLarge,
        message: 'Selected CA certificate file exceeds 256 KiB.',
      );
    }

    final rawBytes = await source.readAsBytes();
    final normalizedPem = validatePem(rawBytes);

    await directories.certsDir();
    final targetFile = await directories.resolveRelativeFile(relativeCaPath);
    await storage.writeStringAtomically(
      targetFile,
      normalizedPem,
      createBackup: false,
    );

    final fingerprint = sha256.convert(utf8.encode(normalizedPem)).toString();
    final fileName = p.basename(sourceFilePath);
    return WebDavCustomCaImportResult(
      relativePath: relativeCaPath,
      fileName: fileName,
      sha256Fingerprint: fingerprint,
    );
  }

  /// Loads and validates a previously imported CA PEM from [relativePath]
  /// under `<rootDir>`, or returns `null` if [relativePath] is empty or the
  /// file does not exist.
  static Future<String?> loadPersistedPem({
    required AppDirectories directories,
    required PageStorageService storage,
    required String relativePath,
  }) async {
    final trimmed = relativePath.trim();
    if (trimmed.isEmpty) return null;
    final File file;
    try {
      file = await directories.resolveRelativeFile(trimmed);
    } on FormatException catch (e) {
      LocalLogService.instance.log(
        'Rejected invalid custom CA relative path: ${e.message}',
        level: LogLevel.warn,
        source: 'WebDavTlsContext',
      );
      return null;
    }
    await storage.recoverOrphanTempFile(file);
    if (!await file.exists()) return null;
    final size = await file.length();
    if (size > maxPemBytes) {
      throw const WebDavCustomCaException(
        reason: WebDavCustomCaFailureReason.tooLarge,
        message: 'Persisted CA certificate exceeds 256 KiB.',
      );
    }
    final rawBytes = await file.readAsBytes();
    return validatePem(rawBytes);
  }

  /// Removes the persisted custom CA file (and any `.tmp`/`.bak` companions).
  static Future<void> removePersisted({
    required AppDirectories directories,
    required String relativePath,
  }) async {
    final trimmed = relativePath.trim();
    if (trimmed.isEmpty) return;
    final File target;
    try {
      target = await directories.resolveRelativeFile(trimmed);
    } on FormatException {
      return;
    }
    for (final candidate in <File>[
      target,
      PageStorageService.tempFileFor(target),
      PageStorageService.backupFileFor(target),
    ]) {
      if (await candidate.exists()) {
        try {
          await candidate.delete();
        } on FileSystemException catch (e) {
          LocalLogService.instance.log(
            'Failed to delete custom CA file: ${e.message}',
            level: LogLevel.warn,
            source: 'WebDavTlsContext',
          );
        }
      }
    }
  }
}
