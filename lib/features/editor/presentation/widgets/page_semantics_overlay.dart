// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../../core/text/bidi_text_utils.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/latex_engine.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../state/notebook_editor_controller.dart';
import 'page_objects/text/rich_text_editing_controller.dart';

/// Lightweight, targeted canvas accessibility layer exposing structured
/// [Semantics] nodes for a page landmark and each persisted [PageObject].
///
/// Rebuilds **only** when [EditorPageSession.sidecarRevision] (or the optional
/// [activeTextBindingNotifier]) changes — zero rebuilds on `PointerMove`, pan,
/// or zoom — and skips whichever [TextPageObject] or [StickyNotePageObject] is
/// currently mounted in live [TextField] editing so screen readers never hear
/// duplicate announcements.
class PageSemanticsOverlay extends StatelessWidget {
  const PageSemanticsOverlay({
    super.key,
    required this.page,
    required this.pageIndex,
    required this.totalPages,
    required this.objectsInteractive,
    this.pdfOutlineTitle,
    this.selectedObjectId,
    this.activeTextBindingNotifier,
    this.onFollowInternalLink,
    this.onToggleTape,
  });

  final EditorPageSession page;
  final int pageIndex;
  final int totalPages;
  final bool objectsInteractive;
  final String? pdfOutlineTitle;
  final String? selectedObjectId;
  final ValueListenable<ActiveTextEditingBinding?>? activeTextBindingNotifier;
  final ValueChanged<InternalLinkPageObject>? onFollowInternalLink;
  final ValueChanged<TapePageObject>? onToggleTape;

  /// Resolves the first embedded PDF outline title matching [pageIndex], or
  /// `null` if no PDF outline entry targets this page.
  static String? resolvePdfOutlineTitle(
    NotebookEditorController notebook,
    int pageIndex,
  ) {
    for (final item in notebook.pdfOutlineItems) {
      if (item.pageIndex == pageIndex) {
        final trimmed = item.title.trim();
        if (trimmed.isNotEmpty) return trimmed;
      }
    }
    return null;
  }

  /// Formats the screen-reader landmark label for a page or infinite whiteboard.
  static String buildPageLandmarkLabel(
    AppLocalizations l10n, {
    required bool isWhiteboard,
    required int pageIndex,
    required int totalPages,
    String? manualOutlineTitle,
    String? pdfOutlineTitle,
  }) {
    final manual = manualOutlineTitle?.trim();
    final pdf = pdfOutlineTitle?.trim();
    final title = (manual != null && manual.isNotEmpty)
        ? manual
        : (pdf != null && pdf.isNotEmpty ? pdf : null);

    if (isWhiteboard) {
      return title != null
          ? l10n.canvasSemanticsWhiteboardWithTitle(isolateBidi(title))
          : l10n.canvasSemanticsWhiteboard;
    }
    final pageNumber = pageIndex + 1;
    final safeTotal = math.max(1, totalPages);
    return title != null
        ? l10n.canvasSemanticsPageWithTitle(
            pageNumber,
            safeTotal,
            isolateBidi(title),
          )
        : l10n.canvasSemanticsPage(pageNumber, safeTotal);
  }

  /// Formats the localized semantic label for [obj].
  static String buildObjectLabel(AppLocalizations l10n, PageObject obj) {
    return switch (obj) {
      final TextPageObject textObj => _textBoxLabel(l10n, textObj),
      final StickyNotePageObject sticky => _stickyNoteLabel(l10n, sticky),
      final EquationPageObject eq => _equationLabel(l10n, eq),
      final InternalLinkPageObject link => _internalLinkLabel(l10n, link),
      final TapePageObject tape => _studyTapeLabel(l10n, tape),
      final ShapePageObject shape => l10n.canvasSemanticsShape(
        localizedShapeKindLabel(l10n, shape.shapeKind),
      ),
      ImagePageObject _ => l10n.canvasSemanticsImage,
    };
  }

  static String _textBoxLabel(AppLocalizations l10n, TextPageObject obj) {
    final plain = obj.text.trim();
    return plain.isEmpty ? l10n.canvasSemanticsTextBoxEmpty : plain;
  }

  static String _stickyNoteLabel(
    AppLocalizations l10n,
    StickyNotePageObject obj,
  ) {
    final body = obj.text.trim();
    return body.isEmpty
        ? l10n.canvasSemanticsStickyNoteEmpty
        : l10n.canvasSemanticsStickyNote(isolateBidi(body));
  }

  static String _equationLabel(AppLocalizations l10n, EquationPageObject obj) {
    final readable = LatexEngine.toReadablePlainText(obj.latex);
    return readable.isEmpty
        ? l10n.canvasSemanticsEquationEmpty
        : l10n.canvasSemanticsEquation(readable);
  }

