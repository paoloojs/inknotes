import 'dart:convert';
import 'dart:math' as math;

import '../../../core/ink_engine/ink_engine.dart';

/// Preset geometric shapes available in the Shapes tool.
enum PresetShapeKind {
  square('Quadrato'),
  circle('Cerchio'),
  triangle('Triangolo'),
  diamond('Rombo'),
  arrow('Freccia');

  const PresetShapeKind(this.label);

  final String label;

  static PresetShapeKind fromName(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return PresetShapeKind.square;
  }
}

/// Sticky-note color presets (yellow, sky blue, soft pink).
enum StickyNoteColor {
  yellow(0xFFFFF59D, 0xFFF59E0B, 'Giallo'),
  blue(0xFFBAE6FD, 0xFF0284C7, 'Azzurro'),
  pink(0xFFFBCFE8, 0xFFDB2777, 'Rosa');

  const StickyNoteColor(this.fillArgb, this.borderArgb, this.label);

  final int fillArgb;
  final int borderArgb;
  final String label;

  static StickyNoteColor fromName(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return StickyNoteColor.yellow;
  }
}

/// Horizontal text alignment inside a [TextPageObject].
enum TextObjectAlign {
  left,
  center,
  right;

  static TextObjectAlign fromName(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return TextObjectAlign.left;
  }
}

/// Base class for interactive objects placed on a notebook page (shapes,
/// keyboard text boxes, local images, and sticky notes).
sealed class PageObject {
  const PageObject({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.zIndex = 0,
    this.isLocked = false,
  });

  final String id;
  final double x;
  final double y;
  final double width;
  final double height;
  final int zIndex;

  /// When true, the object is protected against accidental moves, resizes,
  /// edits, and deletions until explicitly unlocked.
  final bool isLocked;

  Rect2D get bounds => Rect2D(x, y, x + width, y + height);

  PageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  });

  PageObject copyWithId(String newId);

  PageObject copyWithLocked(bool locked);

  Map<String, Object?> toJson();

  static PageObject? fromJson(Map<String, Object?> json) {
    final type = json['type'] as String?;
    final id = json['id'] as String?;
    if (type == null || id == null) return null;

    final x = (json['x'] as num?)?.toDouble() ?? 40.0;
    final y = (json['y'] as num?)?.toDouble() ?? 40.0;
    final width = (json['width'] as num?)?.toDouble() ?? 160.0;
    final height = (json['height'] as num?)?.toDouble() ?? 100.0;
    final zIndex = (json['zIndex'] as num?)?.toInt() ?? 0;
    final isLocked = (json['isLocked'] as bool?) ?? false;

    return switch (type) {
      'shape' => ShapePageObject(
          id: id,
          x: x,
          y: y,
          width: width,
          height: height,
          zIndex: zIndex,
          isLocked: isLocked,
          shapeKind: PresetShapeKind.fromName(json['shapeKind'] as String?),
          strokeColorArgb:
              (json['strokeColorArgb'] as num?)?.toInt() ?? 0xFF2563EB,
          strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 2.5,
          fillColorArgb: (json['fillColorArgb'] as num?)?.toInt(),
          colorFollowsTheme: (json['colorFollowsTheme'] as bool?) ?? false,
        ),
      'text' => TextPageObject(
          id: id,
          x: x,
          y: y,
          width: width,
          height: height,
          zIndex: zIndex,
          isLocked: isLocked,
          text: (json['text'] as String?) ?? '',
          fontSize: (json['fontSize'] as num?)?.toDouble() ?? 16.0,
          isBold: (json['isBold'] as bool?) ?? false,
          isItalic: (json['isItalic'] as bool?) ?? false,
          align: TextObjectAlign.fromName(json['align'] as String?),
          colorArgb: (json['colorArgb'] as num?)?.toInt() ?? 0xFF1A1D24,
          colorFollowsTheme: (json['colorFollowsTheme'] as bool?) ?? true,
        ),
      'image' => ImagePageObject(
          id: id,
          x: x,
          y: y,
          width: width,
          height: height,
          zIndex: zIndex,
          isLocked: isLocked,
          imageRelPath: (json['imageRelPath'] as String?) ?? '',
          fallbackAbsPath: json['fallbackAbsPath'] as String?,
        ),
      'sticky' => StickyNotePageObject(
          id: id,
          x: x,
          y: y,
          width: width,
          height: height,
          zIndex: zIndex,
          isLocked: isLocked,
          text: (json['text'] as String?) ?? '',
          noteColor: StickyNoteColor.fromName(json['noteColor'] as String?),
          fontSize: (json['fontSize'] as num?)?.toDouble() ?? 14.0,
        ),
      _ => null,
    };
  }
}

