// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
part of 'page_object.dart';

PageObject? _pageObjectFromJson(Map<String, Object?> json) {
  final type = json['type'] as String?;
  final id = json['id'] as String?;
  if (type == null || id == null) return null;

  final x = (json['x'] as num?)?.toDouble() ?? 40.0;
  final y = (json['y'] as num?)?.toDouble() ?? 40.0;
  final width = (json['width'] as num?)?.toDouble() ?? 160.0;
  final height = (json['height'] as num?)?.toDouble() ?? 100.0;
  final zIndex = (json['zIndex'] as num?)?.toInt() ?? 0;
  final isLocked = (json['isLocked'] as bool?) ?? false;
  final rotationRadians = (json['rotationRadians'] as num?)?.toDouble() ?? 0.0;

  return switch (type) {
    'shape' => ShapePageObject(
      id: id,
      x: x,
      y: y,
      width: width,
      height: height,
      zIndex: zIndex,
      isLocked: isLocked,
      rotationRadians: rotationRadians,
      shapeKind: PresetShapeKind.fromName(json['shapeKind'] as String?),
      strokeColorArgb: (json['strokeColorArgb'] as num?)?.toInt() ?? 0xFF2563EB,
      strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 2.5,
      fillColorArgb: ((json['fillColorArgb'] ?? json['fillColorValue']) as num?)
          ?.toInt(),
      colorFollowsTheme: (json['colorFollowsTheme'] as bool?) ?? false,
      lineStyle: _parseLineStyle(json['lineStyle'] as String?),
      cartesianAxesMode: CartesianAxesMode.fromName(
        json['axesMode'] as String?,
      ),
      cartesianTickCount:
          (json['axesTicks'] as num?)?.toInt().clamp(0, 12) ?? 4,
      vectorStartNorm: _parseNormVec2(
        json['vectorStart'],
        const Vec2(0.08, 0.85),
      ),
      vectorEndNorm: _parseNormVec2(json['vectorEnd'], const Vec2(0.92, 0.15)),
      bracketOrientation: CurlyBracketOrientation.fromName(
        json['bracketOrientation'] as String?,
      ),
      polylinePoints: _parseNormVec2List(json['polylinePoints']),
      polylineClosed: (json['polylineClosed'] as bool?) ?? false,
    ),
    'text' => _parseTextPageObject(
      json,
      id: id,
      x: x,
      y: y,
      width: width,
      height: height,
      zIndex: zIndex,
      isLocked: isLocked,
      rotationRadians: rotationRadians,
    ),
    'image' => ImagePageObject(
      id: id,
      x: x,
      y: y,
      width: width,
      height: height,
      zIndex: zIndex,
      isLocked: isLocked,
      rotationRadians: rotationRadians,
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
      rotationRadians: rotationRadians,
      text: (json['text'] as String?) ?? '',
      noteColor: StickyNoteColor.fromName(json['noteColor'] as String?),
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 14.0,
    ),
    'equation' => EquationPageObject(
      id: id,
      x: x,
      y: y,
      width: width,
      height: height,
      zIndex: zIndex,
      isLocked: isLocked,
      rotationRadians: rotationRadians,
      latex: (json['latex'] as String?) ?? '',
      colorArgb: (json['colorArgb'] as num?)?.toInt() ?? 0xFF1A1D24,
      colorFollowsTheme: (json['colorFollowsTheme'] as bool?) ?? true,
      fontSizePt: (json['fontSizePt'] as num?)?.toDouble() ?? 22.0,
    ),
    'tape' => TapePageObject(
      id: id,
      x: x,
      y: y,
      width: width,
      height: height,
      zIndex: zIndex,
      isLocked: isLocked,
      rotationRadians: rotationRadians,
      colorArgb:
          (json['colorArgb'] as num?)?.toInt() ??
          TapePageObject.defaultColorArgb,
      isRevealed: (json['isRevealed'] as bool?) ?? false,
      label: json['label'] as String?,
    ),
    'internal_link' => InternalLinkPageObject(
      id: id,
      x: x.isFinite ? x : 40.0,
      y: y.isFinite ? y : 40.0,
      width: (width.isFinite && width > 0.0) ? width : 160.0,
      height: (height.isFinite && height > 0.0) ? height : 36.0,
      zIndex: zIndex,
      isLocked: isLocked,
      rotationRadians: rotationRadians.isFinite ? rotationRadians : 0.0,
      targetNotebookId: _parseNonEmptyString(json['targetNotebookId']),
      targetPageId: _parseNonEmptyString(json['targetPageId']),
      targetPageIndex: _parseNonNegativeInt(json['targetPageIndex']),
      label: (json['label'] as String?) ?? '',
      colorArgb:
          (json['colorArgb'] as num?)?.toInt() ??
          InternalLinkPageObject.defaultColorArgb,
      targetNotebookTitle: _parseNonEmptyString(json['targetNotebookTitle']),
    ),
    _ => null,
  };
}

