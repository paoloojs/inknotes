// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../models/geometry.dart';
import '../models/stroke.dart';
import 'spatial_index.dart';

/// Pure Dart QuadTree spatial index for O(log N) stroke queries and hit-testing.
final class QuadTreeSpatialIndex implements SpatialIndex {
  QuadTreeSpatialIndex({
    Rect2D bounds = const Rect2D(-2000, -2000, 6000, 8000),
    this.maxItemsPerNode = 12,
    this.maxDepth = 7,
  }) : _root = _QuadNode(bounds: bounds, depth: 0);

  final int maxItemsPerNode;
  final int maxDepth;
  final Map<String, Stroke> _byId = <String, Stroke>{};
  _QuadNode _root;

  static bool _containsRect(Rect2D outer, Rect2D inner) =>
      inner.left >= outer.left &&
      inner.top >= outer.top &&
      inner.right <= outer.right &&
      inner.bottom <= outer.bottom;

  @override
  void insert(Stroke stroke) {
    if (_byId.containsKey(stroke.id)) {
      remove(stroke.id);
    }
    _byId[stroke.id] = stroke;
    if (!stroke.isEmpty && !_containsRect(_root.bounds, stroke.bounds)) {
      // Expand root bounds when any part of a stroke extends outside the
      // current root (supporting arbitrary negative and positive coordinates).
      final expanded = _root.bounds.union(stroke.bounds).inflate(1000);
      _root = _QuadNode(bounds: expanded, depth: 0);
      for (final s in _byId.values) {
        _insertIntoNode(_root, s);
      }
      return;
    }
    _insertIntoNode(_root, stroke);
  }

  @override
  void remove(String strokeId) {
    final existing = _byId.remove(strokeId);
    if (existing == null) return;
    _removeFromNode(_root, strokeId, existing.bounds);
  }

  @override
  void rebuild(Iterable<Stroke> strokes) {
    _byId.clear();
    var bounds = _root.bounds;
    var expanded = false;
    final list = strokes.toList(growable: false);
    for (final s in list) {
      _byId[s.id] = s;
      if (!s.isEmpty && !_containsRect(bounds, s.bounds)) {
        bounds = bounds.union(s.bounds);
        expanded = true;
      }
    }
    if (expanded) {
      bounds = bounds.inflate(500);
    }
    _root = _QuadNode(bounds: bounds, depth: 0);
    for (final s in list) {
      _insertIntoNode(_root, s);
    }
  }

  @override
  void clear() {
    _byId.clear();
    _root = _QuadNode(bounds: _root.bounds, depth: 0);
  }

  @override
  List<Stroke> queryRect(Rect2D region) {
    final seen = <String>{};
    final out = <Stroke>[];
    _queryNode(_root, region, seen, out);
    return out;
  }

  @override
  List<Stroke> hitTestPoint(Vec2 point, double radius) {
    final queryBox = Rect2D.fromCenter(point, radius, radius);
    final candidates = queryRect(queryBox);
    final hits = <Stroke>[];

    for (final stroke in candidates) {
      final threshold = radius + stroke.style.maxRadius;
      final thresholdSq = threshold * threshold;
      if (_strokeHitsPoint(stroke, point, thresholdSq)) {
        hits.add(stroke);
      }
    }
    return hits;
  }

  @override
  List<Stroke> hitTestSegment(Vec2 from, Vec2 to, double radius) {
    final queryBox = Rect2D.fromPoints(from, to).inflate(radius);
    final candidates = queryRect(queryBox);
    final hits = <Stroke>[];

    for (final stroke in candidates) {
      final threshold = radius + stroke.style.maxRadius;
      final thresholdSq = threshold * threshold;
      if (_strokeHitsSegment(stroke, from, to, thresholdSq)) {
        hits.add(stroke);
      }
    }
    return hits;
  }

  bool _strokeHitsPoint(Stroke stroke, Vec2 point, double thresholdSq) {
    final pts = stroke.points;
    if (pts.isEmpty) return false;
    if (pts.length == 1) {
      return pts.first.position.distanceSquaredTo(point) <= thresholdSq;
    }
    for (var i = 0; i < pts.length - 1; i++) {
      final dSq = GeometryUtils.pointToSegmentDistanceSquared(
        point,
        pts[i].position,
        pts[i + 1].position,
      );
      if (dSq <= thresholdSq) return true;
    }
    return false;
  }

