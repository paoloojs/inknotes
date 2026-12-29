// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../../../core/document_model/document_model.dart';
import '../../../core/ink_engine/ink_engine.dart';

/// Lightweight metadata entry stored inside `<root>/elements/index.json`.
final class ReusableElementMetadata {
  ReusableElementMetadata({
    required this.id,
    required this.title,
    this.category = ReusableElement.defaultCategory,
    Iterable<String> tags = const <String>[],
    required this.createdAt,
    required this.updatedAt,
    required double width,
    required double height,
    this.strokeCount = 0,
    this.objectCount = 0,
  }) : width = width.isFinite && width >= 1.0 ? width : 1.0,
       height = height.isFinite && height >= 1.0 ? height : 1.0,
       tags = List<String>.unmodifiable(ReusableElement.normalizeTags(tags));

  final String id;
  final String title;
  final String category;
  final List<String> tags;
  final DateTime createdAt;
  final DateTime updatedAt;
  final double width;
  final double height;
  final int strokeCount;
  final int objectCount;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'title': title,
    'category': category,
    'tags': tags,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'width': width,
    'height': height,
    'strokeCount': strokeCount,
    'objectCount': objectCount,
  };

  static ReusableElementMetadata? fromJson(Map<String, Object?> json) {
    final rawId = json['id'];
    if (rawId is! String || rawId.trim().isEmpty) return null;
    final id = rawId.trim();

    final rawTitle = json['title'];
    final title = rawTitle is String && rawTitle.trim().isNotEmpty
        ? rawTitle.trim()
        : 'Untitled';

    final rawCategory = json['category'];
    final category = ReusableElement.normalizeCategory(
      rawCategory is String ? rawCategory : null,
    );

    final rawTags = json['tags'];
    final parsedTags = <String>[];
    if (rawTags is List<Object?>) {
      for (final entry in rawTags) {
        if (entry is String) {
          parsedTags.add(entry);
        }
      }
    }

    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final rawCreated = json['createdAt'];
    final createdAt =
        (rawCreated is String ? DateTime.tryParse(rawCreated) : null)
            ?.toUtc() ??
        epoch;
    final rawUpdated = json['updatedAt'];
    final updatedAt =
        (rawUpdated is String ? DateTime.tryParse(rawUpdated) : null)
            ?.toUtc() ??
        createdAt;

    final rawWidthField = json['width'];
    final rawHeightField = json['height'];
    final rawWidth = rawWidthField is num ? rawWidthField.toDouble() : null;
    final rawHeight = rawHeightField is num ? rawHeightField.toDouble() : null;
    final width = (rawWidth != null && rawWidth.isFinite && rawWidth >= 1.0)
        ? rawWidth
        : ReusableElement.defaultEmptyWidth;
    final height = (rawHeight != null && rawHeight.isFinite && rawHeight >= 1.0)
        ? rawHeight
        : ReusableElement.defaultEmptyHeight;

    final rawStrokeCount = json['strokeCount'];
    final strokeCount = (rawStrokeCount is num && rawStrokeCount.isFinite)
        ? math.max(0, rawStrokeCount.toInt())
        : 0;
    final rawObjectCount = json['objectCount'];
    final objectCount = (rawObjectCount is num && rawObjectCount.isFinite)
        ? math.max(0, rawObjectCount.toInt())
        : 0;

    return ReusableElementMetadata(
      id: id,
      title: title,
      category: category,
      tags: parsedTags,
      createdAt: createdAt,
      updatedAt: updatedAt,
      width: width,
      height: height,
      strokeCount: strokeCount,
      objectCount: objectCount,
    );
  }
}

