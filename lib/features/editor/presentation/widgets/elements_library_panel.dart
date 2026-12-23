// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../elements/domain/reusable_element.dart';
import '../../../elements/state/elements_providers.dart';
import '../../domain/page_objects.dart';
import '../../rendering/shape_object_painter.dart';

/// User-entered metadata returned by [showSaveElementDialog].
final class SaveElementDialogResult {
  const SaveElementDialogResult({
    required this.title,
    required this.category,
    required this.tags,
  });

  final String title;
  final String category;
  final List<String> tags;
}

/// Shows a compact dialog to save a selection/object to the local Elements
/// Library or rename/re-categorize an existing [ReusableElement].
Future<SaveElementDialogResult?> showSaveElementDialog(
  BuildContext context, {
  String initialTitle = '',
  String initialCategory = ReusableElement.defaultCategory,
  List<String> initialTags = const <String>[],
  List<String> existingCategories = const <String>[],
  bool isRename = false,
}) {
  return showDialog<SaveElementDialogResult>(
    context: context,
    builder: (_) => _SaveElementDialog(
      initialTitle: initialTitle,
      initialCategory: initialCategory,
      initialTags: initialTags,
      existingCategories: existingCategories,
      isRename: isRename,
    ),
  );
}

/// Opens the local offline [ElementsLibraryPanel] as a responsive modal sheet.
Future<void> showElementsLibraryPanel(
  BuildContext context, {
  required ValueChanged<ReusableElement> onSelectElement,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => ElementsLibraryPanel(
      onSelectElement: (element) {
        Navigator.of(sheetContext).pop();
        onSelectElement(element);
      },
      onClose: () => Navigator.of(sheetContext).pop(),
    ),
  );
}

class _SaveElementDialog extends StatefulWidget {
  const _SaveElementDialog({
    required this.initialTitle,
    required this.initialCategory,
    required this.initialTags,
    required this.existingCategories,
    required this.isRename,
  });

  final String initialTitle;
  final String initialCategory;
  final List<String> initialTags;
  final List<String> existingCategories;
  final bool isRename;

  @override
  State<_SaveElementDialog> createState() => _SaveElementDialogState();
}

class _SaveElementDialogState extends State<_SaveElementDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _categoryController;
  late final TextEditingController _tagsController;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.initialTitle);
    _categoryController = TextEditingController(
      text: widget.initialCategory.trim().isEmpty
          ? ReusableElement.defaultCategory
          : widget.initialCategory,
    );
    _tagsController = TextEditingController(
      text: widget.initialTags.join(', '),
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _categoryController.dispose();
    _tagsController.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _titleController.text.trim();
    if (title.isEmpty) return;
    final category = ReusableElement.normalizeCategory(
      _categoryController.text,
    );
    final rawTags = _tagsController.text.split(',');
    final tags = ReusableElement.normalizeTags(rawTags);
    Navigator.of(context).pop(
      SaveElementDialogResult(title: title, category: category, tags: tags),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final quickCategories = <String>{
      ReusableElement.defaultCategory,
      ...widget.existingCategories,
    }.toList(growable: false);

    return AlertDialog(
      key: const Key('save_element_dialog'),
      title: Text(
        widget.isRename
            ? l10n.elementsRenameDialogTitle
            : l10n.elementsSaveDialogTitle,
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('element_title_field'),
                controller: _titleController,
                autofocus: true,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: l10n.elementsTitleFieldLabel,
                  hintText: l10n.elementsTitleFieldHint,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('element_category_field'),
                controller: _categoryController,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: l10n.elementsCategoryFieldLabel,
                  hintText: l10n.elementsCategoryFieldHint,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (quickCategories.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final cat in quickCategories)
                      ActionChip(
                        label: Text(
                          cat == ReusableElement.defaultCategory
                              ? l10n.elementsCategoryGeneral
                              : cat,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          _categoryController.text = cat;
                          setState(() {});
                        },
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                key: const Key('element_tags_field'),
                controller: _tagsController,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: l10n.elementsTagsFieldLabel,
                  hintText: l10n.elementsTagsFieldHint,
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _submit(),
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
          key: const Key('save_element_confirm_button'),
          onPressed: _titleController.text.trim().isEmpty ? null : _submit,
          child: Text(l10n.commonSave),
        ),
      ],
    );
  }
}

