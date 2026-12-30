// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../domain/editor_tool_state.dart';

/// Renders a single [PdfDocument] page via PDFium (`pdfrx`) into the exact
/// logical `(pageWidth x pageHeight)` coordinate box of the editor page so the
/// vector ink layer stays 1:1 aligned at every zoom and pan level.
///
/// - On the main canvas (`isThumbnail: false`), listens to [zoomNotifier] with
///   a light debounce and re-renders at sharper resolution when zooming in,
///   while keeping the previous bitmap visible to prevent flicker.
/// - In the thumbnail drawer (`isThumbnail: true`), renders once at compact
///   thumbnail resolution.
class PdfPageLayer extends StatefulWidget {
  const PdfPageLayer({
    super.key,
    required this.document,
    required this.pageNumber,
    required this.pageWidth,
    required this.pageHeight,
    this.zoomNotifier,
    this.isThumbnail = false,
    this.readingFilter = PdfReadingFilter.original,
  });

  final PdfDocument document;
  final int pageNumber;
  final double pageWidth;
  final double pageHeight;
  final ValueListenable<double>? zoomNotifier;
  final bool isThumbnail;

  /// Screen-only reading filter (`Original` / `Night` / `Sepia`) applied via
  /// `ColorFilter.matrix` without re-rasterizing PDFium bitmaps or altering
  /// vector PDF exports.
  final PdfReadingFilter readingFilter;

  /// Maximum GPU texture edge (in physical pixels) allowed for rendered PDF
  /// bitmaps so giant CAD/poster pages stay within VRAM limits.
  static const double maxTextureEdgePx = 3072.0;

  /// Safe lower floor for main-canvas render scale unless the page itself is
  /// so large that even `0.05x` would exceed [maxTextureEdgePx].
  static const double minSafeRenderScale = 0.05;

  /// Computes the target PDFium rasterization scale for a page of
  /// `[pageWidth] × [pageHeight]` points at [zoom] and [devicePixelRatio],
  /// guaranteeing `max(width, height) * scale <= maxTextureEdgePx`.
  @visibleForTesting
  static double computeDesiredRenderScale({
    required double pageWidth,
    required double pageHeight,
    required double zoom,
    required double devicePixelRatio,
    required bool isThumbnail,
  }) {
    final maxDim = math.max(1.0, math.max(pageWidth, pageHeight));
    final maxAllowedScale = maxTextureEdgePx / maxDim;
    if (isThumbnail) {
      final desiredThumb = (240.0 / maxDim).clamp(minSafeRenderScale, 0.75);
      return math.min(desiredThumb, maxAllowedScale);
    }
    final desired = (zoom * devicePixelRatio * 1.15).clamp(1.25, 4.0);
    final capped = math.min(desired, maxAllowedScale);
    if (capped < minSafeRenderScale) {
      return math.max(1.0 / maxDim, capped);
    }
    return capped.clamp(minSafeRenderScale, 4.0);
  }

  /// Tracks currently live PDFium display bitmaps across mounted [PdfPageLayer]s.
  static int get activeBitmapCount => _PdfPageLayerState._activeBitmapCount;

  @override
  State<PdfPageLayer> createState() => _PdfPageLayerState();
}

class _PdfPageLayerState extends State<PdfPageLayer> {
  static int _activeBitmapCount = 0;

  ui.Image? _renderedImage;
  double _renderedScale = 0.0;
  PdfPageRenderCancellationToken? _activeToken;
  Timer? _zoomDebounce;
  bool _hasError = false;
  int _renderGeneration = 0;

