// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';

/// Top action bar displayed in [LibraryScreen] while multi-selection mode is
/// active (Select All / Clear, Bulk PDF Export, Cancel).
class LibrarySelectionActionBar extends StatelessWidget {
  const LibrarySelectionActionBar({
    super.key,
    required this.selectedCount,
    required this.hasVisibleNotebooks,
    required this.allVisibleSelected,
    required this.isBusy,
    required this.onToggleSelectAll,
    required this.onBulkExportPdf,
    required this.onExitSelectionMode,
  });

  final int selectedCount;
  final bool hasVisibleNotebooks;
  final bool allVisibleSelected;
  final bool isBusy;
  final VoidCallback onToggleSelectAll;
  final VoidCallback onBulkExportPdf;
  final VoidCallback onExitSelectionMode;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaceBg = isDark ? const Color(0xFF181F2B) : Colors.white;
    final dividerColor = isDark
        ? const Color(0xFF263042)
        : const Color(0xFFE2E8F0);
    final primaryText = isDark
        ? const Color(0xFFF1F5F9)
        : const Color(0xFF0F172A);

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
                l10n.librarySelectedCount(selectedCount),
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
                onPressed: hasVisibleNotebooks ? onToggleSelectAll : null,
                child: Text(
                  allVisibleSelected
                      ? l10n.libraryClearSelection
                      : l10n.librarySelectAll,
                ),
              ),
              FilledButton.icon(
                key: const Key('library_bulk_export_button'),
                onPressed: selectedCount == 0 || isBusy
                    ? null
                    : onBulkExportPdf,
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                label: Text(l10n.libraryBulkExportPdf),
              ),
              TextButton(
                key: const Key('library_exit_select_mode_button'),
                onPressed: onExitSelectionMode,
                child: Text(l10n.commonCancel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
