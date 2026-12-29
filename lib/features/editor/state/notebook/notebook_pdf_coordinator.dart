// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/logging/local_log_service.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/data/page_storage_service.dart';
import '../../../library/data/pdf_password_store.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/notebook_navigation.dart';
import '../../domain/page_model.dart';
import '../../rendering/page_cache_budget.dart';

/// Coordinates `pdfrx` [PdfDocument] lifecycle, embedded PDF outlines,
/// manual outline projection, and PDF page import for a notebook editor.
final class NotebookPdfCoordinator {
  final List<PdfDocument> _ownedPdfDocuments = <PdfDocument>[];
  final Map<PdfDocument, List<PdfOutlineEntry>> _pdfOutlines =
      <PdfDocument, List<PdfOutlineEntry>>{};
  List<PdfOutlineEntry> _testPdfOutline = const <PdfOutlineEntry>[];

  /// Manual outline headings defined by the user on individual pages, in
  /// current notebook page order.
  List<NotebookOutlineItem> buildManualOutlineItems(
    List<EditorPageSession> pages,
  ) => <NotebookOutlineItem>[
    for (var i = 0; i < pages.length; i++)
      if (pages[i].hasOutlineTitle || pages[i].isEffectiveConflictCopy)
        NotebookOutlineItem(
          title: pages[i].outlineTitle?.trim() ?? '',
          pageIndex: i,
          source: OutlineItemSource.manual,
          pageId: pages[i].id,
          isConflictCopy: pages[i].isEffectiveConflictCopy,
          conflictSourcePageIndex: pages[i].conflictSourcePageIndex,
        ),
  ];

  /// Embedded PDF Table of Contents entries resolved dynamically to current
  /// notebook page indices (survives page reordering and insertions).
  List<NotebookOutlineItem> buildPdfOutlineItems(
    List<EditorPageSession> pages,
  ) {
    final items = <NotebookOutlineItem>[];

    for (final entry in _pdfOutlines.entries) {
      final doc = entry.key;
      final nodes = entry.value;
      if (nodes.isEmpty) continue;
      final pdfPageToIndex = <int, int>{};
      for (var i = 0; i < pages.length; i++) {
        final pg = pages[i];
        if (pg.pdfDocument == doc && pg.pdfPageNumber != null) {
          pdfPageToIndex.putIfAbsent(pg.pdfPageNumber!, () => i);
        }
      }
      for (final node in nodes) {
        final nbIdx = pdfPageToIndex[node.pdfPageNumber];
        if (nbIdx != null) {
          items.add(
            NotebookOutlineItem(
              title: node.title,
              pageIndex: nbIdx,
              depth: node.depth,
              source: OutlineItemSource.pdf,
              pageId: pages[nbIdx].id,
            ),
          );
        }
      }
    }

    if (_testPdfOutline.isNotEmpty) {
      for (final node in _testPdfOutline) {
        var nbIdx = pages.indexWhere(
          (pg) => pg.pdfPageNumber == node.pdfPageNumber,
        );
        if (nbIdx == -1 &&
            node.pdfPageNumber >= 1 &&
            node.pdfPageNumber <= pages.length) {
          nbIdx = node.pdfPageNumber - 1;
        }
        if (nbIdx >= 0 && nbIdx < pages.length) {
          items.add(
            NotebookOutlineItem(
              title: node.title,
              pageIndex: nbIdx,
              depth: node.depth,
              source: OutlineItemSource.pdf,
              pageId: pages[nbIdx].id,
            ),
          );
        }
      }
    }

    return items;
  }

  void setPdfOutlineEntriesForTesting(List<PdfOutlineEntry> entries) {
    _testPdfOutline = List<PdfOutlineEntry>.unmodifiable(entries);
  }

