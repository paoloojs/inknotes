import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../data/pdf_export_service.dart';

/// Dialog allowing the user to configure vector & rasterized PDF export
/// options (page range, Study Tape handling, template/background toggles,
/// whiteboard multi-page tiling, and rasterization) before selecting the
/// destination file or folder.
class ExportPdfDialog extends StatefulWidget {
  const ExportPdfDialog({
    super.key,
    required this.notebookTitle,
    required this.pageCount,
    this.currentPageIndex,
    this.bookmarkedPageIndices = const <int>{},
    this.isWhiteboard = false,
    this.hasStudyTape = false,
    this.isBulkExport = false,
    this.bulkNotebookCount = 1,
  });

  final String notebookTitle;
  final int pageCount;
  final int? currentPageIndex;
  final Set<int> bookmarkedPageIndices;
  final bool isWhiteboard;
  final bool hasStudyTape;
  final bool isBulkExport;
  final int bulkNotebookCount;

  @override
  State<ExportPdfDialog> createState() => _ExportPdfDialogState();
}

class _ExportPdfDialogState extends State<ExportPdfDialog> {
  final TextEditingController _customRangeController = TextEditingController();
  bool _includeTemplate = true;
  bool _includeBackgroundColor = true;
  PdfPageRangeMode _pageRangeMode = PdfPageRangeMode.all;
  PdfStudyTapeMode _studyTapeMode = PdfStudyTapeMode.currentState;
  bool _whiteboardMultiPageTiling = false;
  bool _rasterizePages = false;

  @override
  void dispose() {
    _customRangeController.dispose();
    super.dispose();
  }

  bool get _showPageRange => !widget.isBulkExport && widget.pageCount > 1;

  bool get _showWhiteboardTiling => widget.isWhiteboard || widget.isBulkExport;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final secondaryText =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

