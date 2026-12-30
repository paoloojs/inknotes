// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../../../core/logging/local_log_service.dart';
import '../../library/data/page_storage_service.dart';
import '../domain/notebook_manifest.dart';
import '../domain/sync_blob_paths.dart';
import '../domain/sync_remote_provider.dart';

/// Lightweight JSON lease stored at [remotePath] to serialize concurrent sync
/// passes across devices with automatic stale-lock expiry ([defaultTtl]).
final class SyncRemoteLock {
  static const int currentSchemaVersion = 1;
  static const String remotePath = 'sync.lock.json';
  static const Duration defaultTtl = Duration(minutes: 5);

  const SyncRemoteLock({
    this.schemaVersion = currentSchemaVersion,
    required this.lockId,
    required this.ownerDeviceId,
    required this.acquiredAtUtcMs,
    required this.expiresAtUtcMs,
  });

  final int schemaVersion;
  final String lockId;
  final String ownerDeviceId;
  final int acquiredAtUtcMs;
  final int expiresAtUtcMs;

  DateTime get acquiredAtUtc =>
      DateTime.fromMillisecondsSinceEpoch(acquiredAtUtcMs, isUtc: true);

  DateTime get expiresAtUtc =>
      DateTime.fromMillisecondsSinceEpoch(expiresAtUtcMs, isUtc: true);

  bool isExpiredAt(DateTime nowUtc) =>
      nowUtc.toUtc().millisecondsSinceEpoch >= expiresAtUtcMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': schemaVersion,
    'lockId': lockId,
    'ownerDeviceId': ownerDeviceId,
    'acquiredAtUtcMs': acquiredAtUtcMs,
    'acquiredAt': acquiredAtUtc.toIso8601String(),
    'expiresAtUtcMs': expiresAtUtcMs,
    'expiresAt': expiresAtUtc.toIso8601String(),
  };

  String encodeJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  static SyncRemoteLock? tryDecodeBytes(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, Object?>) return null;
      final lockId = decoded['lockId'];
      final ownerDeviceId = decoded['ownerDeviceId'];
      final acquiredRaw = decoded['acquiredAtUtcMs'];
      final expiresRaw = decoded['expiresAtUtcMs'];
      if (lockId is! String || lockId.trim().isEmpty) return null;
      if (ownerDeviceId is! String || ownerDeviceId.trim().isEmpty) return null;
      if (acquiredRaw is! num || !acquiredRaw.isFinite) return null;
      if (expiresRaw is! num || !expiresRaw.isFinite) return null;
      final acquiredMs = acquiredRaw.toInt();
      final expiresMs = expiresRaw.toInt();
      if (acquiredMs < 0 || expiresMs < 0) return null;
      final schemaRaw = (decoded['schemaVersion'] as num?)?.toInt();
      return SyncRemoteLock(
        schemaVersion: (schemaRaw != null && schemaRaw > 0)
            ? schemaRaw
            : currentSchemaVersion,
        lockId: lockId.trim(),
        ownerDeviceId: ownerDeviceId.trim(),
        acquiredAtUtcMs: acquiredMs,
        expiresAtUtcMs: expiresMs,
      );
    } on Object {
      return null;
    }
  }
}

/// Result of attempting to acquire [SyncRemoteLock] via
/// [SyncRemoteLockManager.acquire].
final class SyncLockAcquireResult {
  const SyncLockAcquireResult({
    required this.acquired,
    this.lock,
    this.conflictOwnerDeviceId,
    this.conflictExpiresAtUtc,
    this.wasRaceConflict = false,
  });

  final bool acquired;
  final SyncRemoteLock? lock;
  final String? conflictOwnerDeviceId;
  final DateTime? conflictExpiresAtUtc;
  final bool wasRaceConflict;
}

/// Manages remote sync lease acquisition/release, conditional ETag manifest
/// uploads, and the anti-trash guard checking both `.ink` and `.json` remote
/// page artifacts.
final class SyncRemoteLockManager {
  static const Duration defaultMaxClockSkew = Duration(minutes: 15);

  const SyncRemoteLockManager({
    required this._uuid,
    required this._logger,
    required this._lockTtl,
    this.maxClockSkew = defaultMaxClockSkew,
  });

  final Uuid _uuid;
  final LocalLogService _logger;
  final Duration _lockTtl;
  final Duration maxClockSkew;

