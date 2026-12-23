// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';

import 'page_object.dart';

/// Persisted sidecar payload saved alongside `<pageId>.ink` as `<pageId>.json`.
///
/// Stores page objects (shapes, text boxes, images, sticky notes, equations,
/// study tape, internal links) plus page metadata (`rotationQuarterTurns`,
/// `isBookmarked`, `outlineTitle`, structured conflict markers) without
/// breaking SQLite or `.ink` binary compatibility.
final class PageSidecarData {
  const PageSidecarData({
    this.objects = const <PageObject>[],
    this.rotationQuarterTurns = 0,
    this.isBookmarked = false,
    this.outlineTitle,
    this.isConflictCopy = false,
    this.conflictSourcePageIndex,
  });

  static const PageSidecarData empty = PageSidecarData();

  final List<PageObject> objects;
  final int rotationQuarterTurns;
  final bool isBookmarked;

  /// Optional user-defined outline / TOC heading for this page.
  final String? outlineTitle;

  /// Structured marker indicating a non-destructive 3-way sync conflict copy.
  final bool isConflictCopy;

  /// Optional 0-based page index of the original conflicting page.
  final int? conflictSourcePageIndex;

  bool get hasOutlineTitle =>
      outlineTitle != null && outlineTitle!.trim().isNotEmpty;

  bool get isEmpty =>
      objects.isEmpty &&
      rotationQuarterTurns == 0 &&
      !isBookmarked &&
      !hasOutlineTitle &&
      !isConflictCopy &&
      conflictSourcePageIndex == null;

  String encodeJson() {
    final normalizedTitle = outlineTitle?.trim();
    return jsonEncode(<String, Object?>{
      'version': 1,
      'rotationQuarterTurns': rotationQuarterTurns % 4,
      'isBookmarked': isBookmarked,
      if (normalizedTitle != null && normalizedTitle.isNotEmpty)
        'outlineTitle': normalizedTitle,
      if (isConflictCopy) 'isConflictCopy': true,
      if (conflictSourcePageIndex != null)
        'conflictSourcePageIndex': conflictSourcePageIndex,
      'objects': [for (final obj in objects) obj.toJson()],
    });
  }

  static PageSidecarData decodeJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) return PageSidecarData.empty;
    final rot = ((decoded['rotationQuarterTurns'] as num?)?.toInt() ?? 0) % 4;
    final bookmarked = (decoded['isBookmarked'] as bool?) ?? false;
    final rawTitle = decoded['outlineTitle'];
    final parsedTitle = rawTitle is String && rawTitle.trim().isNotEmpty
        ? rawTitle.trim()
        : null;
    final isConflict = (decoded['isConflictCopy'] as bool?) ?? false;
    final rawConflictIdx = decoded['conflictSourcePageIndex'];
    final parsedConflictIdx =
        rawConflictIdx is num && rawConflictIdx.toInt() >= 0
        ? rawConflictIdx.toInt()
        : null;
    final rawObjs = decoded['objects'];
    final parsedObjects = <PageObject>[];
    if (rawObjs is List<Object?>) {
      for (final entry in rawObjs) {
        if (entry is Map<String, Object?>) {
          final obj = PageObject.fromJson(entry);
          if (obj != null) parsedObjects.add(obj);
        }
      }
    }
    return PageSidecarData(
      objects: parsedObjects,
      rotationQuarterTurns: rot,
      isBookmarked: bookmarked,
      outlineTitle: parsedTitle,
      isConflictCopy: isConflict,
      conflictSourcePageIndex: parsedConflictIdx,
    );
  }
}
