// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../../core/logging/local_log_service.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/domain/notebook.dart';
import '../../domain/page_objects.dart';
import '../../state/notebook_editor_controller.dart';
import 'page_objects/internal_link_color_picker.dart';

export 'page_objects/internal_link_color_picker.dart'
    show CreateInternalLinkResult;

/// Shows a modal dialog for creating or editing an [InternalLinkPageObject].
Future<CreateInternalLinkResult?> showCreateInternalLinkDialog(
  BuildContext context, {
  required NotebookEditorController notebookController,
  LibraryRepository? repository,
  InternalLinkPageObject? initialLink,
}) {
  return showDialog<CreateInternalLinkResult>(
    context: context,
    builder: (_) => CreateInternalLinkDialog(
      notebookController: notebookController,
      repository: repository,
      initialLink: initialLink,
    ),
  );
}

final class _TargetPageOption {
  const _TargetPageOption({
    required this.pageId,
    required this.pageIndex,
    this.outlineTitle,
  });

  final String pageId;
  final int pageIndex;
  final String? outlineTitle;
}

/// Dialog for creating a new [InternalLinkPageObject] or editing an existing
/// one, supporting both same-notebook and cross-notebook local destinations.
class CreateInternalLinkDialog extends StatefulWidget {
  const CreateInternalLinkDialog({
    super.key = const Key('create_internal_link_dialog'),
    required this.notebookController,
    this.repository,
    this.initialLink,
  });

  final NotebookEditorController notebookController;
  final LibraryRepository? repository;
  final InternalLinkPageObject? initialLink;

  @override
  State<CreateInternalLinkDialog> createState() =>
      _CreateInternalLinkDialogState();
}

class _CreateInternalLinkDialogState extends State<CreateInternalLinkDialog> {
  static const String _currentNotebookSentinel = '__current_notebook__';

  late final TextEditingController _labelController;
  late int _selectedColorArgb;

  String _selectedNotebookKey = _currentNotebookSentinel;
  List<Notebook> _otherNotebooks = const <Notebook>[];
  List<_TargetPageOption> _pageOptions = const <_TargetPageOption>[];
  String? _selectedPageId;
  bool _loadingPages = false;
  int _loadGeneration = 0;

  bool get _isEditing => widget.initialLink != null;
  bool get _isCurrentNotebookSelected =>
      _selectedNotebookKey == _currentNotebookSentinel;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialLink;
    _labelController = TextEditingController(text: initial?.label ?? '');
    _selectedColorArgb =
        initial?.colorArgb ?? InternalLinkPageObject.defaultColorArgb;