final class ShapePageObject extends PageObject {
  const ShapePageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    required this.shapeKind,
    this.strokeColorArgb = 0xFF2563EB,
    this.strokeWidth = 2.5,
    this.fillColorArgb,
    this.colorFollowsTheme = false,
  });

  final PresetShapeKind shapeKind;
  final int strokeColorArgb;
  final double strokeWidth;
  final int? fillColorArgb;
  final bool colorFollowsTheme;

  /// Resolves the effective border color for light/dark paper surfaces.
  int resolvedStrokeColorArgb({required bool isDarkBackground}) {
    if (!colorFollowsTheme) return strokeColorArgb;
    return isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24;
  }

  /// Builds a pure-Dart geometric target so [ScribbleDetector] can hit-test
  /// this preset shape during "Barrare per cancellare".
  ScribbleShapeTarget toScribbleTarget() {
    final left = x;
    final top = y;
    final right = x + width;
    final bottom = y + height;
    final cx = x + width * 0.5;
    final cy = y + height * 0.5;
    final bounds = Rect2D(left, top, right, bottom);

    switch (shapeKind) {
      case PresetShapeKind.square:
        return ScribbleShapeTarget(
          id: id,
          bounds: bounds,
          strokeWidth: strokeWidth,
          segments: <(Vec2, Vec2)>[
            (Vec2(left, top), Vec2(right, top)),
            (Vec2(right, top), Vec2(right, bottom)),
            (Vec2(right, bottom), Vec2(left, bottom)),
            (Vec2(left, bottom), Vec2(left, top)),
          ],
        );

      case PresetShapeKind.circle:
        return ScribbleShapeTarget(
          id: id,
          bounds: bounds,
          isEllipse: true,
          strokeWidth: strokeWidth,
        );

      case PresetShapeKind.triangle:
        final pTop = Vec2(cx, top);
        final pRight = Vec2(right, bottom);
        final pLeft = Vec2(left, bottom);
        return ScribbleShapeTarget(
          id: id,
          bounds: bounds,
          strokeWidth: strokeWidth,
          segments: <(Vec2, Vec2)>[
            (pTop, pRight),
            (pRight, pLeft),
            (pLeft, pTop),
          ],
        );

      case PresetShapeKind.diamond:
        final pTop = Vec2(cx, top);
        final pRight = Vec2(right, cy);
        final pBottom = Vec2(cx, bottom);
        final pLeft = Vec2(left, cy);
        return ScribbleShapeTarget(
          id: id,
          bounds: bounds,
          strokeWidth: strokeWidth,
          segments: <(Vec2, Vec2)>[
            (pTop, pRight),
            (pRight, pBottom),
            (pBottom, pLeft),
            (pLeft, pTop),
          ],
        );

      case PresetShapeKind.arrow:
        final headLen =
            math.min(math.max(10.0, strokeWidth * 4.5), width * 0.42);
        final headHalf =
            math.min(math.max(8.0, strokeWidth * 3.4), height * 0.45);
        final tip = Vec2(right, cy);
        return ScribbleShapeTarget(
          id: id,
          bounds: bounds,
          isClosedArea: false,
          strokeWidth: strokeWidth,
          segments: <(Vec2, Vec2)>[
            (Vec2(left, cy), tip),
            (Vec2(right - headLen, cy - headHalf), tip),
            (tip, Vec2(right - headLen, cy + headHalf)),
          ],
        );
    }
  }

  ShapePageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    PresetShapeKind? shapeKind,
    int? strokeColorArgb,
    double? strokeWidth,
    int? fillColorArgb,
    bool? colorFollowsTheme,
    bool clearFill = false,
  }) =>
      ShapePageObject(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        zIndex: zIndex ?? this.zIndex,
        isLocked: isLocked ?? this.isLocked,
        shapeKind: shapeKind ?? this.shapeKind,
        strokeColorArgb: strokeColorArgb ?? this.strokeColorArgb,
        strokeWidth: strokeWidth ?? this.strokeWidth,
        fillColorArgb: clearFill ? null : (fillColorArgb ?? this.fillColorArgb),
        colorFollowsTheme: colorFollowsTheme ?? this.colorFollowsTheme,
      );

  @override
  ShapePageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) =>
      copyWith(x: x, y: y, width: width, height: height);

  @override
  ShapePageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  ShapePageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
        'type': 'shape',
        'id': id,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'zIndex': zIndex,
        if (isLocked) 'isLocked': true,
        'shapeKind': shapeKind.name,
        'strokeColorArgb': strokeColorArgb,
        'strokeWidth': strokeWidth,
        'fillColorArgb': fillColorArgb,
        'colorFollowsTheme': colorFollowsTheme,
      };
}

