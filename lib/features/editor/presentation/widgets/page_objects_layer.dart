// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../domain/space_cut.dart';
import '../../rendering/input_routing/page_object_routing_helper.dart';
import 'page_objects/page_object_actions.dart';
import 'page_objects/page_object_handle_geometry.dart';
import 'page_objects/page_object_handle_transform_controller.dart';
import 'page_objects/page_object_item.dart';
import 'page_objects/page_object_selection_overlay.dart';
import 'page_objects/page_object_top_drag_overlay.dart';
import 'page_objects/text/rich_text_editing_controller.dart';

export 'page_objects/page_image_raster_layer.dart';

/// Interactive overlay layer displaying persisted [PageObject]s in logical
/// page coordinates, with sibling selection handles/toolbars inside an
/// [UnboundedObjectsStack].
class PageObjectsLayer extends StatefulWidget {
  const PageObjectsLayer({
    super.key,
    required this.page,
    required this.selectedObjectId,
    required this.interactive,
    required this.resolveImageFile,
    required this.onSelectObject,
    required this.onUpdateObject,
    required this.onDeleteObject,
    this.activeToolMode,
    this.onDuplicateObject,
    this.zoomListenable,
    this.onClaimPointer,
    this.onLiveUpdateObject,
    this.onCommitObjectTransform,
    this.onTextChanged,
    this.onEditEquation,
    this.onToggleTape,
    this.onFollowInternalLink,
    this.onEditInternalLink,
    this.onSaveObjectAsElement,
    this.onInsertInternalLink,
    this.activeTextBindingNotifier,
    this.showTextFloatingToolbar = true,
    this.isThumbnail = false,
    this.renderImageRasters = true,
  });

  final EditorPageSession page;
  final String? selectedObjectId;
  final bool interactive;
  final EditorActiveMode? activeToolMode;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final ValueChanged<String?> onSelectObject;
  final ValueChanged<PageObject> onUpdateObject;
  final ValueChanged<String> onDeleteObject;
  final ValueChanged<PageObject>? onDuplicateObject;
  final ValueListenable<double>? zoomListenable;
  final ValueChanged<int>? onClaimPointer;
  final ValueChanged<PageObject>? onLiveUpdateObject;
  final void Function(PageObject before, PageObject after)?
  onCommitObjectTransform;
  final ValueChanged<PageObject>? onTextChanged;
  final ValueChanged<EquationPageObject>? onEditEquation;
  final ValueChanged<TapePageObject>? onToggleTape;
  final ValueChanged<InternalLinkPageObject>? onFollowInternalLink;
  final ValueChanged<InternalLinkPageObject>? onEditInternalLink;
  final ValueChanged<PageObject>? onSaveObjectAsElement;
  final VoidCallback? onInsertInternalLink;
  final ActiveTextEditingRegistry? activeTextBindingNotifier;
  final bool showTextFloatingToolbar;
  final bool isThumbnail;
  final bool renderImageRasters;

  static double resizeHitSizeForZoom(double zoom) =>
      PageObjectHandleGeometry.resizeHitSizeForZoom(zoom);
  static double interactiveHandleHitSizeForZoom(double zoom) =>
      PageObjectHandleGeometry.interactiveHandleHitSizeForZoom(zoom);
  static double rotateHandleHitSizeForZoom(double zoom) =>
      PageObjectHandleGeometry.rotateHandleHitSizeForZoom(zoom);
  static double resizeVisualDiameterForZoom(double zoom) =>
      PageObjectHandleGeometry.resizeVisualDiameterForZoom(zoom);
  static double resizeBorderWidthForZoom(double zoom) =>
      PageObjectHandleGeometry.resizeBorderWidthForZoom(zoom);
  static Rect toolbarRectFor(
    PageObject obj,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) => PageObjectHandleGeometry.toolbarRectFor(
    obj,
    pageWidth,
    pageHeight,
    unbounded: unbounded,
  );
  static Offset resizeHandleCenterFor(
    PageObject obj,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) => objectCornerCenterFor(
    obj,
    1.0,
    1.0,
    pageWidth,
    pageHeight,
    unbounded: unbounded,
  );
  static Offset objectLocalToPage(PageObject obj, double lx, double ly) =>
      PageObjectHandleGeometry.objectLocalToPage(obj, lx, ly);
  static Offset shapeLocalToPage(ShapePageObject shape, double lx, double ly) =>
      objectLocalToPage(shape, lx, ly);
  static Offset objectCornerCenterFor(
    PageObject obj,
    double sx,
    double sy,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) => PageObjectHandleGeometry.objectHandleCenterFor(
    obj,
    sx,
    sy,
    pageWidth,
    pageHeight,
    unbounded: unbounded,
  );
  static Offset shapeCornerCenterFor(
    ShapePageObject shape,
    double sx,
    double sy,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) => objectCornerCenterFor(
    shape,
    sx,
    sy,
    pageWidth,
    pageHeight,
    unbounded: unbounded,
  );
  static Offset objectRotateHandleCenterFor(
    PageObject obj,
    double zoom,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) => PageObjectHandleGeometry.objectRotateHandleCenterFor(
    obj,
    zoom,
    pageWidth,
    pageHeight,
    unbounded: unbounded,
  );
  static Offset shapeRotateHandleCenterFor(
    ShapePageObject shape,
    double zoom,
    double pageWidth,
    double pageHeight, {
    bool unbounded = false,
  }) => objectRotateHandleCenterFor(
    shape,
    zoom,
    pageWidth,
    pageHeight,
    unbounded: unbounded,
  );
  static Object tapRegionGroupIdFor(String objectId) =>
      PageObjectHandleGeometry.tapRegionGroupIdFor(objectId);

