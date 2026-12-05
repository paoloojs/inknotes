import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_helpers.dart';
import '../../editor/presentation/editor_screen.dart';
import '../data/notebook_export_helper.dart';
import '../data/pdf_export_service.dart';
import '../domain/folder.dart';
import '../domain/notebook.dart';
import '../state/library_providers.dart';
import 'widgets/backup_history_dialog.dart';
import 'widgets/create_notebook_dialog.dart';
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
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _showingTrash = false;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(autoBackupTriggerProvider);
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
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
    await ref.read(libraryRepositoryProvider).createFolder(
          name: name.trim(),
          parentId: parentId,
        );
  }

  Future<void> _handleCreateNotebook() async {
    final result = await showDialog<CreateNotebookResult>(
      context: context,
      builder: (_) => const CreateNotebookDialog(),
    );
    if (!mounted || result == null) return;

    final folderId = ref.read(currentFolderIdProvider);
    final notebook = await ref.read(libraryRepositoryProvider).createNotebook(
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
      final notebook =
          await ref.read(libraryRepositoryProvider).importPdfAsNotebook(
                sourcePdfPath: path,
                folderId: folderId,
              );
      if (!mounted) return;
      _showMessage(l10n.libraryPdfImportedMessage(notebook.title));
      await _openNotebook(notebook);
    } catch (e) {
      if (!mounted) return;
      _showMessage(l10n.libraryPdfImportError('$e'));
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
    await ref
        .read(libraryRepositoryProvider)
        .toggleNotebookPinned(notebook.id);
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

    final options = await showDialog<PdfExportOptions>(
      context: context,
      builder: (_) => ExportPdfDialog(
        notebookTitle: notebook.title,
        pageCount: pages.length,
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
      );

      final savedUri = await FilePicker.saveFile(
        dialogTitle: l10n.libraryExportPdfDialogTitle,
        fileName: NotebookExportHelper.safePdfFileName(notebook.title),
        bytes: pdfBytes,
        mimeType: 'application/pdf',
      );
      if (!mounted || savedUri == null) return;
      final displayPath =
          savedUri.isScheme('file') ? savedUri.toFilePath() : savedUri.toString();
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
      ),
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final trashAsync = ref.watch(trashItemsProvider);
    final trashCount = trashAsync.asData?.value.length ?? 0;
    final viewMode = ref.watch(libraryViewModeProvider);
    final keepFoldersOnTop = ref.watch(keepFoldersOnTopProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scaffoldBg =
        isDark ? const Color(0xFF0F131A) : const Color(0xFFF1F5F9);

    return Scaffold(
      backgroundColor: scaffoldBg,
      appBar: LibraryAppBar(
        searchController: _searchController,
        showingTrash: _showingTrash,
        isBusy: _isBusy,
        trashCount: trashCount,
        viewMode: viewMode,
        keepFoldersOnTop: keepFoldersOnTop,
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
        onToggleTrash: () => setState(() => _showingTrash = !_showingTrash),
      ),
      body: _showingTrash
          ? TrashView(
              trashAsync: trashAsync,
              formatDateTime: _formatDateTime,
              onShowMessage: _showMessage,
            )
          : (viewMode == LibraryViewMode.list
              ? LibraryListView(
                  isBusy: _isBusy,
                  formatDateTime: _formatDateTime,
                  templateLabel: (t) => localizedPaperTemplateLabel(l10n, t),
                  onCreateFolder: _handleCreateFolder,
                  onCreateNotebook: _handleCreateNotebook,
                  onImportPdf: _handleImportPdfNotebook,
                  onOpenNotebook: _openNotebook,
                  onRenameFolder: _handleRenameFolder,
                  onDeleteFolder: _handleDeleteFolder,
                  onMoveNotebook: _handleMoveNotebook,
                  onRenameNotebook: _handleRenameNotebook,
                  onExportNotebookPdf: _handleExportNotebookPdf,
                  onMoveNotebookToTrash: _handleMoveNotebookToTrash,
                  onTogglePinned: _handleTogglePinnedNotebook,
                )
              : LibraryGridView(
                  isBusy: _isBusy,
                  formatDateTime: _formatDateTime,
                  templateLabel: (t) => localizedPaperTemplateLabel(l10n, t),
                  onCreateFolder: _handleCreateFolder,
                  onCreateNotebook: _handleCreateNotebook,
                  onImportPdf: _handleImportPdfNotebook,
                  onOpenNotebook: _openNotebook,
                  onRenameFolder: _handleRenameFolder,
                  onDeleteFolder: _handleDeleteFolder,
                  onMoveNotebook: _handleMoveNotebook,
                  onRenameNotebook: _handleRenameNotebook,
                  onExportNotebookPdf: _handleExportNotebookPdf,
                  onMoveNotebookToTrash: _handleMoveNotebookToTrash,
                  onTogglePinned: _handleTogglePinnedNotebook,
                )),
      floatingActionButton: _showingTrash
          ? null
          : FloatingActionButton.extended(
              onPressed: _handleCreateNotebook,
              backgroundColor: isDark
                  ? const Color(0xFF2563EB)
                  : const Color(0xFF1E293B),
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_rounded),
              label: Text(l10n.libraryNewNotebook),
            ),
    );
  }
}