/// Responsive panel for browsing, searching, filtering, renaming, deleting,
/// and stamping offline [ReusableElement]s onto the active notebook page.
class ElementsLibraryPanel extends ConsumerStatefulWidget {
  const ElementsLibraryPanel({
    super.key = const Key('elements_library_panel'),
    required this.onSelectElement,
    this.onClose,
  });

  final ValueChanged<ReusableElement> onSelectElement;
  final VoidCallback? onClose;

  @override
  ConsumerState<ElementsLibraryPanel> createState() =>
      _ElementsLibraryPanelState();
}

class _ElementsLibraryPanelState extends ConsumerState<ElementsLibraryPanel> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: ref.read(elementsSearchQueryProvider),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _handleRename(ReusableElement element) async {
    final categories = ref.read(elementsCategoriesProvider);
    final result = await showSaveElementDialog(
      context,
      initialTitle: element.title,
      initialCategory: element.category,
      initialTags: element.tags,
      existingCategories: categories,
      isRename: true,
    );
    if (!mounted || result == null) return;
    await ref
        .read(elementsListProvider.notifier)
        .renameElement(
          element.id,
          title: result.title,
          category: result.category,
          tags: result.tags,
        );
  }

  Future<void> _handleDelete(ReusableElement element) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('delete_element_confirm_dialog'),
        title: Text(l10n.elementsDeleteConfirmTitle),
        content: Text(l10n.elementsDeleteConfirmBody(element.title)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            key: const Key('element_delete_confirm_button'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.elementsDeleteAction),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await ref.read(elementsListProvider.notifier).deleteElement(element.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaceBg = isDark ? const Color(0xFF141A24) : Colors.white;
    final border = isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0);
    final fgMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final allElementsAsync = ref.watch(elementsListProvider);
    final filteredAsync = ref.watch(filteredElementsProvider);
    final categories = ref.watch(elementsCategoriesProvider);
    final selectedCategory = ref.watch(elementsSelectedCategoryProvider);
    final searchQuery = ref.watch(elementsSearchQueryProvider);

    final viewportSize = MediaQuery.sizeOf(context);
    final maxHeight = math.min(620.0, viewportSize.height * 0.78);

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 720, maxHeight: maxHeight),
        child: Material(
          color: surfaceBg,
          elevation: 16,
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            side: BorderSide(color: border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.auto_awesome_mosaic_outlined,
                      size: 20,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.elementsLibraryTitle,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (widget.onClose != null)
                      Semantics(
                        button: true,
                        label: l10n.commonClose,
                        child: IconButton(
                          key: const Key('elements_panel_close_button'),
                          tooltip: l10n.commonClose,
                          icon: const Icon(Icons.close_rounded),
                          onPressed: widget.onClose,
                        ),
                      ),
                  ],
                ),
              ),

              // Search field
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  key: const Key('elements_search_field'),
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: l10n.elementsSearchHint,
                    prefixIcon: const Icon(Icons.search_rounded, size: 19),
                    suffixIcon: searchQuery.isNotEmpty
                        ? IconButton(
                            key: const Key('elements_search_clear_button'),
                            tooltip: l10n.commonClose,
                            icon: const Icon(Icons.clear_rounded, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              ref
                                  .read(elementsSearchQueryProvider.notifier)
                                  .clear();
                            },
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onChanged: (value) => ref
                      .read(elementsSearchQueryProvider.notifier)
                      .setQuery(value),
                ),
              ),

              // Category filter chips
              if (categories.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            key: const Key('elements_category_all'),
                            label: Text(l10n.elementsCategoryAll),
                            selected: selectedCategory == null,
                            onSelected: (_) => ref
                                .read(elementsSelectedCategoryProvider.notifier)
                                .clear(),
                          ),
                        ),
                        for (final cat in categories)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              key: ValueKey('elements_category_$cat'),
                              label: Text(
                                cat == ReusableElement.defaultCategory
                                    ? l10n.elementsCategoryGeneral
                                    : cat,
                              ),
                              selected: selectedCategory == cat,
                              onSelected: (_) => ref
                                  .read(
                                    elementsSelectedCategoryProvider.notifier,
                                  )
                                  .select(cat),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

              const SizedBox(height: 8),
              Divider(height: 1, color: border),

              // Catalog body
              Expanded(
                child: filteredAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (err, _) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        '$err',
                        style: TextStyle(color: fgMuted),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                  data: (elements) {
                    final totalCount =
                        allElementsAsync.asData?.value.length ?? 0;
                    if (totalCount == 0) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(28),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.collections_bookmark_outlined,
                                size: 42,
                                color: fgMuted.withValues(alpha: 0.65),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                l10n.elementsEmptyTitle,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                l10n.elementsEmptyHint,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: fgMuted,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    if (elements.isEmpty) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            l10n.elementsNoSearchResults,
                            style: TextStyle(fontSize: 13.5, color: fgMuted),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      );
                    }

                    return LayoutBuilder(
                      builder: (context, constraints) {
                        final cols = constraints.maxWidth >= 540 ? 3 : 2;
                        return GridView.builder(
                          padding: const EdgeInsets.all(14),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: cols,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                                childAspectRatio: 0.92,
                              ),
                          itemCount: elements.length,
                          itemBuilder: (context, index) {
                            final element = elements[index];
                            return _ElementCard(
                              element: element,
                              isDark: isDark,
                              onTap: () => widget.onSelectElement(element),
                              onRename: () => _handleRename(element),
                              onDelete: () => _handleDelete(element),
                            );
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ElementCard extends StatelessWidget {
  const _ElementCard({
    required this.element,
    required this.isDark,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  final ReusableElement element;
  final bool isDark;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cardBg = isDark ? const Color(0xFF1B2331) : const Color(0xFFF8FAFC);
    final previewBg = isDark ? const Color(0xFF101620) : Colors.white;
    final border = isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0);
    final fgMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final categoryLabel = element.category == ReusableElement.defaultCategory
        ? l10n.elementsCategoryGeneral
        : element.category;

    return Semantics(
      container: true,
      button: true,
      label: element.title,
      child: Material(
        key: Key('element_card_${element.id}'),
        color: cardBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Vector thumbnail preview
              Expanded(
                child: Container(
                  margin: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                  decoration: BoxDecoration(
                    color: previewBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: border.withValues(alpha: 0.7)),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: RepaintBoundary(
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: _ElementPreviewPainter(
                          element: element,
                          isDarkPaper: isDark,
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // Metadata & actions
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 2, 6, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            element.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Semantics(
                          button: true,
                          label: l10n.elementsRenameAction,
                          child: Tooltip(
                            message: l10n.elementsRenameAction,
                            child: InkWell(
                              key: Key('element_rename_${element.id}'),
                              onTap: onRename,
                              borderRadius: BorderRadius.circular(6),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(
                                  Icons.edit_outlined,
                                  size: 15,
                                  color: fgMuted,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Semantics(
                          button: true,
                          label: l10n.elementsDeleteAction,
                          child: Tooltip(
                            message: l10n.elementsDeleteAction,
                            child: InkWell(
                              key: Key('element_delete_${element.id}'),
                              onTap: onDelete,
                              borderRadius: BorderRadius.circular(6),
                              child: const Padding(
                                padding: EdgeInsets.all(4),
                                child: Icon(
                                  Icons.delete_outline_rounded,
                                  size: 15,
                                  color: Color(0xFFF87171),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.primary
                                  .withValues(alpha: isDark ? 0.20 : 0.10),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              categoryLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            l10n.elementsCountSummary(
                              element.strokeCount,
                              element.objectCount,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10, color: fgMuted),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lightweight vector preview painter for a normalized [ReusableElement].
final class _ElementPreviewPainter extends CustomPainter {
  const _ElementPreviewPainter({
    required this.element,
    required this.isDarkPaper,
  });

  final ReusableElement element;
  final bool isDarkPaper;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const pad = 8.0;
    final availW = math.max(1.0, size.width - pad * 2);
    final availH = math.max(1.0, size.height - pad * 2);
    final srcW = math.max(1.0, element.width);
    final srcH = math.max(1.0, element.height);

    final scale = math.min(availW / srcW, availH / srcH);
    final drawW = srcW * scale;
    final drawH = srcH * scale;
    final dx = pad + (availW - drawW) * 0.5;
    final dy = pad + (availH - drawH) * 0.5;

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    final invScale = 1.0 / math.max(1e-4, scale);

    // 1. Simplified stroke preview (highlighters first, then pens).
    for (final pass in const <bool>[true, false]) {
      for (final stroke in element.strokes) {
        if (stroke.isEmpty || stroke.style.isHighlighter != pass) continue;
        final pts = stroke.points;
        final baseColor = Color(
          stroke.style.resolvedColorArgb(isDarkBackground: isDarkPaper),
        );
        final color = pass ? baseColor.withValues(alpha: 0.35) : baseColor;
        final width = math.max(stroke.style.baseWidth, 1.3 * invScale);

        if (pts.length == 1) {
          canvas.drawCircle(
            Offset(pts.first.x, pts.first.y),
            math.max(width * 0.5, 1.2 * invScale),
            Paint()..color = color,
          );
          continue;
        }
        final path = Path()..moveTo(pts.first.x, pts.first.y);
        final step = pts.length > 48 ? (pts.length / 48).ceil() : 1;
        for (var i = step; i < pts.length - 1; i += step) {
          path.lineTo(pts[i].x, pts[i].y);
        }
        path.lineTo(pts.last.x, pts.last.y);

        canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = width
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..isAntiAlias = true,
        );
      }
    }

    // 2. Simplified page object previews.
    for (final obj in element.objects) {
      final rect = Rect.fromLTWH(obj.x, obj.y, obj.width, obj.height);
      switch (obj) {
        case final ShapePageObject shape:
          ShapeVectorPainter.drawShapeObject(
            canvas,
            shape,
            bounds: rect,
            isDarkBackground: isDarkPaper,
            applyRotation: true,
          );
        case final StickyNotePageObject sticky:
          final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
          canvas.drawRRect(
            rrect,
            Paint()..color = Color(sticky.noteColor.fillArgb),
          );
          canvas.drawRRect(
            rrect,
            Paint()
              ..color = Color(sticky.noteColor.borderArgb)
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(1.2, 1.0 * invScale),
          );
        case final TextPageObject textObj:
          final textColor = Color(
            textObj.resolvedColorArgb(isDarkBackground: isDarkPaper),
          );
          final fill = textObj.backgroundColorValue != null
              ? Color(textObj.backgroundColorValue!)
              : textColor.withValues(alpha: 0.14);
          final border = textObj.borderColorValue != null
              ? Color(textObj.borderColorValue!)
              : textColor.withValues(alpha: 0.55);
          canvas.drawRect(rect, Paint()..color = fill);
          canvas.drawRect(
            rect,
            Paint()
              ..color = border
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(1.0, 0.9 * invScale),
          );
        case final EquationPageObject eq:
          final eqColor = Color(
            eq.resolvedColorArgb(isDarkBackground: isDarkPaper),
          );
          canvas.drawRect(
            rect,
            Paint()..color = eqColor.withValues(alpha: 0.14),
          );
          canvas.drawRect(
            rect,
            Paint()
              ..color = eqColor.withValues(alpha: 0.72)
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(1.0, 0.9 * invScale),
          );
        case ImagePageObject _:
          canvas.drawRect(
            rect,
            Paint()..color = const Color(0xFF0EA5E9).withValues(alpha: 0.22),
          );
          canvas.drawRect(
            rect,
            Paint()
              ..color = const Color(0xFF0284C7).withValues(alpha: 0.75)
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(1.0, 0.9 * invScale),
          );
        case final TapePageObject tape:
          final c = Color(tape.colorArgb);
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(6)),
            Paint()..color = c.withValues(alpha: tape.isRevealed ? 0.20 : 0.85),
          );
        case final InternalLinkPageObject link:
          final c = Color(link.colorArgb);
          final rr = RRect.fromRectAndRadius(rect, const Radius.circular(8));
          canvas.drawRRect(rr, Paint()..color = c.withValues(alpha: 0.22));
          canvas.drawRRect(
            rr,
            Paint()
              ..color = c
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(1.2, 1.0 * invScale),
          );
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ElementPreviewPainter oldDelegate) =>
      oldDelegate.element.id != element.id ||
      oldDelegate.element.updatedAt != element.updatedAt ||
      oldDelegate.isDarkPaper != isDarkPaper;
}
