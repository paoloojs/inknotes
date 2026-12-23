// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import '../ink_engine/ink_engine.dart';
import 'page_object_enums.dart';
import 'stem_shape_builders.dart';
import 'stem_shape_types.dart';
import 'text_span_operations.dart';
import 'text_style_span.dart';

part 'media_and_study_page_objects.dart';
part 'page_object_json.dart';
part 'shape_page_object.dart';
part 'shape_scribble_target.dart';
part 'text_and_link_page_objects.dart';

/// Base class for interactive objects placed on a notebook page (shapes,
/// keyboard text boxes, local images, sticky notes, equations, study tape, and
/// internal links).
sealed class PageObject {
  const PageObject({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.zIndex = 0,
    this.isLocked = false,
    this.rotationRadians = 0.0,
  });

  final String id;
  final double x;
  final double y;
  final double width;
  final double height;
  final int zIndex;

  /// When true, the object is protected against accidental moves, resizes,
  /// rotations, edits, and deletions until explicitly unlocked.
  final bool isLocked;

  /// Clockwise rotation in radians around [bounds.center] (`0.0` = unrotated).
  final double rotationRadians;

  Rect2D get bounds => Rect2D(x, y, x + width, y + height);

  /// Axis-aligned bounding box of the 4 corners rotated by [rotationRadians]
  /// around [bounds.center].
  Rect2D get rotatedBounds {
    if (rotationRadians == 0.0) return bounds;
    final c = bounds.center;
    final hw = width * 0.5;
    final hh = height * 0.5;
    final cosA = math.cos(rotationRadians).abs();
    final sinA = math.sin(rotationRadians).abs();
    final rx = hw * cosA + hh * sinA;
    final ry = hw * sinA + hh * cosA;
    return Rect2D(c.x - rx, c.y - ry, c.x + rx, c.y + ry);
  }

  /// Returns true when [point] lies inside this object's oriented bounding box
  /// inflated by [inflate] logical points on each edge.
  bool containsPoint(Vec2 point, {double inflate = 0.0}) {
    if (rotationRadians == 0.0) {
      return bounds.inflate(inflate).contains(point);
    }
    final c = bounds.center;
    final dx = point.x - c.x;
    final dy = point.y - c.y;
    final cosA = math.cos(-rotationRadians);
    final sinA = math.sin(-rotationRadians);
    final local = Vec2(
      c.x + dx * cosA - dy * sinA,
      c.y + dx * sinA + dy * cosA,
    );
    return bounds.inflate(inflate).contains(local);
  }

  /// Returns the 4 corners of this object in page space (TL, TR, BR, BL),
  /// rotated by [rotationRadians] around [bounds.center].
  List<Vec2> rotatedCorners() {
    final c = bounds.center;
    final hw = width * 0.5;
    final hh = height * 0.5;
    if (rotationRadians == 0.0) {
      return <Vec2>[
        Vec2(c.x - hw, c.y - hh),
        Vec2(c.x + hw, c.y - hh),
        Vec2(c.x + hw, c.y + hh),
        Vec2(c.x - hw, c.y + hh),
      ];
    }
    final cosA = math.cos(rotationRadians);
    final sinA = math.sin(rotationRadians);
    Vec2 rot(double lx, double ly) =>
        Vec2(c.x + lx * cosA - ly * sinA, c.y + lx * sinA + ly * cosA);
    return <Vec2>[rot(-hw, -hh), rot(hw, -hh), rot(hw, hh), rot(-hw, hh)];
  }

  PageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  });

  PageObject copyWithId(String newId);

  PageObject copyWithLocked(bool locked);

  PageObject copyWithRotation(double rotationRadians);

  PageObject copyWithZIndex(int zIndex);

  Map<String, Object?> toJson();

  static PageObject? fromJson(Map<String, Object?> json) =>
      _pageObjectFromJson(json);
}
