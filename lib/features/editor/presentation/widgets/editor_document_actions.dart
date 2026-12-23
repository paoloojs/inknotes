// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfPasswordException;
import 'package:uuid/uuid.dart';

import '../../../../core/ink_engine/ink_engine.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../elements/domain/reusable_element.dart';
import '../../../elements/state/elements_providers.dart';
import '../../../library/data/pdf_export_service.dart';
import '../../../library/presentation/widgets/export_pdf_dialog.dart';
import '../../../library/state/library_providers.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/lasso_screenshot_service.dart';
import '../../rendering/latex_painter.dart';
import '../../state/editor_providers.dart';
import '../../state/notebook_editor_controller.dart';
import 'create_internal_link_dialog.dart';
import 'elements_library_panel.dart';
import 'equation_editor_dialog.dart';
import 'page_template_dialog.dart';

/// Encapsulates dialog, file-picker, equation, image, template, and PDF
/// import/export workflows invoked from [EditorScreen].
class EditorDocumentActions {
  EditorDocumentActions({
    required this.getContext,
    required this.isMounted,
    required this.notebookController,
    required this.ref,
    required this.selectedObjectId,
    required this.isReadOnly,
    required this.computeVisiblePageCenter,
    required this.onResetViewport,
    required this.showMessage,
  });

  static const Uuid _uuid = Uuid();

  final BuildContext Function() getContext;
  final bool Function() isMounted;
  final NotebookEditorController notebookController;
  final WidgetRef ref;
  final ValueNotifier<String?> selectedObjectId;
  final bool Function() isReadOnly;
  final Offset Function(EditorPageSession page) computeVisiblePageCenter;
  final VoidCallback onResetViewport;
  final ValueChanged<String> showMessage;

  bool _isExportingPdf = false;

  Future<void> handleLassoScreenshot(
    EditorPageSession page,
    Rect2D bounds,
  ) async {
    final l10n = AppLocalizations.of(getContext())!;
    try {
      final pngBytes = await LassoScreenshotService.renderRegionPng(
        page: page,
        region: bounds,
        resolveImageFile: notebookController.resolveImageFile,
      );
      if (!isMounted()) return;
      if (pngBytes == null || pngBytes.isEmpty) {
        showMessage(l10n.lassoScreenshotErrorMessage('empty region'));
        return;
      }
      final savedUri = await FilePicker.saveFile(
        dialogTitle: l10n.lassoScreenshotDialogTitle,
        fileName: 'lasso_screenshot.png',
        bytes: pngBytes,
        mimeType: 'image/png',
      );
      if (!isMounted() || savedUri == null) return;
      final displayPath = savedUri.isScheme('file')
          ? savedUri.toFilePath()
          : savedUri.toString();
      showMessage(l10n.lassoScreenshotSavedMessage(displayPath));
    } catch (e) {
      if (!isMounted()) return;
      showMessage(l10n.lassoScreenshotErrorMessage('$e'));
    }
  }

  Future<void> handleInsertEquation() async {
    if (isReadOnly() || !notebookController.hasPages) return;
    final page = notebookController.currentPage;
    final result = await showEquationEditorDialog(
      getContext(),
      isDarkPaper: page.isDarkBackground,
    );
    if (!isMounted() || result == null) return;

    final resolvedColor = Color(
      result.colorFollowsTheme
          ? (page.isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24)
          : result.colorArgb,
    );
    final measured = LatexCanvasRenderer.measure(
      result.latex,
      fontSize: result.fontSizePt,
      color: resolvedColor,
    );
    const padX = 24.0;
    const padY = 16.0;
    final boxW = math.max(120.0, measured.width + padX);
    final boxH = math.max(48.0, measured.height + padY);
    final center = computeVisiblePageCenter(page);

    final double x;
    final double y;
    if (page.isWhiteboard) {
      x = center.dx - boxW * 0.5;
      y = center.dy - boxH * 0.5;
    } else {
      final maxX = math.max(16.0, page.width - boxW - 16.0);
      final maxY = math.max(16.0, page.height - boxH - 16.0);
      x = (center.dx - boxW * 0.5).clamp(16.0, maxX).toDouble();
      y = (center.dy - boxH * 0.5).clamp(16.0, maxY).toDouble();
    }

    final eq = EquationPageObject(
      id: _uuid.v4(),
      x: x,
      y: y,
      width: boxW,
      height: boxH,
      zIndex: page.nextObjectZIndex(),
      latex: result.latex,
      colorArgb: result.colorArgb,
      colorFollowsTheme: result.colorFollowsTheme,
      fontSizePt: result.fontSizePt,
    );
    page.addObjectUndoable(eq);
    selectedObjectId.value = eq.id;
  }