  @override
  State<PageObjectsLayer> createState() => _PageObjectsLayerState();
}

class _PageObjectsLayerState extends State<PageObjectsLayer> {
  late final PageObjectHandleTransformController _transformController;
  final PageObjectTextEditingTracker _textEditing =
      PageObjectTextEditingTracker();
  ActiveTextEditingRegistry? _localTextBindingNotifier;

  ActiveTextEditingRegistry get _effectiveTextBindingNotifier =>
      widget.activeTextBindingNotifier ??
      (_localTextBindingNotifier ??= ActiveTextEditingRegistry());

  @override
  void initState() {
    super.initState();
    _textEditing.initialize(
      widget.page.objects,
      selectedObjectId: widget.selectedObjectId,
      isThumbnail: widget.isThumbnail,
    );
    _transformController = PageObjectHandleTransformController(
      readPage: () => widget.page,
      globalToPageLocal: _globalToPageLocal,
      onClaimPointer: () => widget.onClaimPointer,
      onLiveUpdate: _liveUpdate,
      onCommitTransform: () => widget.onCommitObjectTransform,
    );
    _transformController.isTransforming.addListener(_syncTransformingState);
  }

  void _syncTransformingState() => _effectiveTextBindingNotifier
      .setTransforming(_transformController.isTransforming.value);

