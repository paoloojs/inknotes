// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../../../../core/document_model/document_model.dart';
import '../../../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../domain/page_model.dart';
import '../page_object_handle_geometry.dart';
import 'rich_text_editing_controller.dart';
import 'text_floating_toolbar_actions.dart';
import 'text_floating_toolbar_main_pill.dart';
import 'text_floating_toolbar_more_menu.dart';
import 'text_floating_toolbar_popovers.dart';

export 'text_floating_toolbar_actions.dart' show TextFloatingSubPopover;

/// Compact dark/adaptive Floating Text Formatting Bar anchored above a
/// selected [TextPageObject].
///
/// Strictly non-focusable (`Focus(canRequestFocus: false,
/// descendantsAreFocusable: false)`), shares `TapRegion.groupId` with the
/// active `TextField`, and routes every control through [StylusTapTarget] +
/// `onClaimPointer` so formatting partial selections never loses selection,
/// never drops focus, and never closes the virtual keyboard.
class TextFloatingToolbar extends StatefulWidget {
  const TextFloatingToolbar({
    super.key,
    required this.textObject,
    required this.onUpdate,
    required this.onDelete,
    this.page,
    this.activeBindingListenable,
    this.customColors = const <int>[],
    this.onAddCustomColor,
    this.onSetDefaultStyle,
    this.onInsertInternalLink,
    this.onSaveAsElement,
    this.onDuplicate,
    this.onBringToFront,
    this.onSendToBack,
    this.onClaimPointer,
    this.openSubPopoversAbove = false,
    this.maxPopoverWidth,
    this.maxPopoverHeight,
  });

  static const double estimatedWidth = 296.0;
  static const double estimatedHeight = 40.0;
  static const double topSafeInset = 68.0;
  static const double edgeMargin = 10.0;

  final TextPageObject textObject;
  final ValueChanged<TextPageObject> onUpdate;
  final VoidCallback onDelete;
  final EditorPageSession? page;
  final ValueListenable<ActiveTextEditingBinding?>? activeBindingListenable;
  final List<int> customColors;
  final ValueChanged<int>? onAddCustomColor;
  final ValueChanged<TextPageObject>? onSetDefaultStyle;
  final VoidCallback? onInsertInternalLink;
  final VoidCallback? onSaveAsElement;
  final VoidCallback? onDuplicate;
  final VoidCallback? onBringToFront;
  final VoidCallback? onSendToBack;
  final ValueChanged<int>? onClaimPointer;
  final bool openSubPopoversAbove;
  final double? maxPopoverWidth;
  final double? maxPopoverHeight;

  static Offset computeClampedPosition({
    required Rect boxViewportRect,
    required Size viewportSize,
    required double viewInsetsBottom,
    double toolbarWidth = estimatedWidth,
    double toolbarHeight = estimatedHeight,
    double topInset = topSafeInset,
    double margin = edgeMargin,
  }) => TextFloatingToolbarActions.computeClampedPosition(
    boxViewportRect: boxViewportRect,
    viewportSize: viewportSize,
    viewInsetsBottom: viewInsetsBottom,
    toolbarWidth: toolbarWidth,
    toolbarHeight: toolbarHeight,
    topInset: topInset,
    margin: margin,
  );

  @override
  State<TextFloatingToolbar> createState() => _TextFloatingToolbarState();
}

class _TextFloatingToolbarState extends State<TextFloatingToolbar> {
  TextFloatingSubPopover _openSub = TextFloatingSubPopover.none;

