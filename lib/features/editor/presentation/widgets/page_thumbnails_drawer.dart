import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';
import '../../domain/page_objects.dart';
import '../../rendering/page_canvas_painters.dart';
import '../../rendering/paper_template_painter.dart';
import '../../rendering/pdf_page_layer.dart';
import '../../state/notebook_editor_controller.dart';
import 'page_objects_layer.dart';

/// Actions available from both the thumbnail `...` menu and the active page `...` menu.
enum PageMenuAction {
  addBefore,
  addAfter,
  duplicate,
  rotate90,
  toggleBookmark,
  editTemplate,
  exportSinglePdf,
  toggleScrollDirection,
  delete,
}

/// Collapsible side panel / drawer displaying live miniatures of all pages in
/// the current notebook, with a Bookmark filter and a full `...` page menu.
class PageThumbnailsDrawer extends StatefulWidget {
  const PageThumbnailsDrawer({
    super.key,
    required this.notebookController,
    required this.resolveImageFile,
    required this.onImportPdf,
    required this.onEditPageTemplate,
    required this.onExportSinglePagePdf,
    required this.onClose,
  });

  final NotebookEditorController notebookController;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final VoidCallback onImportPdf;
  final ValueChanged<int> onEditPageTemplate;
  final ValueChanged<int> onExportSinglePagePdf;
  final VoidCallback onClose;

  @override
  State<PageThumbnailsDrawer> createState() => _PageThumbnailsDrawerState();
}

class _PageThumbnailsDrawerState extends State<PageThumbnailsDrawer> {
  bool _bookmarksOnly = false;