  @override
  void didUpdateWidget(covariant PageObjectsLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedObjectId != widget.selectedObjectId) {
      _transformController.resetOnSelectionChange(widget.selectedObjectId);
      _textEditing.onSelectedObjectChanged(widget.selectedObjectId);
    }
  }

  @override
  void dispose() {
    _transformController.isTransforming.removeListener(_syncTransformingState);
    _effectiveTextBindingNotifier.setTransforming(false);
    _localTextBindingNotifier?.dispose();
    _transformController.dispose();
    super.dispose();
  }

  Offset? _globalToPageLocal(Offset globalPosition) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.globalToLocal(globalPosition);
  }

  void _liveUpdate(PageObject updated) =>
      (widget.onLiveUpdateObject ?? widget.onUpdateObject)(updated);

  void _duplicateObject(PageObject obj) {
    final latest = widget.page.objectById(obj.id) ?? obj;
    final duplicate = PageObjectActions.buildDuplicate(
      page: widget.page,
      source: latest,
    );
    final handler = widget.onDuplicateObject;
    if (handler != null) {
      handler(duplicate);
    } else {
      widget.page.addObjectUndoable(duplicate);
      widget.onSelectObject(duplicate.id);
    }
  }

  bool _isItemInteractive(PageObject obj, {required bool isSelected}) =>
      widget.interactive &&
      (isSelected ||
          widget.activeToolMode == null ||
          (widget.activeToolMode!.isObjectTool &&
              PageObjectRoutingHelper.isSelectableForObjectTool(
                obj,
                widget.activeToolMode!,
              )));

  @override
  Widget build(BuildContext context) {
    final listenable = widget.isThumbnail
        ? widget.page.sidecarRevision
        : Listenable.merge(<Listenable>[
            widget.page.sidecarRevision,
            widget.page.canvasController.toolbarStateListenable,
          ]);

    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final objects = widget.page.objects;
        if (objects.isEmpty) {
          _textEditing.clearAll();
          return const SizedBox.shrink();
        }

        Widget buildObjectsStack(SpaceCutPreviewState? spaceCutPreview) {
          final hasLassoSelection =
              !widget.isThumbnail &&
              widget.page.canvasController.hasLassoSelection;
          final effectiveSelectedId = hasLassoSelection
              ? null
              : widget.selectedObjectId;

          PageObject? selectedObj;
          if (!widget.isThumbnail &&
              widget.interactive &&
              effectiveSelectedId != null) {
            for (final o in objects) {
              if (o.id == effectiveSelectedId) {
                selectedObj = o;
                break;
              }
            }
          }

          _textEditing.syncForBuild(
            objects,
            selectedObject: selectedObj,
            effectiveSelectedId: effectiveSelectedId,
          );
          final editingId = _textEditing.editingObjectId;

          final suppressLinkFollowForTool =
              hasLassoSelection ||
              widget.activeToolMode == EditorActiveMode.lasso ||
              widget.activeToolMode == EditorActiveMode.internalLink;
          final isSpaceCutActive = spaceCutPreview != null;
          final stackChildren = <Widget>[
            for (final obj in objects)
              Builder(
                builder: (_) {
                  final isSelected =
                      !widget.isThumbnail &&
                      widget.interactive &&
                      obj.id == effectiveSelectedId;
                  return PageObjectItem(
                    key: ValueKey('obj_${obj.id}'),
                    object:
                        (isSpaceCutActive &&
                            spaceCutPreview.affectedObjectIds.contains(obj.id))
                        ? obj.copyWithRect(y: obj.y + spaceCutPreview.deltaY)
                        : obj,
                    page: widget.page,
                    isSelected: isSelected,
                    isTextEditing: isSelected && editingId == obj.id,
                    onEnterTextEditing: () {
                      if (_textEditing.enterEditing(obj.id)) setState(() {});
                    },
                    suppressInternalLinkFollow:
                        suppressLinkFollowForTool || isSelected,
                    isThumbnail: widget.isThumbnail,
                    interactive: _isItemInteractive(
                      obj,
                      isSelected: isSelected,
                    ),
                    renderImageRaster: widget.renderImageRasters,
                    resolveImageFile: widget.resolveImageFile,
                    tapRegionGroupId: PageObjectsLayer.tapRegionGroupIdFor(
                      obj.id,
                    ),
                    onClaimPointer: widget.onClaimPointer,
                    onEditEquation: widget.onEditEquation,
                    onFollowInternalLink: widget.onFollowInternalLink,
                    onEditInternalLink: widget.onEditInternalLink,
                    onToggleTape: (tape) => widget.onToggleTape != null
                        ? widget.onToggleTape!(tape)
                        : widget.page.toggleStudyTapeRevealed(tape.id),
                    onSelect: () => widget.onSelectObject(obj.id),
                    onDragStart: () => _transformController.beginTransform(obj),
                    onLiveUpdate: _liveUpdate,
                    onDragEnd: _transformController.endTransform,
                    onUpdateObject: widget.onUpdateObject,
                    activeTextBindingNotifier: _effectiveTextBindingNotifier,
                    onTextChanged:
                        widget.onTextChanged ?? widget.onUpdateObject,
                  );
                },
              ),

            if (widget.interactive && selectedObj != null && !isSpaceCutActive)
              Positioned.fill(
                child: PageObjectSelectionOverlay(
                  page: widget.page,
                  selectedObject: selectedObj,
                  isTransforming: _transformController.isTransforming,
                  liveRotationDegrees: _transformController.liveRotationDegrees,
                  zoomListenable: widget.zoomListenable,
                  onClaimPointer: widget.onClaimPointer,
                  onResizePointerDown:
                      _transformController.handleResizePointerDown,
                  onResizePointerMove:
                      _transformController.handleResizePointerMove,
                  onRotatePointerDown:
                      _transformController.handleRotatePointerDown,
                  onRotatePointerMove:
                      _transformController.handleRotatePointerMove,
                  onHandlePointerEnd:
                      _transformController.handleHandlePointerEnd,
                  isTextEditing: editingId == selectedObj.id,
                  onEditText: () {
                    final id = selectedObj?.id;
                    if (id != null && _textEditing.enterEditing(id)) {
                      setState(() {});
                    }
                  },
                  onTopDragPointerDown:
                      _transformController.handleMovePointerDown,
                  onTopDragPointerMove:
                      _transformController.handleMovePointerMove,
                  onUpdateObject: widget.onUpdateObject,
                  onDuplicateObject: _duplicateObject,
                  onBringToFront: () => PageObjectActions.bringToFrontUndoable(
                    widget.page,
                    selectedObj!.id,
                  ),
                  onSendToBack: () => PageObjectActions.sendToBackUndoable(
                    widget.page,
                    selectedObj!.id,
                  ),
                  onDeleteObject: widget.onDeleteObject,
                  onEditEquation: widget.onEditEquation,
                  onFollowInternalLink: widget.onFollowInternalLink,
                  onEditInternalLink: widget.onEditInternalLink,
                  onSaveObjectAsElement: widget.onSaveObjectAsElement,
                  onInsertInternalLink: widget.onInsertInternalLink,
                  activeTextBindingListenable: _effectiveTextBindingNotifier,
                  showTextFloatingToolbar: widget.showTextFloatingToolbar,
                  hasActiveHandlePointer:
                      _transformController.hasActiveHandlePointer,
                ),
              ),
          ];

          final stack = UnboundedObjectsStack(
            clipBehavior: Clip.none,
            children: stackChildren,
          );

          if (widget.isThumbnail) {
            return IgnorePointer(ignoring: true, child: stack);
          }

          final ignoreWholeStack =
              !widget.interactive &&
              !objects.any(
                (o) => o is TapePageObject || o is InternalLinkPageObject,
              );
          return ignoreWholeStack
              ? IgnorePointer(ignoring: true, child: stack)
              : stack;
        }

        if (widget.isThumbnail) return buildObjectsStack(null);

        return ValueListenableBuilder<SpaceCutPreviewState?>(
          valueListenable: widget.page.canvasController.spaceCutPreview,
          builder: (context, preview, _) => buildObjectsStack(preview),
        );
      },
    );
  }
}
