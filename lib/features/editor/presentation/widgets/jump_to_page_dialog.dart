// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../state/notebook_editor_controller.dart';

/// Opens a compact "Go to page N" dialog with range validation (`1..pageCount`).
Future<void> showJumpToPageDialog(
  BuildContext context, {
  required NotebookEditorController notebookController,
}) async {
  if (!notebookController.hasPages) return;
  final total = notebookController.pageCount;
  final initial = '${notebookController.currentPageIndex + 1}';

  await showDialog<void>(
    context: context,
    builder: (ctx) => _JumpToPageDialog(
      totalPages: total,
      initialValue: initial,
      onJump: (pageNumber) => notebookController.jumpToPageNumber(pageNumber),
    ),
  );
}

class _JumpToPageDialog extends StatefulWidget {
  const _JumpToPageDialog({
    required this.totalPages,
    required this.initialValue,
    required this.onJump,
  });

  final int totalPages;
  final String initialValue;
  final bool Function(int pageNumber) onJump;

  @override
  State<_JumpToPageDialog> createState() => _JumpToPageDialogState();
}

class _JumpToPageDialogState extends State<_JumpToPageDialog> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue)
      ..selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.initialValue.length,
      );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final l10n = AppLocalizations.of(context)!;
    final parsed = int.tryParse(_controller.text.trim());
    if (parsed == null || parsed < 1 || parsed > widget.totalPages) {
      setState(
        () => _errorText = l10n.jumpToPageInvalidError(widget.totalPages),
      );
      return;
    }
    if (widget.onJump(parsed)) {
      Navigator.of(context).pop();
    } else {
      setState(
        () => _errorText = l10n.jumpToPageInvalidError(widget.totalPages),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.jumpToPageTitle,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('jump_to_page_text_field'),
                controller: _controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: l10n.jumpToPageLabel(widget.totalPages),
                  errorText: _errorText,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) {
                  if (_errorText != null) {
                    setState(() => _errorText = null);
                  }
                },
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.commonCancel),
                  ),
                  FilledButton(
                    key: const Key('jump_to_page_confirm_button'),
                    onPressed: _submit,
                    child: Text(l10n.jumpToPageConfirm),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