  void _handlePageAction(PageMenuAction action, int pageIndex) {
    final ctrl = widget.notebookController;
    switch (action) {
      case PageMenuAction.addBefore:
        ctrl.addPageBefore(pageIndex);
      case PageMenuAction.addAfter:
        ctrl.addPageAfter(pageIndex);
      case PageMenuAction.duplicate:
        unawaited(ctrl.duplicatePageAsync(pageIndex));
      case PageMenuAction.rotate90:
        ctrl.rotatePage90(pageIndex);
      case PageMenuAction.toggleBookmark:
        ctrl.toggleBookmark(pageIndex);
      case PageMenuAction.editTemplate:
        widget.onEditPageTemplate(pageIndex);
      case PageMenuAction.exportSinglePdf:
        widget.onExportSinglePagePdf(pageIndex);
      case PageMenuAction.toggleScrollDirection:
        break;
      case PageMenuAction.delete:
        ctrl.deletePage(pageIndex);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: widget.notebookController,
      builder: (context, _) {
        final allPages = widget.notebookController.pages;
        final activeIndex = widget.notebookController.currentPageIndex;
        final bookmarkedCount = widget.notebookController.bookmarkedCount;

        final visibleIndices = <int>[
          for (var i = 0; i < allPages.length; i++)
            if (!_bookmarksOnly || allPages[i].isBookmarked) i,
        ];

        final isDark = Theme.of(context).brightness == Brightness.dark;
        final drawerBg =
            isDark ? const Color(0xFF141923) : const Color(0xFFF8FAFC);
        final borderColor =
            isDark ? const Color(0xFF263042) : const Color(0xFFE2E8F0);
        final titleColor =
            isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
        final subColor =
            isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

        return Container(
          width: 244,
          decoration: BoxDecoration(
            color: drawerBg,
            border: Border(
              right: BorderSide(color: borderColor),
            ),
          ),
          child: Column(
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 8, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.collections_bookmark_outlined,
                      size: 18,
                      color: subColor,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.notebookController.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: titleColor,
                            ),
                          ),
                          Text(
                            l10n.thumbnailsPageCount(allPages.length),
                            style: TextStyle(
                              fontSize: 11,
                              color: subColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: widget.onClose,
                      tooltip: l10n.thumbnailsCloseTooltip,
                      icon: const Icon(Icons.close_rounded, size: 18),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),

              // Filter: All vs Bookmarked pages
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: _DrawerFilterChip(
                        label: l10n.thumbnailsFilterAll,
                        selected: !_bookmarksOnly,
                        isDark: isDark,
                        onTap: () => setState(() => _bookmarksOnly = false),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _DrawerFilterChip(
                        label: l10n.thumbnailsFilterBookmarks(bookmarkedCount),
                        icon: Icons.bookmark_rounded,
                        selected: _bookmarksOnly,
                        isDark: isDark,
                        onTap: () => setState(() => _bookmarksOnly = true),
                      ),
                    ),
                  ],
                ),
              ),

              // Quick action buttons
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () =>
                            widget.notebookController.addBlankPage(),
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: Text(
                          l10n.thumbnailsAddPageBtn,
                          style: const TextStyle(fontSize: 12),
                        ),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: widget.notebookController.isImportingPdf
                            ? null
                            : widget.onImportPdf,
                        icon: const Icon(
                          Icons.picture_as_pdf_outlined,
                          size: 15,
                        ),
                        label: Text(
                          l10n.commonPdf,
                          style: const TextStyle(fontSize: 12),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              Divider(height: 1, color: borderColor),

              // Scrollable page thumbnail list
              Expanded(
                child: visibleIndices.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.bookmark_border_rounded,
                                size: 32,
                                color: subColor,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                l10n.thumbnailsNoBookmarks,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: subColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(12),
                        itemCount: visibleIndices.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (context, listPos) {
                          final realIndex = visibleIndices[listPos];
                          final page = allPages[realIndex];
                          if (!page.isHydrated) {
                            unawaited(
                              widget.notebookController.ensurePageLoaded(
                                realIndex,
                              ),
                            );
                          }
                          return _PageThumbnailTile(
                            key: ValueKey('thumb_${page.id}'),
                            page: page,
                            pageIndex: realIndex,
                            isSelected: realIndex == activeIndex,
                            canDelete:
                                allPages.length > 1 || !page.isUntouchedStarter,
                            resolveImageFile: widget.resolveImageFile,
                            onSelect: () =>
                                widget.notebookController.selectPage(realIndex),
                            onAction: (action) =>
                                _handlePageAction(action, realIndex),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DrawerFilterChip extends StatelessWidget {
  const _DrawerFilterChip({
    required this.label,
    required this.selected,
    required this.isDark,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? const Color(0xFF2563EB)
        : (isDark ? const Color(0xFF1F2736) : const Color(0xFFE2E8F0));
    final fg = selected
        ? Colors.white
        : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155));

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: selected ? Colors.amber : fg),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PageThumbnailTile extends StatelessWidget {
  const _PageThumbnailTile({
    super.key,
    required this.page,
    required this.pageIndex,
    required this.isSelected,
    required this.canDelete,
    required this.resolveImageFile,
    required this.onSelect,
    required this.onAction,
  });

  final EditorPageSession page;
  final int pageIndex;
  final bool isSelected;
  final bool canDelete;
  final Future<File?> Function(ImagePageObject img) resolveImageFile;
  final VoidCallback onSelect;
  final ValueChanged<PageMenuAction> onAction;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final aspectRatio = (page.visualWidth / page.visualHeight).clamp(0.45, 2.0);
    final pageSize = Size(page.width, page.height);

    return GestureDetector(
      onTap: onSelect,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: isSelected
                  ? const Color(0xFFDBEAFE)
                  : const Color(0xFFE2E8F0).withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected
                    ? const Color(0xFF2563EB)
                    : const Color(0xFFCBD5E1),
                width: isSelected ? 2.0 : 1.0,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: AspectRatio(
                aspectRatio: aspectRatio,
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: RotatedBox(
                    quarterTurns: page.rotationQuarterTurns % 4,
                    child: SizedBox(
                      width: pageSize.width,
                      height: pageSize.height,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (page.hasPdf)
                            PdfPageLayer(
                              key: ValueKey('thumb_pdf_${page.id}'),
                              document: page.pdfDocument!,
                              pageNumber: page.pdfPageNumber!,
                              pageWidth: page.width,
                              pageHeight: page.height,
                              isThumbnail: true,
                            ),
                          if (!page.hasPdf ||
                              page.template != PaperTemplate.blank)
                            CustomPaint(
                              size: pageSize,
                              painter: PaperTemplatePainter(
                                style: page.style,
                                drawPaperFill: !page.hasPdf,
                              ),
                            ),
                          PageImageRasterLayer(
                            page: page,
                            resolveImageFile: resolveImageFile,
                          ),
                          CustomPaint(
                            size: pageSize,
                            painter: CommittedInkPainter(
                              controller: page.canvasController,
                              isDarkBackground: page.isDarkBackground,
                            ),
                          ),
                          PageObjectsLayer(
                            page: page,
                            selectedObjectId: null,
                            interactive: false,
                            isThumbnail: true,
                            renderImageRasters: false,
                            resolveImageFile: resolveImageFile,
                            onSelectObject: (_) {},
                            onUpdateObject: (_) {},
                            onDeleteObject: (_) {},
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: isSelected
                      ? const Color(0xFF2563EB)
                      : const Color(0xFFE2E8F0),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${pageIndex + 1}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isSelected ? Colors.white : const Color(0xFF334155),
                  ),
                ),
              ),
              if (page.isBookmarked) ...[
                const SizedBox(width: 5),
                const Icon(
                  Icons.bookmark_rounded,
                  size: 15,
                  color: Color(0xFFF59E0B),
                ),
              ],
              if (page.hasPdf) ...[
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    l10n.commonPdf,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                ),
              ],
              const Spacer(),
              PopupMenuButton<PageMenuAction>(
                tooltip: l10n.pageMenuTileTooltip(pageIndex + 1),
                icon: const Icon(
                  Icons.more_horiz_rounded,
                  size: 18,
                  color: Color(0xFF64748B),
                ),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 210),
                onSelected: onAction,
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: PageMenuAction.addBefore,
                    child: _MenuRow(
                      icon: Icons.first_page_rounded,
                      label: l10n.pageMenuAddBefore,
                    ),
                  ),
                  PopupMenuItem(
                    value: PageMenuAction.addAfter,
                    child: _MenuRow(
                      icon: Icons.last_page_rounded,
                      label: l10n.pageMenuAddAfter,
                    ),
                  ),
                  PopupMenuItem(
                    value: PageMenuAction.duplicate,
                    child: _MenuRow(
                      icon: Icons.copy_rounded,
                      label: l10n.pageMenuDuplicate,
                    ),
                  ),
                  PopupMenuItem(
                    value: PageMenuAction.rotate90,
                    child: _MenuRow(
                      icon: Icons.rotate_right_rounded,
                      label: l10n.pageMenuRotate90,
                    ),
                  ),
                  PopupMenuItem(
                    value: PageMenuAction.toggleBookmark,
                    child: _MenuRow(
                      icon: page.isBookmarked
                          ? Icons.bookmark_remove_rounded
                          : Icons.bookmark_add_outlined,
                      label: page.isBookmarked
                          ? l10n.pageMenuRemoveBookmark
                          : l10n.pageMenuAddBookmark,
                    ),
                  ),
                  PopupMenuItem(
                    value: PageMenuAction.editTemplate,
                    child: _MenuRow(
                      icon: Icons.grid_on_rounded,
                      label: l10n.pageMenuEditTemplate,
                    ),
                  ),
                  PopupMenuItem(
                    value: PageMenuAction.exportSinglePdf,
                    child: _MenuRow(
                      icon: Icons.picture_as_pdf_outlined,
                      label: l10n.pageMenuExportSinglePdf,
                    ),
                  ),
                  if (canDelete) ...[
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: PageMenuAction.delete,
                      child: _MenuRow(
                        icon: Icons.delete_outline_rounded,
                        label: l10n.pageMenuDelete,
                        color: const Color(0xFFEF4444),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.label,
    this.color,
  });

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(fontSize: 13, color: color),
        ),
      ],
    );
  }
}