  Future<void> loadOutlineForDocument(
    PdfDocument pdfDoc, {
    required bool Function() isDisposed,
    required VoidCallback onOutlineLoaded,
  }) async {
    try {
      final nodes = await pdfDoc.loadOutline();
      if (isDisposed()) return;
      final flattened = PdfOutlineEntry.flattenNodes(nodes);
      _pdfOutlines[pdfDoc] = flattened;
      if (flattened.isNotEmpty) {
        onOutlineLoaded();
      }
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'NotebookPdfCoordinator.loadOutlineForDocument',
      );
    }
  }

  Future<void> _disposePdfSafely(PdfDocument pdfDoc) async {
    try {
      await pdfDoc.dispose();
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'NotebookPdfCoordinator._disposePdfSafely',
      );
    }
  }

  /// Opens a persisted notebook's `source.pdf` if present on disk, tracks
  /// ownership for disposal, and kicks off background outline loading.
  Future<PdfDocument?> openSourcePdfIfExists({
    required LibraryRepository repository,
    required String sourcePdfRelPath,
    required bool Function() isDisposed,
    required VoidCallback onOutlineLoaded,
    PdfPasswordStore? passwordStore,
    String? documentTitle,
  }) async {
    if (isDisposed()) return null;
    final pdfFile = await repository.storage.resolveFile(sourcePdfRelPath);
    if (isDisposed() || !await pdfFile.exists() || isDisposed()) return null;

    await pdfrxFlutterInitialize();
    if (isDisposed()) return null;
    final sourcePdfDoc = await PdfDocument.openFile(
      pdfFile.path,
      passwordProvider: passwordStore?.createPasswordProvider(
        filePath: pdfFile.path,
        documentTitle: documentTitle,
      ),
    );
    if (isDisposed()) {
      await _disposePdfSafely(sourcePdfDoc);
      return null;
    }
    _ownedPdfDocuments.add(sourcePdfDoc);
    unawaited(
      loadOutlineForDocument(
        sourcePdfDoc,
        isDisposed: isDisposed,
        onOutlineLoaded: onOutlineLoaded,
      ),
    );
    return sourcePdfDoc;
  }

  /// Copies (when persistent) and opens [filePath] via `pdfrx`, returning one
  /// [EditorPageSession] per PDF page (or an empty list if the PDF has 0 pages).
  Future<List<EditorPageSession>> importPdfAsSessions({
    required String filePath,
    required String? notebookId,
    required LibraryRepository? repository,
    required PageCacheBudget cacheBudget,
    required Uuid uuid,
    required bool Function() isDisposed,
    required VoidCallback onOutlineLoaded,
    PdfPasswordStore? passwordStore,
  }) async {
    if (isDisposed()) return const <EditorPageSession>[];
    await pdfrxFlutterInitialize();
    if (isDisposed()) return const <EditorPageSession>[];

    var effectivePdfPath = filePath;
    if (notebookId != null && repository != null) {
      final relPath = await repository.copyPdfForNotebook(
        notebookId: notebookId,
        sourcePdfPath: filePath,
      );
      if (isDisposed()) return const <EditorPageSession>[];
      effectivePdfPath = (await repository.storage.resolveFile(relPath)).path;
      if (isDisposed()) return const <EditorPageSession>[];
    }

    final pdfDoc = await PdfDocument.openFile(
      effectivePdfPath,
      passwordProvider: passwordStore?.createPasswordProvider(
        filePath: effectivePdfPath,
        aliasPath: filePath,
        documentTitle: p.basenameWithoutExtension(filePath),
      ),
    );
    if (isDisposed() || pdfDoc.pages.isEmpty) {
      await _disposePdfSafely(pdfDoc);
      return const <EditorPageSession>[];
    }

    _ownedPdfDocuments.add(pdfDoc);
    unawaited(
      loadOutlineForDocument(
        pdfDoc,
        isDisposed: isDisposed,
        onOutlineLoaded: onOutlineLoaded,
      ),
    );

    return <EditorPageSession>[
      for (var i = 0; i < pdfDoc.pages.length; i++)
        () {
          final pageId = uuid.v4();
          return EditorPageSession(
            id: pageId,
            width: pdfDoc.pages[i].width,
            height: pdfDoc.pages[i].height,
            style: const PageStyle(
              template: PaperTemplate.blank,
              background: PageBackground.white,
            ),
            pdfDocument: pdfDoc,
            pdfPageNumber: i + 1,
            inkFileRelPath: notebookId != null
                ? PageStorageService.relativeInkPath(notebookId, pageId)
                : null,
            cacheBudget: cacheBudget,
          );
        }(),
    ];
  }

  /// Persists newly imported PDF page sessions into Drift starting at
  /// [firstImportedIndex].
  Future<void> persistImportedSessions({
    required LibraryRepository repository,
    required String notebookId,
    required List<EditorPageSession> sessions,
    required int firstImportedIndex,
  }) async {
    for (var i = 0; i < sessions.length; i++) {
      final session = sessions[i];
      await repository.insertPage(
        notebookId: notebookId,
        pageId: session.id,
        pageIndex: firstImportedIndex + i,
        widthPt: session.width,
        heightPt: session.height,
        style: session.style,
        pdfPageNumber: session.pdfPageNumber,
      );
    }
  }

  @visibleForTesting
  void attachOwnedPdfDocumentForTest(PdfDocument doc) {
    _ownedPdfDocuments.add(doc);
  }

  void dispose() {
    for (final pdfDoc in _ownedPdfDocuments) {
      try {
        unawaited(
          pdfDoc.dispose().catchError((Object e, StackTrace st) {
            LocalLogService.instance.recordError(
              e,
              st,
              context: 'NotebookPdfCoordinator.dispose',
            );
          }),
        );
      } catch (e, st) {
        LocalLogService.instance.recordError(
          e,
          st,
          context: 'NotebookPdfCoordinator.dispose',
        );
      }
    }
    _ownedPdfDocuments.clear();
    _pdfOutlines.clear();
    _testPdfOutline = const <PdfOutlineEntry>[];
  }
}
