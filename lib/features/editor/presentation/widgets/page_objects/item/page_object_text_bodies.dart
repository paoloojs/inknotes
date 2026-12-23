// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../../l10n/app_localizations.dart';
import '../../../../domain/page_model.dart';
import '../../../../domain/page_objects.dart';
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

/// Renders a [TextPageObject] either as static formatted text or as an inline
/// editable text box with a dedicated top drag handle.
class PageObjectTextBoxBody extends StatelessWidget {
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final textColor = Color(
      textObject.resolvedColorArgb(isDarkBackground: page.isDarkBackground),
    );
    final align = switch (textObject.align) {
      TextObjectAlign.left => TextAlign.left,
      TextObjectAlign.center => TextAlign.center,
      TextObjectAlign.right => TextAlign.right,
    };
    final style = TextStyle(
      fontSize: textObject.fontSize,
      fontWeight: textObject.isBold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: textObject.isItalic ? FontStyle.italic : FontStyle.normal,
      color: textColor,
      height: 1.3,
    );

    if (isThumbnail || !isSelected || textObject.isLocked) {
      return Padding(
        padding: const EdgeInsets.all(6),
        child: Text(
          textObject.text.isEmpty
              ? l10n.objectTextPlaceholder
              : textObject.text,
          textAlign: align,
          style: textObject.text.isEmpty
              ? style.copyWith(color: textColor.withValues(alpha: 0.35))
              : style,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Dedicated top drag handle so moving a selected TextBox never competes
        // with TextField focus, caret placement, or text selection.
        _PageObjectDragHandleBar(
          objectId: textObject.id,
          pointerTracker: pointerTracker,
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
            child: TextField(
              groupId: tapRegionGroupId,
              controller: textController,
              focusNode: focusNode,
              stylusHandwritingEnabled: false,
              maxLines: null,
              expands: true,
              textAlign: align,
              style: style,
              cursorColor: textColor,
              onTap: () {
                onSelect();
                if (focusNode != null && !focusNode!.hasFocus) {
                  focusNode!.requestFocus();
                }
              },
              onTapOutside: (_) {},
              onTapUpOutside: (_) {},
              decoration: _transparentTextFieldDecoration(
                hintText: l10n.objectTextHint,
                hintStyle: style.copyWith(
                  color: textColor.withValues(alpha: 0.38),
                ),
              ),
              onChanged: (value) {
                final latest = page.objectById(textObject.id);
                final current = latest is TextPageObject ? latest : textObject;
                onTextChanged(current.copyWith(text: value));
              },
            ),
          ),
        ),
      ],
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
