// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';

/// Portable `.inkpack` full-library archive export & import section.
class InkpackArchiveSection extends StatelessWidget {
  const InkpackArchiveSection({
    super.key,
    required this.isBusy,
    required this.onExport,
    required this.onImport,
  });

  final bool isBusy;
  final VoidCallback onExport;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.syncInkpackSectionTitle,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.syncInkpackSectionHint,
          style: TextStyle(fontSize: 12, color: subColor),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const Key('sync_export_inkpack_button'),
              onPressed: isBusy ? null : onExport,
              icon: const Icon(Icons.archive_outlined, size: 18),
              label: Text(l10n.syncExportLibraryButton),
            ),
            OutlinedButton.icon(
              key: const Key('sync_import_inkpack_button'),
              onPressed: isBusy ? null : onImport,
              icon: const Icon(Icons.unarchive_outlined, size: 18),
              label: Text(l10n.syncImportArchiveButton),
            ),
          ],
        ),
      ],
    );
  }
}
