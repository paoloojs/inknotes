// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/logging/local_log_service.dart';
import '../../../../l10n/app_localizations.dart';
import '../../domain/notebook_navigation.dart';
import '../../state/notebook_editor_controller.dart';

/// Floating in-notebook async search panel covering manual outline titles,
/// text boxes, sticky notes, equations, internal links, and embedded PDF text
/// without shifting the toolbar, hydrating unvisited `.ink` payloads, or
/// triggering canvas rebuilds.
class NotebookSearchBar extends StatefulWidget {
  const NotebookSearchBar({
    super.key,
    required this.notebookController,
    required this.searchService,
    required this.onSelectResult,
    required this.onClose,
  });

  final NotebookEditorController notebookController;
  final NotebookSearchService searchService;
  final ValueChanged<NotebookSearchResult> onSelectResult;
  final VoidCallback onClose;

  @override
  State<NotebookSearchBar> createState() => _NotebookSearchBarState();
}

class _NotebookSearchBarState extends State<NotebookSearchBar> {
  final TextEditingController _queryController = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  Timer? _debounce;
  int _generation = 0;
  bool _isSearching = false;
  String? _lastSearchedQuery;
  List<NotebookSearchResult> _results = const <NotebookSearchResult>[];
  int _activeIndex = -1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _generation++;
    _queryController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _generation++;
      _lastSearchedQuery = null;
      setState(() {
        _isSearching = false;
        _results = const <NotebookSearchResult>[];
        _activeIndex = -1;
      });
      return;
    }

    setState(() => _isSearching = true);
    _debounce = Timer(const Duration(milliseconds: 160), () {
      unawaited(_runSearch(trimmed));
    });
  }

  Future<void> _runSearch(String query) async {
    final myGen = ++_generation;
    try {
      final found = await widget.searchService.search(
        notebook: widget.notebookController,
        query: query,
        isCancelled: () => !mounted || myGen != _generation,
      );
      if (!mounted || myGen != _generation) return;
      _lastSearchedQuery = query;
      setState(() {
        _isSearching = false;
        _results = found;
        _activeIndex = found.isNotEmpty ? 0 : -1;
      });
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'NotebookSearchBar._runSearch',
      );
      if (!mounted || myGen != _generation) return;
      setState(() {
        _isSearching = false;
        _results = const <NotebookSearchResult>[];
        _activeIndex = -1;
      });
    } finally {
      if (mounted && myGen == _generation && _isSearching) {
        setState(() => _isSearching = false);
      }
    }
  }

  void _stepResult(int delta) {
    if (_results.isEmpty) return;
    final next = _activeIndex == -1
        ? 0
        : (_activeIndex + delta) % _results.length;
    setState(() => _activeIndex = next);
    widget.onSelectResult(_results[next]);
  }

  void _selectIndex(int index) {
    if (index < 0 || index >= _results.length) return;
    setState(() => _activeIndex = index);
    widget.onSelectResult(_results[index]);
  }

  String _kindLabel(AppLocalizations l10n, NotebookSearchMatchKind kind) =>
      switch (kind) {
        NotebookSearchMatchKind.outlineTitle => l10n.searchMatchKindOutline,
        NotebookSearchMatchKind.textBox => l10n.searchMatchKindText,
        NotebookSearchMatchKind.stickyNote => l10n.searchMatchKindSticky,
        NotebookSearchMatchKind.pdfText => l10n.searchMatchKindPdf,
      };

  IconData _kindIcon(NotebookSearchMatchKind kind) => switch (kind) {
    NotebookSearchMatchKind.outlineTitle => Icons.label_outline_rounded,
    NotebookSearchMatchKind.textBox => Icons.text_fields_rounded,
    NotebookSearchMatchKind.stickyNote => Icons.sticky_note_2_outlined,
    NotebookSearchMatchKind.pdfText => Icons.picture_as_pdf_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? const Color(0xFF181F2B).withValues(alpha: 0.97)
        : Colors.white.withValues(alpha: 0.97);
    final border = isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0);
    final fg = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final hasQuery = _queryController.text.trim().isNotEmpty;

    return Focus(
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          widget.onClose();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 372),
        child: Material(
          key: const Key('notebook_search_overlay'),
          color: bg,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 18, color: muted),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        key: const Key('notebook_search_text_field'),
                        controller: _queryController,
                        focusNode: _focusNode,
                        style: TextStyle(fontSize: 13, color: fg),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: l10n.searchNotebookHint,
                          hintStyle: TextStyle(fontSize: 13, color: muted),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 6,
                          ),
                        ),
                        onChanged: _onQueryChanged,
                        onSubmitted: (_) {
                          _debounce?.cancel();
                          final trimmed = _queryController.text.trim();
                          if (trimmed.isEmpty) return;
                          if (trimmed == _lastSearchedQuery &&
                              !_isSearching &&
                              _results.isNotEmpty) {
                            _stepResult(1);
                          } else {
                            setState(() => _isSearching = true);
                            unawaited(_runSearch(trimmed));
                          }
                        },
                      ),
                    ),
                    if (_isSearching)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    else if (hasQuery)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          _results.isEmpty
                              ? l10n.searchNoResults
                              : l10n.searchResultsCount(
                                  _activeIndex + 1,
                                  _results.length,
                                ),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    IconButton(
                      key: const Key('notebook_search_prev_button'),
                      onPressed: _results.isEmpty
                          ? null
                          : () => _stepResult(-1),
                      tooltip: l10n.searchPreviousTooltip,
                      icon: const Icon(
                        Icons.keyboard_arrow_up_rounded,
                        size: 18,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    IconButton(
                      key: const Key('notebook_search_next_button'),
                      onPressed: _results.isEmpty ? null : () => _stepResult(1),
                      tooltip: l10n.searchNextTooltip,
                      icon: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 18,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    IconButton(
                      key: const Key('notebook_search_close_button'),
                      onPressed: widget.onClose,
                      tooltip: l10n.searchCloseTooltip,
                      icon: const Icon(Icons.close_rounded, size: 18),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
              if (_results.isNotEmpty) ...[
                Divider(height: 1, color: border),
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: _results.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        color: border.withValues(alpha: 0.5),
                      ),
                      itemBuilder: (context, index) {
                        final r = _results[index];
                        final selected = index == _activeIndex;
                        final rowBg = selected
                            ? (isDark
                                  ? const Color(0xFF1E3A5F)
                                        .withValues(alpha: 0.65)
                                  : const Color(0xFFEFF6FF))
                            : Colors.transparent;
                        return Material(
                          color: rowBg,
                          child: InkWell(
                            key: ValueKey('search_result_$index'),
                            onTap: () => _selectIndex(index),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    _kindIcon(r.kind),
                                    size: 15,
                                    color: muted,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        _HighlightedSnippet(
                                          snippet: r.snippet,
                                          matchStart: r.matchStart,
                                          matchLength: r.matchLength,
                                          textColor: fg,
                                          isDark: isDark,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          _kindLabel(l10n, r.kind),
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? const Color(0xFF2563EB)
                                          : (isDark
                                                ? const Color(0xFF222B3B)
                                                : const Color(0xFFF1F5F9)),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      l10n.searchPageBadge(r.pageIndex + 1),
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: selected ? Colors.white : muted,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _HighlightedSnippet extends StatelessWidget {
  const _HighlightedSnippet({
    required this.snippet,
    required this.matchStart,
    required this.matchLength,
    required this.textColor,
    required this.isDark,
  });

  final String snippet;
  final int matchStart;
  final int matchLength;
  final Color textColor;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final safeStart = matchStart.clamp(0, snippet.length);
    final safeEnd = (safeStart + matchLength).clamp(safeStart, snippet.length);
    final highlightBg = isDark
        ? const Color(0xFF92400E).withValues(alpha: 0.7)
        : const Color(0xFFFEF08A);

    return RichText(
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: TextStyle(fontSize: 12, color: textColor),
        children: [
          if (safeStart > 0) TextSpan(text: snippet.substring(0, safeStart)),
          if (safeEnd > safeStart)
            TextSpan(
              text: snippet.substring(safeStart, safeEnd),
              style: TextStyle(
                fontWeight: FontWeight.w700,
                backgroundColor: highlightBg,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
          if (safeEnd < snippet.length)
            TextSpan(text: snippet.substring(safeEnd)),
        ],
      ),
    );
  }
}
