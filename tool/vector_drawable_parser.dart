// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:ui' as ui;

import 'package:xml/xml.dart';

const String _androidNs = 'http://schemas.android.com/apk/res/android';

typedef VectorPathCommand = ({
  ui.Path path,
  ui.Color? fillColor,
  ui.Color? strokeColor,
  double strokeWidth,
  ui.StrokeCap strokeCap,
  ui.StrokeJoin strokeJoin,
  double strokeMiterLimit,
});

/// Parses `<path>` nodes from an Android `<vector>` XML into Skia draw calls.
List<VectorPathCommand> parseVectorDrawable(String xmlSource) {
  final root = XmlDocument.parse(xmlSource).rootElement;
  if (root.localName != 'vector') {
    throw FormatException('Expected <vector> root, got <${root.localName}>');
  }
  final paths = <VectorPathCommand>[];
  for (final element in root.descendants.whereType<XmlElement>()) {
    if (element.localName != 'path') continue;
    final pathData = _attr(element, 'pathData');
    if (pathData == null || pathData.trim().isEmpty) continue;

    final path = parseSvgPath(pathData);
    if (_attr(element, 'fillType') == 'evenOdd') {
      path.fillType = ui.PathFillType.evenOdd;
    }

    paths.add((
      path: path,
      fillColor: _parseColor(
        _attr(element, 'fillColor'),
        _parseAlpha(_attr(element, 'fillAlpha')),
      ),
      strokeColor: _parseColor(
        _attr(element, 'strokeColor'),
        _parseAlpha(_attr(element, 'strokeAlpha')),
      ),
      strokeWidth: double.tryParse(_attr(element, 'strokeWidth') ?? '') ?? 0.0,
      strokeCap: switch (_attr(element, 'strokeLineCap')) {
        'round' => ui.StrokeCap.round,
        'square' => ui.StrokeCap.square,
        _ => ui.StrokeCap.butt,
      },
      strokeJoin: switch (_attr(element, 'strokeLineJoin')) {
        'round' => ui.StrokeJoin.round,
        'bevel' => ui.StrokeJoin.bevel,
        _ => ui.StrokeJoin.miter,
      },
      strokeMiterLimit:
          double.tryParse(_attr(element, 'strokeMiterLimit') ?? '') ?? 4.0,
    ));
  }
  return paths;
}

String? _attr(XmlElement element, String localName) =>
    element.getAttribute(localName, namespaceUri: _androidNs) ??
    element.getAttribute('android:$localName');

double _parseAlpha(String? raw) =>
    (double.tryParse(raw ?? '') ?? 1.0).clamp(0.0, 1.0);

ui.Color? _parseColor(String? raw, double alphaFactor) {
  if (raw == null || raw.trim().isEmpty) return null;
  final hex = raw.trim().replaceFirst('#', '');
  final argb = switch (hex.length) {
    6 => 0xFF000000 | int.parse(hex, radix: 16),
    8 => int.parse(hex, radix: 16),
    _ => throw FormatException('Unsupported Android color format: $raw'),
  };
  final alpha = (((argb >> 24) & 0xFF) * alphaFactor).round().clamp(0, 255);
  return ui.Color((alpha << 24) | (argb & 0x00FFFFFF));
}