  static String _internalLinkLabel(
    AppLocalizations l10n,
    InternalLinkPageObject obj,
  ) {
    final pageNumber = (obj.targetPageIndex ?? 0) + 1;
    final rawLabel = obj.label.trim();
    final nbTitle = obj.targetNotebookTitle?.trim();
    final isCrossNotebook =
        obj.targetNotebookId != null && nbTitle != null && nbTitle.isNotEmpty;

    if (isCrossNotebook) {
      final isolatedNb = isolateBidi(nbTitle);
      return rawLabel.isNotEmpty
          ? l10n.canvasSemanticsInternalLinkCrossNotebook(
              isolateBidi(rawLabel),
              isolatedNb,
              pageNumber,
            )
          : l10n.canvasSemanticsInternalLinkCrossNotebookDefault(
              isolatedNb,
              pageNumber,
            );
    }
    return rawLabel.isNotEmpty
        ? l10n.canvasSemanticsInternalLink(isolateBidi(rawLabel), pageNumber)
        : l10n.canvasSemanticsInternalLinkDefault(pageNumber);
  }

  static String _studyTapeLabel(AppLocalizations l10n, TapePageObject obj) {
    final rawLabel = obj.label?.trim() ?? '';
    if (obj.isRevealed) {
      return rawLabel.isNotEmpty
          ? l10n.canvasSemanticsStudyTapeRevealedWithLabel(
              isolateBidi(rawLabel),
            )
          : l10n.canvasSemanticsStudyTapeRevealed;
    }
    return rawLabel.isNotEmpty
        ? l10n.canvasSemanticsStudyTapeHiddenWithLabel(isolateBidi(rawLabel))
        : l10n.canvasSemanticsStudyTapeHidden;
  }

  bool _isLiveEditingObject(PageObject obj) {
    if (obj.isLocked) return false;
    if (obj is! TextPageObject && obj is! StickyNotePageObject) return false;
    if (activeTextBindingNotifier?.value?.objectId == obj.id) return true;
    return objectsInteractive &&
        selectedObjectId == obj.id &&
        !page.canvasController.hasLassoSelection;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (l10n == null) return const SizedBox.shrink();

    final bindingListenable = activeTextBindingNotifier;
    final listenable = bindingListenable == null
        ? page.sidecarRevision
        : Listenable.merge(<Listenable>[
            page.sidecarRevision,
            bindingListenable,
          ]);

    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final landmarkLabel = buildPageLandmarkLabel(
          l10n,
          isWhiteboard: page.isWhiteboard,
          pageIndex: pageIndex,
          totalPages: totalPages,
          manualOutlineTitle: page.cleanOutlineTitle,
          pdfOutlineTitle: pdfOutlineTitle,
        );
        final objects = page.objects;

        return Semantics(
          key: ValueKey('semantics_page_${page.id}'),
          container: true,
          explicitChildNodes: true,
          label: landmarkLabel,
          child: objects.isEmpty
              ? const SizedBox.expand()
              : Stack(
                  clipBehavior: Clip.none,
                  fit: StackFit.expand,
                  children: [
                    for (final obj in objects)
                      if (!_isLiveEditingObject(obj))
                        _buildObjectNode(l10n, obj),
                  ],
                ),
        );
      },
    );
  }

  Widget _buildObjectNode(AppLocalizations l10n, PageObject obj) {
    final label = buildObjectLabel(l10n, obj);
    final Widget semanticNode = switch (obj) {
      final TextPageObject textObj => Semantics(
        key: ValueKey('semantics_page_obj_${obj.id}'),
        container: true,
        readOnly: true,
        label: label,
        textDirection: textObj.text.trim().isEmpty
            ? null
            : detectTextDirection(textObj.text),
        child: const SizedBox.expand(),
      ),
      final StickyNotePageObject sticky => Semantics(
        key: ValueKey('semantics_page_obj_${obj.id}'),
        container: true,
        readOnly: true,
        label: label,
        textDirection: sticky.text.trim().isEmpty
            ? null
            : detectTextDirection(sticky.text),
        child: const SizedBox.expand(),
      ),
      EquationPageObject _ => Semantics(
        key: ValueKey('semantics_page_obj_${obj.id}'),
        container: true,
        readOnly: true,
        label: label,
        textDirection: TextDirection.ltr,
        child: const SizedBox.expand(),
      ),
      final InternalLinkPageObject link => Semantics(
        key: ValueKey('semantics_page_obj_${obj.id}'),
        container: true,
        link: true,
        button: true,
        label: label,
        onTap: onFollowInternalLink == null
            ? null
            : () => onFollowInternalLink!(link),
        child: const SizedBox.expand(),
      ),
      final TapePageObject tape => Semantics(
        key: ValueKey('semantics_page_obj_${obj.id}'),
        container: true,
        button: true,
        toggled: tape.isRevealed,
        label: label,
        onTap: onToggleTape == null ? null : () => onToggleTape!(tape),
        child: const SizedBox.expand(),
      ),
      ShapePageObject _ => Semantics(
        key: ValueKey('semantics_page_obj_${obj.id}'),
        container: true,
        readOnly: true,
        label: label,
        child: const SizedBox.expand(),
      ),
      ImagePageObject _ => Semantics(
        key: ValueKey('semantics_page_obj_${obj.id}'),
        container: true,
        image: true,
        readOnly: true,
        label: label,
        child: const SizedBox.expand(),
      ),
    };

    return Positioned(
      left: obj.x,
      top: obj.y,
      width: math.max(1.0, obj.width),
      height: math.max(1.0, obj.height),
      child: semanticNode,
    );
  }
}