  Future<void> handleEditEquation(
    EditorPageSession page,
    EquationPageObject eq,
  ) async {
    if (isReadOnly() || eq.isLocked) return;
    final result = await showEquationEditorDialog(
      getContext(),
      initialEquation: eq,
      isDarkPaper: page.isDarkBackground,
    );
    if (!isMounted() || result == null) return;

    final resolvedColor = Color(
      result.colorFollowsTheme
          ? (page.isDarkBackground ? 0xFFF1F5F9 : 0xFF1A1D24)
          : result.colorArgb,
    );
    final measured = LatexCanvasRenderer.measure(
      result.latex,
      fontSize: result.fontSizePt,
      color: resolvedColor,
    );
    const padX = 24.0;
    const padY = 16.0;
    final nextW = math.max(eq.width, measured.width + padX);
    final nextH = math.max(eq.height, measured.height + padY);

    page.updateObjectUndoable(
      eq.copyWith(
        latex: result.latex,
        colorArgb: result.colorArgb,
        colorFollowsTheme: result.colorFollowsTheme,
        fontSizePt: result.fontSizePt,
        width: nextW,
        height: nextH,
      ),
    );
  }

  Future<void> handleSaveLassoAsElement(EditorPageSession page) async {
    if (isReadOnly()) return;
    final cc = page.canvasController;
    final sel = cc.advancedLassoSelection;
    if (sel.isEmpty) return;

    final strokes = <Stroke>[
      for (final id in sel.strokeIds) ?cc.document.strokeById(id),
    ];
    final objects = <PageObject>[
      for (final id in sel.objectIds)
        if (page.objectById(id) case final obj?) obj.copyWithLocked(false),
    ];
    if (strokes.isEmpty && objects.isEmpty) return;

    final result = await showSaveElementDialog(
      getContext(),
      existingCategories: ref.read(elementsCategoriesProvider),
    );
    if (!isMounted() || result == null) return;

    final element = ReusableElement.fromSelection(
      id: _uuid.v4(),
      title: result.title,
      category: result.category,
      tags: result.tags,
      strokes: strokes,
      objects: objects,
    );
    final saved = await ref
        .read(elementsListProvider.notifier)
        .saveElement(element);
    if (!isMounted()) return;
    final l10n = AppLocalizations.of(getContext());
    if (l10n != null) {
      showMessage(l10n.elementsSavedMessage(saved.title));
    }
  }

  Future<void> handleSaveObjectAsElement(PageObject object) async {
    if (isReadOnly()) return;
    final result = await showSaveElementDialog(
      getContext(),
      existingCategories: ref.read(elementsCategoriesProvider),
    );
    if (!isMounted() || result == null) return;

    final element = ReusableElement.fromSelection(
      id: _uuid.v4(),
      title: result.title,
      category: result.category,
      tags: result.tags,
      objects: <PageObject>[object.copyWithLocked(false)],
    );
    final saved = await ref
        .read(elementsListProvider.notifier)
        .saveElement(element);
    if (!isMounted()) return;
    final l10n = AppLocalizations.of(getContext());
    if (l10n != null) {
      showMessage(l10n.elementsSavedMessage(saved.title));
    }
  }

  Future<void> handleOpenElementsLibrary() async {
    if (isReadOnly() || !notebookController.hasPages) return;
    await showElementsLibraryPanel(
      getContext(),
      onSelectElement: insertElementOnCurrentPage,
    );
  }

