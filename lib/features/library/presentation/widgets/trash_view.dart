// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/page_record.dart';
import '../../state/library_providers.dart';

/// Recoverable Trash list displaying soft-deleted folders, notebooks, and
/// standalone pages with Restore, Permanent Delete, and Empty Trash actions.
class TrashView extends ConsumerWidget {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final repo = ref.read(libraryRepositoryProvider);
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

    return trashAsync.when(
      data: (items) {
        if (items.isEmpty) {
          return Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: Center(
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
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: primaryText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.trashEmptySubtitle,
                    style: TextStyle(fontSize: 13, color: mutedText),
                  ),
                ],
              ),
            ),
          );
        }

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                children: [
                  Text(
                    l10n.libraryTrash,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: primaryText,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    l10n.trashItemCount(items.length),
                    style: TextStyle(fontSize: 13, color: mutedText),
                  ),
                  const Spacer(),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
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
                      if (confirm == true) {
                        await repo.emptyTrash();
                        onShowMessage(l10n.trashEmptiedMessage);
                      }
                    },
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

                  return Material(
                    color: cardBg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: borderColor),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      leading: Icon(icon, color: mutedText),
                      title: Text(
                        displayTitle,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: primaryText,
                        ),
                      ),
                      subtitle: Text(
                        l10n.trashDeletedOn(
                          localizedTrashSubtitle(l10n, item),
                          formatDateTime(item.deletedAt),
                        ),
                        style: TextStyle(fontSize: 12, color: mutedText),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () async {
                              switch (item.kind) {
                                case TrashItemKind.folder:
                                  await repo.restoreFolder(item.id);
                                case TrashItemKind.notebook:
                                  await repo.restoreNotebook(item.id);
                                case TrashItemKind.page:
                                  await repo.restorePage(item.id);
                              }
                              onShowMessage(
                                l10n.trashRestoredMessage(displayTitle),
                              );
                            },
                            icon: const Icon(Icons.restore_rounded, size: 16),
                            label: Text(l10n.trashRestore),
                          ),
                          const SizedBox(width: 6),
                          IconButton(
                            tooltip: l10n.trashDeleteForeverTooltip,
                            onPressed: () async {
                              switch (item.kind) {
                                case TrashItemKind.folder:
                                  await repo.purgeFolder(item.id);
                                case TrashItemKind.notebook:
                                  await repo.purgeNotebook(item.id);
                                case TrashItemKind.page:
                                  await repo.purgePage(item.id);
                              }
                              onShowMessage(
                                l10n.trashDeletedForeverMessage(displayTitle),
                              );
                            },
                            icon: const Icon(
                              Icons.delete_forever_outlined,
                              color: Color(0xFFEF4444),
                            ),
                          ),
                        ],
                      ),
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
