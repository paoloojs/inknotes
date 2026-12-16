import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/logging/local_log_service.dart';
import '../../../../../l10n/app_localizations.dart';
import '../../../domain/page_model.dart';
import '../../../domain/page_objects.dart';
import '../../../rendering/latex_painter.dart';
import '../../../rendering/shape_object_painter.dart';
import 'page_image_raster_layer.dart' show kMaxDecodedImageDimensionPx;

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
  static const double _dragBarStartSlopPx = 1.5;
  static const double _lockedTapMaxDriftPx = 24.0;

  TextEditingController? _textController;
  FocusNode? _focusNode;
  File? _resolvedImageFile;
  String? _resolvedImageKey;

  // Raw pointer tracking for stylus-safe tap-to-select & drag without
  // Flutter's 36px stylus kPanSlop dead zone or TapGestureRecognizer
  // buttons==0 rejection on Android tablets.
  int? _itemPointerId;
  Offset? _itemDownGlobalPos;
  Offset _itemPendingLocalDelta = Offset.zero;
  bool _itemDragStarted = false;
  bool _itemAllowsDrag = false;

  int? _dragBarPointerId;
  Offset _dragBarPendingLocalDelta = Offset.zero;
  bool _dragBarStarted = false;

  bool get _supportsTextEditing =>
      !widget.object.isLocked &&
      (widget.object is TextPageObject ||
          widget.object is StickyNotePageObject);

  @override
  void initState() {
    super.initState();
    _syncTextController();
    unawaited(_loadImageIfNeeded());
    if (widget.isSelected && !widget.isThumbnail && _supportsTextEditing) {
      _requestTextFocusPostFrame();
    }
  }

  @override
  void didUpdateWidget(covariant PageObjectItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.id != widget.object.id ||
        (!oldWidget.object.isLocked && widget.object.isLocked)) {
      _cancelActivePointerTracking();
    }
    _syncTextController();
    unawaited(_loadImageIfNeeded());
    if (!oldWidget.isSelected &&
        widget.isSelected &&
        !widget.isThumbnail &&
        _supportsTextEditing) {
      _requestTextFocusPostFrame();
    }
  }

  void _cancelActivePointerTracking() {
    final wasDragging = _itemDragStarted || _dragBarStarted;
    _itemPointerId = null;
    _itemDownGlobalPos = null;
    _itemPendingLocalDelta = Offset.zero;
    _itemDragStarted = false;
    _itemAllowsDrag = false;
    _dragBarPointerId = null;
    _dragBarPendingLocalDelta = Offset.zero;
    _dragBarStarted = false;
    if (wasDragging) {
      widget.onDragEnd();
    }
  }

  static bool _isAllowedPrimaryPointer(PointerDownEvent event) =>
      event.kind != PointerDeviceKind.mouse ||
      (event.buttons & kPrimaryMouseButton) != 0;

  void _handleItemPointerDown(
    PointerDownEvent event, {
    required bool allowDrag,
  }) {
    if (!_isAllowedPrimaryPointer(event)) return;
    widget.onClaimPointer?.call(event.pointer);
    if (_itemPointerId != null) return;
    _itemPointerId = event.pointer;
    _itemDownGlobalPos = event.position;
    _itemPendingLocalDelta = Offset.zero;
    _itemDragStarted = false;
    _itemAllowsDrag = allowDrag;
  }

  void _handleItemPointerMove(PointerMoveEvent event) {
    if (event.pointer != _itemPointerId || _itemDownGlobalPos == null) return;
    final globalDist = (event.position - _itemDownGlobalPos!).distance;
    if (!_itemAllowsDrag) {
      if (globalDist > _lockedTapMaxDriftPx) {
        _itemPointerId = null;
        _itemDownGlobalPos = null;
        _itemPendingLocalDelta = Offset.zero;
      }
      return;
    }
    _itemPendingLocalDelta += event.localDelta;
    final dragThreshold = event.kind == PointerDeviceKind.mouse ? 4.0 : 12.0;
    if (!_itemDragStarted) {
      if (globalDist < dragThreshold) return;
      _itemDragStarted = true;
      widget.onSelect();
      widget.onDragStart();
      _moveBy(_itemPendingLocalDelta);
      _itemPendingLocalDelta = Offset.zero;
      return;
    }
    _moveBy(event.localDelta);
  }

  void _handleItemPointerUp(PointerUpEvent event) {
    if (event.pointer != _itemPointerId) return;
    final wasDragging = _itemDragStarted;
    final start = _itemDownGlobalPos;
    final allowsDrag = _itemAllowsDrag;
    _itemPointerId = null;
    _itemDownGlobalPos = null;
    _itemPendingLocalDelta = Offset.zero;
    _itemDragStarted = false;
    _itemAllowsDrag = false;
    if (wasDragging) {
      widget.onDragEnd();
      return;
    }
    if (allowsDrag ||
        start == null ||
        (event.position - start).distance <= _lockedTapMaxDriftPx) {
      widget.onSelect();
      if (widget.isSelected &&
          _supportsTextEditing &&
          _focusNode != null &&
          !_focusNode!.hasFocus) {
        _focusNode!.requestFocus();
      }
    }
  }

  void _handleItemPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _itemPointerId) return;
    final wasDragging = _itemDragStarted;
    _itemPointerId = null;
    _itemDownGlobalPos = null;
    _itemPendingLocalDelta = Offset.zero;
    _itemDragStarted = false;
    _itemAllowsDrag = false;
    if (wasDragging) {
      widget.onDragEnd();
    }
  }

  void _handleDragBarPointerDown(PointerDownEvent event) {
    if (!_isAllowedPrimaryPointer(event)) return;
    widget.onClaimPointer?.call(event.pointer);
    if (_dragBarPointerId != null) return;
    _dragBarPointerId = event.pointer;
    _dragBarPendingLocalDelta = Offset.zero;
    _dragBarStarted = false;
  }

  void _handleDragBarPointerMove(PointerMoveEvent event) {
    if (event.pointer != _dragBarPointerId) return;
    if (!_dragBarStarted) {
      _dragBarPendingLocalDelta += event.localDelta;
      if (_dragBarPendingLocalDelta.distance < _dragBarStartSlopPx) return;
      _dragBarStarted = true;
      widget.onSelect();
      widget.onDragStart();
      _moveBy(_dragBarPendingLocalDelta);
      _dragBarPendingLocalDelta = Offset.zero;
      return;
    }
    _moveBy(event.localDelta);
  }

  void _handleDragBarPointerUp(PointerUpEvent event) {
    if (event.pointer != _dragBarPointerId) return;
    final wasDragging = _dragBarStarted;
    _dragBarPointerId = null;
    _dragBarPendingLocalDelta = Offset.zero;
    _dragBarStarted = false;
    if (wasDragging) {
      widget.onDragEnd();
    } else {
      widget.onSelect();
    }
  }

  void _handleDragBarPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _dragBarPointerId) return;
    final wasDragging = _dragBarStarted;
    _dragBarPointerId = null;
    _dragBarPendingLocalDelta = Offset.zero;
    _dragBarStarted = false;
    if (wasDragging) {
      widget.onDragEnd();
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

  Future<void> _loadImageIfNeeded() async {
    if (!widget.renderImageRaster) return;
    final obj = widget.object;
    if (obj is! ImagePageObject) return;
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
  void dispose() {
    _textController?.dispose();
    _focusNode?.dispose();
    super.dispose();
  }

  void _moveBy(Offset delta) {
    final obj = widget.page.objectById(widget.object.id) ?? widget.object;
    var worldDelta = delta;
    if (obj.rotationRadians != 0.0) {
      final cosA = math.cos(obj.rotationRadians);
      final sinA = math.sin(obj.rotationRadians);
      worldDelta = Offset(
        delta.dx * cosA - delta.dy * sinA,
        delta.dx * sinA + delta.dy * cosA,
      );
    }
    final double nextX;
    final double nextY;
    if (widget.page.isWhiteboard) {
      nextX = obj.x + worldDelta.dx;
      nextY = obj.y + worldDelta.dy;
    } else {
      nextX = (obj.x + worldDelta.dx)
          .clamp(0.0, math.max(0.0, widget.page.width - 24.0))
          .toDouble();
      nextY = (obj.y + worldDelta.dy)
          .clamp(0.0, math.max(0.0, widget.page.height - 24.0))
          .toDouble();
    }
    widget.onLiveUpdate(obj.copyWithRect(x: nextX, y: nextY));
  }

  void _handleDragStart(DragStartDetails _) {
    widget.onSelect();
    widget.onDragStart();
  }

  void _handleDragUpdate(DragUpdateDetails details) => _moveBy(details.delta);

  void _handleDragEnd([DragEndDetails? _]) => widget.onDragEnd();

  static InputDecoration _transparentTextFieldDecoration({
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
      TextPageObject textObj => _buildTextBox(textObj),
      ImagePageObject _ => _buildImageBox(),
      StickyNotePageObject sticky => _buildStickyNote(sticky),
      EquationPageObject eq => _buildEquation(eq),
      TapePageObject tape => _buildStudyTape(tape),
      InternalLinkPageObject link => _buildInternalLink(link),
    };

    final showSelectionChrome = widget.isSelected && widget.interactive;

    final decorated = Stack(
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: [
        Container(
          decoration: showSelectionChrome
              ? BoxDecoration(
                  border: Border.all(
                    color: obj.isLocked
                        ? const Color(0xFFF59E0B)
                        : const Color(0xFF2563EB),
                    width: 1.4,
                  ),
                  borderRadius: BorderRadius.circular(4),
                )
              : null,
          child: body,
        ),
        if (obj.isLocked && !widget.isThumbnail && widget.interactive)
          Positioned(
            right: -6,
            top: -6,
            child: IgnorePointer(
              child: Container(
                key: ValueKey('lock_badge_${obj.id}'),
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.4),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.22),
                      blurRadius: 3,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.lock_rounded,
                  size: 10,
                  color: Colors.white,
                ),
              ),
            ),
          ),
      ],
    );

    // Selected TextBox and StickyNote separate their dedicated drag bar from
    // the TextField body so clicks/typing never fight an outer pan recognizer.
    final useDedicatedDragHandle =
        _supportsTextEditing &&
        widget.isSelected &&
        widget.interactive &&
        !widget.isThumbnail;

    final Widget interactiveChild;
    if (widget.isThumbnail) {
      interactiveChild = decorated;
    } else if (!widget.interactive) {
      if (obj is TapePageObject) {
        // Study Tape remains tap-to-reveal even in Read-Only mode or when a
        // drawing tool is active, claiming the pointer so canvas pan/ink never
        // starts beneath it and exposing zero drag/resize handles.
        interactiveChild = Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: ValueKey('study_tape_tap_${obj.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onToggleTape?.call(obj),
              child: decorated,
            ),
          ),
        );
      } else if (obj is InternalLinkPageObject) {
        // Internal hyperlink pill stays tappable to navigate even in Read-Only
        // mode or when a drawing tool is active, claiming the pointer so ink
        // or canvas pan never initiates underneath it.
        interactiveChild = Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: ValueKey('internal_link_tap_${obj.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onFollowInternalLink?.call(obj),
              child: decorated,
            ),
          ),
        );
      } else {
        interactiveChild = IgnorePointer(child: decorated);
      }
    } else if (obj is InternalLinkPageObject) {
      if (obj.isLocked) {
        interactiveChild = Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: ValueKey('internal_link_tap_${obj.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                widget.onSelect();
                widget.onFollowInternalLink?.call(obj);
              },
              child: decorated,
            ),
          ),
        );
      } else {
        interactiveChild = Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
          child: MouseRegion(
            cursor: widget.isSelected
                ? SystemMouseCursors.grab
                : SystemMouseCursors.click,
            child: GestureDetector(
              key: ValueKey('internal_link_tap_${obj.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (!widget.isSelected) {
                  widget.onFollowInternalLink?.call(obj);
                } else {
                  widget.onSelect();
                }
              },
              onLongPress: widget.onSelect,
              onDoubleTap: () => widget.onEditInternalLink?.call(obj),
              onPanStart: _handleDragStart,
              onPanUpdate: _handleDragUpdate,
              onPanEnd: _handleDragEnd,
              onPanCancel: _handleDragEnd,
              child: decorated,
            ),
          ),
        );
      }
    } else if (obj is TapePageObject) {
      if (obj.isLocked) {
        interactiveChild = Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: ValueKey('study_tape_tap_${obj.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                widget.onSelect();
                widget.onToggleTape?.call(obj);
              },
              child: decorated,
            ),
          ),
        );
      } else {
        interactiveChild = Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
          child: MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: GestureDetector(
              key: ValueKey('study_tape_tap_${obj.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                widget.onSelect();
                widget.onToggleTape?.call(obj);
              },
              onPanStart: _handleDragStart,
              onPanUpdate: _handleDragUpdate,
              onPanEnd: _handleDragEnd,
              onPanCancel: _handleDragEnd,
              child: decorated,
            ),
          ),
        );
      }
    } else if (obj.isLocked) {
      interactiveChild = Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _handleItemPointerDown(e, allowDrag: false),
        onPointerMove: _handleItemPointerMove,
        onPointerUp: _handleItemPointerUp,
        onPointerCancel: _handleItemPointerCancel,
        child: MouseRegion(cursor: SystemMouseCursors.click, child: decorated),
      );
    } else if (useDedicatedDragHandle) {
      interactiveChild = Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
        onPointerMove: _handleItemPointerMove,
        onPointerUp: _handleItemPointerUp,
        onPointerCancel: _handleItemPointerCancel,
        child: TapRegion(groupId: widget.tapRegionGroupId, child: decorated),
      );
    } else if (obj is EquationPageObject) {
      interactiveChild = Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) => widget.onClaimPointer?.call(e.pointer),
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onSelect,
            onDoubleTap: () => widget.onEditEquation?.call(obj),
            onPanStart: _handleDragStart,
            onPanUpdate: _handleDragUpdate,
            onPanEnd: _handleDragEnd,
            onPanCancel: _handleDragEnd,
            child: decorated,
          ),
        ),
      );
    } else {
      interactiveChild = Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _handleItemPointerDown(e, allowDrag: true),
        onPointerMove: _handleItemPointerMove,
        onPointerUp: _handleItemPointerUp,
        onPointerCancel: _handleItemPointerCancel,
        child: MouseRegion(cursor: SystemMouseCursors.grab, child: decorated),
      );
    }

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

  Widget _buildTextBox(TextPageObject textObj) {
    final l10n = AppLocalizations.of(context)!;
    final textColor = Color(
      textObj.resolvedColorArgb(isDarkBackground: widget.page.isDarkBackground),
    );
    final align = switch (textObj.align) {
      TextObjectAlign.left => TextAlign.left,
      TextObjectAlign.center => TextAlign.center,
      TextObjectAlign.right => TextAlign.right,
    };
    final style = TextStyle(
      fontSize: textObj.fontSize,
      fontWeight: textObj.isBold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: textObj.isItalic ? FontStyle.italic : FontStyle.normal,
      color: textColor,
      height: 1.3,
    );

    if (widget.isThumbnail || !widget.isSelected || textObj.isLocked) {
      return Padding(
        padding: const EdgeInsets.all(6),
        child: Text(
          textObj.text.isEmpty ? l10n.objectTextPlaceholder : textObj.text,
          textAlign: align,
          style: textObj.text.isEmpty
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
        Focus(
          canRequestFocus: false,
          descendantsAreFocusable: false,
          child: MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Listener(
              key: ValueKey('drag_handle_${textObj.id}'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: _handleDragBarPointerDown,
              onPointerMove: _handleDragBarPointerMove,
              onPointerUp: _handleDragBarPointerUp,
              onPointerCancel: _handleDragBarPointerCancel,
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
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 3, 6, 4),
            child: TextField(
              groupId: widget.tapRegionGroupId,
              controller: _textController,
              focusNode: _focusNode,
              stylusHandwritingEnabled: false,
              maxLines: null,
              expands: true,
              textAlign: align,
              style: style,
              cursorColor: textColor,
              onTap: () {
                widget.onSelect();
                if (_focusNode != null && !_focusNode!.hasFocus) {
                  _focusNode!.requestFocus();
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
                final latest = widget.page.objectById(textObj.id);
                final current = latest is TextPageObject ? latest : textObj;
                widget.onTextChanged(current.copyWith(text: value));
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildImageBox() {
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

  Widget _buildStickyNote(StickyNotePageObject sticky) {
    final l10n = AppLocalizations.of(context)!;
    final fill = Color(sticky.noteColor.fillArgb);
    final accent = Color(sticky.noteColor.borderArgb);
    // Always dark, high-contrast ink on light pastel sticky note backgrounds.
    const stickyInkColor = Color(0xFF0F172A);
    final textStyle = TextStyle(
      fontSize: sticky.fontSize,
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
          if (widget.isSelected && !widget.isThumbnail && !sticky.isLocked)
            Focus(
              canRequestFocus: false,
              descendantsAreFocusable: false,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Listener(
                  key: ValueKey('drag_handle_${sticky.id}'),
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _handleDragBarPointerDown,
                  onPointerMove: _handleDragBarPointerMove,
                  onPointerUp: _handleDragBarPointerUp,
                  onPointerCancel: _handleDragBarPointerCancel,
                  child: topBar,
                ),
              ),
            )
          else
            topBar,
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 5, 8, 6),
              child: widget.isThumbnail || !widget.isSelected || sticky.isLocked
                  ? Text(
                      sticky.text.isEmpty ? l10n.objectStickyHint : sticky.text,
                      style: sticky.text.isEmpty
                          ? textStyle.copyWith(color: const Color(0xFF475569))
                          : textStyle,
                    )
                  : TextField(
                      groupId: widget.tapRegionGroupId,
                      controller: _textController,
                      focusNode: _focusNode,
                      stylusHandwritingEnabled: false,
                      maxLines: null,
                      expands: true,
                      style: textStyle,
                      cursorColor: stickyInkColor,
                      onTap: () {
                        widget.onSelect();
                        if (_focusNode != null && !_focusNode!.hasFocus) {
                          _focusNode!.requestFocus();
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
                        final latest = widget.page.objectById(sticky.id);
                        final current = latest is StickyNotePageObject
                            ? latest
                            : sticky;
                        widget.onTextChanged(current.copyWith(text: value));
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEquation(EquationPageObject eq) {
    final color = Color(
      eq.resolvedColorArgb(isDarkBackground: widget.page.isDarkBackground),
    );
    return Padding(
      padding: const EdgeInsets.all(6),
      child: CustomPaint(
        size: Size.infinite,
        painter: LatexPainter(
          latex: eq.latex,
          fontSize: eq.fontSizePt,
          color: color,
        ),
      ),
    );
  }

  Widget _buildStudyTape(TapePageObject tape) {
    final baseColor = Color(tape.colorArgb);
    final isDarkFill =
        ThemeData.estimateBrightnessForColor(baseColor) == Brightness.dark;
    final coveredFg = isDarkFill ? Colors.white : const Color(0xFF0F172A);
    final labelText = tape.label?.trim() ?? '';
    final hasLabel = labelText.isNotEmpty;

    return CustomPaint(
      size: Size.infinite,
      painter: _StudyTapePainter(
        color: baseColor,
        isRevealed: tape.isRevealed,
        hatchColor: coveredFg,
      ),
      child: tape.isRevealed
          ? Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.visibility_outlined,
                  size: 13,
                  color: baseColor.withValues(alpha: 0.78),
                ),
              ),
            )
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  if (hasLabel)
                    Expanded(
                      child: Text(
                        labelText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: coveredFg.withValues(alpha: 0.90),
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  Icon(
                    Icons.visibility_off_outlined,
                    size: 14,
                    color: coveredFg.withValues(alpha: 0.78),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildInternalLink(InternalLinkPageObject link) {
    final l10n = AppLocalizations.of(context)!;
    final accent = Color(link.colorArgb);
    final isDarkPaper = widget.page.isDarkBackground;
    final displayLabel = link.label.trim().isNotEmpty
        ? link.label.trim()
        : l10n.internalLinkDefaultLabel((link.targetPageIndex ?? 0) + 1);
    final subtitle = link.targetNotebookTitle?.trim();
    final isCrossNotebook =
        link.targetNotebookId != null &&
        (subtitle != null && subtitle.isNotEmpty);
    final fg = isDarkPaper
        ? Color.lerp(accent, Colors.white, 0.55)!
        : Color.lerp(accent, const Color(0xFF0F172A), 0.22)!;
    final showSubtitle = isCrossNotebook && link.height >= 44.0;

    final badge = Container(
      key: ValueKey('internal_link_badge_${link.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDarkPaper ? 0.24 : 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.74), width: 1.4),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: isDarkPaper ? 0.16 : 0.08),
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

    if (widget.isThumbnail) {
      return badge;
    }

    final tooltip = l10n.internalLinkFollowTooltip(displayLabel);
    return Semantics(
      container: true,
      button: true,
      label: tooltip,
      tooltip: tooltip,
      child: Tooltip(message: tooltip, child: badge),
    );
  }
}

final class _StudyTapePainter extends CustomPainter {
  const _StudyTapePainter({
    required this.color,
    required this.isRevealed,
    required this.hatchColor,
  });

  final Color color;
  final bool isRevealed;
  final Color hatchColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final radius = Radius.circular(
      math.min(6.0, math.min(size.width, size.height) * 0.25),
    );
    final rrect = RRect.fromRectAndRadius(rect, radius);

    if (!isRevealed) {
      // Rich opaque masking band.
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = color.withValues(alpha: 0.94)
          ..style = PaintingStyle.fill,
      );

      // Subtle diagonal vector hatch pattern clipped cleanly inside the band.
      canvas.save();
      canvas.clipRRect(rrect);
      final hatchPaint = Paint()
        ..color = hatchColor.withValues(alpha: 0.13)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..isAntiAlias = true;
      const step = 10.0;
      for (var x = -size.height; x < size.width + size.height; x += step) {
        canvas.drawLine(
          Offset(x, size.height),
          Offset(x + size.height, 0.0),
          hatchPaint,
        );
      }
      canvas.restore();

      // Crisp border.
      final borderRect = RRect.fromRectAndRadius(rect.deflate(0.75), radius);
      canvas.drawRRect(
        borderRect,
        Paint()
          ..color = Color.lerp(color, hatchColor, 0.28)!.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..isAntiAlias = true,
      );
      return;
    }

    // Revealed state: translucent tint + dashed border keeping ink readable.
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = color.withValues(alpha: 0.10)
        ..style = PaintingStyle.fill,
    );

    final borderPath = Path()
      ..addRRect(RRect.fromRectAndRadius(rect.deflate(0.75), radius));
    final dashedPath = Path();
    const dashLen = 5.0;
    const gapLen = 3.5;
    for (final metric in borderPath.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = math.min(dist + dashLen, metric.length);
        dashedPath.addPath(metric.extractPath(dist, next), Offset.zero);
        dist += dashLen + gapLen;
      }
    }
    canvas.drawPath(
      dashedPath,
      Paint()
        ..color = color.withValues(alpha: 0.58)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant _StudyTapePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.isRevealed != isRevealed ||
      oldDelegate.hatchColor != hatchColor;
}
