// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:uuid/uuid.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../domain/advanced_lasso.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/page_cache_budget.dart';
import 'notebook_hydration_coordinator.dart';

/// Notebook-wide clipboard state for cross-page Lasso copy/cut/paste.
final class NotebookLassoClipboard {
  LassoClipboardData? _data;
  String? _sourcePageId;

  LassoClipboardData? get data => _data;
  bool get hasData => _data != null && _data!.isNotEmpty;

  bool copyFrom(EditorPageSession page) {
    final copied = page.canvasController.copyLassoSelection();
    if (copied == null || copied.isEmpty) return false;
    _data = copied;
    _sourcePageId = page.id;
    return true;
  }

  bool cutFrom(EditorPageSession page) {
    final cut = page.canvasController.cutLassoSelection();
    if (cut == null || cut.isEmpty) return false;
    _data = cut;
    _sourcePageId = page.id;
    return true;
  }

  bool pasteTo(EditorPageSession page) {
    if (!hasData) return false;
    final samePage = _sourcePageId == page.id;
    return page.canvasController.pasteLassoClipboard(
      _data!,
      applySamePageOffset: samePage,
    );
  }
}

/// Cohesive page-creation, cloning/backfill, and image-asset helpers extracted
/// from `NotebookEditorController`.
abstract final class NotebookPageOperations {
  static ({
    EditorPageSession session,
    int targetIndex,
    PageStyle style,
    double width,
    double height,
  })
  buildBlankPage({
    required List<EditorPageSession> pages,
    required int currentPageIndex,
    required PageStyle defaultStyle,
    required String? notebookId,
    required PageCacheBudget cacheBudget,
    required Uuid uuid,
    PaperTemplate? template,
    PageStyle? style,
    bool afterCurrent = true,
    int? insertIndex,
    double? width,
    double? height,
    double defaultWidth = 595.0,
    double defaultHeight = 842.0,
  }) {
    final activePage = pages.isNotEmpty
        ? pages[currentPageIndex.clamp(0, pages.length - 1)]
        : null;
    final baseStyle =
        style ??
        (template != null
            ? (activePage != null
                  ? activePage.style.copyWith(template: template)
                  : defaultStyle.copyWith(template: template))
            : (activePage == null
                  ? defaultStyle
                  : (activePage.hasPdf ? defaultStyle : activePage.style)));

    final EditorPageSession? referencePage;
    if (pages.isEmpty) {
      referencePage = null;
    } else if (insertIndex != null) {
      final clampedInsert = insertIndex.clamp(0, pages.length);
      referencePage = clampedInsert > 0
          ? pages[(clampedInsert - 1).clamp(0, pages.length - 1)]
          : pages.first;
    } else if (afterCurrent) {
      referencePage = activePage;
    } else {
      referencePage = pages.last;
    }

    final inheritedW =
        (referencePage != null &&
            referencePage.visualWidth.isFinite &&
            referencePage.visualWidth > 0)
        ? referencePage.visualWidth
        : defaultWidth;
    final inheritedH =
        (referencePage != null &&
            referencePage.visualHeight.isFinite &&
            referencePage.visualHeight > 0)
        ? referencePage.visualHeight
        : defaultHeight;

    final pageId = uuid.v4();
    final pageW = width ?? inheritedW;
    final pageH = height ?? inheritedH;
    final targetIndex =
        (insertIndex ??
                (pages.isEmpty
                    ? 0
                    : (afterCurrent ? currentPageIndex + 1 : pages.length)))
            .clamp(0, pages.length);

    final newPage = EditorPageSession(
      id: pageId,
      width: pageW,
      height: pageH,
      style: baseStyle,
      inkFileRelPath: notebookId != null
          ? PageStorageService.relativeInkPath(notebookId, pageId)
          : null,
      cacheBudget: cacheBudget,
    );

    return (
      session: newPage,
      targetIndex: targetIndex,
      style: baseStyle,
      width: pageW,
      height: pageH,
    );
  }

  static ({
    EditorPageSession copy,
    List<Stroke> copiedStrokes,
    bool wasUnhydrated,
    int insertIndex,
  })
  clonePageSession({
    required EditorPageSession source,
    required int sourceIndex,
    required bool isPersistent,
    required String? notebookId,
    required PageCacheBudget cacheBudget,
    required Uuid uuid,
  }) {
    final wasUnhydrated = !source.isHydrated && isPersistent;
    final newId = uuid.v4();
    final copiedStrokes = <Stroke>[
      for (final s in source.canvasController.document.strokes)
        s.copyWith(id: uuid.v4()),
    ];
    final copiedObjects = <PageObject>[
      for (final o in source.objects) o.copyWithId(uuid.v4()),
    ];

    final insertIndex = sourceIndex + 1;
    final copy = EditorPageSession(
      id: newId,
      width: source.width,
      height: source.height,
      style: source.style,
      pdfDocument: source.pdfDocument,
      pdfPageNumber: source.pdfPageNumber,
      inkFileRelPath: notebookId != null
          ? PageStorageService.relativeInkPath(notebookId, newId)
          : null,
      rotationQuarterTurns: source.rotationQuarterTurns,
      isBookmarked: source.isBookmarked,
      outlineTitle: source.outlineTitle,
      isConflictCopy: source.isConflictCopy,
      conflictSourcePageIndex: source.conflictSourcePageIndex,
      initialStrokes: copiedStrokes,
      initialObjects: copiedObjects,
      cacheBudget: cacheBudget,
    );

    return (
      copy: copy,
      copiedStrokes: copiedStrokes,
      wasUnhydrated: wasUnhydrated,
      insertIndex: insertIndex,
    );
  }

