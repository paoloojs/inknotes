// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../../core/text/bidi_text_utils.dart';
import '../../../../core/widgets/text_box_rich_style_helper.dart';
import '../../../../l10n/app_localizations.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../domain/space_cut.dart';
import '../../rendering/page_canvas_painters.dart';
import '../../rendering/paper_template_painter.dart';
import '../../rendering/pdf_page_layer.dart';
import '../../rendering/shape_object_painter.dart';
import 'page_objects/item/page_object_media_and_link_bodies.dart';
import 'page_objects/item/page_object_study_tape_body.dart';
import 'page_objects/page_image_raster_layer.dart';

/// Complete logical-space page rendering stack displayed inside `ZoomboxPanel`,
/// preserving exact layer z-ordering and `RepaintBoundary` isolation parity
/// with `PageCardLayers`:
/// 1a. PDF background (`PdfPageLayer`) + reading filter
/// 1b. Paper template (`PaperTemplatePainter`)
/// 1c. `ImagePageObject` rasters beneath ink (`PageImageRasterLayer`)
/// 2a. Committed highlighters (`CommittedInkLayer.highlightersOnly`)
/// 2a-live. Live highlighter beneath committed pens (`ActiveHighlighterPainter`)
/// 2b. Committed pen & pencil strokes (`CommittedInkLayer.pensOnly`)
/// 2.5. Strict read-through non-image `PageObject`s (`ZoomboxPageObjectsLayer`)
/// 3. Active pen/shape/eraser/lasso overlay (`ActiveOverlayPainter`)
/// 3b. Laser trail overlay (`LaserOverlayPainter`)
class ZoomboxPageContentStack extends StatelessWidget {
  const ZoomboxPageContentStack({
    super.key,
    required this.page,
    required this.pdfReadingFilter,
    required this.zoomNotifier,
    required this.devicePixelRatio,
    required this.resolveImageFile,
    this.pdfZoomNotifier,
    this.hiddenObjectIds = const <String>{},
  });

  final EditorPageSession page;
  final PdfReadingFilter pdfReadingFilter;
  final ValueNotifier<double> zoomNotifier;
  final ValueNotifier<double>? pdfZoomNotifier;
  final double devicePixelRatio;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final Set<String> hiddenObjectIds;

