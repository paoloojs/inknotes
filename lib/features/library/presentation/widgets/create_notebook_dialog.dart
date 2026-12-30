// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/custom_color_picker_dialog.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../domain/notebook.dart';
import '../../domain/page_size_preset.dart';

/// Result returned by [CreateNotebookDialog].
final class CreateNotebookResult {
  const CreateNotebookResult({
    required this.title,
    required this.coverColorArgb,
    required this.template,
    required this.background,
    this.notebookType = NotebookType.notebook,
    this.pageSize = PageSizePreset.a4,
    this.orientation = PageOrientation.portrait,
  });

  final String title;
  final int coverColorArgb;
  final PaperTemplate template;
  final PageBackground background;
  final NotebookType notebookType;
  final PageSizePreset pageSize;
  final PageOrientation orientation;

  bool get isWhiteboard => notebookType == NotebookType.whiteboard;
  double get widthPt => pageSize.dimensionsFor(orientation).widthPt;
  double get heightPt => pageSize.dimensionsFor(orientation).heightPt;
}

class CreateNotebookDialog extends StatefulWidget {
  const CreateNotebookDialog({
    super.key,
    this.initialType,
    this.lockType = false,
  });

  final NotebookType? initialType;
  final bool lockType;

  @override
  State<CreateNotebookDialog> createState() => _CreateNotebookDialogState();
}

class _CreateNotebookDialogState extends State<CreateNotebookDialog> {
  final TextEditingController _titleController = TextEditingController();
  NotebookType _notebookType = NotebookType.notebook;
  int _coverColorArgb = _coverColors.first;
  PaperTemplate _template = PaperTemplate.dotted;
  PageBackground _background = PageBackground.white;
  PageSizePreset _pageSize = PageSizePreset.a4;
  PageOrientation _orientation = PageOrientation.portrait;
  bool _orientationManuallySet = false;

  static const List<int> _coverColors = <int>[
    0xFF1E293B, // Slate
    0xFF1D4ED8, // Royal Blue
    0xFF0F766E, // Teal
    0xFF7C3AED, // Violet
    0xFFB91C1C, // Crimson
    0xFFD97706, // Amber
  ];

  static const List<PaperTemplate> _whiteboardTemplates = <PaperTemplate>[
    PaperTemplate.dotted,
    PaperTemplate.grid,
    PaperTemplate.gridSmall,
    PaperTemplate.hexagonal,
    PaperTemplate.blank,
    PaperTemplate.engineeringGrid,
    PaperTemplate.isometric,
  ];

  static String _pageSizeLabel(AppLocalizations l10n, PageSizePreset preset) =>
      switch (preset) {
        PageSizePreset.a4 => l10n.pageSizeA4,
        PageSizePreset.a5 => l10n.pageSizeA5,
        PageSizePreset.usLetter => l10n.pageSizeUsLetter,
        PageSizePreset.widescreen => l10n.pageSizeWidescreen,
      };