  @override
  void initState() {
    super.initState();
    widget.zoomNotifier?.addListener(_onZoomChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scheduleRender(immediate: true);
    });
  }

  @override
  void didUpdateWidget(covariant PdfPageLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.zoomNotifier != widget.zoomNotifier) {
      oldWidget.zoomNotifier?.removeListener(_onZoomChanged);
      widget.zoomNotifier?.addListener(_onZoomChanged);
    }

    if (oldWidget.document != widget.document ||
        oldWidget.pageNumber != widget.pageNumber ||
        oldWidget.isThumbnail != widget.isThumbnail) {
      _cancelInFlight();
      _disposeImage();
      _renderedScale = 0.0;
      _hasError = false;
      _scheduleRender(immediate: true);
    }
  }

  void _onZoomChanged() {
    if (widget.isThumbnail || !mounted) return;
    final targetScale = _computeDesiredRenderScale();
    // Re-render only when zoom changes materially (>22%) to avoid redundant work.
    if (_renderedScale > 0 &&
        (targetScale - _renderedScale).abs() / _renderedScale < 0.22) {
      return;
    }
    _scheduleRender(immediate: false);
  }

  void _scheduleRender({required bool immediate}) {
    _zoomDebounce?.cancel();
    if (immediate) {
      unawaited(_renderPage());
    } else {
      _zoomDebounce = Timer(const Duration(milliseconds: 120), _renderPage);
    }
  }

  double _computeDesiredRenderScale() {
    final dpr = View.maybeOf(context)?.devicePixelRatio ?? 1.5;
    final zoom = widget.zoomNotifier?.value ?? 1.0;
    return PdfPageLayer.computeDesiredRenderScale(
      pageWidth: widget.pageWidth,
      pageHeight: widget.pageHeight,
      zoom: zoom,
      devicePixelRatio: dpr,
      isThumbnail: widget.isThumbnail,
    );
  }

  Future<void> _renderPage() async {
    if (!mounted) return;
    final pageIndex = widget.pageNumber - 1;
    if (pageIndex < 0 || pageIndex >= widget.document.pages.length) return;

    _cancelInFlight();
    final generation = ++_renderGeneration;
    final pdfPage = widget.document.pages[pageIndex];
    final token = pdfPage.createCancellationToken();
    _activeToken = token;

    final scale = _computeDesiredRenderScale();
    final targetW = math.max(1, (pdfPage.width * scale).round());
    final targetH = math.max(1, (pdfPage.height * scale).round());

    try {
      final image = await pdfPage.renderForDisplay(
        width: targetW,
        height: targetH,
        fullWidth: targetW.toDouble(),
        fullHeight: targetH.toDouble(),
        backgroundColor: 0xFFFFFFFF,
        cancellationToken: token,
      );

      if (!mounted || generation != _renderGeneration) {
        image?.dispose();
        return;
      }

      if (image != null) {
        final previous = _renderedImage;
        _activeBitmapCount++;
        setState(() {
          _renderedImage = image;
          _renderedScale = scale;
          _hasError = false;
        });
        if (previous != null) {
          _activeBitmapCount = math.max(0, _activeBitmapCount - 1);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            previous.dispose();
          });
        }
      }
    } catch (_) {
      if (!mounted || generation != _renderGeneration) return;
      if (_renderedImage == null) {
        setState(() => _hasError = true);
      }
    }
  }

  void _cancelInFlight() {
    _renderGeneration++;
    _zoomDebounce?.cancel();
    _zoomDebounce = null;
    _activeToken?.cancel();
    _activeToken = null;
  }

  void _disposeImage() {
    final img = _renderedImage;
    if (img != null) {
      _renderedImage = null;
      _activeBitmapCount = math.max(0, _activeBitmapCount - 1);
      img.dispose();
    }
  }

  @override
  void dispose() {
    widget.zoomNotifier?.removeListener(_onZoomChanged);
    _cancelInFlight();
    _disposeImage();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final painted = CustomPaint(
      size: Size(widget.pageWidth, widget.pageHeight),
      painter: _PdfBitmapPainter(image: _renderedImage, hasError: _hasError),
    );
    final matrix = widget.readingFilter.colorMatrix;
    if (matrix == null) return painted;
    return ColorFiltered(
      key: ValueKey('pdf_color_filter_${widget.readingFilter.name}'),
      colorFilter: ColorFilter.matrix(matrix),
      child: painted,
    );
  }
}

final class _PdfBitmapPainter extends CustomPainter {
  const _PdfBitmapPainter({required this.image, required this.hasError});

  final ui.Image? image;
  final bool hasError;

  @override
  void paint(Canvas canvas, Size size) {
    // Crisp white PDF sheet base while loading.
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);

    final img = image;
    if (img != null) {
      final src = Rect.fromLTWH(
        0,
        0,
        img.width.toDouble(),
        img.height.toDouble(),
      );
      final dst = Offset.zero & size;
      canvas.drawImageRect(
        img,
        src,
        dst,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..isAntiAlias = true,
      );
      return;
    }

    if (hasError) {
      final borderPaint = Paint()
        ..color = const Color(0xFFEF4444)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0;
      canvas.drawRect((Offset.zero & size).deflate(12), borderPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _PdfBitmapPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.hasError != hasError;
}
