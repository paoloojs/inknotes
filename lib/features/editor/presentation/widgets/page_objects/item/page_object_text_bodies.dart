// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../../../core/text/bidi_text_utils.dart';
import '../../../../../../l10n/app_localizations.dart';
import '../../../../domain/page_model.dart';
import '../../../../domain/page_objects.dart';
import '../text/rich_text_editing_controller.dart';
import '../text/text_box_auto_grow.dart';
import '../text/text_box_smart_lists.dart';
import 'page_object_drag_controller.dart';

InputDecoration _transparentTextFieldDecoration({
  required String hintText,
  required TextStyle hintStyle,
}) => InputDecoration(
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  disabledBorder: InputBorder.none,
  errorBorder: InputBorder.none,
  focusedErrorBorder: InputBorder.none,
  filled: false,
  fillColor: Colors.transparent,
  hoverColor: Colors.transparent,
  isCollapsed: true,
  contentPadding: EdgeInsets.zero,
  hintText: hintText,
  hintStyle: hintStyle,
);

/// Non-focusable top drag bar for selected editable objects so dragging never
/// competes with `TextField` focus, caret placement, or text selection.
class _PageObjectDragHandleBar extends StatelessWidget {
  const _PageObjectDragHandleBar({
    required this.objectId,
    required this.pointerTracker,
    required this.child,
  });

  final String objectId;
  final PageObjectPointerTracker pointerTracker;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      descendantsAreFocusable: false,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Listener(
          key: ValueKey('drag_handle_$objectId'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: pointerTracker.handleDragBarPointerDown,
          onPointerMove: pointerTracker.handleDragBarPointerMove,
          onPointerUp: pointerTracker.handleDragBarPointerUp,
          onPointerCancel: pointerTracker.handleDragBarPointerCancel,
          child: child,
        ),
      ),
    );
  }
}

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
    if (textLocalPos.dy > painter.height + 6.0) return null;
    final pos = painter.getPositionForOffset(textLocalPos);
    return TextBoxSmartLists.toggleChecklistAtCharOffset(obj, pos.offset);
  }

  @override
  State<PageObjectTextBoxBody> createState() => _PageObjectTextBoxBodyState();
}

class _PageObjectTextBoxBodyState extends State<PageObjectTextBoxBody> {
  Offset? _lastFieldPointerDownLocal;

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

    if (widget.isThumbnail || !widget.isSelected || textObject.isLocked) {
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

    return _wrapBoxChrome(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Dedicated top drag handle so moving a selected TextBox never
          // competes with TextField focus, caret placement, or text selection.
          _PageObjectDragHandleBar(
            objectId: textObject.id,
            pointerTracker: widget.pointerTracker,
            child: Container(
              height: 18,
              color: const Color(0xFF2563EB).withValues(alpha: 0.08),
              alignment: Alignment.center,
              child: Container(
                width: 28,
                height: 3.5,
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.55),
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
                      final toggled =
                          PageObjectTextBoxBody.tryToggleChecklistAtTextOffset(
                            obj: current,
                            textLocalPos: tapPos,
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
                  decoration: _transparentTextFieldDecoration(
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top sticky strip doubles as dedicated drag bar when selected.
          if (isSelected && !isThumbnail && !stickyNote.isLocked)
            _PageObjectDragHandleBar(
              objectId: stickyNote.id,
              pointerTracker: pointerTracker,
              child: topBar,
            )
          else
            topBar,
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 5, 8, 6),
              child: isThumbnail || !isSelected || stickyNote.isLocked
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
                      decoration: _transparentTextFieldDecoration(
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