  bool _strokeHitsSegment(
    Stroke stroke,
    Vec2 from,
    Vec2 to,
    double thresholdSq,
  ) {
    final pts = stroke.points;
    if (pts.isEmpty) return false;
    if (pts.length == 1) {
      final dSq = GeometryUtils.pointToSegmentDistanceSquared(
        pts.first.position,
        from,
        to,
      );
      return dSq <= thresholdSq;
    }
    for (var i = 0; i < pts.length - 1; i++) {
      final dSq = GeometryUtils.segmentToSegmentDistanceSquared(
        from,
        to,
        pts[i].position,
        pts[i + 1].position,
      );
      if (dSq <= thresholdSq) return true;
    }
    return false;
  }

  /// Total node count in the tree (diagnostic helper for spatial compactness
  /// verification).
  int get nodeCount => _countNodes(_root);

  int _countNodes(_QuadNode node) {
    var count = 1;
    final children = node.children;
    if (children != null) {
      for (final c in children) {
        count += _countNodes(c);
      }
    }
    return count;
  }

  _QuadNode? _singleOverlappingChild(_QuadNode node, Rect2D bounds) {
    final children = node.children;
    if (children == null) return null;
    _QuadNode? match;
    for (final child in children) {
      if (child.bounds.overlaps(bounds)) {
        if (match != null) return null; // Spans >= 2 quadrants: keep in parent.
        match = child;
      }
    }
    return match;
  }

  void _insertIntoNode(_QuadNode node, Stroke stroke) {
    if (!node.bounds.overlaps(stroke.bounds)) return;

    if (node.children == null) {
      node.items.add(stroke);
      if (node.items.length > maxItemsPerNode && node.depth < maxDepth) {
        _subdivide(node);
      }
      return;
    }

    final singleChild = _singleOverlappingChild(node, stroke.bounds);
    if (singleChild != null) {
      _insertIntoNode(singleChild, stroke);
    } else {
      node.items.add(stroke);
    }
  }

  void _subdivide(_QuadNode node) {
    final b = node.bounds;
    final midX = (b.left + b.right) * 0.5;
    final midY = (b.top + b.bottom) * 0.5;
    final nextDepth = node.depth + 1;

    node.children = <_QuadNode>[
      _QuadNode(bounds: Rect2D(b.left, b.top, midX, midY), depth: nextDepth),
      _QuadNode(bounds: Rect2D(midX, b.top, b.right, midY), depth: nextDepth),
      _QuadNode(bounds: Rect2D(b.left, midY, midX, b.bottom), depth: nextDepth),
      _QuadNode(
        bounds: Rect2D(midX, midY, b.right, b.bottom),
        depth: nextDepth,
      ),
    ];

    final existing = List<Stroke>.of(node.items);
    node.items.clear();
    for (final s in existing) {
      final singleChild = _singleOverlappingChild(node, s.bounds);
      if (singleChild != null) {
        _insertIntoNode(singleChild, s);
      } else {
        node.items.add(s);
      }
    }
  }

  void _removeFromNode(_QuadNode node, String strokeId, Rect2D bounds) {
    if (!node.bounds.overlaps(bounds)) return;
    node.items.removeWhere((s) => s.id == strokeId);
    final children = node.children;
    if (children == null) return;
    for (final child in children) {
      _removeFromNode(child, strokeId, bounds);
    }
  }

  void _queryNode(
    _QuadNode node,
    Rect2D region,
    Set<String> seen,
    List<Stroke> out,
  ) {
    if (!node.bounds.overlaps(region)) return;
    for (final s in node.items) {
      if (s.bounds.overlaps(region) && seen.add(s.id)) {
        out.add(s);
      }
    }
    final children = node.children;
    if (children == null) return;
    for (final child in children) {
      _queryNode(child, region, seen, out);
    }
  }
}

final class _QuadNode {
  _QuadNode({required this.bounds, required this.depth});

  final Rect2D bounds;
  final int depth;
  final List<Stroke> items = <Stroke>[];
  List<_QuadNode>? children;
}
