// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
part of 'page_object.dart';

PageObject? _pageObjectFromJson(Map<String, Object?> json) {
  final type = _optString(json['type']);
  final id = _optString(json['id']);
  if (type == null || id == null) return null;

  final x = _finiteDouble(json['x'], 40.0);
  final y = _finiteDouble(json['y'], 40.0);
  final width = _positiveDouble(json['width'], 160.0);
  final height = _positiveDouble(
    json['height'],
    type == 'internal_link' ? 36.0 : 100.0,
  );
  final zIndex = _finiteInt(json['zIndex'], 0);
  final isLocked = _bool(json['isLocked'], false);
  final rotationRadians = _finiteDouble(json['rotationRadians'], 0.0);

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
      shapeKind: PresetShapeKind.fromName(_optString(json['shapeKind'])),
      strokeColorArgb: _finiteInt(json['strokeColorArgb'], 0xFF2563EB),
      strokeWidth: _positiveDouble(json['strokeWidth'], 2.5),
      fillColorArgb: _optFiniteInt(
        json['fillColorArgb'] ?? json['fillColorValue'],
      ),
      colorFollowsTheme: _bool(json['colorFollowsTheme'], false),
      lineStyle: _parseLineStyle(_optString(json['lineStyle'])),
      cartesianAxesMode: CartesianAxesMode.fromName(
        _optString(json['axesMode']),
      ),
      cartesianTickCount: _finiteInt(json['axesTicks'], 4).clamp(0, 12),
      vectorStartNorm: _parseNormVec2(
        json['vectorStart'],
        const Vec2(0.08, 0.85),
      ),
      vectorEndNorm: _parseNormVec2(json['vectorEnd'], const Vec2(0.92, 0.15)),
      bracketOrientation: CurlyBracketOrientation.fromName(
        _optString(json['bracketOrientation']),
      ),
      polylinePoints: _parseNormVec2List(json['polylinePoints']),
      polylineClosed: _bool(json['polylineClosed'], false),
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
      imageRelPath: _str(json['imageRelPath']),
      fallbackAbsPath: _optString(json['fallbackAbsPath']),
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
      text: _str(json['text']),
      noteColor: StickyNoteColor.fromName(_optString(json['noteColor'])),
      fontSize: _positiveDouble(json['fontSize'], 14.0),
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
      latex: _str(json['latex']),
      colorArgb: _finiteInt(json['colorArgb'], 0xFF1A1D24),
      colorFollowsTheme: _bool(json['colorFollowsTheme'], true),
      fontSizePt: _positiveDouble(json['fontSizePt'], 22.0),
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
      colorArgb: _finiteInt(json['colorArgb'], TapePageObject.defaultColorArgb),
      isRevealed: _bool(json['isRevealed'], false),
      label: _optString(json['label']),
    ),
    'internal_link' => InternalLinkPageObject(
      id: id,
      x: x,
      y: y,
      width: width,
      height: height,
      zIndex: zIndex,
      isLocked: isLocked,
      rotationRadians: rotationRadians,
      targetNotebookId: _parseNonEmptyString(json['targetNotebookId']),
      targetPageId: _parseNonEmptyString(json['targetPageId']),
      targetPageIndex: _parseNonNegativeInt(json['targetPageIndex']),
      label: _str(json['label']),
      colorArgb: _finiteInt(
        json['colorArgb'],
        InternalLinkPageObject.defaultColorArgb,
      ),
      targetNotebookTitle: _parseNonEmptyString(json['targetNotebookTitle']),
    ),
    _ => null,
  };
}

String? _optString(Object? raw) => raw is String ? raw : null;

String _str(Object? raw, [String fallback = '']) =>
    raw is String ? raw : fallback;

bool _bool(Object? raw, bool fallback) => raw is bool ? raw : fallback;

double _finiteDouble(Object? raw, double fallback) =>
    (raw is num && raw.isFinite) ? raw.toDouble() : fallback;

double _positiveDouble(Object? raw, double fallback) =>
    (raw is num && raw.isFinite && raw > 0.0) ? raw.toDouble() : fallback;

int _finiteInt(Object? raw, int fallback) =>
    (raw is num && raw.isFinite) ? raw.toInt() : fallback;

int? _optFiniteInt(Object? raw) =>
    (raw is num && raw.isFinite) ? raw.toInt() : null;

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
    final rx = raw[0];
    final ry = raw[1];
    final nx = rx is num ? rx.toDouble() : null;
    final ny = ry is num ? ry.toDouble() : null;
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
      final rx = item[0];
      final ry = item[1];
      final nx = rx is num ? rx.toDouble() : null;
      final ny = ry is num ? ry.toDouble() : null;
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
  final text = _str(json['text']);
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
    fontSize: _positiveDouble(json['fontSize'], 16.0),
    isBold: _bool(json['isBold'], false),
    isItalic: _bool(json['isItalic'], false),
    isUnderline: _bool(json['isUnderline'], false),
    isStrikethrough: _bool(json['isStrikethrough'], false),
    align: TextObjectAlign.fromName(_optString(json['align'])),
    colorArgb: _finiteInt(json['colorArgb'], 0xFF1A1D24),
    colorFollowsTheme: _bool(json['colorFollowsTheme'], true),
    highlightColorValue: _optFiniteInt(json['highlightColorValue']),
    backgroundColorValue: _optFiniteInt(json['backgroundColorValue']),
    borderColorValue: _optFiniteInt(json['borderColorValue']),
    fontFamily: TextObjectFontFamily.fromName(_optString(json['fontFamily'])),
    spans: TextSpanOperations.normalize(parsedSpans, text.length),
  );
}
