// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../domain/folder.dart';

/// Destination selected in [MoveNotebookDialog].
///
/// Wrapping `folderId` in a dedicated class cleanly distinguishes "user chose
/// root (`folderId == null`)" from "user cancelled the dialog (`null` return)".
final class MoveNotebookDestination {
  const MoveNotebookDestination({required this.folderId, required this.label});

  final String? folderId;
  final String label;
}

final class _FolderTreeEntry {
  const _FolderTreeEntry(this.folder, this.depth);

  final Folder folder;
  final int depth;
}

/// Clean dialog listing the root Library ("Nessuna cartella") and all active
/// folders (hierarchically ordered), highlighting the notebook's current
/// location.
class MoveNotebookDialog extends StatelessWidget {
  const MoveNotebookDialog({
    super.key,
    required this.notebookTitle,
    required this.currentFolderId,
    required this.activeFolders,
  });

  final String notebookTitle;
  final String? currentFolderId;
  final List<Folder> activeFolders;

  List<_FolderTreeEntry> _buildOrderedEntries() {
    final byId = <String, Folder>{for (final f in activeFolders) f.id: f};
    final childrenByParent = <String?, List<Folder>>{};
    for (final f in activeFolders) {
      final key = (f.parentId != null && byId.containsKey(f.parentId))
          ? f.parentId
          : null;
      (childrenByParent[key] ??= <Folder>[]).add(f);
    }
    for (final list in childrenByParent.values) {
      list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }

    final result = <_FolderTreeEntry>[];
    final visited = <String>{};

    void visit(String? parentId, int depth) {
      final kids = childrenByParent[parentId];
      if (kids == null) return;
      for (final folder in kids) {
        if (!visited.add(folder.id)) continue;
        result.add(_FolderTreeEntry(folder, depth));
        visit(folder.id, depth + 1);
      }
    }

    visit(null, 0);
    // Append any orphaned/cyclic entries defensively.
    for (final folder in activeFolders) {
      if (visited.add(folder.id)) {
        result.add(_FolderTreeEntry(folder, 0));
      }
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final entries = _buildOrderedEntries();
    final isCurrentlyAtRoot = currentFolderId == null;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mutedColor = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF475569);

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            Icons.drive_file_move_outlined,
            color: isDark ? const Color(0xFF93C5FD) : const Color(0xFF1E293B),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.moveNotebookTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.moveNotebookSubtitle(notebookTitle),
              style: TextStyle(fontSize: 13, color: mutedColor),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    _DestinationTile(
                      icon: Icons.home_outlined,
                      iconColor: isDark
                          ? const Color(0xFFCBD5E1)
                          : const Color(0xFF334155),
                      title: l10n.moveNotebookRootTitle,
                      isCurrent: isCurrentlyAtRoot,
                      indentLevel: 0,
                      onTap: () => Navigator.of(context).pop(
                        MoveNotebookDestination(
                          folderId: null,
                          label: l10n.moveNotebookRootLabel,
                        ),
                      ),
                    ),
                    if (entries.isNotEmpty) const Divider(height: 12),
                    for (final entry in entries)
                      _DestinationTile(
                        icon: Icons.folder_rounded,
                        iconColor: Color(entry.folder.colorArgb),
                        title: entry.folder.name,
                        isCurrent: currentFolderId == entry.folder.id,
                        indentLevel: entry.depth,
                        onTap: () => Navigator.of(context).pop(
                          MoveNotebookDestination(
                            folderId: entry.folder.id,
                            label: entry.folder.name,
                          ),
                        ),
                      ),
                    if (entries.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          l10n.moveNotebookNoFoldersHint,
                          style: TextStyle(fontSize: 12.5, color: mutedColor),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
      ],
    );
  }
}

class _DestinationTile extends StatelessWidget {
  const _DestinationTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.isCurrent,
    required this.indentLevel,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final bool isCurrent;
  final int indentLevel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final leftPadding = 12.0 + (indentLevel.clamp(0, 4) * 18.0);
    final currentBg = isDark
        ? const Color(0xFF1D3461)
        : const Color(0xFFEFF6FF);
    final currentBorder = isDark
        ? const Color(0xFF3B82F6)
        : const Color(0xFF93C5FD);
    final currentFg = isDark
        ? const Color(0xFF93C5FD)
        : const Color(0xFF1D4ED8);
    final defaultFg = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);
    final badgeBg = isDark ? const Color(0xFF1E40AF) : const Color(0xFFDBEAFE);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final safeLeftPadding = constraints.hasBoundedWidth
              ? math.min(
                  leftPadding,
                  math.max(12.0, constraints.maxWidth * 0.25),
                )
              : leftPadding;
          return Material(
            color: isCurrent ? currentBg : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: EdgeInsets.fromLTRB(safeLeftPadding, 10, 12, 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isCurrent ? currentBorder : Colors.transparent,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(icon, size: 20, color: iconColor),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: isCurrent
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: isCurrent ? currentFg : defaultFg,
                        ),
                      ),
                    ),
                    if (isCurrent) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        flex: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: badgeBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            AppLocalizations.of(context)!
                                .moveNotebookCurrentBadge,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: currentFg,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.check_rounded, size: 18, color: currentFg),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
