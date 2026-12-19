import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

/// Generates InkNotes desktop and branding icons directly from the canonical
/// Android Adaptive Icon VectorDrawables (`ic_launcher_background.xml` and
/// `ic_launcher_foreground.xml`), cropping to the `18..90` (`72x72`) visible
/// safe zone.
///
/// Outputs:
/// - `assets/branding/inknotes_icon_512.png` (512x512 full-bleed opaque PNG)
/// - `windows/runner/resources/app_icon.ico` (16..256 multi-res PNG-encoded ICO
///   with Windows 11-style rounded corners)
///
/// Run with:
/// ```sh
/// flutter test tool/generate_app_icons.dart
/// ```
const String _androidNs = 'http://schemas.android.com/apk/res/android';
const String _bgXmlPath =
    'android/app/src/main/res/drawable/ic_launcher_background.xml';
const String _fgXmlPath =
    'android/app/src/main/res/drawable/ic_launcher_foreground.xml';
const String _brandingPngPath = 'assets/branding/inknotes_icon_512.png';
const String _windowsIcoPath = 'windows/runner/resources/app_icon.ico';

const double _visibleOrigin = 18.0;
const double _visibleExtent = 72.0;
const int _brandingSize = 512;
const List<int> _icoSizes = <int>[16, 32, 48, 64, 128, 256];
const double _windowsCornerRadiusRatio = 0.20;
const List<int> _pngSig = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

typedef IcoFrame = ({int size, Uint8List pngBytes});

typedef VectorPathCommand = ({
  ui.Path path,
  ui.Color? fillColor,
  ui.Color? strokeColor,
  double strokeWidth,
  ui.StrokeCap strokeCap,
  ui.StrokeJoin strokeJoin,
  double strokeMiterLimit,
});

void main() {
  test('generate branding PNG and Windows multi-resolution ICO', () async {
    final layers = <List<VectorPathCommand>>[
      parseVectorDrawable(File(_bgXmlPath).readAsStringSync()),
      parseVectorDrawable(File(_fgXmlPath).readAsStringSync()),
    ];

    final brandingPng = await renderIconPng(
      layers: layers,
      size: _brandingSize,
      cornerRadiusRatio: 0.0,
    );
    _writeFile(_brandingPngPath, brandingPng);

    final icoFrames = <IcoFrame>[];
    for (final size in _icoSizes) {
      final pngBytes = await renderIconPng(
        layers: layers,
        size: size,
        cornerRadiusRatio: _windowsCornerRadiusRatio,
      );
      icoFrames.add((size: size, pngBytes: pngBytes));
    }
    final icoBytes = encodeIco(icoFrames);
    _writeFile(_windowsIcoPath, icoBytes);

    stdout.writeln(
      'Generated $_brandingPngPath (${brandingPng.length} bytes, '
      '${_brandingSize}x$_brandingSize)',
    );
    stdout.writeln(
      'Generated $_windowsIcoPath (${icoBytes.length} bytes, '
      'sizes=${_icoSizes.join(',')})',
    );
  });
}

void _writeFile(String path, Uint8List bytes) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes, flush: true);
}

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

/// Renders [layers] cropped to the `18..90` visible zone into a [size]x[size]
/// PNG via Skia.
Future<Uint8List> renderIconPng({
  required List<List<VectorPathCommand>> layers,
  required int size,
  required double cornerRadiusRatio,
}) async {
  final recorder = ui.PictureRecorder();
  final rect = ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble());
  final canvas = ui.Canvas(recorder, rect);

  if (cornerRadiusRatio > 0) {
    final radius = ui.Radius.circular(size * cornerRadiusRatio);
    canvas.clipRRect(ui.RRect.fromRectAndRadius(rect, radius));
  } else {
    canvas.clipRect(rect);
  }

  final scale = size / _visibleExtent;
  canvas.scale(scale, scale);
  canvas.translate(-_visibleOrigin, -_visibleOrigin);

  for (final layer in layers) {
    for (final cmd in layer) {
      if (cmd.fillColor != null) {
        canvas.drawPath(
          cmd.path,
          ui.Paint()
            ..style = ui.PaintingStyle.fill
            ..isAntiAlias = true
            ..color = cmd.fillColor!,
        );
      }
      if (cmd.strokeColor != null && cmd.strokeWidth > 0) {
        canvas.drawPath(
          cmd.path,
          ui.Paint()
            ..style = ui.PaintingStyle.stroke
            ..isAntiAlias = true
            ..color = cmd.strokeColor!
            ..strokeWidth = cmd.strokeWidth
            ..strokeCap = cmd.strokeCap
            ..strokeJoin = cmd.strokeJoin
            ..strokeMiterLimit = cmd.strokeMiterLimit,
        );
      }
    }
  }

  final picture = recorder.endRecording();
  ui.Image? image;
  try {
    image = await picture.toImage(size, size);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw StateError('Failed to encode ${size}x$size PNG via Skia.');
    }
    return byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
  } finally {
    image?.dispose();
    picture.dispose();
  }
}

/// Encodes PNG-compressed [frames] into a standard Windows `.ico` container.
Uint8List encodeIco(List<IcoFrame> frames) {
  if (frames.isEmpty) {
    throw ArgumentError.value(frames, 'frames', 'Must not be empty');
  }
  const headerSize = 6;
  const entrySize = 16;
  final dirSize = headerSize + entrySize * frames.length;
  var totalLength = dirSize;
  for (final frame in frames) {
    if (frame.size < 1 || frame.size > 256) {
      throw ArgumentError.value(frame.size, 'frame.size', 'Expected 1..256');
    }
    if (!_hasPngSig(frame.pngBytes)) {
      throw ArgumentError('ICO frame ${frame.size}px is not a valid PNG');
    }
    totalLength += frame.pngBytes.length;
  }

  final bytes = Uint8List(totalLength);
  final data = ByteData.sublistView(bytes);
  data.setUint16(0, 0, Endian.little); // idReserved
  data.setUint16(2, 1, Endian.little); // idType (1 = ICO)
  data.setUint16(4, frames.length, Endian.little); // idCount

  var offset = dirSize;
  for (var i = 0; i < frames.length; i++) {
    final frame = frames[i];
    final entry = headerSize + i * entrySize;
    final dim = frame.size == 256 ? 0 : frame.size;
    data.setUint8(entry, dim);
    data.setUint8(entry + 1, dim);
    data.setUint8(entry + 2, 0); // bColorCount
    data.setUint8(entry + 3, 0); // bReserved
    data.setUint16(entry + 4, 1, Endian.little); // wPlanes
    data.setUint16(entry + 6, 32, Endian.little); // wBitCount
    data.setUint32(entry + 8, frame.pngBytes.length, Endian.little);
    data.setUint32(entry + 12, offset, Endian.little);
    bytes.setRange(offset, offset + frame.pngBytes.length, frame.pngBytes);
    offset += frame.pngBytes.length;
  }
  return bytes;
}

bool _hasPngSig(Uint8List bytes) {
  if (bytes.length < _pngSig.length) return false;
  for (var i = 0; i < _pngSig.length; i++) {
    if (bytes[i] != _pngSig[i]) return false;
  }
  return true;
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
