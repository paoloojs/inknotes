// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../domain/page_model.dart';
import '../../../domain/page_objects.dart';
import '../../../rendering/shape_object_painter.dart';
import 'item/page_object_drag_controller.dart';
import 'item/page_object_interaction_wrapper.dart';
import 'item/page_object_media_and_link_bodies.dart';
import 'item/page_object_study_tape_body.dart';
import 'item/page_object_text_bodies.dart';
import 'text/rich_text_editing_controller.dart';

/// Interactive widget representing a single persisted [PageObject] (shape,
/// keyboard text box, local image, sticky note, LaTeX equation, or study tape)
/// positioned inside the page stack with selection border, lock badge,
/// rotation, dragging, and inline editing.
class PageObjectItem extends StatefulWidget {
  const PageObjectItem({
    super.key,
    required this.object,
    required this.page,
    required this.isSelected,
    this.isTextEditing = false,
    this.onEnterTextEditing,
    this.suppressInternalLinkFollow = false,
    required this.isThumbnail,
    required this.renderImageRaster,
    required this.resolveImageFile,
    required this.tapRegionGroupId,
    required this.onSelect,
    required this.onDragStart,
    required this.onLiveUpdate,
    required this.onDragEnd,
    required this.onTextChanged,
    this.onUpdateObject,
    this.activeTextBindingNotifier,
    this.onClaimPointer,
    this.onEditEquation,
    this.onToggleTape,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.interactive = true,
  });

  final PageObject object;
  final EditorPageSession page;
  final bool isSelected;
  final bool isTextEditing;
  final VoidCallback? onEnterTextEditing;
  final bool suppressInternalLinkFollow;
  final bool isThumbnail;
  final bool renderImageRaster;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final Object tapRegionGroupId;
  final ValueChanged<int>? onClaimPointer;
  final ValueChanged<EquationPageObject>? onEditEquation;
  final ValueChanged<TapePageObject>? onToggleTape;
  final ValueChanged<InternalLinkPageObject>? onFollowInternalLink;
  final ValueChanged<InternalLinkPageObject>? onEditInternalLink;
  final bool interactive;
  final VoidCallback onSelect;
  final VoidCallback onDragStart;
  final ValueChanged<PageObject> onLiveUpdate;
  final VoidCallback onDragEnd;
  final ValueChanged<PageObject> onTextChanged;
  final ValueChanged<PageObject>? onUpdateObject;
  final ActiveTextEditingRegistry? activeTextBindingNotifier;

  @override
  State<PageObjectItem> createState() => _PageObjectItemState();
}

class _PageObjectItemState extends State<PageObjectItem> {
  TextEditingController? _textController;
  FocusNode? _focusNode;
  late final PageObjectPointerTracker _pointerTracker;
  bool _pendingStickySync = false;

  bool get _supportsTextEditing =>
      !widget.object.isLocked &&
      (widget.object is TextPageObject ||
          widget.object is StickyNotePageObject);

  bool get _isActivelyEditingText =>
      _supportsTextEditing &&
      widget.isSelected &&
      widget.isTextEditing &&
      !widget.isThumbnail;

  @override
  void initState() {
    super.initState();
    _pointerTracker = PageObjectPointerTracker(
      onClaimPointer: (pointer) => widget.onClaimPointer?.call(pointer),
      onSelect: () => widget.onSelect(),
      onDragStart: () => widget.onDragStart(),
      onMoveBy: _moveBy,
      onDragEnd: () => widget.onDragEnd(),
      onItemTap: _handleItemTap,
      onItemDoubleTap: _handleItemDoubleTap,
    );
    _syncTextController();
    _syncActiveTextBinding();
    if (_isActivelyEditingText) {
      _requestTextFocusPostFrame();
    }
  }

  @override
  void didUpdateWidget(covariant PageObjectItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasEditing =
        !oldWidget.object.isLocked &&
        (oldWidget.object is TextPageObject ||
            oldWidget.object is StickyNotePageObject) &&
        oldWidget.isSelected &&
        oldWidget.isTextEditing &&
        !oldWidget.isThumbnail;
    final oldDedicatedDrag = wasEditing && oldWidget.interactive;
    final newDedicatedDrag = _isActivelyEditingText && widget.interactive;
    if (oldWidget.object.id != widget.object.id ||
        (!oldWidget.object.isLocked && widget.object.isLocked) ||
        (oldWidget.interactive && !widget.interactive) ||
        oldDedicatedDrag != newDedicatedDrag) {
      _pointerTracker.cancelActiveTracking();
    }
    _syncTextController();
    _syncActiveTextBinding();
    if (!wasEditing && _isActivelyEditingText) {
      _requestTextFocusPostFrame();
    } else if (wasEditing && !_isActivelyEditingText) {
      if (_focusNode?.hasFocus ?? false) {
        _focusNode!.unfocus();
      }
    }
  }