    final isCustomRangeSelected =
        _showPageRange && _pageRangeMode == PdfPageRangeMode.custom;
    final customRangeText = _customRangeController.text;
    final customParseResult = isCustomRangeSelected
        ? PdfPageRangeParser.parseCustom(
            customRangeText,
            pageCount: widget.pageCount,
          )
        : null;
    final showCustomError = isCustomRangeSelected &&
        customRangeText.trim().isNotEmpty &&
        !(customParseResult?.isValid ?? false);
    final canConfirm =
        !isCustomRangeSelected || (customParseResult?.isValid ?? false);

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFDC2626)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.exportPdfTitle,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.isBulkExport
                    ? l10n.libraryBulkExportSummary(widget.bulkNotebookCount)
                    : l10n.exportPdfNotebookSummary(
                        widget.notebookTitle,
                        widget.pageCount,
                      ),
                style: TextStyle(
                  fontSize: 13,
                  color: secondaryText,
                ),
              ),
              if (_showPageRange) ...[
                const SizedBox(height: 16),
                Text(
                  l10n.exportPdfPageRangeLabel,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      key: const Key('export_range_all'),
                      label: Text(l10n.exportPdfRangeAll),
                      selected: _pageRangeMode == PdfPageRangeMode.all,
                      onSelected: (_) =>
                          setState(() => _pageRangeMode = PdfPageRangeMode.all),
                    ),
                    if (widget.currentPageIndex != null)
                      ChoiceChip(
                        key: const Key('export_range_current'),
                        label: Text(
                          l10n.exportPdfRangeCurrent(
                            widget.currentPageIndex! + 1,
                          ),
                        ),
                        selected: _pageRangeMode == PdfPageRangeMode.current,
                        onSelected: (_) => setState(
                          () => _pageRangeMode = PdfPageRangeMode.current,
                        ),
                      ),
                    ChoiceChip(
                      key: const Key('export_range_bookmarked'),
                      label: Text(
                        l10n.exportPdfRangeBookmarked(
                          widget.bookmarkedPageIndices.length,
                        ),
                      ),
                      selected: _pageRangeMode == PdfPageRangeMode.bookmarked,
                      onSelected: widget.bookmarkedPageIndices.isEmpty
                          ? null
                          : (_) => setState(
                                () => _pageRangeMode =
                                    PdfPageRangeMode.bookmarked,
                              ),
                    ),
                    ChoiceChip(
                      key: const Key('export_range_custom'),
                      label: Text(l10n.exportPdfRangeCustom),
                      selected: _pageRangeMode == PdfPageRangeMode.custom,
                      onSelected: (_) => setState(
                        () => _pageRangeMode = PdfPageRangeMode.custom,
                      ),
                    ),
                  ],
                ),
                if (isCustomRangeSelected) ...[
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('export_range_custom_field'),
                    controller: _customRangeController,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: l10n.exportPdfRangeCustomHint,
                      errorText: showCustomError
                          ? l10n.exportPdfRangeCustomInvalid(widget.pageCount)
                          : null,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 16),
              Text(
                l10n.exportPdfStudyTapeLabel,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    key: const Key('export_study_tape_currentState'),
                    label: Text(l10n.exportPdfStudyTapeCurrent),
                    selected: _studyTapeMode == PdfStudyTapeMode.currentState,
                    onSelected: (_) => setState(
                      () => _studyTapeMode = PdfStudyTapeMode.currentState,
                    ),
                  ),
                  ChoiceChip(
                    key: const Key('export_study_tape_forceHidden'),
                    label: Text(l10n.exportPdfStudyTapeHidden),
                    selected: _studyTapeMode == PdfStudyTapeMode.forceHidden,
                    onSelected: (_) => setState(
                      () => _studyTapeMode = PdfStudyTapeMode.forceHidden,
                    ),
                  ),
                  ChoiceChip(
                    key: const Key('export_study_tape_forceRevealed'),
                    label: Text(l10n.exportPdfStudyTapeRevealed),
                    selected: _studyTapeMode == PdfStudyTapeMode.forceRevealed,
                    onSelected: (_) => setState(
                      () => _studyTapeMode = PdfStudyTapeMode.forceRevealed,
                    ),
                  ),
                  ChoiceChip(
                    key: const Key('export_study_tape_exclude'),
                    label: Text(l10n.exportPdfStudyTapeExclude),
                    selected: _studyTapeMode == PdfStudyTapeMode.exclude,
                    onSelected: (_) => setState(
                      () => _studyTapeMode = PdfStudyTapeMode.exclude,
                    ),
                  ),
                ],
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
              if (_showWhiteboardTiling)
                SwitchListTile.adaptive(
                  key: const Key('export_whiteboard_tiling_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    l10n.exportPdfWhiteboardTiling,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    l10n.exportPdfWhiteboardTilingSub,
                    style: const TextStyle(fontSize: 12),
                  ),
                  value: _whiteboardMultiPageTiling,
                  onChanged: (v) =>
                      setState(() => _whiteboardMultiPageTiling = v),
                ),
              SwitchListTile.adaptive(
                key: const Key('export_rasterize_switch'),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  l10n.exportPdfRasterize,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  l10n.exportPdfRasterizeSub,
                  style: const TextStyle(fontSize: 12),
                ),
                value: _rasterizePages,
                onChanged: (v) => setState(() => _rasterizePages = v),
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
        FilledButton.icon(
          key: const Key('export_pdf_confirm_button'),
          onPressed: !canConfirm
              ? null
              : () => Navigator.of(context).pop(
                    PdfExportOptions(
                      includeTemplate: _includeTemplate,
                      includeBackgroundColor: _includeBackgroundColor,
                      pageRangeMode:
                          _showPageRange ? _pageRangeMode : PdfPageRangeMode.all,
                      customPageRange: _customRangeController.text.trim(),
                      studyTapeMode: _studyTapeMode,
                      whiteboardMultiPageTiling: _showWhiteboardTiling &&
                          _whiteboardMultiPageTiling,
                      rasterizePages: _rasterizePages,
                    ),
                  ),
          icon: const Icon(Icons.download_rounded, size: 18),
          label: Text(
            widget.isBulkExport
                ? l10n.libraryBulkExportPickFolder
                : l10n.exportPdfChooseDestination,
          ),
        ),
      ],
    );
  }
}