/// Reusable vector sticker/snippet combining normalized [Stroke]s and
/// [PageObject]s relative to its `(0, 0)` top-left bounding box origin.
final class ReusableElement {
  ReusableElement({
    required this.id,
    required this.title,
    String category = defaultCategory,
    Iterable<String> tags = const <String>[],
    required this.createdAt,
    required this.updatedAt,
    required double width,
    required double height,
    Iterable<Stroke> strokes = const <Stroke>[],
    Iterable<PageObject> objects = const <PageObject>[],
  }) : category = normalizeCategory(category),
       width = width.isFinite && width >= 1.0 ? width : 1.0,
       height = height.isFinite && height >= 1.0 ? height : 1.0,
       tags = List<String>.unmodifiable(normalizeTags(tags)),
       strokes = List<Stroke>.unmodifiable(strokes),
       objects = List<PageObject>.unmodifiable(objects);

  static const String defaultCategory = 'General';
  static const double defaultEmptyWidth = 120.0;
  static const double defaultEmptyHeight = 80.0;
  static const int objectsFormatVersion = 1;
  static const Uuid _uuid = Uuid();

  final String id;
  final String title;
  final String category;
  final List<String> tags;
  final DateTime createdAt;
  final DateTime updatedAt;
  final double width;
  final double height;
  final List<Stroke> strokes;
  final List<PageObject> objects;

  int get strokeCount => strokes.length;
  int get objectCount => objects.length;
  bool get isEmpty => strokes.isEmpty && objects.isEmpty;
  bool get isNotEmpty => !isEmpty;
  Rect2D get bounds => Rect2D(0.0, 0.0, width, height);

  ReusableElementMetadata get metadata => ReusableElementMetadata(
    id: id,
    title: title,
    category: category,
    tags: tags,
    createdAt: createdAt,
    updatedAt: updatedAt,
    width: width,
    height: height,
    strokeCount: strokeCount,
    objectCount: objectCount,
  );

