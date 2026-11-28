import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../data/pdf_export_service.dart';

/// Dialog allowing the user to configure vector PDF export options before
/// selecting the destination file path.
class ExportPdfDialog extends StatefulWidget {
  const ExportPdfDialog({
    super.key,
    required this.notebookTitle,
    required this.pageCount,
  });

  final String notebookTitle;
  final int pageCount;

  @override
  State<ExportPdfDialog> createState() => _ExportPdfDialogState();
}

class _ExportPdfDialogState extends State<ExportPdfDialog> {
  bool _includeTemplate = true;
  bool _includeBackgroundColor = true;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFDC2626)),
          const SizedBox(width: 8),
          Text(l10n.exportPdfTitle),
        ],
      ),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.exportPdfNotebookSummary(
                widget.notebookTitle,
                widget.pageCount,
              ),
              style: TextStyle(
                fontSize: 13,
                color: isDark
                    ? const Color(0xFF94A3B8)
                    : const Color(0xFF475569),
              ),
            ),
            const SizedBox(height: 12),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(
                l10n.exportPdfIncludeTemplate,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                l10n.exportPdfIncludeTemplateSub,
                style: const TextStyle(fontSize: 12),
              ),
              value: _includeTemplate,
              onChanged: (v) => setState(() => _includeTemplate = v),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(
                l10n.exportPdfIncludeBackground,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                l10n.exportPdfIncludeBackgroundSub,
                style: const TextStyle(fontSize: 12),
              ),
              value: _includeBackgroundColor,
              onChanged: (v) => setState(() => _includeBackgroundColor = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(
            PdfExportOptions(
              includeTemplate: _includeTemplate,
              includeBackgroundColor: _includeBackgroundColor,
            ),
          ),
          icon: const Icon(Icons.download_rounded, size: 18),
          label: Text(l10n.exportPdfChooseDestination),
        ),
      ],
    );
  }
}