  /// Acquires `sync.lock.json` using optimistic concurrency
  /// ([ConditionalSyncRemoteProvider]) when supported, falling back to
  /// upload + read-back verification otherwise.
  Future<SyncLockAcquireResult> acquire({
    required SyncRemoteProvider provider,
    required String localNodeId,
    required DateTime nowUtc,
  }) async {
    final conditional = provider is ConditionalSyncRemoteProvider
        ? provider
        : null;
    Uint8List? existingBytes;
    String? existingEtag;

    if (conditional != null) {
      final obj = await conditional.downloadFileWithEtag(
        SyncRemoteLock.remotePath,
      );
      existingBytes = obj?.bytes;
      existingEtag = obj?.etag;
    } else {
      existingBytes = await provider.downloadFile(SyncRemoteLock.remotePath);
    }

    var replacingExisting = false;
    if (existingBytes != null) {
      final existingLock = SyncRemoteLock.tryDecodeBytes(existingBytes);
      if (existingLock != null) {
        final nowMs = nowUtc.millisecondsSinceEpoch;
        final isInverted =
            existingLock.expiresAtUtcMs < existingLock.acquiredAtUtcMs;
        final remainingMs = existingLock.expiresAtUtcMs - nowMs;
        final maxAllowedMs =
            _lockTtl.inMilliseconds + maxClockSkew.inMilliseconds;
        final isFutureSkewed = remainingMs > maxAllowedMs;
        if (isInverted || isFutureSkewed) {
          replacingExisting = true;
          _logger.log(
            'Treating remote sync lock held by "${existingLock.ownerDeviceId}" '
            'as corrupt/skewed (inverted=$isInverted, '
            'remainingMs=$remainingMs > maxAllowedMs=$maxAllowedMs); '
            'taking over lease safely.',
            level: LogLevel.warn,
            source: 'SyncRemoteLockManager',
          );
        } else if (!existingLock.isExpiredAt(nowUtc)) {
          _logger.log(
            'Remote sync lock is currently held by device '
            '"${existingLock.ownerDeviceId}" until '
            '${existingLock.expiresAtUtc.toIso8601String()}; '
            'skipping sync pass to avoid concurrent corruption.',
            level: LogLevel.warn,
            source: 'SyncRemoteLockManager',
          );
          return SyncLockAcquireResult(
            acquired: false,
            conflictOwnerDeviceId: existingLock.ownerDeviceId,
            conflictExpiresAtUtc: existingLock.expiresAtUtc,
          );
        } else {
          replacingExisting = true;
          _logger.log(
            'Taking over expired remote sync lock held by '
            '"${existingLock.ownerDeviceId}" (expired at '
            '${existingLock.expiresAtUtc.toIso8601String()}).',
            level: LogLevel.warn,
            source: 'SyncRemoteLockManager',
          );
        }
      } else {
        replacingExisting = true;
        _logger.log(
          'Replacing malformed remote sync lock at '
          '"${SyncRemoteLock.remotePath}".',
          level: LogLevel.warn,
          source: 'SyncRemoteLockManager',
        );
      }
    }

    final nowMs = nowUtc.millisecondsSinceEpoch;
    final newLock = SyncRemoteLock(
      lockId: _uuid.v4(),
      ownerDeviceId: localNodeId,
      acquiredAtUtcMs: nowMs,
      expiresAtUtcMs: nowMs + _lockTtl.inMilliseconds,
    );
    final lockBytes = Uint8List.fromList(utf8.encode(newLock.encodeJson()));

    if (conditional != null) {
      if (replacingExisting && existingEtag != null) {
        final won = await conditional.uploadFileIfMatch(
          SyncRemoteLock.remotePath,
          lockBytes,
          ifMatchEtag: existingEtag,
        );
        if (!won) {
          _logger.log(
            'Another device acquired the remote sync lock concurrently; '
            'skipping sync pass safely.',
            level: LogLevel.warn,
            source: 'SyncRemoteLockManager',
          );
          return const SyncLockAcquireResult(
            acquired: false,
            wasRaceConflict: true,
          );
        }
        return SyncLockAcquireResult(acquired: true, lock: newLock);
      }
      if (!replacingExisting) {
        final won = await conditional.uploadFileIfMatch(
          SyncRemoteLock.remotePath,
          lockBytes,
          ifNoneMatch: true,
        );
        if (!won) {
          _logger.log(
            'Another device acquired the remote sync lock concurrently; '
            'skipping sync pass safely.',
            level: LogLevel.warn,
            source: 'SyncRemoteLockManager',
          );
          return const SyncLockAcquireResult(
            acquired: false,
            wasRaceConflict: true,
          );
        }
        return SyncLockAcquireResult(acquired: true, lock: newLock);
      }
    }

    // Fallback (plain provider or server without ETag on expired lock):
    // upload and perform read-back verification.
    await provider.uploadFile(SyncRemoteLock.remotePath, lockBytes);
    final verifyBytes = await provider.downloadFile(SyncRemoteLock.remotePath);
    if (verifyBytes != null) {
      final observed = SyncRemoteLock.tryDecodeBytes(verifyBytes);
      if (observed != null && observed.lockId != newLock.lockId) {
        _logger.log(
          'Remote sync lock was acquired concurrently by device '
          '"${observed.ownerDeviceId}"; skipping sync pass safely.',
          level: LogLevel.warn,
          source: 'SyncRemoteLockManager',
        );
        return SyncLockAcquireResult(
          acquired: false,
          conflictOwnerDeviceId: observed.ownerDeviceId,
          conflictExpiresAtUtc: observed.expiresAtUtc,
          wasRaceConflict: true,
        );
      }
    }

    return SyncLockAcquireResult(acquired: true, lock: newLock);
  }