  /// Stamps [element] centered on the visible viewport of the active page as a
  /// SINGLE atomic Undo/Redo step in [InkCommandStack].
  void insertElementOnCurrentPage(ReusableElement element) {
    if (isReadOnly() || !notebookController.hasPages || element.isEmpty) return;
    final page = notebookController.currentPage;
    final cc = page.canvasController;
    final rawCenter = computeVisiblePageCenter(page);

    var cx = rawCenter.dx;
    var cy = rawCenter.dy;
    if (!page.isWhiteboard) {
      final halfW = element.width * 0.5;
      final halfH = element.height * 0.5;
      final minCx = math.min(page.width * 0.5, 8.0 + halfW);
      final maxCx = math.max(page.width * 0.5, page.width - 8.0 - halfW);
      final minCy = math.min(page.height * 0.5, 8.0 + halfH);
      final maxCy = math.max(page.height * 0.5, page.height - 8.0 - halfH);
      cx = cx.clamp(minCx, maxCx).toDouble();
      cy = cy.clamp(minCy, maxCy).toDouble();
    }

    final instantiated = element.instantiateAt(
      center: Vec2(cx, cy),
      startZIndex: page.nextObjectZIndex(),
    );
    final insertedStrokes = <Stroke>[
      for (final s in instantiated.strokes)
        s.copyWith(zIndex: cc.document.allocateZIndex()),
    ];
    final insertedObjects = instantiated.objects;
    if (insertedStrokes.isEmpty && insertedObjects.isEmpty) return;

    final insertedStrokeIds = <String>[for (final s in insertedStrokes) s.id];
    final insertedObjectIds = <String>[for (final o in insertedObjects) o.id];

    cc.clearLassoSelection();
    cc.document.executeCustomAction(
      onApply: () {
        if (insertedStrokes.isNotEmpty) {
          cc.document.insertStrokesInternal(insertedStrokes);
        }
        if (insertedObjects.isNotEmpty) {
          page.restoreObjects(insertedObjects);
        }
      },
      onRevert: () {
        if (insertedStrokeIds.isNotEmpty) {
          cc.document.removeStrokeIdsInternal(insertedStrokeIds);
        }
        if (insertedObjectIds.isNotEmpty) {
          page.removeObjectsByIds(insertedObjectIds);
        }
      },
    );

    cc.diagnostics.value = cc.diagnostics.value.copyWith(
      strokeCount: cc.document.strokeCount,
      cacheRebuilds: cc.inkCache.rebuildCount + 1,
    );
    cc.bumpCommittedLayer();
    cc.notifyToolbar();

    if (isMounted()) {
      final l10n = AppLocalizations.of(getContext());
      if (l10n != null) {
        showMessage(l10n.elementsInsertedMessage(element.title));
      }
    }
  }

  Future<void> handleInsertInternalLink() async {
    if (isReadOnly() || !notebookController.hasPages) return;
    final page = notebookController.currentPage;
    final repository = notebookController.isPersistent
        ? ref.read(libraryRepositoryProvider)
        : null;
    final result = await showCreateInternalLinkDialog(
      getContext(),
      notebookController: notebookController,
      repository: repository,
    );
    if (!isMounted() || result == null) return;

    final hasSubtitle =
        result.targetNotebookTitle != null &&
        result.targetNotebookTitle!.trim().isNotEmpty;
    final estimatedLabelWidth = result.label.length * 7.8 + 56.0;
    final boxW = estimatedLabelWidth.clamp(132.0, 260.0).toDouble();
    final boxH = hasSubtitle ? 48.0 : 36.0;
    final center = computeVisiblePageCenter(page);

    final double x;
    final double y;
    if (page.isWhiteboard) {
      x = center.dx - boxW * 0.5;
      y = center.dy - boxH * 0.5;
    } else {
      final maxX = math.max(16.0, page.width - boxW - 16.0);
      final maxY = math.max(16.0, page.height - boxH - 16.0);
      x = (center.dx - boxW * 0.5).clamp(16.0, maxX).toDouble();
      y = (center.dy - boxH * 0.5).clamp(16.0, maxY).toDouble();
    }

    final link = InternalLinkPageObject(
      id: _uuid.v4(),
      x: x,
      y: y,
      width: boxW,
      height: boxH,
      zIndex: page.nextObjectZIndex(),
      targetNotebookId: result.targetNotebookId,
      targetNotebookTitle: result.targetNotebookTitle,
      targetPageId: result.targetPageId,
      targetPageIndex: result.targetPageIndex,
      label: result.label,
      colorArgb: result.colorArgb,
    );
    page.addObjectUndoable(link);
  }

