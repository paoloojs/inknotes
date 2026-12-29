// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';

import 'package:path/path.dart' as p;

import '../../../shared/platform/app_directories.dart';

/// Persistent deletion marker for a reusable element so permanent deletions
/// propagate across offline devices without resurrecting on subsequent syncs.
final class ElementTombstone {
  static const int currentSchemaVersion = 1;
  static const Duration defaultRetention = Duration(days: 90);

  const ElementTombstone({
    this.schemaVersion = currentSchemaVersion,
    required this.elementId,
    required this.deletedAtUtcMs,
    required this.deviceId,
  });

  final int schemaVersion;
  final String elementId;
  final int deletedAtUtcMs;
  final String deviceId;

  DateTime get deletedAtUtc =>
      DateTime.fromMillisecondsSinceEpoch(deletedAtUtcMs, isUtc: true);

  bool isExpiredAt(DateTime nowUtc, {Duration retention = defaultRetention}) {
    final nowMs = nowUtc.toUtc().millisecondsSinceEpoch;
    return (nowMs - deletedAtUtcMs) > retention.inMilliseconds;
  }

  static int compareOrder(ElementTombstone a, ElementTombstone b) {
    final byTime = a.deletedAtUtcMs.compareTo(b.deletedAtUtcMs);
    if (byTime != 0) return byTime;
    return a.deviceId.compareTo(b.deviceId);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': schemaVersion,
    'elementId': elementId,
    'deletedAtUtcMs': deletedAtUtcMs,
    'deletedAt': deletedAtUtc.toIso8601String(),
    'deviceId': deviceId,
  };

  String encodeJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  static ElementTombstone fromJson(Map<String, Object?> json) {
    final rawSchema = json['schemaVersion'];
    final schemaVersion = rawSchema is int
        ? rawSchema
        : (rawSchema is num && rawSchema.isFinite ? rawSchema.toInt() : 1);
    if (schemaVersion < 1) {
      throw FormatException(
        'Invalid element tombstone schemaVersion: $schemaVersion',
      );
    }

    final rawId = json['elementId'];
    if (rawId is! String || !isValidElementTombstoneId(rawId)) {
      throw FormatException('Invalid element tombstone elementId: "$rawId"');
    }

    final rawDeletedMs = json['deletedAtUtcMs'];
    int? deletedAtUtcMs;
    if (rawDeletedMs is int) {
      deletedAtUtcMs = rawDeletedMs;
    } else if (rawDeletedMs is num && rawDeletedMs.isFinite) {
      deletedAtUtcMs = rawDeletedMs.toInt();
    } else if (json['deletedAt'] is String) {
      deletedAtUtcMs = DateTime.tryParse(json['deletedAt']! as String)
          ?.toUtc()
          .millisecondsSinceEpoch;
    }
    if (deletedAtUtcMs == null || deletedAtUtcMs < 0) {
      throw FormatException(
        'Invalid element tombstone timestamp for "$rawId".',
      );
    }

    final rawDevice = json['deviceId'];
    final deviceId = (rawDevice is String && rawDevice.trim().isNotEmpty)
        ? rawDevice.trim()
        : 'unknown';

    return ElementTombstone(
      schemaVersion: schemaVersion,
      elementId: rawId,
      deletedAtUtcMs: deletedAtUtcMs,
      deviceId: deviceId,
    );
  }

  static final RegExp _windowsIllegalChars = RegExp(r'[*?"<>|:]');

  static bool isValidElementTombstoneId(String id) {
    if (id.isEmpty ||
        id.trim() != id ||
        id == '.' ||
        id == '..' ||
        id.contains('..') ||
        id.contains('/') ||
        id.contains(r'\') ||
        id.contains('\u0000') ||
        _windowsIllegalChars.hasMatch(id) ||
        id.toLowerCase().contains('.sqlite')) {
      return false;
    }
    try {
      final normalized = AppDirectories.validateSingleSegment(
        id,
        label: 'elementId',
      );
      return normalized == id && !normalized.contains('/');
    } on FormatException {
      return false;
    }
  }
}

/// Result of loading `<root>/sync_elements_tombstones.json`.
final class ElementsTombstoneLoadResult {
  const ElementsTombstoneLoadResult({
    required this.tombstones,
    this.wasCorrupted = false,
    this.quarantinedFilePath,
    this.corruptionReason,
    this.skippedEntriesCount = 0,
  });

  final Map<String, ElementTombstone> tombstones;
  final bool wasCorrupted;
  final String? quarantinedFilePath;
  final String? corruptionReason;
  final int skippedEntriesCount;

  String? get quarantinedFileName =>
      quarantinedFilePath != null ? p.basename(quarantinedFilePath!) : null;
}