  @override
  void initState() {
    super.initState();
    _notebookType = widget.initialType ?? NotebookType.notebook;
    if (_notebookType == NotebookType.whiteboard &&
        !_whiteboardTemplates.contains(_template)) {
      _template = PaperTemplate.grid;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  bool get _isDedicatedWhiteboard =>
      widget.lockType && _notebookType == NotebookType.whiteboard;

  Future<void> _pickCustomCoverColor() async {
    final picked = await showCustomColorPickerDialog(
      context,
      initialArgb: _coverColorArgb,
    );
    if (picked != null && mounted) {
      setState(() => _coverColorArgb = picked);
    }
  }

  void _selectNotebookType(NotebookType type) {
    setState(() {
      _notebookType = type;
      if (type == NotebookType.whiteboard &&
          !_whiteboardTemplates.contains(_template)) {
        _template = PaperTemplate.grid;
      }
    });
  }

  void _selectPageSize(PageSizePreset preset) {
    setState(() {
      _pageSize = preset;
      if (preset == PageSizePreset.widescreen || !_orientationManuallySet) {
        _orientation = preset.defaultOrientation;
      }
    });
  }

  void _selectOrientation(PageOrientation orientation) {
    setState(() {
      _orientation = orientation;
      _orientationManuallySet = true;
    });
  }

  void _submit() {
    final l10n = AppLocalizations.of(context)!;
    final title = _titleController.text.trim();
    final defaultTitle = _notebookType == NotebookType.whiteboard
        ? l10n.createWhiteboardDefaultTitle
        : l10n.createNotebookDefaultTitle;
    Navigator.of(context).pop(
      CreateNotebookResult(
        title: title.isEmpty ? defaultTitle : title,
        coverColorArgb: _coverColorArgb,
        template: _template,
        background: _background,
        notebookType: _notebookType,
        pageSize: _pageSize,
        orientation: _orientation,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isWhiteboard = _notebookType == NotebookType.whiteboard;
    final dims = _pageSize.dimensionsFor(_orientation);
    final dimensionsText =
        '${dims.widthPt.round()} × ${dims.heightPt.round()} pt';
    final mutedText = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);
    final pillBg = isDark ? const Color(0xFF1E2635) : const Color(0xFFF1F5F9);
    final availableTemplates = isWhiteboard
        ? _whiteboardTemplates
        : PaperTemplate.values;

    return AlertDialog(
      title: Text(
        _isDedicatedWhiteboard
            ? l10n.createWhiteboardTitle
            : l10n.createNotebookTitle,
      ),
      content: SizedBox(
        width: 450,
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
              if (!widget.lockType) ...[
                const SizedBox(height: 12),
                Text(
                  l10n.createNotebookTypeLabel,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      key: const Key('notebook_type_chip_notebook'),
                      avatar: const Icon(Icons.menu_book_rounded, size: 16),
                      label: Text(
                        l10n.notebookTypeStandard,
                        style: const TextStyle(fontSize: 12),
                      ),
                      selected: !isWhiteboard,
                      onSelected: (_) =>
                          _selectNotebookType(NotebookType.notebook),
                      visualDensity: VisualDensity.compact,
                    ),
                    ChoiceChip(
                      key: const Key('notebook_type_chip_whiteboard'),
                      avatar: const Icon(Icons.all_inclusive_rounded, size: 16),
                      label: Text(
                        l10n.notebookTypeWhiteboard,
                        style: const TextStyle(fontSize: 12),
                      ),
                      selected: isWhiteboard,
                      onSelected: (_) =>
                          _selectNotebookType(NotebookType.whiteboard),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Text(
                l10n.createNotebookCoverColor,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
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
                            ? Icon(
                                Icons.check,
                                size: 16,
                                color: adaptiveForegroundOnColor(Color(argb)),
                              )
                            : null,
                      ),
                    ),
                  if (!_coverColors.contains(_coverColorArgb))
                    GestureDetector(
                      key: const Key('cover_color_custom_swatch'),
                      onTap: _pickCustomCoverColor,
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: Color(_coverColorArgb),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isDark
                                ? const Color(0xFFF8FAFC)
                                : const Color(0xFF0F172A),
                            width: 2.5,
                          ),
                        ),
                        child: Icon(
                          Icons.check,
                          size: 16,
                          color: adaptiveForegroundOnColor(
                            Color(_coverColorArgb),
                          ),
                        ),
                      ),
                    ),
                  RainbowWheelButton(
                    key: const Key('cover_color_custom_picker_button'),
                    size: 28,
                    tooltip: l10n.createNotebookCustomCoverColorTooltip,
                    onTap: _pickCustomCoverColor,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (isWhiteboard)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: pillBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.all_inclusive_rounded,
                        size: 16,
                        color: isDark
                            ? const Color(0xFF93C5FD)
                            : const Color(0xFF1D4ED8),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.whiteboardCanvasHint,
                          style: TextStyle(
                            fontSize: 12,
                            color: mutedText,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else ...[
                Text(
                  l10n.createNotebookPageSize,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in PageSizePreset.values)
                      ChoiceChip(
                        key: Key('page_size_chip_${preset.name}'),
                        label: Text(
                          _pageSizeLabel(l10n, preset),
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: _pageSize == preset,
                        onSelected: (_) => _selectPageSize(preset),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      l10n.createNotebookOrientation,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: pillBg,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        dimensionsText,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: mutedText,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      key: const Key('orientation_chip_portrait'),
                      avatar: const Icon(Icons.crop_portrait_rounded, size: 16),
                      label: Text(
                        l10n.pageOrientationPortrait,
                        style: const TextStyle(fontSize: 12),
                      ),
                      selected: _orientation == PageOrientation.portrait,
                      onSelected: (_) =>
                          _selectOrientation(PageOrientation.portrait),
                      visualDensity: VisualDensity.compact,
                    ),
                    ChoiceChip(
                      key: const Key('orientation_chip_landscape'),
                      avatar: const Icon(
                        Icons.crop_landscape_rounded,
                        size: 16,
                      ),
                      label: Text(
                        l10n.pageOrientationLandscape,
                        style: const TextStyle(fontSize: 12),
                      ),
                      selected: _orientation == PageOrientation.landscape,
                      onSelected: (_) =>
                          _selectOrientation(PageOrientation.landscape),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              Text(
                l10n.createNotebookDefaultBackground,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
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
              const SizedBox(height: 14),
              Text(
                l10n.createNotebookDefaultTemplate,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final t in availableTemplates)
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
        FilledButton(onPressed: _submit, child: Text(l10n.commonCreate)),
      ],
    );
  }
}
