// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors

/// Pure-Dart, isolate-safe Hybrid Logical Clock (HLC) timestamp providing
/// deterministic total ordering across offline devices even when physical
/// clocks tie or drift.
final class HlcTimestamp implements Comparable<HlcTimestamp> {
  const HlcTimestamp({
    required this.physicalMs,
    this.logical = 0,
    required this.nodeId,
  }) : assert(physicalMs >= 0, 'physicalMs must be non-negative'),
       assert(logical >= 0, 'logical must be non-negative');

  final int physicalMs;
  final int logical;
  final String nodeId;

  DateTime get physicalUtc =>
      DateTime.fromMillisecondsSinceEpoch(physicalMs, isUtc: true);

  /// Generates a strictly monotonic local HLC tick given current wall-clock
  /// [nowUtcMs], local [nodeId], and optional [previous] HLC.
  factory HlcTimestamp.tick({
    required int nowUtcMs,
    required String nodeId,
    HlcTimestamp? previous,
  }) {
    final safeNow = nowUtcMs < 0 ? 0 : nowUtcMs;
    final cleanNode = nodeId.trim().isEmpty ? 'unknown' : nodeId.trim();
    if (previous == null || safeNow > previous.physicalMs) {
      return HlcTimestamp(physicalMs: safeNow, logical: 0, nodeId: cleanNode);
    }
    return HlcTimestamp(
      physicalMs: previous.physicalMs,
      logical: previous.logical + 1,
      nodeId: cleanNode,
    );
  }

  /// Advances a local HLC upon observing a [remote] HLC timestamp, optionally
  /// clamping [remote.physicalMs] to [maxPhysicalMs] so future clock skew
  /// cannot poison the local logical clock.
  factory HlcTimestamp.receive({
    required int nowUtcMs,
    required String nodeId,
    required HlcTimestamp remote,
    HlcTimestamp? local,
    int? maxPhysicalMs,
  }) {
    final safeNow = nowUtcMs < 0 ? 0 : nowUtcMs;
    final cleanNode = nodeId.trim().isEmpty ? 'unknown' : nodeId.trim();
    final clampedRemotePhys =
        maxPhysicalMs != null && remote.physicalMs > maxPhysicalMs
        ? (maxPhysicalMs < 0 ? 0 : maxPhysicalMs)
        : remote.physicalMs;
    final localPhys = local?.physicalMs ?? 0;

    var maxPhys = safeNow;
    if (localPhys > maxPhys) maxPhys = localPhys;
    if (clampedRemotePhys > maxPhys) maxPhys = clampedRemotePhys;

    final int nextLogical;
    if (local != null && maxPhys == localPhys && maxPhys == clampedRemotePhys) {
      final maxL = local.logical > remote.logical
          ? local.logical
          : remote.logical;
      nextLogical = maxL + 1;
    } else if (local != null && maxPhys == localPhys) {
      nextLogical = local.logical + 1;
    } else if (maxPhys == clampedRemotePhys) {
      nextLogical = remote.logical + 1;
    } else {
      nextLogical = 0;
    }

    return HlcTimestamp(
      physicalMs: maxPhys,
      logical: nextLogical,
      nodeId: cleanNode,
    );
  }

  /// Deterministic total order: `physicalMs` -> `logical` -> `nodeId`.
  @override
  int compareTo(HlcTimestamp other) {
    final physCmp = physicalMs.compareTo(other.physicalMs);
    if (physCmp != 0) return physCmp;
    final logCmp = logical.compareTo(other.logical);
    if (logCmp != 0) return logCmp;
    return nodeId.compareTo(other.nodeId);
  }

  /// Compares two optional HLC timestamps with backwards-compatible fallback to
  /// legacy UTC millisecond timestamps ([fallbackMsA] vs [fallbackMsB]) when
  /// either side lacks HLC metadata.
  static int compareOptional({
    required HlcTimestamp? a,
    required int fallbackMsA,
    required HlcTimestamp? b,
    required int fallbackMsB,
  }) {
    if (a != null && b != null) {
      return a.compareTo(b);
    }
    final physA = a?.physicalMs ?? fallbackMsA;
    final physB = b?.physicalMs ?? fallbackMsB;
    final physCmp = physA.compareTo(physB);
    if (physCmp != 0) return physCmp;
    if (a != null && a.logical > 0) return 1;
    if (b != null && b.logical > 0) return -1;
    return 0;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'physicalMs': physicalMs,
    'logical': logical,
    'nodeId': nodeId,
  };

  static HlcTimestamp? tryFromJson(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final rawPhys = raw['physicalMs'];
    final int? phys;
    if (rawPhys is int) {
      phys = rawPhys;
    } else if (rawPhys is num && rawPhys.isFinite) {
      phys = rawPhys.toInt();
    } else {
      phys = null;
    }
    if (phys == null || phys < 0) return null;

    final rawLogical = raw['logical'];
    final int logical;
    if (rawLogical is int) {
      logical = rawLogical;
    } else if (rawLogical is num && rawLogical.isFinite) {
      logical = rawLogical.toInt();
    } else {
      logical = 0;
    }
    if (logical < 0) return null;

    final rawNode = raw['nodeId'];
    final nodeId = (rawNode is String && rawNode.trim().isNotEmpty)
        ? rawNode.trim()
        : 'unknown';

    return HlcTimestamp(physicalMs: phys, logical: logical, nodeId: nodeId);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HlcTimestamp &&
          other.physicalMs == physicalMs &&
          other.logical == logical &&
          other.nodeId == nodeId;

  @override
  int get hashCode => Object.hash(physicalMs, logical, nodeId);

  @override
  String toString() => 'HlcTimestamp($physicalMs:$logical@$nodeId)';
}
