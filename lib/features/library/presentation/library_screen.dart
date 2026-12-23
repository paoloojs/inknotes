// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfPasswordException;

import '../../../core/document_model/document_model.dart';
import '../../../core/platform/android_intent_service.dart';
import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_helpers.dart';
import '../../editor/presentation/editor_screen.dart';
import '../../sync/domain/inkpack_import_models.dart';
import '../../sync/presentation/widgets/inkpack_collision_dialog.dart';
import '../../sync/presentation/widgets/sync_report_message_formatter.dart';
import '../../sync/presentation/widgets/sync_settings_dialog.dart';
import '../../sync/state/sync_providers.dart';
import '../data/notebook_export_helper.dart';
import '../data/pdf_export_service.dart';
import '../domain/folder.dart';
import '../domain/notebook.dart';
import '../state/library_providers.dart';
import 'widgets/backup_history_dialog.dart';
import 'widgets/create_notebook_dialog.dart';
import 'widgets/create_speed_dial_fab.dart';
import 'widgets/export_pdf_dialog.dart';
import 'widgets/library_app_bar.dart';
import 'widgets/library_grid_view.dart';
import 'widgets/library_list_view.dart';
import 'widgets/move_notebook_dialog.dart';
import 'widgets/settings_dialog.dart';
import 'widgets/text_prompt_dialog.dart';
import 'widgets/trash_view.dart';

