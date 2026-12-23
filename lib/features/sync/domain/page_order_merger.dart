// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'notebook_manifest.dart';

/// Deterministic outcome of a 3-way page-order merge performed by
/// [PageOrderMerger.merge].
final class PageOrderMergeResult {
  const PageOrderMergeResult({
    required this.orderedPageIds,
    required this.usedRemoteOrder,
    required this.localOrderChanged,
    required this.mergedPageOrderHlc,
  });

  /// Final dense sequence of surviving page IDs (including anchor-placed
  /// insertions from both devices and any newly created conflict copies placed
  /// immediately after their original page).
  final List<String> orderedPageIds;

  /// Whether the remote common-page spine won over the local common-page spine.
  final bool usedRemoteOrder;

  /// Whether [orderedPageIds] differs from the initial local active page order.
  final bool localOrderChanged;

  /// Resulting [HlcTimestamp] to stamp as `pageOrderHlc` on the canonical
  /// merged manifest.
  final HlcTimestamp? mergedPageOrderHlc;
}

/// Pure-Dart, commutative 3-way merger for notebook page order.
///
/// Guarantees:
/// 1. **Single-sided reorder:** if only one device changed the relative order
///    of surviving common pages compared to [base], that device's order wins
///    without artificially bumping `pageOrderHlc`.
/// 2. **Concurrent reorder / missing base:** resolves deterministically via
///    dedicated `pageOrderHlc` first, falling back to
///    [NotebookManifest.compareOrder], and finally to a commutative
///    `pageOrderHash` comparison — so `A->B->A` and `B->A->B` always converge
///    to the exact same order.
/// 3. **Anchor-relative concurrent insertions:** pages added on either side are
///    placed relative to their nearest surviving predecessor spine page (or the
///    head of the notebook when inserted before all spine pages). Runs inserted
///    into the same gap by both devices are ordered deterministically by their
///    first `pageId`, preserving each device's internal run order and making
///    concurrent insertions strictly commutative.
/// 4. **Conflict copies:** newly created conflict copies are inserted
///    immediately after their `originalPageId`.
final class PageOrderMerger {
  const PageOrderMerger._();