  void _syncActiveTextBinding() {
    final notifier = widget.activeTextBindingNotifier;
    if (notifier == null) return;
    final obj = widget.object;
    final ctrl = _textController;
    final focus = _focusNode;
    if (_isActivelyEditingText &&
        obj is TextPageObject &&
        ctrl is RichTextEditingController &&
        focus != null) {
      final current = notifier.value;
      if (current == null ||
          current.objectId != obj.id ||
          !identical(current.controller, ctrl)) {
        final binding = ActiveTextEditingBinding(
          objectId: obj.id,
          page: widget.page,
          controller: ctrl,
          focusNode: focus,
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          notifier.setBinding(binding);
        });
      }
    } else if (notifier.value?.objectId == obj.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        notifier.clearIfMatching(obj.id);
      });
    }
  }

  void _handleItemTap() {
    final obj = widget.object;
    if (obj is TextPageObject && !obj.isLocked && !widget.isSelected) {
      final tapPos = _pointerTracker.lastTapLocalPosition;
      if (tapPos != null) {
        final toggled = PageObjectTextBoxBody.tryToggleChecklistAtTextOffset(
          obj: obj,
          textLocalPos: tapPos - const Offset(6.0, 6.0),
          maxTextWidth: obj.width - 12.0,
          isDarkBackground: widget.page.isDarkBackground,
        );
        if (toggled != null) {
          (widget.onUpdateObject ?? widget.onTextChanged)(toggled);
          return;
        }
      }
    }
    if (!widget.isSelected) {
      widget.onSelect();
      return;
    }
    if (_supportsTextEditing && !widget.isTextEditing) {
      widget.onEnterTextEditing?.call();
      return;
    }
    if (_isActivelyEditingText && _focusNode != null && !_focusNode!.hasFocus) {
      _focusNode!.requestFocus();
    }
  }

  void _handleItemDoubleTap() {
    final obj = widget.object;
    if (obj.isLocked) {
      widget.onSelect();
      return;
    }
    widget.onSelect();
    if (_supportsTextEditing) {
      if (!widget.isTextEditing) {
        widget.onEnterTextEditing?.call();
      } else if (_focusNode != null && !_focusNode!.hasFocus) {
        _focusNode!.requestFocus();
      }
    } else if (obj is InternalLinkPageObject && widget.interactive) {
      widget.onEditInternalLink?.call(obj);
    } else if (obj is EquationPageObject && widget.interactive) {
      widget.onEditEquation?.call(obj);
    }
  }

  void _requestTextFocusPostFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isActivelyEditingText) return;
      final node = _focusNode;
      if (node != null && !node.hasFocus) {
        node.requestFocus();
      }
    });
  }

  void _syncTextController() {
    final obj = widget.object;
    if (obj is TextPageObject) {
      _focusNode ??= FocusNode(debugLabel: 'page_obj_${obj.id}');
      final existing = _textController;
      if (existing is RichTextEditingController) {
        existing.syncFromModel(
          obj,
          isDarkBackground: widget.page.isDarkBackground,
        );
      } else {
        existing?.dispose();
        _textController = RichTextEditingController(
          model: obj,
          isDarkBackground: widget.page.isDarkBackground,
        );
      }
    } else if (obj is StickyNotePageObject) {
      _focusNode ??= FocusNode(debugLabel: 'page_obj_${obj.id}');
      final existing = _textController;
      if (existing == null || existing is RichTextEditingController) {
        existing?.dispose();
        _textController = TextEditingController(text: obj.text);
      } else if (existing.text != obj.text && !_pendingStickySync) {
        _pendingStickySync = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _pendingStickySync = false;
          if (!mounted) return;
          final currentObj = widget.object;
          final ctrl = _textController;
          if (currentObj is! StickyNotePageObject ||
              ctrl == null ||
              ctrl is RichTextEditingController ||
              ctrl.text == currentObj.text) {
            return;
          }
          final targetText = currentObj.text;
          final sel = ctrl.selection;
          final nextSel = sel.isValid
              ? TextSelection(
                  baseOffset: RichTextEditingController.clampUtf16Offset(
                    targetText,
                    sel.baseOffset,
                  ),
                  extentOffset: RichTextEditingController.clampUtf16Offset(
                    targetText,
                    sel.extentOffset,
                  ),
                )
              : TextSelection.collapsed(offset: targetText.length);
          ctrl.value = TextEditingValue(text: targetText, selection: nextSel);
        });
      }
    } else {
      _textController?.dispose();
      _textController = null;
      _focusNode?.dispose();
      _focusNode = null;
    }
  }

  @override
  void dispose() {
    _pointerTracker.cancelActiveTracking();
    final notifier = widget.activeTextBindingNotifier;
    if (notifier != null && notifier.value?.objectId == widget.object.id) {
      final objId = widget.object.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        notifier.clearIfMatching(objId);
      });
    }
    _textController?.dispose();
    _focusNode?.dispose();
    super.dispose();
  }

  void _moveBy(Offset delta) {
    final obj = widget.page.objectById(widget.object.id) ?? widget.object;
    widget.onLiveUpdate(
      PageObjectItemGeometry.applyMoveDelta(
        object: obj,
        localDelta: delta,
        isWhiteboard: widget.page.isWhiteboard,
        pageWidth: widget.page.width,
        pageHeight: widget.page.height,
      ),
    );
  }

  void _handleDragStart(DragStartDetails _) {
    widget.onSelect();
    widget.onDragStart();
  }

  void _handleDragUpdate(DragUpdateDetails details) => _moveBy(details.delta);

  void _handleDragEnd([DragEndDetails? _]) => widget.onDragEnd();

  @override
  Widget build(BuildContext context) {
    final obj = widget.object;

    final body = switch (obj) {
      ShapePageObject shape => CustomPaint(
        size: Size(shape.width, shape.height),
        painter: SingleShapeObjectPainter(
          shape: shape,
          isDarkBackground: widget.page.isDarkBackground,
        ),
      ),
      TextPageObject textObj => PageObjectTextBoxBody(
        textObject: textObj,
        page: widget.page,
        isSelected: widget.isSelected,
        isTextEditing: widget.isTextEditing,
        isThumbnail: widget.isThumbnail,
        tapRegionGroupId: widget.tapRegionGroupId,
        textController: _textController,
        focusNode: _focusNode,
        pointerTracker: _pointerTracker,
        onSelect: widget.onSelect,
        onTextChanged: widget.onTextChanged,
        onChecklistToggle: (toggled) =>
            (widget.onUpdateObject ?? widget.onTextChanged)(toggled),
      ),
      ImagePageObject img => PageObjectImageBody(
        imageObject: img,
        renderImageRaster: widget.renderImageRaster,
        resolveImageFile: widget.resolveImageFile,
      ),
      StickyNotePageObject sticky => PageObjectStickyNoteBody(
        stickyNote: sticky,
        page: widget.page,
        isSelected: widget.isSelected,
        isTextEditing: widget.isTextEditing,
        isThumbnail: widget.isThumbnail,
        tapRegionGroupId: widget.tapRegionGroupId,
        textController: _textController,
        focusNode: _focusNode,
        pointerTracker: _pointerTracker,
        onSelect: widget.onSelect,
        onTextChanged: widget.onTextChanged,
      ),
      EquationPageObject eq => PageObjectEquationBody(
        equation: eq,
        isDarkBackground: widget.page.isDarkBackground,
      ),
      TapePageObject tape => PageObjectStudyTapeBody(tape: tape),
      InternalLinkPageObject link => PageObjectInternalLinkBody(
        link: link,
        isDarkBackground: widget.page.isDarkBackground,
        isThumbnail: widget.isThumbnail,
        suppressFollowTooltip: widget.suppressInternalLinkFollow,
      ),
    };

    // Exclude non-editing visual bodies from Semantics because
    // `PageSemanticsOverlay` provides structured, localized screen-reader
    // nodes without duplicates; keep live `TextField` editing accessible.
    final isLiveTextEditing = _isActivelyEditingText;

    final decorated = PageObjectSelectionChrome(
      objectId: obj.id,
      isLocked: obj.isLocked,
      isSelected: widget.isSelected,
      isThumbnail: widget.isThumbnail,
      interactive: widget.interactive,
      child: ExcludeSemantics(excluding: !isLiveTextEditing, child: body),
    );

    // Selected TextBox and StickyNote only separate their dedicated drag bar
    // from the TextField body while actively editing text; in selected
    // non-editing state, the entire body drags immediately with zero TextField
    // or Android TextMagnifier interference.
    final useDedicatedDragHandle = _isActivelyEditingText && widget.interactive;

    final interactiveChild = PageObjectInteractionWrapper(
      object: obj,
      isSelected: widget.isSelected,
      isThumbnail: widget.isThumbnail,
      interactive: widget.interactive,
      useDedicatedDragHandle: useDedicatedDragHandle,
      suppressInternalLinkFollow: widget.suppressInternalLinkFollow,
      tapRegionGroupId: widget.tapRegionGroupId,
      pointerTracker: _pointerTracker,
      onClaimPointer: widget.onClaimPointer,
      onSelect: widget.onSelect,
      onDragStart: _handleDragStart,
      onDragUpdate: _handleDragUpdate,
      onDragEnd: _handleDragEnd,
      onEditEquation: widget.onEditEquation,
      onToggleTape: widget.onToggleTape,
      onFollowInternalLink: widget.onFollowInternalLink,
      onEditInternalLink: widget.onEditInternalLink,
      child: decorated,
    );

    final Widget positionedChild = obj.rotationRadians != 0.0
        ? Transform.rotate(
            angle: obj.rotationRadians,
            alignment: Alignment.center,
            child: interactiveChild,
          )
        : interactiveChild;

    return Positioned(
      left: obj.x,
      top: obj.y,
      width: obj.width,
      height: obj.height,
      child: positionedChild,
    );
  }
}