final class TextPageObject extends PageObject {
  const TextPageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    this.text = '',
    this.fontSize = 16.0,
    this.isBold = false,
    this.isItalic = false,
    this.align = TextObjectAlign.left,
    this.colorArgb = 0xFF1A1D24,
    this.colorFollowsTheme = true,
  });

  final String text;
  final double fontSize;
  final bool isBold;
  final bool isItalic;
  final TextObjectAlign align;
  final int colorArgb;
  final bool colorFollowsTheme;

  int resolvedColorArgb({required bool isDarkBackground}) {
    if (!colorFollowsTheme) return colorArgb;
    return isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24;
  }

  TextPageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    String? text,
    double? fontSize,
    bool? isBold,
    bool? isItalic,
    TextObjectAlign? align,
    int? colorArgb,
    bool? colorFollowsTheme,
  }) =>
      TextPageObject(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        zIndex: zIndex ?? this.zIndex,
        isLocked: isLocked ?? this.isLocked,
        text: text ?? this.text,
        fontSize: fontSize ?? this.fontSize,
        isBold: isBold ?? this.isBold,
        isItalic: isItalic ?? this.isItalic,
        align: align ?? this.align,
        colorArgb: colorArgb ?? this.colorArgb,
        colorFollowsTheme: colorFollowsTheme ?? this.colorFollowsTheme,
      );

  @override
  TextPageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) =>
      copyWith(x: x, y: y, width: width, height: height);

  @override
  TextPageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  TextPageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
        'type': 'text',
        'id': id,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'zIndex': zIndex,
        if (isLocked) 'isLocked': true,
        'text': text,
        'fontSize': fontSize,
        'isBold': isBold,
        'isItalic': isItalic,
        'align': align.name,
        'colorArgb': colorArgb,
        'colorFollowsTheme': colorFollowsTheme,
      };
}

final class ImagePageObject extends PageObject {
  const ImagePageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    required this.imageRelPath,
    this.fallbackAbsPath,
  });

  /// Path relative to the app storage root (`notebooks/<id>/assets/<uuid>.ext`).
  final String imageRelPath;

  /// Fallback absolute path used in standalone non-persistent sessions.
  final String? fallbackAbsPath;

  ImagePageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    String? imageRelPath,
    String? fallbackAbsPath,
  }) =>
      ImagePageObject(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        zIndex: zIndex ?? this.zIndex,
        isLocked: isLocked ?? this.isLocked,
        imageRelPath: imageRelPath ?? this.imageRelPath,
        fallbackAbsPath: fallbackAbsPath ?? this.fallbackAbsPath,
      );

  @override
  ImagePageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) =>
      copyWith(x: x, y: y, width: width, height: height);

  @override
  ImagePageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  ImagePageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
        'type': 'image',
        'id': id,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'zIndex': zIndex,
        if (isLocked) 'isLocked': true,
        'imageRelPath': imageRelPath,
        if (fallbackAbsPath != null) 'fallbackAbsPath': fallbackAbsPath,
      };
}

final class StickyNotePageObject extends PageObject {
  const StickyNotePageObject({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.zIndex = 0,
    super.isLocked = false,
    this.text = '',
    this.noteColor = StickyNoteColor.yellow,
    this.fontSize = 14.0,
  });

  final String text;
  final StickyNoteColor noteColor;
  final double fontSize;

  StickyNotePageObject copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? isLocked,
    String? text,
    StickyNoteColor? noteColor,
    double? fontSize,
  }) =>
      StickyNotePageObject(
        id: id ?? this.id,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        zIndex: zIndex ?? this.zIndex,
        isLocked: isLocked ?? this.isLocked,
        text: text ?? this.text,
        noteColor: noteColor ?? this.noteColor,
        fontSize: fontSize ?? this.fontSize,
      );

  @override
  StickyNotePageObject copyWithRect({
    double? x,
    double? y,
    double? width,
    double? height,
  }) =>
      copyWith(x: x, y: y, width: width, height: height);

  @override
  StickyNotePageObject copyWithId(String newId) => copyWith(id: newId);

  @override
  StickyNotePageObject copyWithLocked(bool locked) => copyWith(isLocked: locked);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
        'type': 'sticky',
        'id': id,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'zIndex': zIndex,
        if (isLocked) 'isLocked': true,
        'text': text,
        'noteColor': noteColor.name,
        'fontSize': fontSize,
      };
}

/// Persisted sidecar payload saved alongside `<pageId>.ink` as `<pageId>.json`.
///
/// Stores page objects (shapes, text boxes, images, sticky notes) plus page
/// metadata (`rotationQuarterTurns`, `isBookmarked`, `outlineTitle`) without
/// breaking SQLite or `.ink` binary compatibility.
final class PageSidecarData {
  const PageSidecarData({
    this.objects = const <PageObject>[],
    this.rotationQuarterTurns = 0,
    this.isBookmarked = false,
    this.outlineTitle,
  });

  static const PageSidecarData empty = PageSidecarData();

  final List<PageObject> objects;
  final int rotationQuarterTurns;
  final bool isBookmarked;

  /// Optional user-defined outline / TOC heading for this page.
  final String? outlineTitle;

  bool get hasOutlineTitle =>
      outlineTitle != null && outlineTitle!.trim().isNotEmpty;

  bool get isEmpty =>
      objects.isEmpty &&
      rotationQuarterTurns == 0 &&
      !isBookmarked &&
      !hasOutlineTitle;

  String encodeJson() {
    final normalizedTitle = outlineTitle?.trim();
    return jsonEncode(<String, Object?>{
      'version': 1,
      'rotationQuarterTurns': rotationQuarterTurns % 4,
      'isBookmarked': isBookmarked,
      if (normalizedTitle != null && normalizedTitle.isNotEmpty)
        'outlineTitle': normalizedTitle,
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
    );
  }
}