    final initialIsSameNotebook =
        initial == null ||
        initial.isSameNotebook(widget.notebookController.notebookId);
    if (widget.repository != null &&
        !initialIsSameNotebook &&
        initial.targetNotebookId != null) {
      _selectedNotebookKey = initial.targetNotebookId!;
    } else {
      _selectedNotebookKey = _currentNotebookSentinel;
    }
    if (_isCurrentNotebookSelected) {
      _loadCurrentNotebookPages(
        preferredPageId: initialIsSameNotebook ? initial?.targetPageId : null,
        preferredPageIndex: initialIsSameNotebook
            ? initial?.targetPageIndex
            : null,
      );
    }
    if (widget.repository != null) {
      unawaited(_loadRemoteNotebooksAndPages());
    }
  }

  @override
  void dispose() {
    _labelController.dispose();
    super.dispose();
  }

  void _loadCurrentNotebookPages({
    String? preferredPageId,
    int? preferredPageIndex,
  }) {
    final pages = widget.notebookController.pages;
    final options = <_TargetPageOption>[
      for (var i = 0; i < pages.length; i++)
        _TargetPageOption(
          pageId: pages[i].id,
          pageIndex: i,
          outlineTitle: pages[i].outlineTitle,
        ),
    ];
    _pageOptions = options;
    _selectedPageId = _pickInitialPageId(
      options,
      preferredPageId: preferredPageId,
      preferredPageIndex: preferredPageIndex,
      preferOtherThanCurrent: !_isEditing && pages.length > 1,
    );
  }

  String? _pickInitialPageId(
    List<_TargetPageOption> options, {
    String? preferredPageId,
    int? preferredPageIndex,
    bool preferOtherThanCurrent = false,
  }) {
    if (options.isEmpty) return null;
    if (preferredPageId != null && preferredPageId.isNotEmpty) {
      for (final opt in options) {
        if (opt.pageId == preferredPageId) return opt.pageId;
      }
    }
    if (preferredPageIndex != null &&
        preferredPageIndex >= 0 &&
        preferredPageIndex < options.length) {
      return options[preferredPageIndex].pageId;
    }
    if (preferOtherThanCurrent && options.length > 1) {
      final currentIdx = widget.notebookController.currentPageIndex;
      final nextIdx = (currentIdx + 1) % options.length;
      return options[nextIdx].pageId;
    }
    return options.first.pageId;
  }

  Future<void> _loadRemoteNotebooksAndPages() async {
    final repo = widget.repository;
    if (repo == null) return;
    try {
      final all = await repo.getAllActiveNotebooks();
      if (!mounted) return;
      final currentNbId = widget.notebookController.notebookId;
      final others = all
          .where((nb) => nb.id != currentNbId)
          .toList(growable: false);
      setState(() {
        _otherNotebooks = others;
        if (!_isCurrentNotebookSelected &&
            others.every((nb) => nb.id != _selectedNotebookKey)) {
          _selectedNotebookKey = _currentNotebookSentinel;
          _loadCurrentNotebookPages();
        }
      });
      if (!_isCurrentNotebookSelected) {
        await _loadRemotePagesForNotebook(
          _selectedNotebookKey,
          preferredPageId: widget.initialLink?.targetPageId,
          preferredPageIndex: widget.initialLink?.targetPageIndex,
        );
      }
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'CreateInternalLinkDialog._loadRemoteNotebooksAndPages',
      );
      if (!mounted) return;
      if (!_isCurrentNotebookSelected || _pageOptions.isEmpty) {
        setState(() {
          _selectedNotebookKey = _currentNotebookSentinel;
          _loadingPages = false;
          _loadCurrentNotebookPages();
        });
      }
    }
  }

  bool _isStaleLoad(int gen, String notebookId) =>
      !mounted || gen != _loadGeneration || _selectedNotebookKey != notebookId;

  Future<void> _loadRemotePagesForNotebook(
    String notebookId, {
    String? preferredPageId,
    int? preferredPageIndex,
  }) async {
    final repo = widget.repository;
    if (repo == null) return;
    final gen = ++_loadGeneration;
    setState(() {
      _loadingPages = true;
      _pageOptions = const <_TargetPageOption>[];
      _selectedPageId = null;
    });
    try {
      final records = await repo.getActivePages(notebookId);
      if (_isStaleLoad(gen, notebookId)) return;
      final options = <_TargetPageOption>[
        for (var i = 0; i < records.length; i++)
          _TargetPageOption(pageId: records[i].id, pageIndex: i),
      ];
      setState(() {
        _loadingPages = false;
        _pageOptions = options;
        _selectedPageId = _pickInitialPageId(
          options,
          preferredPageId: preferredPageId,
          preferredPageIndex: preferredPageIndex,
        );
      });
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'CreateInternalLinkDialog._loadRemotePagesForNotebook',
      );
      if (_isStaleLoad(gen, notebookId)) return;
      setState(() {
        _loadingPages = false;
        _pageOptions = const <_TargetPageOption>[];
        _selectedPageId = null;
      });
    }
  }

  void _onNotebookChanged(String? nextKey) {
    if (nextKey == null || nextKey == _selectedNotebookKey) return;
    if (nextKey == _currentNotebookSentinel) {
      ++_loadGeneration;
      setState(() {
        _selectedNotebookKey = nextKey;
        _loadingPages = false;
        _loadCurrentNotebookPages();
      });
    } else {
      setState(() => _selectedNotebookKey = nextKey);
      unawaited(_loadRemotePagesForNotebook(nextKey));
    }
  }

  _TargetPageOption? get _selectedPageOption {
    final id = _selectedPageId;
    if (id == null) return null;
    for (final opt in _pageOptions) {
      if (opt.pageId == id) return opt;
    }
    return null;
  }

  void _submit(AppLocalizations l10n) {
    final pageOpt = _selectedPageOption;
    if (pageOpt == null) return;

    final rawLabel = _labelController.text.trim();
    final label = rawLabel.isNotEmpty
        ? rawLabel
        : l10n.internalLinkDefaultLabel(pageOpt.pageIndex + 1);

    String? targetNotebookId;
    String? targetNotebookTitle;
    if (!_isCurrentNotebookSelected) {
      targetNotebookId = _selectedNotebookKey;
      for (final nb in _otherNotebooks) {
        if (nb.id == _selectedNotebookKey) {
          targetNotebookTitle = nb.title;
          break;
        }
      }
    }

    Navigator.of(context).pop(
      CreateInternalLinkResult(
        targetNotebookId: targetNotebookId,
        targetNotebookTitle: targetNotebookTitle,
        targetPageId: pageOpt.pageId,
        targetPageIndex: pageOpt.pageIndex,
        label: label,
        colorArgb: _selectedColorArgb,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final canSubmit = !_loadingPages && _selectedPageOption != null;

    final notebookItems = <DropdownMenuItem<String>>[
      DropdownMenuItem<String>(
        value: _currentNotebookSentinel,
        child: Text(
          l10n.internalLinkCurrentNotebookOption,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      for (final nb in _otherNotebooks)
        DropdownMenuItem<String>(
          value: nb.id,
          child: Text(nb.title, overflow: TextOverflow.ellipsis),
        ),
    ];

    final effectiveNotebookValue =
        notebookItems.any((i) => i.value == _selectedNotebookKey)
        ? _selectedNotebookKey
        : _currentNotebookSentinel;
    final pageItems = <DropdownMenuItem<String>>[
      for (final opt in _pageOptions)
        DropdownMenuItem<String>(
          value: opt.pageId,
          child: Text(
            opt.outlineTitle != null && opt.outlineTitle!.trim().isNotEmpty
                ? l10n.internalLinkPageOptionWithTitle(
                    opt.pageIndex + 1,
                    opt.outlineTitle!.trim(),
                  )
                : l10n.internalLinkPageOption(opt.pageIndex + 1),
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];
    final effectivePageValue = pageItems.any((i) => i.value == _selectedPageId)
        ? _selectedPageId
        : (pageItems.isNotEmpty ? pageItems.first.value : null);

    return AlertDialog(
      title: Text(
        _isEditing ? l10n.internalLinkEditTitle : l10n.internalLinkCreateTitle,
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Target notebook selector
              InputDecorator(
                decoration: InputDecoration(
                  labelText: l10n.internalLinkTargetNotebookField,
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    key: const Key('internal_link_notebook_dropdown'),
                    isExpanded: true,
                    value: effectiveNotebookValue,
                    items: notebookItems,
                    onChanged: _onNotebookChanged,
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Target page selector
              InputDecorator(
                decoration: InputDecoration(
                  labelText: l10n.internalLinkTargetPageField,
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                ),
                child: _loadingPages
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    : DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          key: const Key('internal_link_page_dropdown'),
                          isExpanded: true,
                          value: effectivePageValue,
                          items: pageItems,
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _selectedPageId = value);
                            }
                          },
                        ),
                      ),
              ),
              const SizedBox(height: 12),

              // Display label field
              TextField(
                key: const Key('internal_link_label_field'),
                controller: _labelController,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: l10n.internalLinkLabelField,
                  hintText: l10n.internalLinkLabelHint,
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _submit(l10n),
              ),
              const SizedBox(height: 14),

              // Badge accent color swatches + custom HSV color wheel
              Text(
                l10n.internalLinkColorLabel,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              InternalLinkColorPickerRow(
                selectedColorArgb: _selectedColorArgb,
                onSelectColor: (argb) =>
                    setState(() => _selectedColorArgb = argb),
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
        Semantics(
          button: true,
          enabled: canSubmit,
          label: _isEditing
              ? l10n.internalLinkSaveAction
              : l10n.internalLinkInsertAction,
          child: FilledButton(
            key: const Key('internal_link_confirm_button'),
            onPressed: canSubmit ? () => _submit(l10n) : null,
            child: Text(
              _isEditing
                  ? l10n.internalLinkSaveAction
                  : l10n.internalLinkInsertAction,
            ),
          ),
        ),
      ],
    );
  }
}
