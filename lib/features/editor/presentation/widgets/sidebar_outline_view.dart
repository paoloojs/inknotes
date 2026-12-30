// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../domain/notebook_navigation.dart';
import '../../state/notebook_editor_controller.dart';
import 'page_conflict_label.dart';

/// Prompts the user to set, edit, or remove the manual outline heading
/// (`PageSidecarData.outlineTitle`) for [pageIndex] (0-based).
Future<void> showEditOutlineHeadingDialog(
  BuildContext context, {
  required NotebookEditorController notebookController,
  required int pageIndex,
}) async {
  if (pageIndex < 0 || pageIndex >= notebookController.pageCount) return;
  final page = notebookController.pages[pageIndex];
  final result = await showDialog<String?>(
    context: context,
    builder: (_) => _EditOutlineHeadingDialog(
      pageNumber: pageIndex + 1,
      initialTitle: page.outlineTitle ?? '',
    ),
  );
  if (result == null) return;
  notebookController.setPageOutlineTitle(pageIndex, result);
}

class _EditOutlineHeadingDialog extends StatefulWidget {
  const _EditOutlineHeadingDialog({
    required this.pageNumber,
    required this.initialTitle,
  });

  final int pageNumber;
  final String initialTitle;

  @override
  State<_EditOutlineHeadingDialog> createState() =>
      _EditOutlineHeadingDialogState();
}

class _EditOutlineHeadingDialogState extends State<_EditOutlineHeadingDialog> {
  late final TextEditingController _textController;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: widget.initialTitle);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.outlineDialogTitle(widget.pageNumber)),
      content: SizedBox(
        width: 360,
        child: TextField(
          key: const Key('outline_heading_text_field'),
          controller: _textController,
          autofocus: true,
          maxLength: 120,
          decoration: InputDecoration(
            hintText: l10n.outlineDialogHint,
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
        ),
      ),
      actions: [
        if (widget.initialTitle.isNotEmpty)
          TextButton(
            key: const Key('outline_heading_remove_button'),
            onPressed: () => Navigator.of(context).pop(''),
            child: Text(
              l10n.outlineRemoveBtn,
              style: const TextStyle(color: Color(0xFFEF4444)),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('outline_heading_save_button'),
          onPressed: () =>
              Navigator.of(context).pop(_textController.text.trim()),
          child: Text(l10n.commonSave),
        ),
      ],
    );
  }
}

/// Content of the Editor sidebar's **Outline** tab, displaying user-defined
/// manual page headings alongside the imported PDF's embedded Table of Contents.
class SidebarOutlineView extends StatelessWidget {
  const SidebarOutlineView({
    super.key,
    required this.notebookController,
    required this.isDark,
    required this.titleColor,
    required this.subColor,
    required this.borderColor,
    required this.onEditHeading,
  });

  final NotebookEditorController notebookController;
  final bool isDark;
  final Color titleColor;
  final Color subColor;
  final Color borderColor;
  final ValueChanged<int> onEditHeading;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final activeIndex = notebookController.currentPageIndex;
    final currentPage = notebookController.hasPages
        ? notebookController.currentPage
        : null;
    final manualItems = notebookController.manualOutlineItems;
    final pdfItems = notebookController.pdfOutlineItems;

