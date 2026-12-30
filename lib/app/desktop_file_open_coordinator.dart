// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfPasswordException;

import '../core/logging/local_log_service.dart';
import '../core/platform/incoming_file_path_parser.dart';
import '../features/editor/presentation/editor_screen.dart';
import '../features/library/domain/notebook.dart';
import '../features/library/state/library_providers.dart';
import '../features/sync/domain/inkpack_import_models.dart';
import '../features/sync/presentation/widgets/inkpack_collision_dialog.dart';
import '../features/sync/presentation/widgets/sync_report_message_formatter.dart';
import '../features/sync/state/sync_providers.dart';
import '../l10n/app_localizations.dart';

/// Optional callback invoked after a `.pdf` handoff creates a new notebook.
typedef DesktopOpenNotebookCallback = Future<void> Function(
  BuildContext navContext,
  Notebook notebook,
);

/// Optional callback overriding `.pdf` ingestion into a [Notebook] (defaults to
/// [LibraryRepository.importPdfAsNotebook]; overridable for headless tests).
typedef DesktopImportPdfCallback = Future<Notebook> Function({
  required String sourcePdfPath,
  String? folderId,
});

/// Routes validated desktop file-open requests (`.pdf` and `.inkpack`) to
/// InkNotes' existing import flows without duplicating persistence logic.
///
/// - `.pdf` files reuse [LibraryRepository.importPdfAsNotebook] and open the
///   newly created notebook in [EditorScreen].
/// - `.inkpack` files inspect the archive read-only first, always present a
///   user confirmation or collision-resolution dialog (never overwriting data
///   silently), and only then invoke [InkpackService.importInkpack].
final class DesktopFileOpenCoordinator {
  DesktopFileOpenCoordinator({
    required this._ref,
    required this._navigatorKey,
    this._onImportPdf,
    this._onOpenNotebook,
    LocalLogService? logger,
  }) : _logger = logger ?? LocalLogService.instance;

  final WidgetRef _ref;
  final GlobalKey<NavigatorState> _navigatorKey;
  final DesktopImportPdfCallback? _onImportPdf;
  final DesktopOpenNotebookCallback? _onOpenNotebook;
  final LocalLogService _logger;

  /// Processes a single validated [IncomingDesktopFile].
  Future<void> handleFile(IncomingDesktopFile file) async {
    switch (file.kind) {
      case IncomingDesktopFileKind.pdf:
        await _handlePdfFile(file);
      case IncomingDesktopFileKind.inkpack:
        await _handleInkpackFile(file);
    }
  }

  Future<void> _handlePdfFile(IncomingDesktopFile file) async {
    final navContext = _navigatorKey.currentContext;
    if (navContext == null || !navContext.mounted) return;
    final l10n = AppLocalizations.of(navContext);
    if (l10n == null) return;

    try {
      final folderId = _ref.read(currentFolderIdProvider);
      final notebook = _onImportPdf != null
          ? await _onImportPdf(sourcePdfPath: file.path, folderId: folderId)
          : await _ref
                .read(libraryRepositoryProvider)
                .importPdfAsNotebook(
                  sourcePdfPath: file.path,
                  folderId: folderId,
                );

      final postContext = _navigatorKey.currentContext;
      if (postContext == null || !postContext.mounted) return;
      final postL10n = AppLocalizations.of(postContext) ?? l10n;
      _showMessage(
        postContext,
        postL10n.libraryPdfImportedMessage(notebook.title),
      );
      await _openNotebook(postContext, notebook);
    } on PdfPasswordException {
      final errContext = _navigatorKey.currentContext;
      if (errContext == null || !errContext.mounted) return;
      final errL10n = AppLocalizations.of(errContext) ?? l10n;
      _showMessage(errContext, errL10n.pdfPasswordCancelledMessage);
    } catch (e, st) {
      _logger.recordError(
        LocalLogService.redactSensitivePaths(e.toString()),
        st,
        context: 'DesktopFileOpenCoordinator._handlePdfFile',
      );
      final errContext = _navigatorKey.currentContext;
      if (errContext == null || !errContext.mounted) return;
      final errL10n = AppLocalizations.of(errContext) ?? l10n;
      _showMessage(errContext, errL10n.libraryPdfImportError('$e'));
    }
  }

  Future<void> _handleInkpackFile(IncomingDesktopFile file) async {
    final navContext = _navigatorKey.currentContext;
    if (navContext == null || !navContext.mounted) return;
    final l10n = AppLocalizations.of(navContext);
    if (l10n == null) return;

    try {
      final inkpackService = _ref.read(inkpackServiceProvider);
      final inspection = await inkpackService.inspectInkpack(
        archiveFilePath: file.path,
      );

      final dialogContext = _navigatorKey.currentContext;
      if (dialogContext == null || !dialogContext.mounted) return;

      Map<String, InkpackCollisionPolicy>? policies;
      if (inspection.hasCollisions) {
        policies = await showInkpackCollisionDialog(
          dialogContext,
          collisions: inspection.collisions,
        );
        if (policies == null) return;
      } else {
        final confirmed = await _showInkpackConfirmDialog(
          dialogContext,
          fileName: file.displayName,
          inspection: inspection,
        );
        if (confirmed != true) return;
      }

      final result = await inkpackService.importInkpack(
        archiveFilePath: file.path,
        collisionPoliciesByNotebookId: policies,
      );

      final postContext = _navigatorKey.currentContext;
      if (postContext == null || !postContext.mounted) return;
      final postL10n = AppLocalizations.of(postContext) ?? l10n;
      _showMessage(postContext, formatInkpackImportFeedback(postL10n, result));
    } catch (e, st) {
      _logger.recordError(
        LocalLogService.redactSensitivePaths(e.toString()),
        st,
        context: 'DesktopFileOpenCoordinator._handleInkpackFile',
      );
      final errContext = _navigatorKey.currentContext;
      if (errContext == null || !errContext.mounted) return;
      final errL10n = AppLocalizations.of(errContext) ?? l10n;
      _showMessage(errContext, formatInkpackErrorFeedback(errL10n, e));
    }
  }

  Future<bool?> _showInkpackConfirmDialog(
    BuildContext context, {
    required String fileName,
    required InkpackInspectionResult inspection,
  }) {
    final l10n = AppLocalizations.of(context)!;
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('desktop_inkpack_confirm_dialog'),
        title: Text(l10n.desktopOpenInkpackConfirmTitle),
        content: Text(
          l10n.desktopOpenInkpackConfirmBody(
            fileName,
            inspection.notebookCount,
            inspection.totalPagesCount,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('desktop_inkpack_cancel_button'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            key: const Key('desktop_inkpack_confirm_button'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.desktopOpenInkpackConfirmButton),
          ),
        ],
      ),
    );
  }

  static void _showMessage(BuildContext context, String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _openNotebook(BuildContext navContext, Notebook notebook) async {
    final override = _onOpenNotebook;
    if (override != null) {
      await override(navContext, notebook);
      return;
    }
    final navigator =
        _navigatorKey.currentState ?? Navigator.maybeOf(navContext);
    if (navigator == null) return;
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => EditorScreen(notebookId: notebook.id),
        ),
      ),
    );
  }
}
