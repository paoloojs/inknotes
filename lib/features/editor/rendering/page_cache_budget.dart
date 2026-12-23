// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:collection';

import 'page_ink_cache.dart';

/// LRU memory budget registry coordinating cached [ui.Picture] snapshots across
/// [PageInkCache] instances so large notebooks (50–300 pages) keep RAM bounded
/// by evicting off-screen page pictures once [maxCachedPages] is exceeded.
final class PageCacheBudget {
  PageCacheBudget({this.maxCachedPages = defaultMaxCachedPages})
    : assert(maxCachedPages >= 1, 'maxCachedPages must be >= 1');

  /// Default cap of simultaneously cached page `ui.Picture` pairs in memory.
  static const int defaultMaxCachedPages = 12;

  /// Shared application-wide budget used by editor pages unless overridden.
  static final PageCacheBudget shared = PageCacheBudget();

  final int maxCachedPages;
  final LinkedHashMap<PageInkCache, bool> _lru =
      LinkedHashMap<PageInkCache, bool>();
  final Set<PageInkCache> _pinned = <PageInkCache>{};
  int _evictionCount = 0;

  int get cachedCount => _lru.length;
  int get evictionCount => _evictionCount;

  /// Pins [cache] (e.g. currently visible page) so LRU eviction skips it.
  void pin(PageInkCache cache) => _pinned.add(cache);

  /// Unpins [cache] and runs eviction if over budget.
  void unpin(PageInkCache cache) {
    if (_pinned.remove(cache)) {
      evictIfNeeded();
    }
  }

  /// Replaces the pinned set (e.g. active page window) and evicts excess entries.
  void setPinnedCaches(Iterable<PageInkCache> caches) {
    _pinned
      ..clear()
      ..addAll(caches);
    evictIfNeeded();
  }

  /// Marks [cache] as most-recently-used and evicts oldest unpinned caches
  /// beyond [maxCachedPages].
  void touch(PageInkCache cache) {
    _lru.remove(cache);
    _lru[cache] = true;
    evictIfNeeded();
  }

  /// Removes [cache] from the LRU registry without invoking eviction callbacks
  /// (called when the cache itself is invalidated or disposed).
  void unregister(PageInkCache cache) {
    _lru.remove(cache);
    _pinned.remove(cache);
  }

  /// Evicts oldest unpinned entries until [cachedCount] <= [maxCachedPages].
  void evictIfNeeded() {
    if (_lru.length <= maxCachedPages) return;
    final toEvict = <PageInkCache>[];
    for (final entry in _lru.keys) {
      if (_lru.length - toEvict.length <= maxCachedPages) break;
      if (_pinned.contains(entry)) continue;
      toEvict.add(entry);
    }
    for (final cache in toEvict) {
      _lru.remove(cache);
      cache.evictFromBudget();
      _evictionCount++;
    }
  }

  /// Evicts and clears all tracked caches (primarily useful in unit tests).
  void clear() {
    final entries = _lru.keys.toList(growable: false);
    _lru.clear();
    _pinned.clear();
    for (final cache in entries) {
      cache.evictFromBudget();
    }
  }
}
