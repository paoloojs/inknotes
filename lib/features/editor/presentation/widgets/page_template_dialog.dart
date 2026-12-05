import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';

/// Opens the modal dialog allowing the user to customize a page's background
/// paper color (when non-PDF) and ruling template.
Future<PageStyle?> showPageTemplateDialog(
  BuildContext context, {
  required int pageIndex,
  required EditorPageSession page,
}) {
  final l10n = AppLocalizations.of(context)!;
  var selectedBg = page.background;
  var selectedTemplate = page.template;

  return showDialog<PageStyle>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: Text(l10n.editorEditPageTemplateTitle(pageIndex + 1)),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!page.hasPdf) ...[
                Text(
                  l10n.editorPageBackgroundLabel,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final bg in PageBackground.values)
                      ChoiceChip(
                        label: Text(localizedPageBackgroundLabel(l10n, bg)),
                        avatar: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: Color(bg.colorArgb),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: const Color(0xFF94A3B8),
                            ),
                          ),
                        ),
                        selected: selectedBg == bg,
                        onSelected: (_) =>
                            setDialogState(() => selectedBg = bg),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              Text(
                l10n.editorPaperRulingLabel,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in PaperTemplate.values)
                    ChoiceChip(
                      label: Text(localizedPaperTemplateLabel(l10n, t)),
                      selected: selectedTemplate == t,
                      onSelected: (_) =>
                          setDialogState(() => selectedTemplate = t),
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(
              PageStyle(template: selectedTemplate, background: selectedBg),
            ),
            child: Text(l10n.commonApply),
          ),
        ],
      ),
    ),
  );
}