String? _parseNonEmptyString(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int? _parseNonNegativeInt(Object? raw) {
  if (raw is! num || !raw.isFinite) return null;
  final value = raw.toInt();
  return value >= 0 ? value : null;
}

StrokeLineType _parseLineStyle(String? value) {
  if (value == null) return StrokeLineType.solid;
  for (final v in StrokeLineType.values) {
    if (v.name == value) return v;
  }
  return StrokeLineType.solid;
}

Vec2 _parseNormVec2(Object? raw, Vec2 fallback) {
  if (raw is List && raw.length >= 2) {
    final nx = (raw[0] as num?)?.toDouble();
    final ny = (raw[1] as num?)?.toDouble();
    if (nx != null && ny != null && nx.isFinite && ny.isFinite) {
      return Vec2(nx.clamp(0.0, 1.0), ny.clamp(0.0, 1.0));
    }
  }
  return fallback;
}

List<Vec2> _parseNormVec2List(Object? raw) {
  if (raw is! List) return const <Vec2>[];
  final out = <Vec2>[];
  for (final item in raw) {
    if (item is List && item.length >= 2) {
      final nx = (item[0] as num?)?.toDouble();
      final ny = (item[1] as num?)?.toDouble();
      if (nx != null && ny != null && nx.isFinite && ny.isFinite) {
        out.add(Vec2(nx.clamp(0.0, 1.0), ny.clamp(0.0, 1.0)));
      }
    }
  }
  return out;
}

TextPageObject _parseTextPageObject(
  Map<String, Object?> json, {
  required String id,
  required double x,
  required double y,
  required double width,
  required double height,
  required int zIndex,
  required bool isLocked,
  required double rotationRadians,
}) {
  final text = (json['text'] as String?) ?? '';
  final rawSpans = json['spans'];
  final parsedSpans = <TextStyleSpan>[];
  if (rawSpans is List) {
    for (final item in rawSpans) {
      final span = TextStyleSpan.fromJson(item);
      if (span != null) parsedSpans.add(span);
    }
  }
  return TextPageObject(
    id: id,
    x: x,
    y: y,
    width: width,
    height: height,
    zIndex: zIndex,
    isLocked: isLocked,
    rotationRadians: rotationRadians,
    text: text,
    fontSize: (json['fontSize'] as num?)?.toDouble() ?? 16.0,
    isBold: (json['isBold'] as bool?) ?? false,
    isItalic: (json['isItalic'] as bool?) ?? false,
    isUnderline: (json['isUnderline'] as bool?) ?? false,
    isStrikethrough: (json['isStrikethrough'] as bool?) ?? false,
    align: TextObjectAlign.fromName(json['align'] as String?),
    colorArgb: (json['colorArgb'] as num?)?.toInt() ?? 0xFF1A1D24,
    colorFollowsTheme: (json['colorFollowsTheme'] as bool?) ?? true,
    highlightColorValue: (json['highlightColorValue'] as num?)?.toInt(),
    backgroundColorValue: (json['backgroundColorValue'] as num?)?.toInt(),
    borderColorValue: (json['borderColorValue'] as num?)?.toInt(),
    fontFamily: TextObjectFontFamily.fromName(json['fontFamily'] as String?),
    spans: TextSpanOperations.normalize(parsedSpans, text.length),
  );
}