  @override
  Widget build(BuildContext context) {
    final pageSize = Size(page.width, page.height);
    final effectiveDarkSurface =
        page.isDarkBackground ||
        (page.hasPdf && pdfReadingFilter == PdfReadingFilter.night);
    return SizedBox(
      width: pageSize.width,
      height: pageSize.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (page.hasPdf)
            RepaintBoundary(
              child: PdfPageLayer(
                key: ValueKey('zoombox_pdf_${page.id}'),
                document: page.pdfDocument!,
                pageNumber: page.pdfPageNumber!,
                pageWidth: page.width,
                pageHeight: page.height,
                zoomNotifier: pdfZoomNotifier ?? zoomNotifier,
                readingFilter: pdfReadingFilter,
              ),
            ),
          if (!page.hasPdf || page.template != PaperTemplate.blank)
            RepaintBoundary(
              child: CustomPaint(
                size: pageSize,
                painter: PaperTemplatePainter(
                  style: page.style,
                  drawPaperFill: !page.hasPdf,
                ),
              ),
            ),
          RepaintBoundary(
            child: PageImageRasterLayer(
              page: page,
              resolveImageFile: resolveImageFile,
              hiddenObjectIds: hiddenObjectIds,
            ),
          ),
          RepaintBoundary(
            child: CustomPaint(
              size: pageSize,
              painter: CommittedInkPainter(
                controller: page.canvasController,
                isDarkBackground: effectiveDarkSurface,
                layer: CommittedInkLayer.highlightersOnly,
                zoomListenable: zoomNotifier,
                devicePixelRatio: devicePixelRatio,
                useRasterCache: false,
              ),
            ),
          ),
          RepaintBoundary(
            child: IgnorePointer(
              child: CustomPaint(
                size: pageSize,
                painter: ActiveHighlighterPainter(
                  controller: page.canvasController,
                  isDarkBackground: effectiveDarkSurface,
                ),
              ),
            ),
          ),
          RepaintBoundary(
            child: CustomPaint(
              size: pageSize,
              painter: CommittedInkPainter(
                controller: page.canvasController,
                isDarkBackground: effectiveDarkSurface,
                layer: CommittedInkLayer.pensOnly,
                zoomListenable: zoomNotifier,
                devicePixelRatio: devicePixelRatio,
                useRasterCache: false,
              ),
            ),
          ),
          ZoomboxPageObjectsLayer(
            page: page,
            hiddenObjectIds: hiddenObjectIds,
            isDarkBackground: effectiveDarkSurface,
          ),
          RepaintBoundary(
            child: IgnorePointer(
              child: CustomPaint(
                size: pageSize,
                painter: ActiveOverlayPainter(
                  controller: page.canvasController,
                  isDarkBackground: effectiveDarkSurface,
                  includeHighlighter: false,
                ),
              ),
            ),
          ),
          RepaintBoundary(
            child: IgnorePointer(
              child: CustomPaint(
                size: pageSize,
                painter: LaserOverlayPainter(controller: page.canvasController),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Strict read-through layer rendering persisted non-image [PageObject]s
/// inside [ZoomboxPanel] in exact logical `(page.width x page.height)` page
/// coordinates.
///
/// Design invariants:
/// - **Z-ordering parity with `PageCardLayers`**: `ImagePageObject` rasters
///   are skipped here because `PageImageRasterLayer` renders them beneath ink;
///   all other objects (`TextPageObject`, `StickyNotePageObject`,
///   `ShapePageObject`, `EquationPageObject`, `TapePageObject`, and
///   `InternalLinkPageObject`) render above committed ink and below active
///   ink overlays.
/// - **Zero pointer or focus interference**: wrapped in `IgnorePointer`,
///   `ExcludeFocus`, and `ExcludeSemantics`, mounting only static display
///   widgets with zero `TextField`s, `FocusNode`s, selection chrome, handles,
///   or contextual toolbars.
/// - **Isolated repaints**: wrapped in a `RepaintBoundary` driven solely by
///   [EditorPageSession.sidecarRevision] and `spaceCutPreview`, so live stylus
///   `PointerMove` points never rebuild or repaint page objects.
class ZoomboxPageObjectsLayer extends StatelessWidget {
  const ZoomboxPageObjectsLayer({
    super.key,
    required this.page,
    this.hiddenObjectIds = const <String>{},
    this.isDarkBackground,
  });

  final EditorPageSession page;
  final Set<String> hiddenObjectIds;
  final bool? isDarkBackground;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: IgnorePointer(
        child: ExcludeFocus(
          child: ExcludeSemantics(
            child: KeyedSubtree(
              key: const Key('zoombox_page_objects_layer'),
              child: ValueListenableBuilder<int>(
                valueListenable: page.sidecarRevision,
                builder: (context, _, _) {
                  final visibleObjects = <PageObject>[
                    for (final obj in page.objects)
                      if (obj is! ImagePageObject &&
                          !hiddenObjectIds.contains(obj.id))
                        obj,
                  ];
                  if (visibleObjects.isEmpty) {
                    return const SizedBox.shrink();
                  }

                  return ValueListenableBuilder<SpaceCutPreviewState?>(
                    valueListenable: page.canvasController.spaceCutPreview,
                    builder: (context, preview, _) {
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          for (final obj in visibleObjects)
                            _ZoomboxReadOnlyObjectItem(
                              key: ValueKey('zoombox_obj_${obj.id}'),
                              object:
                                  (preview != null &&
                                      preview.affectedObjectIds.contains(
                                        obj.id,
                                      ))
                                  ? obj.copyWithRect(y: obj.y + preview.deltaY)
                                  : obj,
                              isDarkBackground:
                                  isDarkBackground ?? page.isDarkBackground,
                            ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ZoomboxReadOnlyObjectItem extends StatelessWidget {
  const _ZoomboxReadOnlyObjectItem({
    super.key,
    required this.object,
    required this.isDarkBackground,
  });

  final PageObject object;
  final bool isDarkBackground;

  @override
  Widget build(BuildContext context) {
    final obj = object;
    final Widget body = switch (obj) {
      ShapePageObject shape => CustomPaint(
        size: Size(shape.width, shape.height),
        painter: SingleShapeObjectPainter(
          shape: shape,
          isDarkBackground: isDarkBackground,
        ),
      ),
      TextPageObject textObj => _ZoomboxTextObjectBody(
        textObject: textObj,
        isDarkBackground: isDarkBackground,
      ),
      StickyNotePageObject sticky => _ZoomboxStickyNoteObjectBody(
        stickyNote: sticky,
      ),
      EquationPageObject eq => PageObjectEquationBody(
        equation: eq,
        isDarkBackground: isDarkBackground,
      ),
      TapePageObject tape => PageObjectStudyTapeBody(tape: tape),
      InternalLinkPageObject link => PageObjectInternalLinkBody(
        link: link,
        isDarkBackground: isDarkBackground,
        isThumbnail: true,
      ),
      ImagePageObject _ => const SizedBox.shrink(),
    };

    final Widget child = obj.rotationRadians != 0.0
        ? Transform.rotate(
            angle: obj.rotationRadians,
            alignment: Alignment.center,
            child: body,
          )
        : body;

    return Positioned(
      left: obj.x,
      top: obj.y,
      width: obj.width,
      height: obj.height,
      child: child,
    );
  }
}

class _ZoomboxTextObjectBody extends StatelessWidget {
  const _ZoomboxTextObjectBody({
    required this.textObject,
    required this.isDarkBackground,
  });

  final TextPageObject textObject;
  final bool isDarkBackground;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final textColor = Color(
      textObject.resolvedColorArgb(isDarkBackground: isDarkBackground),
    );
    final fallbackDir = Directionality.of(context);
    final resolvedDir = TextBoxRichStyleHelper.resolveTextDirection(
      textObject,
      fallback: fallbackDir,
    );
    final align = TextBoxRichStyleHelper.resolveTextAlign(
      textObject.align,
      textDirection: resolvedDir,
    );
    final baseStyle = TextBoxRichStyleHelper.buildBaseTextStyle(
      textObject,
      isDarkBackground: isDarkBackground,
    );

    final Widget content = Padding(
      padding: const EdgeInsets.all(6),
      child: textObject.text.isEmpty
          ? Text(
              l10n?.objectTextPlaceholder ?? '',
              textAlign: align,
              textDirection: fallbackDir,
              style: baseStyle.copyWith(
                color: textColor.withValues(alpha: 0.35),
              ),
            )
          : Text.rich(
              TextBoxRichStyleHelper.buildRichTextSpan(
                textObject,
                isDarkBackground: isDarkBackground,
              ),
              textAlign: align,
              textDirection: resolvedDir,
            ),
    );

    final hasBg = textObject.backgroundColorValue != null;
    final hasBorder = textObject.borderColorValue != null;
    if (!hasBg && !hasBorder) return content;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: hasBg ? Color(textObject.backgroundColorValue!) : null,
        borderRadius: BorderRadius.circular(6),
        border: hasBorder
            ? Border.all(color: Color(textObject.borderColorValue!), width: 1.2)
            : null,
      ),
      child: content,
    );
  }
}

class _ZoomboxStickyNoteObjectBody extends StatelessWidget {
  const _ZoomboxStickyNoteObjectBody({required this.stickyNote});

  final StickyNotePageObject stickyNote;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final fill = Color(stickyNote.noteColor.fillArgb);
    final accent = Color(stickyNote.noteColor.borderArgb);
    const stickyInkColor = Color(0xFF0F172A);
    final textStyle = TextStyle(
      fontSize: stickyNote.fontSize,
      color: stickyInkColor,
      height: 1.32,
    );

    final topBar = Container(
      height: 18,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.28),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
      ),
      alignment: Alignment.center,
      child: Container(
        width: 24,
        height: 3,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (stickyNote.height >= 24.0) topBar,
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 5, 8, 6),
                child: Text(
                  stickyNote.text.isEmpty
                      ? (l10n?.objectStickyHint ?? '')
                      : stickyNote.text,
                  textDirection: stickyNote.text.isEmpty
                      ? Directionality.of(context)
                      : detectTextDirection(stickyNote.text),
                  style: stickyNote.text.isEmpty
                      ? textStyle.copyWith(color: const Color(0xFF475569))
                      : textStyle,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
