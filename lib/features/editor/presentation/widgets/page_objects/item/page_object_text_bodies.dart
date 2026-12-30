// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../../../core/text/bidi_text_utils.dart';
import '../../../../../../l10n/app_localizations.dart';
import '../../../../domain/page_model.dart';
import '../../../../domain/page_objects.dart';
import '../page_object_top_drag_overlay.dart';
import '../text/rich_text_editing_controller.dart';
import '../text/text_box_auto_grow.dart';
import '../text/text_box_smart_lists.dart';
import 'page_object_drag_controller.dart';

/// Renders a [TextPageObject] either as static formatted rich text or as an
/// inline editable rich text box with a dedicated top drag handle, box
/// background/border styling, auto-grow vertical sizing, and interactive
/// checklist toggling (`☐ ↔ ☑`).
class PageObjectTextBoxBody extends StatefulWidget {
  const PageObjectTextBoxBody({
    super.key,
    required this.textObject,
    required this.page,
    required this.isSelected,
    this.isTextEditing = true,
    required this.isThumbnail,
    required this.tapRegionGroupId,
    required this.textController,
    required this.focusNode,
    required this.pointerTracker,
    required this.onSelect,
    required this.onTextChanged,
    this.onChecklistToggle,
  });

  final TextPageObject textObject;
  final EditorPageSession page;
  final bool isSelected;
  final bool isTextEditing;
  final bool isThumbnail;
  final Object tapRegionGroupId;
  final TextEditingController? textController;
  final FocusNode? focusNode;
  final PageObjectPointerTracker pointerTracker;
  final VoidCallback onSelect;
  final ValueChanged<PageObject> onTextChanged;
  final ValueChanged<TextPageObject>? onChecklistToggle;

  /// Hit-tests [localPos] (relative to the text content area) against rendered
  /// checklist glyphs and returns the toggled [TextPageObject], or `null` if
  /// the tap did not land on a `☐` / `☑` checkbox glyph.
  static TextPageObject? tryToggleChecklistAtTextOffset({
    required TextPageObject obj,
    required Offset textLocalPos,
    required double maxTextWidth,
    required bool isDarkBackground,
  }) {
    if (obj.isLocked || !TextBoxSmartLists.hasChecklistLines(obj.text)) {
      return null;
    }
    if (textLocalPos.dx < 0 || textLocalPos.dy < 0) return null;
    final layoutWidth = math.max(8.0, maxTextWidth);
    final dir = TextBoxRichStyleHelper.resolveTextDirection(obj);
    final painter = TextPainter(
      text: TextBoxRichStyleHelper.buildRichTextSpan(
        obj,
        isDarkBackground: isDarkBackground,
      ),
      textAlign: TextBoxRichStyleHelper.resolveTextAlign(
        obj.align,
        textDirection: dir,
      ),
      textDirection: dir,
    )..layout(minWidth: layoutWidth, maxWidth: layoutWidth);
    try {
      if (textLocalPos.dy > painter.height + 6.0) return null;
      final pos = painter.getPositionForOffset(textLocalPos);
      return TextBoxSmartLists.toggleChecklistAtCharOffset(obj, pos.offset);
    } finally {
      painter.dispose();
    }
  }

  @override
  State<PageObjectTextBoxBody> createState() => _PageObjectTextBoxBodyState();
}