  @override
  void didUpdateWidget(covariant TextFloatingToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.textObject.id != widget.textObject.id ||
        widget.textObject.isLocked) {
      _openSub = TextFloatingSubPopover.none;
    }
  }

  void _toggleSub(TextFloatingSubPopover target) {
    setState(() {
      _openSub = _openSub == target ? TextFloatingSubPopover.none : target;
    });
  }

  ActiveTextEditingBinding? get _currentBinding {
    final b = widget.activeBindingListenable?.value;
    if (b == null || b.objectId != widget.textObject.id) return null;
    return b.controller.isDisposed ? null : b;
  }

  TextPageObject get _latestObject {
    final fromPage = widget.page?.objectById(widget.textObject.id);
    return fromPage is TextPageObject ? fromPage : widget.textObject;
  }

  bool get _objectStillExists =>
      widget.page == null ||
      widget.page!.objectById(widget.textObject.id) is TextPageObject;

  void _applyStyle({
    bool? isBold,
    bool? isItalic,
    bool? isUnderline,
    bool? isStrikethrough,
    int? colorValue,
    bool setAdaptiveColor = false,
    int? highlightColorValue,
    bool clearHighlight = false,
    double? fontSize,
    TextObjectFontFamily? fontFamily,
  }) {
    final latest = _latestObject;
    final updated = TextFloatingToolbarActions.applyInlineOrBoxStyle(
      obj: latest,
      binding: _currentBinding,
      page: widget.page,
      isBold: isBold,
      isItalic: isItalic,
      isUnderline: isUnderline,
      isStrikethrough: isStrikethrough,
      colorValue: colorValue,
      setAdaptiveColor: setAdaptiveColor,
      highlightColorValue: highlightColorValue,
      clearHighlight: clearHighlight,
      fontSize: fontSize,
      fontFamily: fontFamily,
    );
    if (updated != latest) widget.onUpdate(updated);
  }

  Future<void> _openCustomColorPicker({
    required int initialArgb,
    required void Function(int opaqueArgb) onPicked,
    bool allowSaveToPalette = false,
  }) async {
    final result = await showHsvColorPickerDialog(
      context,
      initialArgb: initialArgb,
      emphasizeSave: false,
    );
    if (!mounted || result == null || !_objectStillExists) return;
    final opaque = 0xFF000000 | (result.argb & 0x00FFFFFF);
    if (allowSaveToPalette && result.saveToPalette) {
      widget.onAddCustomColor?.call(opaque);
    }
    onPicked(opaque);
  }

  void _closeSub() => setState(() => _openSub = TextFloatingSubPopover.none);

  void _pickColor(
    int initialArgb,
    void Function(int opaqueArgb) onPicked, {
    bool allowSaveToPalette = false,
  }) => unawaited(
    _openCustomColorPicker(
      initialArgb: initialArgb,
      allowSaveToPalette: allowSaveToPalette,
      onPicked: onPicked,
    ),
  );

  Widget _buildActiveSubPopover(TextPageObject obj, EffectiveTextStyle eff) {
    final claim = widget.onClaimPointer;
    return switch (_openSub) {
      TextFloatingSubPopover.none => const SizedBox.shrink(),
      TextFloatingSubPopover.color => TextBarColorPopover(
        objectId: obj.id,
        effectiveStyle: eff,
        customColors: widget.customColors,
        maxWidth: widget.maxPopoverWidth,
        maxHeight: widget.maxPopoverHeight,
        onClaimPointer: claim,
        onSelectAdaptive: () {
          _applyStyle(setAdaptiveColor: true);
          _closeSub();
        },
        onSelectColor: (argb) {
          _applyStyle(colorValue: argb);
          _closeSub();
        },
        onOpenCustomPicker: () =>
            _pickColor(eff.colorArgb, allowSaveToPalette: true, (opaque) {
              _applyStyle(colorValue: opaque);
              _closeSub();
            }),
      ),
      TextFloatingSubPopover.fontSize => TextBarFontSizePopover(
        objectId: obj.id,
        currentFontSize: eff.fontSize,
        maxWidth: widget.maxPopoverWidth,
        onClaimPointer: claim,
        onSelectSize: (size) => _applyStyle(fontSize: size),
      ),
      TextFloatingSubPopover.format => TextBarFormatPopover(
        objectId: obj.id,
        effectiveStyle: eff,
        onClaimPointer: claim,
        onToggleBold: () => _applyStyle(isBold: !eff.isBold),
        onToggleItalic: () => _applyStyle(isItalic: !eff.isItalic),
        onToggleUnderline: () => _applyStyle(isUnderline: !eff.isUnderline),
        onToggleStrikethrough: () =>
            _applyStyle(isStrikethrough: !eff.isStrikethrough),
      ),
      TextFloatingSubPopover.align => TextBarAlignPopover(
        objectId: obj.id,
        currentAlign: obj.align,
        onClaimPointer: claim,
        onSelectAlign: (align) =>
            widget.onUpdate(_latestObject.copyWith(align: align)),
      ),
      TextFloatingSubPopover.lists => TextBarListsPopover(
        objectId: obj.id,
        onClaimPointer: claim,
        onToggleList: (kind) => widget.onUpdate(
          TextFloatingToolbarActions.toggleList(
            obj: _latestObject,
            binding: _currentBinding,
            page: widget.page,
            kind: kind,
          ),
        ),
      ),
      TextFloatingSubPopover.highlightAndBox => TextBarHighlightAndBoxPopover(
        objectId: obj.id,
        effectiveHighlightArgb: eff.highlightColorValue,
        boxBackgroundArgb: obj.backgroundColorValue,
        boxBorderArgb: obj.borderColorValue,
        maxWidth: widget.maxPopoverWidth,
        maxHeight: widget.maxPopoverHeight,
        onClaimPointer: claim,
        onSetHighlight: (argb) => _applyStyle(
          highlightColorValue: argb,
          clearHighlight: argb == null,
        ),
        onSetBoxBackground: (argb) => widget.onUpdate(
          _latestObject.copyWith(
            backgroundColorValue: argb,
            clearBackgroundColor: argb == null,
          ),
        ),
        onSetBoxBorder: (argb) => widget.onUpdate(
          _latestObject.copyWith(
            borderColorValue: argb,
            clearBorderColor: argb == null,
          ),
        ),
        onPickCustomHighlight: () => _pickColor(
          eff.highlightColorValue ?? 0xFFFDE047,
          (opaque) => _applyStyle(
            highlightColorValue: 0x66000000 | (opaque & 0xFFFFFF),
          ),
        ),
        onPickCustomBoxBackground: () => _pickColor(
          obj.backgroundColorValue ?? 0xFFDBEAFE,
          (opaque) => widget.onUpdate(
            _latestObject.copyWith(
              backgroundColorValue: 0xE6000000 | (opaque & 0xFFFFFF),
            ),
          ),
        ),
        onPickCustomBoxBorder: () => _pickColor(
          obj.borderColorValue ?? 0xFF2563EB,
          (opaque) =>
              widget.onUpdate(_latestObject.copyWith(borderColorValue: opaque)),
        ),
      ),
      TextFloatingSubPopover.more => _buildMorePopover(obj, eff),
    };
  }

  void _runAsyncEdit(Future<TextPageObject?> future) => unawaited(
    future.then((updated) {
      if (mounted && updated != null && _objectStillExists) {
        widget.onUpdate(updated);
      }
    }),
  );

  Widget _buildMorePopover(TextPageObject obj, EffectiveTextStyle eff) =>
      TextBarMorePopover(
        textObject: obj,
        effectiveFontFamily: eff.fontFamily,
        maxWidth: widget.maxPopoverWidth,
        maxHeight: widget.maxPopoverHeight,
        onClaimPointer: widget.onClaimPointer,
        onCut: () => _runAsyncEdit(
          TextFloatingToolbarActions.cut(
            obj: _latestObject,
            binding: _currentBinding,
            page: widget.page,
          ),
        ),
        onCopy: () => unawaited(
          TextFloatingToolbarActions.copy(
            obj: _latestObject,
            binding: _currentBinding,
          ),
        ),
        onPaste: () => _runAsyncEdit(
          TextFloatingToolbarActions.paste(
            obj: _latestObject,
            binding: _currentBinding,
            page: widget.page,
            plainTextOnly: false,
          ),
        ),
        onPastePlainText: () => _runAsyncEdit(
          TextFloatingToolbarActions.paste(
            obj: _latestObject,
            binding: _currentBinding,
            page: widget.page,
            plainTextOnly: true,
          ),
        ),
        onSelectFontFamily: (family) => _applyStyle(fontFamily: family),
        onIndentDecrease: () => widget.onUpdate(
          TextFloatingToolbarActions.adjustIndent(
            obj: _latestObject,
            binding: _currentBinding,
            page: widget.page,
            increase: false,
          ),
        ),
        onIndentIncrease: () => widget.onUpdate(
          TextFloatingToolbarActions.adjustIndent(
            obj: _latestObject,
            binding: _currentBinding,
            page: widget.page,
            increase: true,
          ),
        ),
        onOpenBoxStyle: () =>
            setState(() => _openSub = TextFloatingSubPopover.highlightAndBox),
        onInsertInternalLink: widget.onInsertInternalLink == null
            ? null
            : () {
                _closeSub();
                widget.onInsertInternalLink!();
              },
        onSaveAsElement: widget.onSaveAsElement == null
            ? null
            : () {
                _closeSub();
                widget.onSaveAsElement!();
              },
        onSetDefaultStyle: () {
          widget.onSetDefaultStyle?.call(_latestObject);
          _closeSub();
        },
        onBringToFront: widget.onBringToFront,
        onSendToBack: widget.onSendToBack,
        onToggleLock: () =>
            widget.onUpdate(_latestObject.copyWithLocked(!obj.isLocked)),
        onDuplicate: widget.onDuplicate,
        onDelete: widget.onDelete,
      );

  @override
  Widget build(BuildContext context) {
    final bindingListenable = widget.activeBindingListenable;
    Widget buildBody() {
      final obj = _latestObject;
      final binding = _currentBinding;
      Widget buildWithStyle() {
        final eff = TextFloatingToolbarActions.effectiveStyle(obj, binding);
        return TapRegion(
          groupId: PageObjectHandleGeometry.tapRegionGroupIdFor(obj.id),
          child: Focus(
            canRequestFocus: false,
            descendantsAreFocusable: false,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
              child: KeyedSubtree(
                key: Key('text_floating_toolbar_${obj.id}'),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.openSubPopoversAbove &&
                        !obj.isLocked &&
                        _openSub != TextFloatingSubPopover.none)
                      _buildActiveSubPopover(obj, eff),
                    TextBarMainPill(
                      textObject: obj,
                      effectiveStyle: eff,
                      openSub: _openSub,
                      maxWidth: widget.maxPopoverWidth,
                      onToggleSub: _toggleSub,
                      onUnlock: () =>
                          widget.onUpdate(obj.copyWithLocked(false)),
                      onClaimPointer: widget.onClaimPointer,
                    ),
                    if (!widget.openSubPopoversAbove &&
                        !obj.isLocked &&
                        _openSub != TextFloatingSubPopover.none)
                      _buildActiveSubPopover(obj, eff),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      return binding == null
          ? buildWithStyle()
          : ListenableBuilder(
              listenable: binding.controller,
              builder: (context, _) => buildWithStyle(),
            );
    }

    return bindingListenable == null
        ? buildBody()
        : ValueListenableBuilder<ActiveTextEditingBinding?>(
            valueListenable: bindingListenable,
            builder: (context, _, _) => buildBody(),
          );
  }
}
