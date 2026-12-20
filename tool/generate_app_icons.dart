import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

import 'vector_drawable_parser.dart';

/// Generates InkNotes desktop and branding icons directly from the canonical
/// Android Adaptive Icon VectorDrawables (`ic_launcher_background.xml` and
/// `ic_launcher_foreground.xml`), cropping to the `18..90` (`72x72`) visible
/// safe zone.
///
/// Outputs:
/// - `assets/branding/inknotes_icon_512.png` (512x512 full-bleed opaque PNG)
/// - `windows/runner/resources/app_icon.ico` (16..256 multi-res PNG-encoded ICO
///   with Windows 11-style rounded corners)
/// - `macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_*.png` (16..1024
///   PNGs defined by `Contents.json`, with macOS squircle + ~10% Dock padding)
///
/// Run with:
/// ```sh
/// flutter test tool/generate_app_icons.dart
/// ```
const String _bgXmlPath =
    'android/app/src/main/res/drawable/ic_launcher_background.xml';
const String _fgXmlPath =
    'android/app/src/main/res/drawable/ic_launcher_foreground.xml';
const String _brandingPngPath = 'assets/branding/inknotes_icon_512.png';
const String _windowsIcoPath = 'windows/runner/resources/app_icon.ico';
const String _macosAppIconDir =
    'macos/Runner/Assets.xcassets/AppIcon.appiconset';
const String _macosContentsJsonPath = '$_macosAppIconDir/Contents.json';

const double _visibleOrigin = 18.0;
const double _visibleExtent = 72.0;
const int _brandingSize = 512;
const List<int> _icoSizes = <int>[16, 32, 48, 64, 128, 256];
const double _windowsCornerRadiusRatio = 0.20;
const double _macosDockPaddingRatio = 0.10;
const double _macosSquircleExponent = 5.0;
const int _squircleOctantSteps = 64;
const List<int> _pngSig = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

typedef IcoFrame = ({int size, Uint8List pngBytes});

enum IconClipShape { fullBleed, roundedRect, macosSquircle }

void main() {
  test('generate branding PNG, Windows ICO, and macOS AppIcon PNGs', () async {
    final layers = <List<VectorPathCommand>>[
      parseVectorDrawable(File(_bgXmlPath).readAsStringSync()),
      parseVectorDrawable(File(_fgXmlPath).readAsStringSync()),
    ];

    final brandingPng = await renderIconPng(
      layers: layers,
      size: _brandingSize,
      clipShape: IconClipShape.fullBleed,
    );
    _writeFile(_brandingPngPath, brandingPng);

    final icoFrames = <IcoFrame>[];
    for (final size in _icoSizes) {
      final pngBytes = await renderIconPng(
        layers: layers,
        size: size,
        clipShape: IconClipShape.roundedRect,
        cornerRadiusRatio: _windowsCornerRadiusRatio,
      );
      icoFrames.add((size: size, pngBytes: pngBytes));
    }
    final icoBytes = encodeIco(icoFrames);
    _writeFile(_windowsIcoPath, icoBytes);

    final macosSpecs = parseMacosIconSpecs(
      File(_macosContentsJsonPath).readAsStringSync(),
    );
    final macosEntries = macosSpecs.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    for (final entry in macosEntries) {
      final pngBytes = await renderIconPng(
        layers: layers,
        size: entry.value,
        clipShape: IconClipShape.macosSquircle,
        paddingRatio: _macosDockPaddingRatio,
      );
      _writeFile('$_macosAppIconDir/${entry.key}', pngBytes);
    }

    stdout.writeln(
      'Generated $_brandingPngPath (${brandingPng.length} bytes, '
      '${_brandingSize}x$_brandingSize)',
    );
    stdout.writeln(
      'Generated $_windowsIcoPath (${icoBytes.length} bytes, '
      'sizes=${_icoSizes.join(',')})',
    );
    stdout.writeln(
      'Generated ${macosEntries.length} macOS icons in $_macosAppIconDir '
      '(sizes=${macosEntries.map((e) => e.value).join(',')})',
    );
  });
}

void _writeFile(String path, Uint8List bytes) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes, flush: true);
}