class _PageObjectTextBoxBodyState extends State<PageObjectTextBoxBody> {
  final ScrollController _scrollController = ScrollController();
  Offset? _lastFieldPointerDownLocal;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Widget _wrapBoxChrome(Widget child) {
    final obj = widget.textObject;
    final hasBg = obj.backgroundColorValue != null;
    final hasBorder = obj.borderColorValue != null;
    if (!hasBg && !hasBorder) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: hasBg ? Color(obj.backgroundColorValue!) : null,
        borderRadius: BorderRadius.circular(6),
        border: hasBorder
            ? Border.all(color: Color(obj.borderColorValue!), width: 1.2)
            : null,
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final textObject = widget.textObject;
    final page = widget.page;
    final textColor = Color(
      textObject.resolvedColorArgb(isDarkBackground: page.isDarkBackground),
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
      isDarkBackground: page.isDarkBackground,
    );

    if (widget.isThumbnail ||
        !widget.isSelected ||
        !widget.isTextEditing ||
        textObject.isLocked) {
      return _wrapBoxChrome(
        Padding(
          padding: const EdgeInsets.all(6),
          child: textObject.text.isEmpty
              ? Text(
                  l10n.objectTextPlaceholder,
                  textAlign: align,
                  textDirection: fallbackDir,
                  style: baseStyle.copyWith(
                    color: textColor.withValues(alpha: 0.35),
                  ),
                )
              : Text.rich(
                  TextBoxRichStyleHelper.buildRichTextSpan(
                    textObject,
                    isDarkBackground: page.isDarkBackground,
                  ),
                  textAlign: align,
                  textDirection: resolvedDir,
                ),
        ),
      );
    }

    final dragBarH = PageObjectTopDragOverlay.dragBarHeightFor(textObject);
    return _wrapBoxChrome(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageObjectDragHandleBar(
            objectId: textObject.id,
            pointerTracker: widget.pointerTracker,
            child: Container(
              height: dragBarH,
              color: const Color(0xFF2563EB).withValues(alpha: 0.10),
              alignment: Alignment.center,
              child: Container(
                width: 34,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.62),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 3, 6, 4),
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (e) {
                  _lastFieldPointerDownLocal = e.localPosition;
                },
                child: TextField(
                  groupId: widget.tapRegionGroupId,
                  controller: widget.textController,
                  scrollController: _scrollController,
                  focusNode: widget.focusNode,
                  stylusHandwritingEnabled: false,
                  maxLines: null,
                  expands: true,
                  textDirection:
                      widget.textController is RichTextEditingController
                      ? (widget.textController! as RichTextEditingController)
                            .resolvedTextDirection
                      : resolvedDir,
                  textAlign: align,
                  style: baseStyle,
                  cursorColor: textColor,
                  onTap: () {
                    widget.onSelect();
                    final tapPos = _lastFieldPointerDownLocal;
                    _lastFieldPointerDownLocal = null;
                    if (tapPos != null && widget.onChecklistToggle != null) {
                      final latest = page.objectById(textObject.id);
                      final current = latest is TextPageObject
                          ? latest
                          : textObject;
                      final scrollOffset = _scrollController.hasClients
                          ? _scrollController.offset
                          : 0.0;
                      final toggled =
                          PageObjectTextBoxBody.tryToggleChecklistAtTextOffset(
                            obj: current,
                            textLocalPos: tapPos + Offset(0.0, scrollOffset),
                            maxTextWidth: current.width - 12.0,
                            isDarkBackground: page.isDarkBackground,
                          );
                      if (toggled != null) {
                        widget.onChecklistToggle!(toggled);
                      }
                    }
                    if (widget.focusNode != null &&
                        !widget.focusNode!.hasFocus) {
                      widget.focusNode!.requestFocus();
                    }
                  },
                  onTapOutside: (_) {},
                  onTapUpOutside: (_) {},
                  decoration: transparentPageObjectFieldDecoration(
                    hintText: l10n.objectTextHint,
                    hintStyle: baseStyle.copyWith(
                      color: textColor.withValues(alpha: 0.38),
                    ),
                  ),
                  onChanged: (value) {
                    final latest = page.objectById(textObject.id);
                    final current = latest is TextPageObject
                        ? latest
                        : textObject;
                    final controller = widget.textController;
                    var updated = controller is RichTextEditingController
                        ? controller.handleUserTextChanged(current)
                        : current.copyWith(text: value);
                    updated = TextBoxAutoGrow.ensureHeightFits(
                      updated,
                      isDarkBackground: page.isDarkBackground,
                      isWhiteboard: page.isWhiteboard,
                      pageHeight: page.height,
                    );
                    widget.onTextChanged(updated);
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Renders a [StickyNotePageObject] with its pastel card styling, top drag
/// strip, and static or inline editable text area.
class PageObjectStickyNoteBody extends StatelessWidget {
  const PageObjectStickyNoteBody({
    super.key,
    required this.stickyNote,
    required this.page,
    required this.isSelected,
    this.isTextEditing = true,
    required this.isThumbnail,
    required this.tapRegionGroupId,
    required this.textController,
    required this.focusNode,
    required this.pointerTracker,
    required this.onSelect,
    required this.onTextChanged,
  });

  final StickyNotePageObject stickyNote;
  final EditorPageSession page;
  final bool isSelected;
  final bool isTextEditing;
  final bool isThumbnail;
  final Object tapRegionGroupId;
  final TextEditingController? textController;
  final FocusNode? focusNode;
  final PageObjectPointerTracker pointerTracker;
  final VoidCallback onSelect;
  final ValueChanged<PageObject> onTextChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final fill = Color(stickyNote.noteColor.fillArgb);
    final accent = Color(stickyNote.noteColor.borderArgb);
    // Always dark, high-contrast ink on light pastel sticky note backgrounds.
    const stickyInkColor = Color(0xFF0F172A);
    final textStyle = TextStyle(
      fontSize: stickyNote.fontSize,
      color: stickyInkColor,
      height: 1.32,
    );

    final liveEditing =
        isSelected && isTextEditing && !isThumbnail && !stickyNote.isLocked;
    final topBarHeight = liveEditing
        ? PageObjectTopDragOverlay.dragBarHeightFor(stickyNote)
        : 18.0;
    final topBar = Container(
      height: topBarHeight,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: liveEditing ? 0.34 : 0.28),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
      ),
      alignment: Alignment.center,
      child: Container(
        width: liveEditing ? 34 : 24,
        height: liveEditing ? 4 : 3,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: liveEditing ? 0.78 : 0.65),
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (liveEditing)
            PageObjectDragHandleBar(
              objectId: stickyNote.id,
              pointerTracker: pointerTracker,
              child: topBar,
            )
          else
            topBar,
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 5, 8, 6),
              child: !liveEditing
                  ? Text(
                      stickyNote.text.isEmpty
                          ? l10n.objectStickyHint
                          : stickyNote.text,
                      textDirection: stickyNote.text.isEmpty
                          ? Directionality.of(context)
                          : detectTextDirection(stickyNote.text),
                      style: stickyNote.text.isEmpty
                          ? textStyle.copyWith(color: const Color(0xFF475569))
                          : textStyle,
                    )
                  : TextField(
                      groupId: tapRegionGroupId,
                      controller: textController,
                      focusNode: focusNode,
                      stylusHandwritingEnabled: false,
                      maxLines: null,
                      expands: true,
                      textDirection: detectTextDirection(
                        textController?.text ?? stickyNote.text,
                        fallback: Directionality.of(context),
                      ),
                      style: textStyle,
                      cursorColor: stickyInkColor,
                      onTap: () {
                        onSelect();
                        if (focusNode != null && !focusNode!.hasFocus) {
                          focusNode!.requestFocus();
                        }
                      },
                      onTapOutside: (_) {},
                      onTapUpOutside: (_) {},
                      decoration: transparentPageObjectFieldDecoration(
                        hintText: l10n.objectStickyHint,
                        hintStyle: textStyle.copyWith(
                          color: const Color(0xFF475569),
                        ),
                      ),
                      onChanged: (value) {
                        final latest = page.objectById(stickyNote.id);
                        final current = latest is StickyNotePageObject
                            ? latest
                            : stickyNote;
                        onTextChanged(current.copyWith(text: value));
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
