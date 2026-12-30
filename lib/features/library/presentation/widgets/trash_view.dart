// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/logging/local_log_service.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/page_record.dart';
import '../../state/library_providers.dart';

/// Recoverable Trash list displaying soft-deleted folders, notebooks, and
/// standalone pages with Restore, Permanent Delete, and Empty Trash actions.
class TrashView extends ConsumerStatefulWidget {
  const TrashView({
    super.key,
    required this.trashAsync,
    required this.formatDateTime,
    required this.onShowMessage,
  });

  final AsyncValue<List<TrashItem>> trashAsync;
  final String Function(DateTime dt) formatDateTime;
  final ValueChanged<String> onShowMessage;

  @override
  ConsumerState<TrashView> createState() => _TrashViewState();
}

class _TrashViewState extends ConsumerState<TrashView> {
  bool _isBusy = false;

  Future<void> _runGuarded(
    Future<void> Function() action, {
    required String contextTag,
    required String successMessage,
  }) async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _isBusy = true);
    try {
      await action();
      if (!mounted) return;
      widget.onShowMessage(successMessage);
    } catch (e, st) {
      LocalLogService.instance.recordError(e, st, context: contextTag);
      if (!mounted) return;
      widget.onShowMessage(l10n.trashLoadError('$e'));
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _handleEmptyTrash() async {
    if (_isBusy) return;
    final l10n = AppLocalizations.of(context)!;
    final repo = ref.read(libraryRepositoryProvider);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(l10n.trashEmptyConfirmTitle),
        content: Text(l10n.trashEmptyConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
            ),
            child: Text(l10n.trashEmptyConfirmAction),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    await _runGuarded(
      repo.emptyTrash,
      contextTag: 'TrashView.emptyTrash',
      successMessage: l10n.trashEmptiedMessage,
    );
  }

  Future<void> _handleRestore(TrashItem item, String displayTitle) async {
    final l10n = AppLocalizations.of(context)!;
    final repo = ref.read(libraryRepositoryProvider);
    await _runGuarded(
      () async {
        switch (item.kind) {
          case TrashItemKind.folder:
            await repo.restoreFolder(item.id);
          case TrashItemKind.notebook:
            await repo.restoreNotebook(item.id);
          case TrashItemKind.page:
            await repo.restorePage(item.id);
        }
      },
      contextTag: 'TrashView.restore',
      successMessage: l10n.trashRestoredMessage(displayTitle),
    );
  }

  Future<void> _handlePurge(TrashItem item, String displayTitle) async {
    final l10n = AppLocalizations.of(context)!;
    final repo = ref.read(libraryRepositoryProvider);
    await _runGuarded(
      () async {
        switch (item.kind) {
          case TrashItemKind.folder:
            await repo.purgeFolder(item.id);
          case TrashItemKind.notebook:
            await repo.purgeNotebook(item.id);
          case TrashItemKind.page:
            await repo.purgePage(item.id);
        }
      },
      contextTag: 'TrashView.purge',
      successMessage: l10n.trashDeletedForeverMessage(displayTitle),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryText = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);
    final mutedText = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);
    final cardBg = isDark ? const Color(0xFF181F2B) : Colors.white;
    final borderColor = isDark
        ? const Color(0xFF263042)
        : const Color(0xFFE2E8F0);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return widget.trashAsync.when(
      data: (items) {
        if (items.isEmpty) {
          return Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.delete_outline_rounded,
                      size: 48,
                      color: mutedText,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l10n.trashEmptyTitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: primaryText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.trashEmptySubtitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: mutedText),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        l10n.libraryTrash,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: primaryText,
                        ),
                      ),
                      Text(
                        l10n.trashItemCount(items.length),
                        style: TextStyle(fontSize: 13, color: mutedText),
                      ),
                    ],
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _isBusy ? null : _handleEmptyTrash,
                    style: FilledButton.styleFrom(
                      backgroundColor: isDark
                          ? const Color(0xFF451A1A)
                          : const Color(0xFFFEE2E2),
                      foregroundColor: isDark
                          ? const Color(0xFFFCA5A5)
                          : const Color(0xFFB91C1C),
                    ),
                    icon: const Icon(Icons.delete_forever_rounded, size: 18),
                    label: Text(l10n.trashEmptyButton),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                key: const Key('trash_list_view'),
                padding: EdgeInsets.fromLTRB(20, 8, 20, 24 + bottomInset),
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final item = items[index];
                  final displayTitle = localizedTrashTitle(l10n, item);
                  final icon = switch (item.kind) {
                    TrashItemKind.folder => Icons.folder_outlined,
                    TrashItemKind.notebook => Icons.book_outlined,
                    TrashItemKind.page => Icons.description_outlined,
                  };
                  final actions = Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _isBusy
                            ? null
                            : () => _handleRestore(item, displayTitle),
                        icon: const Icon(Icons.restore_rounded, size: 16),
                        label: Text(l10n.trashRestore),
                      ),
                      IconButton(
                        tooltip: l10n.trashDeleteForeverTooltip,
                        onPressed: _isBusy
                            ? null
                            : () => _handlePurge(item, displayTitle),
                        icon: const Icon(
                          Icons.delete_forever_outlined,
                          color: Color(0xFFEF4444),
                        ),
                      ),
                    ],
                  );

                  return Material(
                    color: cardBg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: borderColor),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final isCompact = constraints.maxWidth < 460;
                        final headerRow = Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Icon(icon, color: mutedText),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    displayTitle,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: primaryText,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    l10n.trashDeletedOn(
                                      localizedTrashSubtitle(l10n, item),
                                      widget.formatDateTime(item.deletedAt),
                                    ),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: mutedText,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!isCompact) ...[
                              const SizedBox(width: 8),
                              actions,
                            ],
                          ],
                        );
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: isCompact
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    headerRow,
                                    const SizedBox(height: 8),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: actions,
                                    ),
                                  ],
                                )
                              : headerRow,
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text(l10n.trashLoadError('$err'))),
    );
  }
}