/// Parses SVG / Android VectorDrawable `pathData` into a Skia [ui.Path].
ui.Path parseSvgPath(String data) {
  final path = ui.Path();
  final s = _SvgPathScanner(data);
  var curX = 0.0, curY = 0.0, startX = 0.0, startY = 0.0;
  var lastCtrlX = 0.0, lastCtrlY = 0.0;
  var prevCmd = '', cmd = '';

  while (s.hasMore) {
    if (s.isNextCommand) {
      cmd = s.readCommand();
    } else if (cmd.isEmpty) {
      throw FormatException('SVG path must start with a command: $data');
    } else if (cmd == 'M' || cmd == 'm') {
      cmd = cmd == 'M' ? 'L' : 'l';
    }

    final rel = cmd.codeUnitAt(0) >= 0x61;
    final ox = rel ? curX : 0.0;
    final oy = rel ? curY : 0.0;
    switch (cmd.toUpperCase()) {
      case 'M':
        curX = ox + s.readNumber();
        curY = oy + s.readNumber();
        startX = curX;
        startY = curY;
        path.moveTo(curX, curY);
      case 'L':
        curX = ox + s.readNumber();
        curY = oy + s.readNumber();
        path.lineTo(curX, curY);
      case 'H':
        curX = ox + s.readNumber();
        path.lineTo(curX, curY);
      case 'V':
        curY = oy + s.readNumber();
        path.lineTo(curX, curY);
      case 'C':
        final x1 = ox + s.readNumber(), y1 = oy + s.readNumber();
        final x2 = ox + s.readNumber(), y2 = oy + s.readNumber();
        curX = ox + s.readNumber();
        curY = oy + s.readNumber();
        path.cubicTo(x1, y1, x2, y2, curX, curY);
        lastCtrlX = x2;
        lastCtrlY = y2;
      case 'S':
        final prevUpper = prevCmd.toUpperCase();
        final reflect = prevUpper == 'C' || prevUpper == 'S';
        final x1 = reflect ? 2 * curX - lastCtrlX : curX;
        final y1 = reflect ? 2 * curY - lastCtrlY : curY;
        final x2 = ox + s.readNumber(), y2 = oy + s.readNumber();
        curX = ox + s.readNumber();
        curY = oy + s.readNumber();
        path.cubicTo(x1, y1, x2, y2, curX, curY);
        lastCtrlX = x2;
        lastCtrlY = y2;
      case 'Q':
        final x1 = ox + s.readNumber(), y1 = oy + s.readNumber();
        curX = ox + s.readNumber();
        curY = oy + s.readNumber();
        path.quadraticBezierTo(x1, y1, curX, curY);
        lastCtrlX = x1;
        lastCtrlY = y1;
      case 'A':
        final rx = s.readNumber().abs(), ry = s.readNumber().abs();
        final rotation = s.readNumber();
        final largeArc = s.readFlag(), sweep = s.readFlag();
        curX = ox + s.readNumber();
        curY = oy + s.readNumber();
        path.arcToPoint(
          ui.Offset(curX, curY),
          radius: ui.Radius.elliptical(rx, ry),
          rotation: rotation,
          largeArc: largeArc,
          clockwise: sweep,
        );
      case 'Z':
        path.close();
        curX = startX;
        curY = startY;
      default:
        throw FormatException('Unsupported SVG path command "$cmd"');
    }
    prevCmd = cmd;
  }
  return path;
}

class _SvgPathScanner {
  _SvgPathScanner(this._src);

  final String _src;
  int _pos = 0;

  bool get hasMore {
    _skipSeparators();
    return _pos < _src.length;
  }

  bool get isNextCommand {
    _skipSeparators();
    if (_pos >= _src.length) return false;
    final c = _src.codeUnitAt(_pos);
    return (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
  }

  String readCommand() {
    _skipSeparators();
    return _src[_pos++];
  }

  bool readFlag() {
    _skipSeparators();
    if (_pos >= _src.length) {
      throw const FormatException('Unexpected end of SVG path reading flag');
    }
    final ch = _src[_pos++];
    if (ch == '0') return false;
    if (ch == '1') return true;
    throw FormatException('Invalid SVG arc flag "$ch" at offset ${_pos - 1}');
  }

  double readNumber() {
    _skipSeparators();
    final start = _pos;
    if (_pos < _src.length && (_src[_pos] == '+' || _src[_pos] == '-')) _pos++;
    while (_pos < _src.length && _isDigit(_src.codeUnitAt(_pos))) {
      _pos++;
    }
    if (_pos < _src.length && _src[_pos] == '.') {
      _pos++;
      while (_pos < _src.length && _isDigit(_src.codeUnitAt(_pos))) {
        _pos++;
      }
    }
    if (_pos < _src.length && (_src[_pos] == 'e' || _src[_pos] == 'E')) {
      _pos++;
      if (_pos < _src.length && (_src[_pos] == '+' || _src[_pos] == '-')) {
        _pos++;
      }
      while (_pos < _src.length && _isDigit(_src.codeUnitAt(_pos))) {
        _pos++;
      }
    }
    if (_pos == start) {
      throw FormatException('Expected SVG number at offset $_pos in "$_src"');
    }
    return double.parse(_src.substring(start, _pos));
  }

  void _skipSeparators() {
    while (_pos < _src.length) {
      final c = _src.codeUnitAt(_pos);
      if (c <= 0x20 || c == 0x2C) {
        _pos++;
      } else {
        break;
      }
    }
  }

  static bool _isDigit(int code) => code >= 0x30 && code <= 0x39;
}