  Future<void> handleEditInternalLink(
    EditorPageSession page,
    InternalLinkPageObject link,
  ) async {
    if (isReadOnly() || link.isLocked) return;
    final repository = notebookController.isPersistent
        ? ref.read(libraryRepositoryProvider)
        : null;
    final result = await showCreateInternalLinkDialog(
      getContext(),
      notebookController: notebookController,
      repository: repository,
      initialLink: link,
    );
    if (!isMounted() || result == null) return;

    final hasSubtitle =
        result.targetNotebookTitle != null &&
        result.targetNotebookTitle!.trim().isNotEmpty;
    final nextH = hasSubtitle ? math.max(link.height, 48.0) : link.height;

    page.updateObjectUndoable(
      link.copyWith(
        targetNotebookId: result.targetNotebookId,
        clearTargetNotebookId: result.targetNotebookId == null,
        targetNotebookTitle: result.targetNotebookTitle,
        clearTargetNotebookTitle: result.targetNotebookTitle == null,
        targetPageId: result.targetPageId,
        targetPageIndex: result.targetPageIndex,
        label: result.label,
        colorArgb: result.colorArgb,
        height: nextH,
      ),
    );
  }

  Future<void> handleInsertImage() async {
    final l10n = AppLocalizations.of(getContext())!;
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: l10n.editorInsertImageDialogTitle,
        type: FileType.image,
      );
      if (!isMounted() || picked == null) return;
      final filePath = picked.path;
      if (filePath == null || filePath.isEmpty) {
        showMessage(l10n.editorImagePathReadError);
        return;
      }
      final created = await notebookController.importImageToCurrentPage(
        filePath,
      );
      if (!isMounted()) return;
      if (created != null) {
        selectedObjectId.value = created.id;
        showMessage(l10n.editorImageInsertedMessage);
      }
    } catch (e) {
      if (!isMounted()) return;
      showMessage(l10n.editorImageInsertError('$e'));
    }
  }

  Future<void> handleEditPageTemplate(int pageIndex) async {
    if (pageIndex < 0 || pageIndex >= notebookController.pageCount) return;
    final page = notebookController.pages[pageIndex];
    final result = await showPageTemplateDialog(
      getContext(),
      pageIndex: pageIndex,
      page: page,
    );
    if (!isMounted() || result == null) return;
    notebookController.setPageStyleAt(pageIndex, result);
    if (pageIndex == notebookController.currentPageIndex) {
      final toolNotifier = ref.read(editorToolProvider.notifier);
      toolNotifier.setPaperTemplate(result.template);
      toolNotifier.setPageBackground(result.background);
    }
  }

  Future<ExportablePageData> _buildExportablePageData(
    EditorPageSession session,
  ) => ExportablePageData.fromSessionWithImages(
    session,
    resolveImageFile: notebookController.resolveImageFile,
  );

  Future<void> handleExportSinglePagePdf(int pageIndex) async {
    if (_isExportingPdf ||
        pageIndex < 0 ||
        pageIndex >= notebookController.pageCount) {
      return;
    }

    final l10n = AppLocalizations.of(getContext())!;
    await notebookController.flushPendingSaves();
    if (!isMounted()) return;

    final pageTitle = l10n.editorSinglePageExportTitle(
      notebookController.title,
      pageIndex + 1,
    );
    final targetSession = notebookController.pages[pageIndex];
    final options = await showDialog<PdfExportOptions>(
      context: getContext(),
      builder: (_) => ExportPdfDialog(
        notebookTitle: pageTitle,
        pageCount: 1,
        isWhiteboard: targetSession.isWhiteboard,
        hasStudyTape: targetSession.objects.any((o) => o is TapePageObject),
      ),
    );
    if (!isMounted() || options == null) return;

    final safeTitle = pageTitle.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();

    _isExportingPdf = true;
    try {
      await notebookController.ensurePageLoaded(pageIndex);
      final exportPage = await _buildExportablePageData(
        notebookController.pages[pageIndex],
      );
      final pdfBytes = await ref
          .read(pdfExportServiceProvider)
          .buildPdfBytes(
            title: pageTitle,
            pages: <ExportablePageData>[exportPage],
            options: options,
          );

      final savedUri = await FilePicker.saveFile(
        dialogTitle: l10n.editorExportSinglePageDialogTitle(pageIndex + 1),
        fileName: '${safeTitle.isEmpty ? 'page' : safeTitle}.pdf',
        bytes: pdfBytes,
        mimeType: 'application/pdf',
      );
      if (!isMounted() || savedUri == null) return;
      final displayPath = savedUri.isScheme('file')
          ? savedUri.toFilePath()
          : savedUri.toString();
      showMessage(l10n.editorPageExportedMessage(pageIndex + 1, displayPath));
    } catch (e) {
      if (!isMounted()) return;
      showMessage(l10n.editorPageExportError('$e'));
    } finally {
      _isExportingPdf = false;
    }
  }

  Future<void> handleImportPdf() async {
    final l10n = AppLocalizations.of(getContext())!;
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: l10n.editorImportPdfDialogTitle,
        type: FileType.custom,
        allowedExtensions: const <String>['pdf'],
      );
      if (!isMounted() || picked == null) return;
      final filePath = picked.path;
      if (filePath == null || filePath.isEmpty) {
        showMessage(l10n.libraryPdfPathReadError);
        return;
      }

      final count = await notebookController.importPdfFile(filePath);
      if (!isMounted()) return;

      if (count > 0) {
        onResetViewport();
        showMessage(l10n.editorPdfPagesImportedMessage(count));
      } else {
        showMessage(l10n.editorPdfNoPagesMessage);
      }
    } on PdfPasswordException {
      if (!isMounted()) return;
      showMessage(l10n.pdfPasswordCancelledMessage);
    } catch (e) {
      if (!isMounted()) return;
      showMessage(l10n.editorPdfImportError('$e'));
    }
  }

  Future<void> handleExportPdf() async {
    if (_isExportingPdf || !notebookController.hasPages) return;

    final l10n = AppLocalizations.of(getContext())!;
    await notebookController.flushPendingSaves();
    if (!isMounted()) return;

    final bookmarkedIndices = <int>{
      for (var i = 0; i < notebookController.pages.length; i++)
        if (notebookController.pages[i].isBookmarked) i,
    };
    final hasStudyTape = notebookController.pages.any(
      (p) => p.objects.any((o) => o is TapePageObject),
    );
    final options = await showDialog<PdfExportOptions>(
      context: getContext(),
      builder: (_) => ExportPdfDialog(
        notebookTitle: notebookController.title,
        pageCount: notebookController.pageCount,
        currentPageIndex: notebookController.currentPageIndex,
        bookmarkedPageIndices: bookmarkedIndices,
        isWhiteboard: notebookController.isWhiteboard,
        hasStudyTape: hasStudyTape,
      ),
    );
    if (!isMounted() || options == null) return;

    final selectedIndices = PdfPageRangeParser.resolvePageIndices(
      options: options,
      pageCount: notebookController.pageCount,
      currentPageIndex: notebookController.currentPageIndex,
      bookmarkedPageIndices: bookmarkedIndices,
    );
    if (selectedIndices.isEmpty) {
      showMessage(l10n.libraryNoPagesToExport);
      return;
    }

    final safeTitle = notebookController.title
        .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
        .trim();

    _isExportingPdf = true;
    try {
      final exportPages = <ExportablePageData>[];
      for (final idx in selectedIndices) {
        await notebookController.ensurePageLoaded(idx);
        exportPages.add(
          await _buildExportablePageData(notebookController.pages[idx]),
        );
      }

      final pdfBytes = await ref
          .read(pdfExportServiceProvider)
          .buildPdfBytes(
            title: notebookController.title,
            pages: exportPages,
            options: options,
          );

      final savedUri = await FilePicker.saveFile(
        dialogTitle: l10n.libraryExportPdfDialogTitle,
        fileName: '${safeTitle.isEmpty ? 'notebook' : safeTitle}.pdf',
        bytes: pdfBytes,
        mimeType: 'application/pdf',
      );
      if (!isMounted() || savedUri == null) return;
      final displayPath = savedUri.isScheme('file')
          ? savedUri.toFilePath()
          : savedUri.toString();
      showMessage(l10n.editorVectorPdfExportedMessage(displayPath));
    } catch (e) {
      if (!isMounted()) return;
      showMessage(l10n.editorVectorPdfExportError('$e'));
    } finally {
      _isExportingPdf = false;
    }
  }
}