/// Parses unique `filename -> pixelSize` targets from a macOS `Contents.json`.
Map<String, int> parseMacosIconSpecs(String contentsJson) {
  final root = jsonDecode(contentsJson);
  if (root is! Map<String, Object?>) {
    throw const FormatException('Contents.json root must be a JSON object');
  }
  final images = root['images'];
  if (images is! List<Object?> || images.isEmpty) {
    throw const FormatException('Contents.json must contain an images array');
  }
  final specs = <String, int>{};
  for (final entry in images) {
    if (entry is! Map<String, Object?>) {
      throw const FormatException(
        'Contents.json image entry must be an object',
      );
    }
    final filename = entry['filename'];
    final sizeRaw = entry['size'];
    final scaleRaw = entry['scale'];
    if (filename is! String || sizeRaw is! String || scaleRaw is! String) {
      throw FormatException('Incomplete Contents.json image entry: $entry');
    }
    final sizeMatch = RegExp(r'^(\d+)x(\d+)$').firstMatch(sizeRaw);
    final scaleMatch = RegExp(r'^(\d+)x$').firstMatch(scaleRaw);
    if (sizeMatch == null || scaleMatch == null) {
      throw FormatException('Invalid size/scale in Contents.json: $entry');
    }
    final w = int.parse(sizeMatch.group(1)!);
    final h = int.parse(sizeMatch.group(2)!);
    final scale = int.parse(scaleMatch.group(1)!);
    if (w != h || w <= 0 || scale <= 0) {
      throw FormatException('Non-square or non-positive icon size: $entry');
    }
    final pixelSize = w * scale;
    final existing = specs[filename];
    if (existing != null && existing != pixelSize) {
      throw FormatException(
        'Conflicting pixel sizes for $filename: $existing vs $pixelSize',
      );
    }
    specs[filename] = pixelSize;
  }
  return specs;
}

/// Builds a closed symmetric superellipse (squircle) [ui.Path] inside [rect].
ui.Path buildSquirclePath(
  ui.Rect rect, {
  double exponent = _macosSquircleExponent,
  int octantSteps = _squircleOctantSteps,
}) {
  final cx = rect.center.dx;
  final cy = rect.center.dy;
  final a = rect.width / 2.0;
  final b = rect.height / 2.0;
  final corner = math.pow(0.5, 1.0 / exponent).toDouble();

  final u = List<double>.filled(octantSteps + 1, 0.0);
  final v = List<double>.filled(octantSteps + 1, 0.0);
  for (var i = 0; i <= octantSteps; i++) {
    final uiVal = corner * i / octantSteps;
    u[i] = uiVal;
    v[i] = math
        .pow((1.0 - math.pow(uiVal, exponent)).clamp(0.0, 1.0), 1.0 / exponent)
        .toDouble();
  }

  final path = ui.Path()..moveTo(cx + a, cy);
  for (var i = 1; i <= octantSteps; i++) {
    path.lineTo(cx + a * v[i], cy + b * u[i]);
  }
  for (var i = octantSteps - 1; i >= 0; i--) {
    path.lineTo(cx + a * u[i], cy + b * v[i]);
  }
  for (var i = 1; i <= octantSteps; i++) {
    path.lineTo(cx - a * u[i], cy + b * v[i]);
  }
  for (var i = octantSteps - 1; i >= 0; i--) {
    path.lineTo(cx - a * v[i], cy + b * u[i]);
  }
  for (var i = 1; i <= octantSteps; i++) {
    path.lineTo(cx - a * v[i], cy - b * u[i]);
  }
  for (var i = octantSteps - 1; i >= 0; i--) {
    path.lineTo(cx - a * u[i], cy - b * v[i]);
  }
  for (var i = 1; i <= octantSteps; i++) {
    path.lineTo(cx + a * u[i], cy - b * v[i]);
  }
  for (var i = octantSteps - 1; i >= 1; i--) {
    path.lineTo(cx + a * v[i], cy - b * u[i]);
  }
  path.close();
  return path;
}

/// Renders [layers] cropped to the `18..90` visible zone into a [size]x[size]
/// PNG via Skia.
Future<Uint8List> renderIconPng({
  required List<List<VectorPathCommand>> layers,
  required int size,
  required IconClipShape clipShape,
  double cornerRadiusRatio = 0.0,
  double paddingRatio = 0.0,
}) async {
  final recorder = ui.PictureRecorder();
  final canvasRect = ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble());
  final canvas = ui.Canvas(recorder, canvasRect);

  final inset = size * paddingRatio;
  final contentSize = size - inset * 2;
  final contentRect = ui.Rect.fromLTWH(inset, inset, contentSize, contentSize);

  switch (clipShape) {
    case IconClipShape.fullBleed:
      canvas.clipRect(contentRect);
    case IconClipShape.roundedRect:
      final radius = ui.Radius.circular(contentSize * cornerRadiusRatio);
      canvas.clipRRect(ui.RRect.fromRectAndRadius(contentRect, radius));
    case IconClipShape.macosSquircle:
      canvas.clipPath(buildSquirclePath(contentRect));
  }

  if (inset > 0) {
    canvas.translate(inset, inset);
  }
  final scale = contentSize / _visibleExtent;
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
