import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../../editor/domain/editor_tool_state.dart';

/// Result returned by [CreateNotebookDialog].
final class CreateNotebookResult {
  const CreateNotebookResult({
    required this.title,
    required this.coverColorArgb,
    required this.template,
    required this.background,
  });

  final String title;
  final int coverColorArgb;
  final PaperTemplate template;
  final PageBackground background;
}

class CreateNotebookDialog extends StatefulWidget {
  const CreateNotebookDialog({super.key});

  @override
  State<CreateNotebookDialog> createState() => _CreateNotebookDialogState();
}

class _CreateNotebookDialogState extends State<CreateNotebookDialog> {
  final TextEditingController _titleController = TextEditingController();
  int _coverColorArgb = _coverColors.first;
  PaperTemplate _template = PaperTemplate.dotted;
  PageBackground _background = PageBackground.white;

  static const List<int> _coverColors = <int>[
    0xFF1E293B, // Slate
    0xFF1D4ED8, // Royal Blue
    0xFF0F766E, // Teal
    0xFF7C3AED, // Violet
    0xFFB91C1C, // Crimson
    0xFFD97706, // Amber
  ];

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  void _submit() {
    final l10n = AppLocalizations.of(context)!;
    final title = _titleController.text.trim();
    Navigator.of(context).pop(
      CreateNotebookResult(
        title: title.isEmpty ? l10n.createNotebookDefaultTitle : title,
        coverColorArgb: _coverColorArgb,
        template: _template,
        background: _background,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AlertDialog(
      title: Text(l10n.createNotebookTitle),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _titleController,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: l10n.createNotebookTitleLabel,
                  hintText: l10n.createNotebookTitleHint,
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 16),
              Text(
                l10n.createNotebookCoverColor,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                children: [
                  for (final argb in _coverColors)
                    GestureDetector(
                      onTap: () => setState(() => _coverColorArgb = argb),
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: Color(argb),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _coverColorArgb == argb
                                ? (isDark
                                    ? const Color(0xFFF8FAFC)
                                    : const Color(0xFF0F172A))
                                : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                        child: _coverColorArgb == argb
                            ? const Icon(
                                Icons.check,
                                size: 16,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                l10n.createNotebookDefaultBackground,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final bg in PageBackground.values)
                    ChoiceChip(
                      label: Text(localizedPageBackgroundLabel(l10n, bg)),
                      avatar: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: Color(bg.colorArgb),
                          shape: BoxShape.circle,
                          border: Border.all(color: const Color(0xFF94A3B8)),
                        ),
                      ),
                      selected: _background == bg,
                      onSelected: (_) => setState(() => _background = bg),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                l10n.createNotebookDefaultTemplate,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final t in PaperTemplate.values)
                    ChoiceChip(
                      label: Text(
                        localizedPaperTemplateLabel(l10n, t),
                        style: const TextStyle(fontSize: 12),
                      ),
                      selected: _template == t,
                      onSelected: (_) => setState(() => _template = t),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(l10n.commonCreate),
        ),
      ],
    );
  }
}