  /// Computes the deterministic, commutative merged page order for a notebook.
  static PageOrderMergeResult merge({
    required NotebookManifest? base,
    required NotebookManifest local,
    required NotebookManifest remote,
    required Set<String> survivingLocalIds,
    required Set<String> survivingRemoteIds,
    Map<String, List<String>> newConflictCopiesByOriginal =
        const <String, List<String>>{},
    required String localNodeId,
    required DateTime nowUtc,
    required bool remoteClockSkewed,
  }) {
    final localInitialOrder = local.effectivePageOrder;
    final localSurvivingOrder = <String>[
      for (final id in localInitialOrder)
        if (survivingLocalIds.contains(id)) id,
    ];
    final remoteSurvivingOrder = <String>[
      for (final id in remote.effectivePageOrder)
        if (survivingRemoteIds.contains(id)) id,
    ];

    final commonIds = <String>{
      for (final id in localSurvivingOrder)
        if (survivingRemoteIds.contains(id)) id,
    };

    final baseOrder = base?.effectivePageOrder ?? const <String>[];
    final baseCommon = <String>[
      for (final id in baseOrder)
        if (commonIds.contains(id)) id,
    ];
    final localCommon = <String>[
      for (final id in localSurvivingOrder)
        if (commonIds.contains(id)) id,
    ];
    final remoteCommon = <String>[
      for (final id in remoteSurvivingOrder)
        if (commonIds.contains(id)) id,
    ];

    final (:useRemote, :winnerOrderHlc) = _resolveCommonSpineWinner(
      base: base,
      local: local,
      remote: remote,
      commonIds: commonIds,
      baseCommon: baseCommon,
      localCommon: localCommon,
      remoteCommon: remoteCommon,
      remoteClockSkewed: remoteClockSkewed,
    );

    final spine = useRemote ? remoteCommon : localCommon;
    final spineSet = spine.toSet();

    // Anchor-relative placement of newly inserted (non-common) surviving pages
    // from BOTH sides symmetrically so merge(A, B) == merge(B, A).
    final runsByAnchor = <String?, List<List<String>>>{};
    _collectAnchoredRuns(
      sourceOrder: localSurvivingOrder,
      spineSet: spineSet,
      runsByAnchor: runsByAnchor,
    );
    _collectAnchoredRuns(
      sourceOrder: remoteSurvivingOrder,
      spineSet: spineSet,
      runsByAnchor: runsByAnchor,
    );

    final merged = <String>[];
    final seen = <String>{};

    void appendRunsAt(String? anchor) {
      final runs = runsByAnchor[anchor];
      if (runs == null || runs.isEmpty) return;
      runs.sort((a, b) => a.first.compareTo(b.first));
      for (final run in runs) {
        for (final id in run) {
          if (seen.add(id)) {
            merged.add(id);
          }
        }
      }
    }

    appendRunsAt(null);
    for (final spineId in spine) {
      if (seen.add(spineId)) {
        merged.add(spineId);
      }
      appendRunsAt(spineId);
    }

    // Place newly created conflict copies immediately after their original page
    // (deterministically sorted if multiple conflict copies share an original).
    if (newConflictCopiesByOriginal.isNotEmpty) {
      final sortedOriginals = newConflictCopiesByOriginal.keys.toList()..sort();
      for (final originalId in sortedOriginals) {
        final conflicts = List<String>.from(
          newConflictCopiesByOriginal[originalId]!,
        )..sort();
        var insertAt = merged.indexOf(originalId);
        insertAt = insertAt >= 0 ? insertAt + 1 : merged.length;
        for (final conflictId in conflicts) {
          if (seen.add(conflictId)) {
            merged.insert(insertAt, conflictId);
            insertAt++;
          }
        }
      }
    }

    final effectiveOrderHlc = _clampOrderHlc(
      winnerOrderHlc ??
          HlcTimestamp(
            physicalMs: nowUtc.toUtc().millisecondsSinceEpoch,
            logical: 0,
            nodeId: localNodeId,
          ),
      maxUtcMs: nowUtc.toUtc().millisecondsSinceEpoch,
      clamp: remoteClockSkewed && useRemote,
    );

    return PageOrderMergeResult(
      orderedPageIds: List<String>.unmodifiable(merged),
      usedRemoteOrder: useRemote,
      localOrderChanged: !_listEquals(merged, localInitialOrder),
      mergedPageOrderHlc: effectiveOrderHlc,
    );
  }

  /// Stamps `pageOrder` and `pageOrderHlc` onto a freshly built local manifest,
  /// preserving [prior]'s `pageOrderHlc` untouched whenever the page order has
  /// not changed so non-order edits never inflate order priority.
  static NotebookManifest stampLocalOrderMetadata({
    required NotebookManifest raw,
    required NotebookManifest? prior,
    required String nodeId,
  }) {
    final normalizedPages = raw.normalizedOrderedPages;
    final currentOrder = <String>[
      for (final entry in normalizedPages) entry.id,
    ];
    final withOrder = raw.copyWith(
      pageOrder: currentOrder,
      pages: normalizedPages,
    );

    final latestMs = withOrder.latestTimestampUtcMs;
    if (prior != null && withOrder.pageOrderHash == prior.pageOrderHash) {
      final preservedHlc =
          prior.pageOrderHlc ??
          prior.hlc ??
          HlcTimestamp(
            physicalMs: prior.latestTimestampUtcMs,
            logical: 0,
            nodeId: nodeId,
          );
      return withOrder.copyWith(pageOrderHlc: preservedHlc);
    }

    final nextOrderHlc = HlcTimestamp.tick(
      nowUtcMs: latestMs,
      nodeId: nodeId,
      previous: prior?.pageOrderHlc,
    );
    return withOrder.copyWith(pageOrderHlc: nextOrderHlc);
  }

