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
    required this.isThumbnail,
    required this.renderImageRaster,
    required this.resolveImageFile,
    required this.tapRegionGroupId,
    required this.onSelect,
    required this.onDragStart,
    required this.onLiveUpdate,
    required this.onDragEnd,
    required this.onTextChanged,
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

  @override
  State<PageObjectItem> createState() => _PageObjectItemState();
}

class _PageObjectItemState extends State<PageObjectItem> {
  TextEditingController? _textController;
  FocusNode? _focusNode;
  late final PageObjectPointerTracker _pointerTracker;

  bool get _supportsTextEditing =>
      !widget.object.isLocked &&
      (widget.object is TextPageObject ||
          widget.object is StickyNotePageObject);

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
    );
    _syncTextController();
    if (widget.isSelected && !widget.isThumbnail && _supportsTextEditing) {
      _requestTextFocusPostFrame();
    }
  }

  @override
  void didUpdateWidget(covariant PageObjectItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.id != widget.object.id ||
        (!oldWidget.object.isLocked && widget.object.isLocked)) {
      _pointerTracker.cancelActiveTracking();
    }
    _syncTextController();
    if (!oldWidget.isSelected &&
        widget.isSelected &&
        !widget.isThumbnail &&
        _supportsTextEditing) {
      _requestTextFocusPostFrame();
    }
  }

  void _handleItemTap() {
    widget.onSelect();
    if (widget.isSelected &&
        _supportsTextEditing &&
        _focusNode != null &&
        !_focusNode!.hasFocus) {
      _focusNode!.requestFocus();
    }
  }

  void _requestTextFocusPostFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.isSelected || widget.isThumbnail) return;
      final node = _focusNode;
      if (node != null && !node.hasFocus) {
        node.requestFocus();
      }
    });
  }

  void _syncTextController() {
    final obj = widget.object;
    String? text;
    if (obj is TextPageObject) {
      text = obj.text;
    } else if (obj is StickyNotePageObject) {
      text = obj.text;
    }

    if (text != null) {
      _focusNode ??= FocusNode(debugLabel: 'page_obj_${obj.id}');
      if (_textController == null) {
        _textController = TextEditingController(text: text);
      } else if (_textController!.text != text) {
        final sel = _textController!.selection;
        _textController!.text = text;
        if (sel.baseOffset >= 0 && sel.baseOffset <= text.length) {
          _textController!.selection = sel;
        }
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
        isThumbnail: widget.isThumbnail,
        tapRegionGroupId: widget.tapRegionGroupId,
        textController: _textController,
        focusNode: _focusNode,
        pointerTracker: _pointerTracker,
        onSelect: widget.onSelect,
        onTextChanged: widget.onTextChanged,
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
      ),
    };

    final decorated = PageObjectSelectionChrome(
      objectId: obj.id,
      isLocked: obj.isLocked,
      isSelected: widget.isSelected,
      isThumbnail: widget.isThumbnail,
      interactive: widget.interactive,
      child: body,
    );

    // Selected TextBox and StickyNote separate their dedicated drag bar from
    // the TextField body so clicks/typing never fight an outer pan recognizer.
    final useDedicatedDragHandle =
        _supportsTextEditing &&
        widget.isSelected &&
        widget.interactive &&
        !widget.isThumbnail;

    final interactiveChild = PageObjectInteractionWrapper(
      object: obj,
      isSelected: widget.isSelected,
      isThumbnail: widget.isThumbnail,
      interactive: widget.interactive,
      useDedicatedDragHandle: useDedicatedDragHandle,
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
