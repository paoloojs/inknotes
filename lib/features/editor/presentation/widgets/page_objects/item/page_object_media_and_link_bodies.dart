// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../../../../core/logging/local_log_service.dart';
import '../../../../../../core/text/bidi_text_utils.dart';
import '../../../../../../l10n/app_localizations.dart';
import '../../../../domain/page_objects.dart';
import '../../../../rendering/latex_painter.dart';
import '../page_image_raster_layer.dart' show kMaxDecodedImageDimensionPx;

/// Renders an [ImagePageObject] bitmap inside [PageObjectItem] when inline
/// raster rendering is enabled (e.g., thumbnails or standalone widget mounts),
/// resolving the backing image file asynchronously with error logging.
class PageObjectImageBody extends StatefulWidget {
  const PageObjectImageBody({
    super.key,
    required this.imageObject,
    required this.renderImageRaster,
    required this.resolveImageFile,
  });

  final ImagePageObject imageObject;
  final bool renderImageRaster;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;

  @override
  State<PageObjectImageBody> createState() => _PageObjectImageBodyState();
}

class _PageObjectImageBodyState extends State<PageObjectImageBody> {
  File? _resolvedImageFile;
  String? _resolvedImageKey;

  @override
  void initState() {
    super.initState();
    unawaited(_loadImageIfNeeded());
  }

  @override
  void didUpdateWidget(covariant PageObjectImageBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    unawaited(_loadImageIfNeeded());
  }

  Future<void> _loadImageIfNeeded() async {
    if (!widget.renderImageRaster) return;
    final obj = widget.imageObject;
    final key = '${obj.imageRelPath}|${obj.fallbackAbsPath}';
    if (_resolvedImageKey == key && _resolvedImageFile != null) return;
    _resolvedImageKey = key;
    try {
      final file = await widget.resolveImageFile(obj);
      if (!mounted || _resolvedImageKey != key) return;
      setState(() => _resolvedImageFile = file);
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'PageObjectItem.resolveImageFile',
      );
      if (!mounted || _resolvedImageKey != key) return;
      setState(() => _resolvedImageFile = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.renderImageRaster) {
      return const SizedBox.expand();
    }
    final file = _resolvedImageFile;
    if (file == null) {
      return Container(
        decoration: BoxDecoration(
          color: const Color(0xFFE2E8F0),
          borderRadius: BorderRadius.circular(4),
        ),
        child: const Center(
          child: Icon(Icons.image_outlined, color: Color(0xFF64748B), size: 28),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: Image(
        image: ResizeImage(
          FileImage(file),
          width: kMaxDecodedImageDimensionPx,
          height: kMaxDecodedImageDimensionPx,
          policy: ResizeImagePolicy.fit,
        ),
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const Center(
          child: Icon(Icons.broken_image_outlined, color: Color(0xFFEF4444)),
        ),
      ),
    );
  }
}

/// Renders an [EquationPageObject] using [LatexPainter].
class PageObjectEquationBody extends StatelessWidget {
  const PageObjectEquationBody({
    super.key,
    required this.equation,
    required this.isDarkBackground,
  });

  final EquationPageObject equation;
  final bool isDarkBackground;

  @override
  Widget build(BuildContext context) {
    final color = Color(
      equation.resolvedColorArgb(isDarkBackground: isDarkBackground),
    );
    return Padding(
      padding: const EdgeInsets.all(6),
      child: CustomPaint(
        size: Size.infinite,
        painter: LatexPainter(
          latex: equation.latex,
          fontSize: equation.fontSizePt,
          color: color,
        ),
      ),
    );
  }
}

/// Renders an [InternalLinkPageObject] pill badge with dark/light paper
/// contrast, optional cross-notebook subtitle, semantics, and tooltip.
class PageObjectInternalLinkBody extends StatelessWidget {
  const PageObjectInternalLinkBody({
    super.key,
    required this.link,
    required this.isDarkBackground,
    required this.isThumbnail,
    this.suppressFollowTooltip = false,
  });

  final InternalLinkPageObject link;
  final bool isDarkBackground;
  final bool isThumbnail;
  final bool suppressFollowTooltip;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final accent = Color(link.colorArgb);
    final displayLabel = link.label.trim().isNotEmpty
        ? link.label.trim()
        : l10n.internalLinkDefaultLabel((link.targetPageIndex ?? 0) + 1);
    final subtitle = link.targetNotebookTitle?.trim();
    final isCrossNotebook =
        link.targetNotebookId != null &&
        (subtitle != null && subtitle.isNotEmpty);
    final fg = isDarkBackground
        ? Color.lerp(accent, Colors.white, 0.55)!
        : Color.lerp(accent, const Color(0xFF0F172A), 0.22)!;
    final showSubtitle = isCrossNotebook && link.height >= 44.0;

    final badge = Container(
      key: ValueKey('internal_link_badge_${link.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDarkBackground ? 0.24 : 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.74), width: 1.4),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: isDarkBackground ? 0.16 : 0.08),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(
            isCrossNotebook ? Icons.open_in_new_rounded : Icons.link_rounded,
            size: 15,
            color: fg,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: detectTextDirection(
                    displayLabel,
                    fallback: Directionality.of(context),
                  ),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: fg,
                    height: 1.15,
                  ),
                ),
                if (showSubtitle)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: detectTextDirection(
                      subtitle,
                      fallback: Directionality.of(context),
                    ),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      color: fg.withValues(alpha: 0.78),
                      height: 1.15,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            Icons.arrow_forward_ios_rounded,
            size: 11,
            color: fg.withValues(alpha: 0.75),
          ),
        ],
      ),
    );

    if (isThumbnail || suppressFollowTooltip) {
      return badge;
    }

    final tooltip = l10n.internalLinkFollowTooltip(isolateBidi(displayLabel));
    return Semantics(
      container: true,
      button: true,
      label: tooltip,
      tooltip: tooltip,
      child: Tooltip(message: tooltip, child: badge),
    );
  }
}