  static ({bool useRemote, HlcTimestamp? winnerOrderHlc})
  _resolveCommonSpineWinner({
    required NotebookManifest? base,
    required NotebookManifest local,
    required NotebookManifest remote,
    required Set<String> commonIds,
    required List<String> baseCommon,
    required List<String> localCommon,
    required List<String> remoteCommon,
    required bool remoteClockSkewed,
  }) {
    final remoteHlc = remoteClockSkewed ? null : remote.pageOrderHlc;
    final localHlc = local.pageOrderHlc;

    if (_listEquals(localCommon, remoteCommon)) {
      return (useRemote: false, winnerOrderHlc: _maxHlc(localHlc, remoteHlc));
    }

    if (remoteClockSkewed) {
      return (useRemote: false, winnerOrderHlc: localHlc);
    }

    if (base != null && baseCommon.length == commonIds.length) {
      final localChanged = !_listEquals(localCommon, baseCommon);
      final remoteChanged = !_listEquals(remoteCommon, baseCommon);
      if (!localChanged && remoteChanged) {
        return (useRemote: true, winnerOrderHlc: remoteHlc ?? localHlc);
      }
      if (localChanged && !remoteChanged) {
        return (useRemote: false, winnerOrderHlc: localHlc ?? remoteHlc);
      }
    }

    final remoteWins = _compareOrderPriority(remote, local) > 0;
    return (
      useRemote: remoteWins,
      winnerOrderHlc: remoteWins
          ? (remoteHlc ?? localHlc)
          : (localHlc ?? remoteHlc),
    );
  }

  /// Commutative comparator between [a] and [b]'s page-order priority:
  /// 1. Dedicated `pageOrderHlc` (with graceful legacy fallback when one side
  ///    lacks `pageOrderHlc` via `hlc` / `latestTimestampUtcMs`).
  /// 2. [NotebookManifest.compareOrder] when both lack `pageOrderHlc` or tie.
  /// 3. Commutative `pageOrderHash` lexicographical tie-breaker so equal
  ///    timestamps always converge identically regardless of sync direction.
  static int _compareOrderPriority(NotebookManifest a, NotebookManifest b) {
    if (a.pageOrderHlc != null || b.pageOrderHlc != null) {
      final orderHlcCmp = HlcTimestamp.compareOptional(
        a: a.pageOrderHlc ?? a.hlc,
        fallbackMsA: a.latestTimestampUtcMs,
        b: b.pageOrderHlc ?? b.hlc,
        fallbackMsB: b.latestTimestampUtcMs,
      );
      if (orderHlcCmp != 0) return orderHlcCmp;
    }

    final manifestCmp = NotebookManifest.compareOrder(a, b);
    if (manifestCmp != 0) return manifestCmp;

    return a.pageOrderHash.compareTo(b.pageOrderHash);
  }

  static void _collectAnchoredRuns({
    required List<String> sourceOrder,
    required Set<String> spineSet,
    required Map<String?, List<List<String>>> runsByAnchor,
  }) {
    String? currentAnchor;
    var currentRun = <String>[];

    void flushRun() {
      if (currentRun.isEmpty) return;
      runsByAnchor
          .putIfAbsent(currentAnchor, () => <List<String>>[])
          .add(currentRun);
      currentRun = <String>[];
    }

    for (final id in sourceOrder) {
      if (spineSet.contains(id)) {
        flushRun();
        currentAnchor = id;
      } else {
        currentRun.add(id);
      }
    }
    flushRun();
  }

  static HlcTimestamp? _maxHlc(HlcTimestamp? a, HlcTimestamp? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.compareTo(b) >= 0 ? a : b;
  }

  static HlcTimestamp _clampOrderHlc(
    HlcTimestamp value, {
    required int maxUtcMs,
    required bool clamp,
  }) {
    if (!clamp || value.physicalMs <= maxUtcMs) {
      return value;
    }
    return HlcTimestamp(
      physicalMs: maxUtcMs < 0 ? 0 : maxUtcMs,
      logical: value.logical,
      nodeId: value.nodeId,
    );
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