/// Home / Library screen displaying nested folders, notebooks, PDF import,
/// vector PDF export, local SQLite backup status, and a recoverable Trash view.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({
    super.key,
    this.bulkExportDirectoryPicker,
    this.importInkpackFilePicker,
  });

  /// Optional destination-folder picker override for bulk PDF export
  /// (primarily used for deterministic widget tests).
  final Future<String?> Function()? bulkExportDirectoryPicker;

  /// Optional `.inkpack` archive file picker override (primarily used for
  /// deterministic widget tests).
  final Future<String?> Function()? importInkpackFilePicker;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final TextEditingController _searchController = TextEditingController();
  StreamSubscription<IncomingIntentPayload>? _intentSub;
  bool _showingTrash = false;
  bool _isBusy = false;
  bool _selectionMode = false;
  final Set<String> _selectedNotebookIds = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(autoBackupTriggerProvider);
      final intentService = ref.read(androidIntentServiceProvider);
      intentService.startListening();
      _intentSub = intentService.incomingIntents.listen(_handleIncomingIntent);
      unawaited(_checkInitialIntent(intentService));
    });
  }

  @override
  void dispose() {
    unawaited(_intentSub?.cancel());
    _intentSub = null;
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _checkInitialIntent(AndroidIntentService intentService) async {
    final payload = await intentService.getInitialIntent();
    if (!mounted || payload == null || !payload.hasActionableContent) return;
    await _handleIncomingIntent(payload);
  }

  Future<void> _handleIncomingIntent(IncomingIntentPayload payload) async {
    if (!mounted || _isBusy || !payload.hasActionableContent) return;
    final l10n = AppLocalizations.of(context);
    if (l10n == null) return;

    if (payload.hasOversizedFiles && payload.isEmpty) {
      _showMessage(
        l10n.intentFileTooLargeMessage(
          payload.maxSizeMb ?? kAndroidIntentMaxFileSizeMb,
        ),
      );
      return;
    }

    setState(() => _isBusy = true);
    try {
      final intentService = ref.read(androidIntentServiceProvider);
      final result = await intentService.importPayload(
        payload: payload,
        repository: ref.read(libraryRepositoryProvider),
        folderId: ref.read(currentFolderIdProvider),
        defaultImagesNotebookTitle: l10n.intentImportedImagesDefaultTitle,
      );
      if (!mounted || result == null) return;

      final primaryNotebook = result.primaryNotebook;
      if (payload.hasOversizedFiles) {
        _showMessage(
          l10n.intentFileTooLargeMessage(
            payload.maxSizeMb ?? kAndroidIntentMaxFileSizeMb,
          ),
        );
      } else if (result.kind == IncomingIntentKind.pdf &&
          primaryNotebook != null) {
        _showMessage(l10n.intentImportedPdfMessage(primaryNotebook.title));
      } else if (result.kind == IncomingIntentKind.images &&
          result.importedCount > 0) {
        _showMessage(l10n.intentImportedImagesMessage(result.importedCount));
      }

      if (primaryNotebook != null) {
        await _openNotebook(primaryNotebook);
      }
    } on PdfPasswordException {
      if (!mounted) return;
      _showMessage(l10n.pdfPasswordCancelledMessage);
    } catch (e) {
      if (!mounted) return;
      _showMessage(l10n.intentImportErrorMessage('$e'));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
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

  Future<void> _openNotebook(Notebook notebook) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EditorScreen(notebookId: notebook.id),
      ),
    );
  }

  Future<void> _handleCreateFolder() async {
    final l10n = AppLocalizations.of(context)!;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => TextPromptDialog(
        title: l10n.libraryNewFolderTitle,
        labelText: l10n.libraryNewFolderLabel,
        hintText: l10n.libraryNewFolderHint,
        confirmLabel: l10n.commonCreate,
      ),
    );
    if (!mounted || name == null || name.trim().isEmpty) return;

    final parentId = ref.read(currentFolderIdProvider);
    await ref
        .read(libraryRepositoryProvider)
        .createFolder(name: name.trim(), parentId: parentId);
  }

  Future<void> _handleCreateNotebook({
    NotebookType initialType = NotebookType.notebook,
    bool lockType = false,
  }) async {
    final result = await showDialog<CreateNotebookResult>(
      context: context,
      builder: (_) =>
          CreateNotebookDialog(initialType: initialType, lockType: lockType),
    );
    if (!mounted || result == null) return;

    final folderId = ref.read(currentFolderIdProvider);
    final notebook = await ref
        .read(libraryRepositoryProvider)
        .createNotebook(
          title: result.title,
          folderId: folderId,
          notebookType: result.notebookType,
          coverColorArgb: result.coverColorArgb,
          defaultTemplate: result.template,
          defaultBackground: result.background,
          widthPt: result.widthPt,
          heightPt: result.heightPt,
        );
    if (!mounted) return;
    await _openNotebook(notebook);
  }

  Future<void> _handleImportPdfNotebook() async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: l10n.libraryImportPdfDialogTitle,
        type: FileType.custom,
        allowedExtensions: const <String>['pdf'],
      );
      if (!mounted || picked == null) return;
      final path = picked.path;
      if (path == null || path.isEmpty) {
        _showMessage(l10n.libraryPdfPathReadError);
        return;
      }

      setState(() => _isBusy = true);
      final folderId = ref.read(currentFolderIdProvider);
      final notebook = await ref
          .read(libraryRepositoryProvider)
          .importPdfAsNotebook(sourcePdfPath: path, folderId: folderId);
      if (!mounted) return;
      _showMessage(l10n.libraryPdfImportedMessage(notebook.title));
      await _openNotebook(notebook);
    } on PdfPasswordException {
      if (!mounted) return;
      _showMessage(l10n.pdfPasswordCancelledMessage);
    } catch (e) {
      if (!mounted) return;
      _showMessage(l10n.libraryPdfImportError('$e'));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleImportInkpack() async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    try {
      String? archivePath;
      if (widget.importInkpackFilePicker != null) {
        archivePath = await widget.importInkpackFilePicker!();
      } else {
        PlatformFile? picked;
        try {
          picked = await FilePicker.pickFile(
            dialogTitle: l10n.speedDialImportInkpack,
            type: FileType.custom,
            allowedExtensions: const <String>['inkpack'],
          );
        } catch (_) {
          // Some mobile file pickers reject custom unregistered extensions;
          // fall back seamlessly to FileType.any.
          picked = await FilePicker.pickFile(
            dialogTitle: l10n.speedDialImportInkpack,
            type: FileType.any,
          );
        }
        archivePath = picked?.path;
      }
      if (!mounted || archivePath == null || archivePath.trim().isEmpty) {
        return;
      }

      setState(() => _isBusy = true);
      final inkpackService = ref.read(inkpackServiceProvider);
      final inspection = await inkpackService.inspectInkpack(
        archiveFilePath: archivePath,
      );
      if (!mounted) return;

      Map<String, InkpackCollisionPolicy>? policies;
      if (inspection.hasCollisions) {
        setState(() => _isBusy = false);
        policies = await showInkpackCollisionDialog(
          context,
          collisions: inspection.collisions,
        );
        if (!mounted || policies == null) return;
        setState(() => _isBusy = true);
      }

      final result = await inkpackService.importInkpack(
        archiveFilePath: archivePath,
        collisionPoliciesByNotebookId: policies,
      );
      if (!mounted) return;
      _showMessage(formatInkpackImportFeedback(l10n, result));
    } catch (e) {
      if (!mounted) return;
      _showMessage(formatInkpackErrorFeedback(l10n, e));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleMoveNotebook(Notebook notebook) async {
    final l10n = AppLocalizations.of(context)!;
    final repo = ref.read(libraryRepositoryProvider);
    final activeFolders = await repo.getAllActiveFolders();
    if (!mounted) return;

    final destination = await showDialog<MoveNotebookDestination>(
      context: context,
      builder: (_) => MoveNotebookDialog(
        notebookTitle: notebook.title,
        currentFolderId: notebook.folderId,
        activeFolders: activeFolders,
      ),
    );
    if (!mounted || destination == null) return;
    if (destination.folderId == notebook.folderId) return;

    await repo.moveNotebookToFolder(notebook.id, destination.folderId);
    if (!mounted) return;
    _showMessage(
      l10n.libraryNotebookMovedMessage(notebook.title, destination.label),
    );
  }

  Future<void> _handleRenameNotebook(Notebook notebook) async {
    final l10n = AppLocalizations.of(context)!;
    final nextTitle = await showDialog<String>(
      context: context,
      builder: (_) => TextPromptDialog(
        title: l10n.libraryRenameNotebookTitle,
        labelText: l10n.libraryRenameNotebookLabel,
        confirmLabel: l10n.commonSave,
        initialValue: notebook.title,
      ),
    );
    if (!mounted || nextTitle == null || nextTitle.trim().isEmpty) return;

    await ref
        .read(libraryRepositoryProvider)
        .renameNotebook(notebook.id, nextTitle.trim());
  }

  Future<void> _handleRenameFolder(Folder folder) async {
    final l10n = AppLocalizations.of(context)!;
    final nextName = await showDialog<String>(
      context: context,
      builder: (_) => TextPromptDialog(
        title: l10n.libraryRenameFolderTitle,
        labelText: l10n.libraryRenameFolderLabel,
        confirmLabel: l10n.commonSave,
        initialValue: folder.name,
      ),
    );
    if (!mounted || nextName == null || nextName.trim().isEmpty) return;

    await ref
        .read(libraryRepositoryProvider)
        .renameFolder(folder.id, nextName.trim());
  }

  Future<void> _handleDeleteFolder(Folder folder) async {
    final l10n = AppLocalizations.of(context)!;
    await ref.read(libraryRepositoryProvider).softDeleteFolder(folder.id);
    _showMessage(l10n.libraryFolderTrashedMessage(folder.name));
  }

  Future<void> _handleMoveNotebookToTrash(Notebook notebook) async {
    final l10n = AppLocalizations.of(context)!;
    await ref.read(libraryRepositoryProvider).softDeleteNotebook(notebook.id);
    _showMessage(l10n.libraryNotebookTrashedMessage(notebook.title));
  }

  Future<void> _handleTogglePinnedNotebook(Notebook notebook) async {
    await ref.read(libraryRepositoryProvider).toggleNotebookPinned(notebook.id);
  }

  void _toggleSelectionMode() {
    setState(() {
      _selectionMode = !_selectionMode;
      if (!_selectionMode) {
        _selectedNotebookIds.clear();
      }
    });
  }

  void _exitSelectionMode() {
    if (!_selectionMode && _selectedNotebookIds.isEmpty) return;
    setState(() {
      _selectionMode = false;
      _selectedNotebookIds.clear();
    });
  }

  void _enterSelectionModeWith(Notebook notebook) {
    setState(() {
      _selectionMode = true;
      _selectedNotebookIds.add(notebook.id);
    });
  }

  void _toggleNotebookSelection(Notebook notebook) {
    setState(() {
      if (!_selectedNotebookIds.remove(notebook.id)) {
        _selectedNotebookIds.add(notebook.id);
      }
    });
  }

  void _toggleSelectAllVisible(List<Notebook> visibleNotebooks) {
    if (visibleNotebooks.isEmpty) return;
    final allSelected = visibleNotebooks.every(
      (n) => _selectedNotebookIds.contains(n.id),
    );
    setState(() {
      if (allSelected) {
        _selectedNotebookIds.clear();
      } else {
        _selectedNotebookIds
          ..clear()
          ..addAll(visibleNotebooks.map((n) => n.id));
      }
    });
  }

  Future<void> _handleBulkExportPdf() async {
    if (_selectedNotebookIds.isEmpty || _isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    final repo = ref.read(libraryRepositoryProvider);
    final visibleNotebooks =
        ref.read(currentNotebooksProvider).asData?.value ?? const <Notebook>[];
    final visibleById = <String, Notebook>{
      for (final nb in visibleNotebooks) nb.id: nb,
    };

    final selected = <Notebook>[];
    for (final id in _selectedNotebookIds) {
      final fromVisible = visibleById[id];
      if (fromVisible != null) {
        selected.add(fromVisible);
      } else {
        final loaded = await repo.getNotebook(id);
        if (loaded != null) {
          selected.add(loaded);
        }
      }
    }
    if (!mounted || selected.isEmpty) return;

    final options = await showDialog<PdfExportOptions>(
      context: context,
      builder: (_) => ExportPdfDialog(
        notebookTitle: selected.first.title,
        pageCount: selected.length,
        isWhiteboard: selected.any((n) => n.isWhiteboard),
        isBulkExport: true,
        bulkNotebookCount: selected.length,
      ),
    );
    if (!mounted || options == null) return;

    String? destinationDir;
    if (widget.bulkExportDirectoryPicker != null) {
      destinationDir = await widget.bulkExportDirectoryPicker!();
    } else {
      final pickedUri = await FilePicker.pickDirectory(
        dialogTitle: l10n.libraryBulkExportPickFolder,
      );
      if (pickedUri != null) {
        destinationDir = pickedUri.isScheme('file')
            ? pickedUri.toFilePath()
            : pickedUri.toString();
      }
    }
    if (!mounted || destinationDir == null || destinationDir.trim().isEmpty) {
      return;
    }

    final progressNotifier = ValueNotifier<BulkPdfExportProgress>(
      BulkPdfExportProgress(
        completedCount: 0,
        totalCount: selected.length,
        currentNotebookTitle: selected.first.title,
      ),
    );
    setState(() => _isBusy = true);

    var dialogOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => PopScope(
          canPop: false,
          child: ValueListenableBuilder<BulkPdfExportProgress>(
            valueListenable: progressNotifier,
            builder: (ctx, progress, _) {
              final dialogL10n = AppLocalizations.of(ctx)!;
              return AlertDialog(
                title: Text(dialogL10n.libraryBulkExportProgressTitle),
                content: SizedBox(
                  width: 360,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LinearProgressIndicator(value: progress.fraction),
                      const SizedBox(height: 12),
                      Text(
                        dialogL10n.libraryBulkExportProgressDetail(
                          progress.completedCount,
                          progress.totalCount,
                          progress.currentNotebookTitle,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ).whenComplete(() => dialogOpen = false),
    );

    try {
      final result = await NotebookExportHelper.exportNotebooksToDirectory(
        notebooks: selected,
        destinationDirPath: destinationDir,
        repository: repo,
        exportService: ref.read(pdfExportServiceProvider),
        options: options,
        onProgress: (progress) {
          progressNotifier.value = progress;
        },
      );
      if (mounted && dialogOpen) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (!mounted) return;
      setState(() {
        _selectionMode = false;
        _selectedNotebookIds.clear();
      });
      if (result.failureCount == 0) {
        _showMessage(
          l10n.libraryBulkExportDoneMessage(
            result.successCount,
            destinationDir,
          ),
        );
      } else {
        _showMessage(
          l10n.libraryBulkExportPartialMessage(
            result.successCount,
            result.failureCount,
          ),
        );
      }
    } catch (e) {
      if (mounted && dialogOpen) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (!mounted) return;
      _showMessage(l10n.libraryPdfExportError('$e'));
    } finally {
      progressNotifier.dispose();
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleExportNotebookPdf(Notebook notebook) async {
    final l10n = AppLocalizations.of(context)!;
    final repo = ref.read(libraryRepositoryProvider);
    final pages = await repo.getActivePages(notebook.id);
    if (!mounted) return;
    if (pages.isEmpty) {
      _showMessage(l10n.libraryNoPagesToExport);
      return;
    }

    final bookmarkedIndices = <int>{};
    var hasStudyTape = false;
    for (var i = 0; i < pages.length; i++) {
      final sidecar = await repo.loadPageSidecar(
        notebookId: pages[i].notebookId,
        pageId: pages[i].id,
      );
      if (sidecar.isBookmarked) {
        bookmarkedIndices.add(i);
      }
      if (!hasStudyTape && sidecar.objects.any((o) => o is TapePageObject)) {
        hasStudyTape = true;
      }
    }
    if (!mounted) return;

    final options = await showDialog<PdfExportOptions>(
      context: context,
      builder: (_) => ExportPdfDialog(
        notebookTitle: notebook.title,
        pageCount: pages.length,
        bookmarkedPageIndices: bookmarkedIndices,
        isWhiteboard: notebook.isWhiteboard,
        hasStudyTape: hasStudyTape,
      ),
    );
    if (!mounted || options == null) return;

    setState(() => _isBusy = true);
    try {
      final pdfBytes =
          await NotebookExportHelper.buildPersistedNotebookPdfBytes(
            notebook: notebook,
            pages: pages,
            repository: repo,
            exportService: ref.read(pdfExportServiceProvider),
            options: options,
            applyPageRangeFilter: true,
          );

      final savedUri = await FilePicker.saveFile(
        dialogTitle: l10n.libraryExportPdfDialogTitle,
        fileName: NotebookExportHelper.safePdfFileName(notebook.title),
        bytes: pdfBytes,
        mimeType: 'application/pdf',
      );
      if (!mounted || savedUri == null) return;
      final displayPath = savedUri.isScheme('file')
          ? savedUri.toFilePath()
          : savedUri.toString();
      _showMessage(l10n.libraryPdfExportedMessage(displayPath));
    } catch (e) {
      if (!mounted) return;
      _showMessage(l10n.libraryPdfExportError('$e'));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleShowSettingsDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => SettingsDialog(
        onOpenBackups: _handleShowBackupDialog,
        onOpenSync: _handleShowSyncDialog,
      ),
    );
  }

  Future<void> _handleShowSyncDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => const SyncSettingsDialog(),
    );
  }

  Future<void> _handleShowBackupDialog() async {
    final l10n = AppLocalizations.of(context)!;
    final backupService = ref.read(databaseBackupServiceProvider);
    final backups = await backupService.listValidBackups();
    if (!mounted) return;

    final created = await showDialog<bool>(
      context: context,
      builder: (_) => BackupHistoryDialog(
        backupService: backupService,
        initialBackups: backups,
        formatDateTime: _formatDateTime,
      ),
    );
    if (created == true && mounted) {
      _showMessage(l10n.libraryBackupCreatedMessage);
    }
  }

  static String _formatDateTime(DateTime dt) {
    final d = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  Widget _buildSelectionActionBar(
    BuildContext context,
    AppLocalizations l10n,
    bool isDark,
    List<Notebook> visibleNotebooks,
  ) {
    final surfaceBg = isDark ? const Color(0xFF181F2B) : Colors.white;
    final dividerColor = isDark
        ? const Color(0xFF263042)
        : const Color(0xFFE2E8F0);
    final primaryText = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);
    final allVisibleSelected =
        visibleNotebooks.isNotEmpty &&
        visibleNotebooks.every((n) => _selectedNotebookIds.contains(n.id));

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: BoxDecoration(
        color: surfaceBg,
        border: Border(bottom: BorderSide(color: dividerColor)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.checklist_rounded,
                size: 18,
                color: Color(0xFF2563EB),
              ),
              const SizedBox(width: 8),
              Text(
                l10n.librarySelectedCount(_selectedNotebookIds.length),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: primaryText,
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(
                key: const Key('library_select_all_button'),
                onPressed: visibleNotebooks.isEmpty
                    ? null
                    : () => _toggleSelectAllVisible(visibleNotebooks),
                child: Text(
                  allVisibleSelected
                      ? l10n.libraryClearSelection
                      : l10n.librarySelectAll,
                ),
              ),
              FilledButton.icon(
                key: const Key('library_bulk_export_button'),
                onPressed: _selectedNotebookIds.isEmpty || _isBusy
                    ? null
                    : _handleBulkExportPdf,
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                label: Text(l10n.libraryBulkExportPdf),
              ),
              TextButton(
                key: const Key('library_exit_select_mode_button'),
                onPressed: _exitSelectionMode,
                child: Text(l10n.commonCancel),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final trashAsync = ref.watch(trashItemsProvider);
    final trashCount = trashAsync.asData?.value.length ?? 0;
    final visibleNotebooks =
        ref.watch(currentNotebooksProvider).asData?.value ?? const <Notebook>[];
    final viewMode = ref.watch(libraryViewModeProvider);
    final keepFoldersOnTop = ref.watch(keepFoldersOnTopProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scaffoldBg = isDark
        ? const Color(0xFF0F131A)
        : const Color(0xFFF1F5F9);

    return Scaffold(
      backgroundColor: scaffoldBg,
      appBar: LibraryAppBar(
        searchController: _searchController,
        showingTrash: _showingTrash,
        isBusy: _isBusy,
        trashCount: trashCount,
        viewMode: viewMode,
        keepFoldersOnTop: keepFoldersOnTop,
        selectionMode: _selectionMode,
        onToggleSelectionMode: _toggleSelectionMode,
        onToggleViewMode: () =>
            ref.read(libraryPreferencesProvider.notifier).toggleViewMode(),
        onToggleKeepFoldersOnTop: () => ref
            .read(libraryPreferencesProvider.notifier)
            .toggleKeepFoldersOnTop(),
        onSearchChanged: (value) {
          setState(() {});
          ref.read(librarySearchQueryProvider.notifier).setQuery(value);
        },
        onClearSearch: () {
          _searchController.clear();
          setState(() {});
          ref.read(librarySearchQueryProvider.notifier).clear();
        },
        onShowSettings: _handleShowSettingsDialog,
        onShowBackups: _handleShowBackupDialog,
        onToggleTrash: () => setState(() {
          _showingTrash = !_showingTrash;
          if (_showingTrash) {
            _selectionMode = false;
            _selectedNotebookIds.clear();
          }
        }),
      ),
      body: Stack(
        children: [
          SafeArea(
            top: false,
            bottom: false,
            child: _showingTrash
                ? TrashView(
                    trashAsync: trashAsync,
                    formatDateTime: _formatDateTime,
                    onShowMessage: _showMessage,
                  )
                : Column(
                    children: [
                      if (_selectionMode)
                        _buildSelectionActionBar(
                          context,
                          l10n,
                          isDark,
                          visibleNotebooks,
                        ),
                      Expanded(
                        child: viewMode == LibraryViewMode.list
                            ? LibraryListView(
                                isBusy: _isBusy,
                                formatDateTime: _formatDateTime,
                                templateLabel: (t) =>
                                    localizedPaperTemplateLabel(l10n, t),
                                onCreateFolder: _handleCreateFolder,
                                onCreateNotebook: _handleCreateNotebook,
                                onImportPdf: _handleImportPdfNotebook,
                                onOpenNotebook: _openNotebook,
                                onRenameFolder: _handleRenameFolder,
                                onDeleteFolder: _handleDeleteFolder,
                                onMoveNotebook: _handleMoveNotebook,
                                onRenameNotebook: _handleRenameNotebook,
                                onExportNotebookPdf: _handleExportNotebookPdf,
                                onMoveNotebookToTrash:
                                    _handleMoveNotebookToTrash,
                                onTogglePinned: _handleTogglePinnedNotebook,
                                selectionMode: _selectionMode,
                                selectedNotebookIds: _selectedNotebookIds,
                                onToggleSelectNotebook:
                                    _toggleNotebookSelection,
                                onLongPressNotebook: _enterSelectionModeWith,
                              )
                            : LibraryGridView(
                                isBusy: _isBusy,
                                formatDateTime: _formatDateTime,
                                templateLabel: (t) =>
                                    localizedPaperTemplateLabel(l10n, t),
                                onCreateFolder: _handleCreateFolder,
                                onCreateNotebook: _handleCreateNotebook,
                                onImportPdf: _handleImportPdfNotebook,
                                onOpenNotebook: _openNotebook,
                                onRenameFolder: _handleRenameFolder,
                                onDeleteFolder: _handleDeleteFolder,
                                onMoveNotebook: _handleMoveNotebook,
                                onRenameNotebook: _handleRenameNotebook,
                                onExportNotebookPdf: _handleExportNotebookPdf,
                                onMoveNotebookToTrash:
                                    _handleMoveNotebookToTrash,
                                onTogglePinned: _handleTogglePinnedNotebook,
                                selectionMode: _selectionMode,
                                selectedNotebookIds: _selectedNotebookIds,
                                onToggleSelectNotebook:
                                    _toggleNotebookSelection,
                                onLongPressNotebook: _enterSelectionModeWith,
                              ),
                      ),
                    ],
                  ),
          ),
          if (!_showingTrash && !_selectionMode)
            Positioned.fill(
              child: CreateSpeedDialFab(
                isBusy: _isBusy,
                onCreateNotebook: () => _handleCreateNotebook(
                  initialType: NotebookType.notebook,
                  lockType: true,
                ),
                onCreateWhiteboard: () => _handleCreateNotebook(
                  initialType: NotebookType.whiteboard,
                  lockType: true,
                ),
                onImportPdf: _handleImportPdfNotebook,
                onImportInkpack: _handleImportInkpack,
              ),
            ),
        ],
      ),
      floatingActionButton: null,
    );
  }
}
