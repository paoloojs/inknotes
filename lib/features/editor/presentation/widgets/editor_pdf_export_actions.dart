// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../library/data/pdf_export_service.dart';
import '../../../library/presentation/widgets/export_pdf_dialog.dart';
import '../../../library/state/library_providers.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../state/notebook_editor_controller.dart';

/// Disposal-safe single-page and multi-page vector PDF export coordinator
/// extracted from `EditorDocumentActions`.
final class EditorPdfExportCoordinator {
  EditorPdfExportCoordinator({
    required this.getContext,
    required this.isMounted,
    required this.notebookController,
    required this.ref,
    required this.showMessage,
  });

  final BuildContext Function() getContext;
  final bool Function() isMounted;
  final NotebookEditorController notebookController;
  final WidgetRef ref;
  final ValueChanged<String> showMessage;

  bool _isExportingPdf = false;

  Future<ExportablePageData> _buildExportablePageData(
    EditorPageSession session,
  ) => ExportablePageData.fromSessionWithImages(
    session,
    resolveImageFile: notebookController.resolveImageFile,
  );

  Future<void> _saveExportedPdfBytes({
    required Uint8List pdfBytes,
    required String dialogTitle,
    required String fileName,
    required String Function(String displayPath) onSavedMessage,
  }) async {
    final savedUri = await FilePicker.saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      bytes: pdfBytes,
      mimeType: 'application/pdf',
    );
    if (!isMounted() || savedUri == null) return;
    final displayPath = savedUri.isScheme('file')
        ? savedUri.toFilePath()
        : savedUri.toString();
    showMessage(onSavedMessage(displayPath));
  }

  Future<void> handleExportSinglePagePdf(int pageIndex) async {
    if (_isExportingPdf ||
        pageIndex < 0 ||
        pageIndex >= notebookController.pageCount) {
      return;
    }

    _isExportingPdf = true;
    final l10n = AppLocalizations.of(getContext())!;
    final pdfExportService = ref.read(pdfExportServiceProvider);
    try {
      await notebookController.flushPendingSaves();
      if (!isMounted() || pageIndex >= notebookController.pageCount) return;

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
      if (!isMounted() ||
          options == null ||
          pageIndex >= notebookController.pageCount) {
        return;
      }

      final safeTitle = pageTitle
          .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
          .trim();
      await notebookController.ensurePageLoaded(pageIndex);
      if (!isMounted() || pageIndex >= notebookController.pageCount) return;
      final exportPage = await _buildExportablePageData(
        notebookController.pages[pageIndex],
      );
      if (!isMounted()) return;
      final pdfBytes = await pdfExportService.buildPdfBytes(
        title: pageTitle,
        pages: <ExportablePageData>[exportPage],
        options: options,
      );
      if (!isMounted()) return;
      await _saveExportedPdfBytes(
        pdfBytes: pdfBytes,
        dialogTitle: l10n.editorExportSinglePageDialogTitle(pageIndex + 1),
        fileName: '${safeTitle.isEmpty ? 'page' : safeTitle}.pdf',
        onSavedMessage: (path) =>
            l10n.editorPageExportedMessage(pageIndex + 1, path),
      );
    } catch (e) {
      if (!isMounted()) return;
      showMessage(l10n.editorPageExportError('$e'));
    } finally {
      _isExportingPdf = false;
    }
  }

  Future<void> handleExportPdf() async {
    if (_isExportingPdf || !notebookController.hasPages) return;

    _isExportingPdf = true;
    final l10n = AppLocalizations.of(getContext())!;
    final pdfExportService = ref.read(pdfExportServiceProvider);
    try {
      await notebookController.flushPendingSaves();
      if (!isMounted() || !notebookController.hasPages) return;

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
      if (!isMounted() || options == null || !notebookController.hasPages) {
        return;
      }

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
      final exportPages = <ExportablePageData>[];
      for (final idx in selectedIndices) {
        if (!isMounted() || idx < 0 || idx >= notebookController.pageCount) {
          return;
        }
        await notebookController.ensurePageLoaded(idx);
        if (!isMounted() || idx >= notebookController.pageCount) return;
        exportPages.add(
          await _buildExportablePageData(notebookController.pages[idx]),
        );
        if (!isMounted()) return;
      }
      final pdfBytes = await pdfExportService.buildPdfBytes(
        title: notebookController.title,
        pages: exportPages,
        options: options,
      );
      if (!isMounted()) return;
      await _saveExportedPdfBytes(
        pdfBytes: pdfBytes,
        dialogTitle: l10n.libraryExportPdfDialogTitle,
        fileName: '${safeTitle.isEmpty ? 'notebook' : safeTitle}.pdf',
        onSavedMessage: l10n.editorVectorPdfExportedMessage,
      );
    } catch (e) {
      if (!isMounted()) return;
      showMessage(l10n.editorVectorPdfExportError('$e'));
    } finally {
      _isExportingPdf = false;
    }
  }
}