  /// Trims [raw] and falls back to [fallback] if blank.
  static String normalizeTitle(String raw, {String fallback = 'Untitled'}) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? fallback : trimmed;
  }

  /// Trims [raw] and falls back to [defaultCategory] (`'General'`) if blank.
  static String normalizeCategory(String? raw) {
    final trimmed = raw?.trim() ?? '';
    return trimmed.isEmpty ? defaultCategory : trimmed;
  }

  /// Trims tags, drops blanks, and deduplicates case-insensitively while
  /// preserving the first seen casing and order.
  static List<String> normalizeTags(Iterable<String> rawTags) {
    final seenLower = <String>{};
    final result = <String>[];
    for (final raw in rawTags) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final lower = trimmed.toLowerCase();
      if (seenLower.add(lower)) {
        result.add(trimmed);
      }
    }
    return result;
  }

  /// Creates a normalized [ReusableElement] from a page selection of [strokes]
  /// and [objects], shifting all geometry so its union bounding box starts at
  /// `(0, 0)`.
  factory ReusableElement.fromSelection({
    required String id,
    required String title,
    String category = defaultCategory,
    Iterable<String> tags = const <String>[],
    Iterable<Stroke> strokes = const <Stroke>[],
    Iterable<PageObject> objects = const <PageObject>[],
    DateTime? now,
  }) {
    final timestamp = (now ?? DateTime.now()).toUtc();
    final nonEmptyStrokes = <Stroke>[
      for (final s in strokes)
        if (!s.isEmpty) s,
    ];
    final objList = List<PageObject>.of(objects);

    var hasBounds = false;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    void includeRect(Rect2D rect) {
      hasBounds = true;
      if (rect.left < minX) minX = rect.left;
      if (rect.top < minY) minY = rect.top;
      if (rect.right > maxX) maxX = rect.right;
      if (rect.bottom > maxY) maxY = rect.bottom;
    }

    for (final stroke in nonEmptyStrokes) {
      includeRect(stroke.bounds);
    }
    for (final obj in objList) {
      includeRect(obj.rotatedBounds);
    }

    final normalizedTitle = normalizeTitle(title);
    final normalizedCategory = normalizeCategory(category);
    final normalizedTags = normalizeTags(tags);

    if (!hasBounds) {
      return ReusableElement(
        id: id,
        title: normalizedTitle,
        category: normalizedCategory,
        tags: normalizedTags,
        createdAt: timestamp,
        updatedAt: timestamp,
        width: defaultEmptyWidth,
        height: defaultEmptyHeight,
      );
    }

    final shift = Transform2D.translation(-minX, -minY);
    final normalizedStrokes = <Stroke>[
      for (final stroke in nonEmptyStrokes) stroke.transformed(shift),
    ];
    final normalizedObjects = <PageObject>[
      for (final obj in objList)
        obj.copyWithRect(x: obj.x - minX, y: obj.y - minY),
    ];

    return ReusableElement(
      id: id,
      title: normalizedTitle,
      category: normalizedCategory,
      tags: normalizedTags,
      createdAt: timestamp,
      updatedAt: timestamp,
      width: math.max(1.0, maxX - minX),
      height: math.max(1.0, maxY - minY),
      strokes: normalizedStrokes,
      objects: normalizedObjects,
    );
  }

  /// Instantiates a fresh copy of this element centered at [center] in page
  /// coordinates, assigning newly generated unique IDs and monotonic `zIndex`
  /// values starting at [startZIndex].
  ({List<Stroke> strokes, List<PageObject> objects}) instantiateAt({
    required Vec2 center,
    int startZIndex = 0,
    String Function()? idGenerator,
  }) {
    final nextId = idGenerator ?? _uuid.v4;
    final dx = center.x - width * 0.5;
    final dy = center.y - height * 0.5;
    final shift = Transform2D.translation(dx, dy);

    final instantiatedStrokes = <Stroke>[
      for (var i = 0; i < strokes.length; i++)
        strokes[i]
            .transformed(shift)
            .copyWith(id: nextId(), zIndex: startZIndex + i),
    ];

    final instantiatedObjects = <PageObject>[
      for (var i = 0; i < objects.length; i++)
        _withObjectZIndex(
          objects[i]
              .copyWithRect(x: objects[i].x + dx, y: objects[i].y + dy)
              .copyWithId(nextId()),
          startZIndex + i,
        ),
    ];

    return (strokes: instantiatedStrokes, objects: instantiatedObjects);
  }

  ReusableElement copyWith({
    String? id,
    String? title,
    String? category,
    Iterable<String>? tags,
    DateTime? createdAt,
    DateTime? updatedAt,
    double? width,
    double? height,
    Iterable<Stroke>? strokes,
    Iterable<PageObject>? objects,
  }) => ReusableElement(
    id: id ?? this.id,
    title: title ?? this.title,
    category: category ?? this.category,
    tags: tags ?? this.tags,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    width: width ?? this.width,
    height: height ?? this.height,
    strokes: strokes ?? this.strokes,
    objects: objects ?? this.objects,
  );

  Map<String, Object?> toIndexJson() => metadata.toJson();

  static ReusableElementMetadata? fromIndexJson(Map<String, Object?> json) =>
      ReusableElementMetadata.fromJson(json);

  Map<String, Object?> objectsToJson() => <String, Object?>{
    'version': objectsFormatVersion,
    'objects': <Map<String, Object?>>[for (final obj in objects) obj.toJson()],
  };

  static List<PageObject> objectsFromJson(Map<String, Object?> json) {
    final rawObjects = json['objects'];
    if (rawObjects is! List<Object?>) return const <PageObject>[];
    final parsed = <PageObject>[];
    for (final entry in rawObjects) {
      if (entry is! Map<String, Object?>) continue;
      try {
        final obj = PageObject.fromJson(entry);
        if (obj != null) parsed.add(obj);
      } on Object {
        // Intentional: isolate malformed object entries so valid objects inside
        // a reusable element still load cleanly.
      }
    }
    return parsed;
  }

  static PageObject _withObjectZIndex(PageObject obj, int zIndex) {
    if (obj.zIndex == zIndex) return obj;
    final json = Map<String, Object?>.of(obj.toJson())..['zIndex'] = zIndex;
    return PageObject.fromJson(json) ?? obj;
  }
}