    return Column(
      children: [
        if (currentPage != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                key: const Key('outline_edit_current_page_button'),
                onPressed: () => onEditHeading(activeIndex),
                icon: Icon(
                  currentPage.hasOutlineTitle
                      ? Icons.edit_outlined
                      : Icons.add_rounded,
                  size: 16,
                ),
                label: Text(
                  currentPage.hasOutlineTitle
                      ? l10n.outlineSetCurrentHeadingBtn(activeIndex + 1)
                      : l10n.outlineAddCurrentHeadingBtn(activeIndex + 1),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
          ),
        Expanded(
          child: manualItems.isEmpty && pdfItems.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.format_list_bulleted_rounded,
                          size: 32,
                          color: subColor,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          l10n.outlineEmptyState,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: subColor),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 16),
                  children: [
                    if (manualItems.isNotEmpty) ...[
                      _SectionHeader(
                        label: l10n.outlineSectionManual,
                        color: subColor,
                      ),
                      for (final item in manualItems)
                        _OutlineRowTile(
                          key: ValueKey('outline_manual_${item.pageId}'),
                          item: item,
                          isSelected: item.pageIndex == activeIndex,
                          isDark: isDark,
                          titleColor: titleColor,
                          subColor: subColor,
                          onTap: () =>
                              notebookController.selectPage(item.pageIndex),
                          onEdit: () => onEditHeading(item.pageIndex),
                        ),
                      if (pdfItems.isNotEmpty)
                        Divider(height: 18, color: borderColor),
                    ],
                    if (pdfItems.isNotEmpty) ...[
                      _SectionHeader(
                        label: l10n.outlineSectionPdf,
                        color: subColor,
                      ),
                      for (var i = 0; i < pdfItems.length; i++)
                        _OutlineRowTile(
                          key: ValueKey(
                            'outline_pdf_${i}_${pdfItems[i].pageIndex}',
                          ),
                          item: pdfItems[i],
                          isSelected: pdfItems[i].pageIndex == activeIndex,
                          isDark: isDark,
                          titleColor: titleColor,
                          subColor: subColor,
                          onTap: () => notebookController.selectPage(
                            pdfItems[i].pageIndex,
                          ),
                        ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: color,
        ),
      ),
    );
  }
}

class _OutlineRowTile extends StatelessWidget {
  const _OutlineRowTile({
    super.key,
    required this.item,
    required this.isSelected,
    required this.isDark,
    required this.titleColor,
    required this.subColor,
    required this.onTap,
    this.onEdit,
  });

  final NotebookOutlineItem item;
  final bool isSelected;
  final bool isDark;
  final Color titleColor;
  final Color subColor;
  final VoidCallback onTap;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final indent = (item.depth * 12.0).clamp(0.0, 48.0);
    final selectedBg = isDark
        ? const Color(0xFF1E3A5F).withValues(alpha: 0.65)
        : const Color(0xFFDBEAFE);
    final displayTitle = item.isConflictCopy
        ? PageConflictLabelFormatter.formatHeading(
            l10n,
            pageIndex: item.pageIndex,
            isConflictCopy: item.isConflictCopy,
            conflictSourcePageIndex: item.conflictSourcePageIndex,
            rawOutlineTitle: item.title,
          )
        : item.title;

    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Material(
        color: isSelected ? selectedBg : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: EdgeInsets.fromLTRB(8 + indent, 7, 6, 7),
            child: Row(
              children: [
                Icon(
                  item.isConflictCopy
                      ? Icons.warning_amber_rounded
                      : (item.source == OutlineItemSource.pdf
                            ? Icons.subdirectory_arrow_right_rounded
                            : Icons.label_outline_rounded),
                  size: 14,
                  color: item.isConflictCopy
                      ? const Color(0xFFD97706)
                      : (isSelected ? const Color(0xFF2563EB) : subColor),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: isSelected
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: isSelected
                          ? (isDark ? Colors.white : const Color(0xFF1D4ED8))
                          : titleColor,
                    ),
                  ),
                ),
                if (onEdit != null)
                  IconButton(
                    onPressed: onEdit,
                    icon: Icon(Icons.edit_outlined, size: 14, color: subColor),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? const Color(0xFF2563EB)
                        : (isDark
                              ? const Color(0xFF1F2736)
                              : const Color(0xFFE2E8F0)),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    '${item.pageIndex + 1}',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: isSelected
                          ? Colors.white
                          : (isDark
                                ? const Color(0xFFCBD5E1)
                                : const Color(0xFF334155)),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