  /// Releases [lock] only if it is still owned by [lock.lockId].
  Future<void> release({
    required SyncRemoteProvider provider,
    required SyncRemoteLock lock,
  }) async {
    try {
      final currentBytes = await provider.downloadFile(
        SyncRemoteLock.remotePath,
      );
      if (currentBytes == null) return;
      final currentLock = SyncRemoteLock.tryDecodeBytes(currentBytes);
      if (currentLock != null && currentLock.lockId != lock.lockId) {
        // Another device already took over after expiry; never delete its lock.
        return;
      }
      await provider.deleteFile(SyncRemoteLock.remotePath);
    } on Object catch (e, st) {
      _logger.recordError(e, st, context: 'SyncRemoteLockManager.release');
    }
  }

  /// Uploads `notebooks/<notebookId>/manifest.json` conditionally via
  /// [ConditionalSyncRemoteProvider.uploadFileIfMatch] when supported:
  /// - [ifNoneMatch]: creates only if no manifest exists remotely (`If-None-Match: *`).
  /// - [expectedEtag]: updates only if remote ETag still matches (`If-Match`).
  ///
  /// Returns `true` when committed, or `false` when a concurrent update caused
  /// a precondition failure (HTTP 412).
  Future<bool> uploadManifestConditionally({
    required SyncRemoteProvider provider,
    required String manifestPath,
    required Uint8List bytes,
    String? expectedEtag,
    bool ifNoneMatch = false,
  }) async {
    if (provider is ConditionalSyncRemoteProvider) {
      if (ifNoneMatch) {
        return provider.uploadFileIfMatch(
          manifestPath,
          bytes,
          ifNoneMatch: true,
        );
      }
      if (expectedEtag != null && expectedEtag.isNotEmpty) {
        return provider.uploadFileIfMatch(
          manifestPath,
          bytes,
          ifMatchEtag: expectedEtag,
        );
      }
    }
    await provider.uploadFile(manifestPath, bytes);
    return true;
  }

  /// Never-lose-data anti-trash guard: returns the remote relative path of any
  /// surviving page payload (legacy or content-addressed `.ink` OR `.json`)
  /// still present on [provider], or `null` if genuinely absent remotely.
  ///
  /// Short-circuits against [remoteFilePaths] before issuing network probes so
  /// already-listed files never incur redundant downloads.
  Future<String?> findExistingRemotePageArtifact({
    required SyncRemoteProvider provider,
    required String notebookId,
    required String pageId,
    required Set<String> remoteFilePaths,
    ManifestPageEntry? baseEntry,
  }) async {
    final baseInkPath = baseEntry?.inkBlobPath;
    if (baseInkPath != null && remoteFilePaths.contains(baseInkPath)) {
      return baseInkPath;
    }
    final baseSidecarPath = baseEntry?.sidecarBlobPath;
    if (baseSidecarPath != null && remoteFilePaths.contains(baseSidecarPath)) {
      return baseSidecarPath;
    }

    final remoteInkPath = PageStorageService.relativeInkPath(
      notebookId,
      pageId,
    );
    if (remoteFilePaths.contains(remoteInkPath)) {
      return remoteInkPath;
    }

    final remoteSidecarPath = PageStorageService.relativeSidecarPath(
      notebookId,
      pageId,
    );
    if (remoteFilePaths.contains(remoteSidecarPath)) {
      return remoteSidecarPath;
    }

    for (final listed in remoteFilePaths) {
      if (SyncBlobPaths.isRemotePageArtifactPath(
        listed,
        notebookId: notebookId,
        pageId: pageId,
      )) {
        return listed;
      }
    }

    final probePaths = <String>{
      ?baseInkPath,
      ?baseSidecarPath,
      remoteInkPath,
      remoteSidecarPath,
    };
    for (final probe in probePaths) {
      if (await provider.downloadFile(probe) != null) {
        return probe;
      }
    }
    return null;
  }
}