  /// Persists a duplicated page on the notebook's save chain, hydrating and
  /// backfilling from disk first when [wasUnhydrated] is true.
  static Future<void> persistDuplicatedPage({
    required LibraryRepository repository,
    required String notebookId,
    required EditorPageSession source,
    required EditorPageSession copy,
    required List<Stroke> copiedStrokes,
    required bool wasUnhydrated,
    required int insertIndex,
    required List<EditorPageSession> Function() getPages,
    required Future<void> Function(int index) ensurePageLoaded,
    required NotebookHydrationCoordinator hydration,
    required Uuid uuid,
    bool Function()? isDisposed,
  }) async {
    bool isCopyAlive() =>
        !(isDisposed?.call() ?? false) &&
        getPages().any((pg) => identical(pg, copy));
    if (!isCopyAlive()) return;

    var finalStrokes = copiedStrokes;
    var finalSidecar = copy.toSidecarData();
    if (wasUnhydrated) {
      final srcIdx = getPages().indexWhere((pg) => identical(pg, source));
      if (srcIdx != -1) {
        await ensurePageLoaded(srcIdx);
        if (!isCopyAlive()) return;
        if (getPages().any((pg) => identical(pg, source))) {
          finalStrokes = <Stroke>[
            for (final s in source.canvasController.document.strokes)
              s.copyWith(id: uuid.v4()),
          ];
          final clonedObjects = <PageObject>[
            for (final o in source.objects) o.copyWithId(uuid.v4()),
          ];
          finalSidecar = PageSidecarData(
            objects: clonedObjects,
            rotationQuarterTurns: source.rotationQuarterTurns,
            isBookmarked: source.isBookmarked,
            outlineTitle: source.outlineTitle,
            isConflictCopy: source.isConflictCopy,
            conflictSourcePageIndex: source.conflictSourcePageIndex,
          );
          hydration.runWhileHydrating(copy.id, () {
            copy.isHydrated = false;
            copy.hydrateFromStorage(
              strokes: finalStrokes,
              sidecar: finalSidecar,
            );
          });
        }
      }
    }
    if (!isCopyAlive()) return;
    final liveInsertIndex = getPages().indexWhere((pg) => identical(pg, copy));
    if (liveInsertIndex == -1) return;
    await repository.insertPage(
      notebookId: notebookId,
      pageId: copy.id,
      pageIndex: liveInsertIndex,
      widthPt: copy.width,
      heightPt: copy.height,
      style: copy.style,
      pdfPageNumber: copy.pdfPageNumber,
    );
    if (isDisposed?.call() ?? false) return;
    if (finalStrokes.isNotEmpty) {
      await repository.savePageInk(
        notebookId: notebookId,
        pageId: copy.id,
        strokes: finalStrokes,
      );
      if (isDisposed?.call() ?? false) return;
    }
    if (!finalSidecar.isEmpty) {
      await repository.savePageSidecar(
        notebookId: notebookId,
        pageId: copy.id,
        data: finalSidecar,
      );
    }
  }

  /// Copies [sourceImagePath] into the notebook's local `assets/` directory
  /// when persistent, and adds a centered [ImagePageObject] to [page] undoably.
  ///
  /// Returns `null` if the controller was disposed or [page] was deleted while
  /// copying the image asset.
  static Future<ImagePageObject?> importImageToPage({
    required EditorPageSession page,
    required String sourceImagePath,
    required String? notebookId,
    required LibraryRepository? repository,
    required Uuid uuid,
    bool Function()? isDisposed,
    List<EditorPageSession> Function()? getPages,
  }) async {
    if (isDisposed?.call() ?? false) return null;
    String relPath = '';
    String? fallbackAbs;
    if (notebookId != null && repository != null) {
      relPath = await repository.copyImageForNotebook(
        notebookId: notebookId,
        sourceImagePath: sourceImagePath,
      );
    } else {
      fallbackAbs = sourceImagePath;
    }

    if (isDisposed?.call() ?? false) return null;
    if (getPages != null && !getPages().any((pg) => identical(pg, page))) {
      return null;
    }

    const defaultW = 240.0;
    const defaultH = 180.0;
    final obj = ImagePageObject(
      id: uuid.v4(),
      x: ((page.width - defaultW) * 0.5).clamp(16.0, page.width - 60.0),
      y: ((page.height - defaultH) * 0.35).clamp(16.0, page.height - 60.0),
      width: defaultW,
      height: defaultH,
      zIndex: page.nextObjectZIndex(),
      imageRelPath: relPath,
      fallbackAbsPath: fallbackAbs,
    );
    page.addObjectUndoable(obj);
    return obj;
  }

  /// Resolves an [ImagePageObject] to a local [File] for display or PDF export.
  static Future<File?> resolveImageFile({
    required ImagePageObject image,
    required String? notebookId,
    required LibraryRepository? repository,
  }) async {
    if (notebookId != null &&
        repository != null &&
        image.imageRelPath.isNotEmpty) {
      final f = await repository.storage.resolveFile(image.imageRelPath);
      if (await f.exists()) return f;
    }
    final abs = image.fallbackAbsPath;
    if (abs != null && abs.isNotEmpty) {
      final f = File(abs);
      if (await f.exists()) return f;
    }
    return null;
  }
}
