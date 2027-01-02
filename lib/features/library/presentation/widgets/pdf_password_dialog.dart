// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';

/// Displays a modal dialog prompting the user for a password to unlock an
/// encrypted PDF document.
///
/// Returns the entered password (preserving whitespace verbatim) or `null` if
/// the user cancels or dismisses the dialog.
Future<String?> showPdfPasswordDialog(
  BuildContext context, {
  required String documentTitle,
  bool isRetry = false,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) =>
        PdfPasswordDialog(documentTitle: documentTitle, isRetry: isRetry),
  );
}

/// Modal dialog that requests a password for an encrypted PDF document.
class PdfPasswordDialog extends StatefulWidget {
  const PdfPasswordDialog({
    super.key,
    required this.documentTitle,
    this.isRetry = false,
  });

  final String documentTitle;
  final bool isRetry;

  @override
  State<PdfPasswordDialog> createState() => _PdfPasswordDialogState();
}

class _PdfPasswordDialogState extends State<PdfPasswordDialog> {
  late final TextEditingController _controller;
  bool _obscureText = true;
  late bool _showRetryError;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
    _showRetryError = widget.isRetry;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final password = _controller.text;
    if (password.isEmpty) return;
    Navigator.of(context).pop<String>(password);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final errorText = _showRetryError ? l10n.pdfPasswordIncorrectError : null;

    return AlertDialog(
      scrollable: true,
      title: Row(
        children: [
          const Icon(Icons.lock_outline_rounded),
          const SizedBox(width: 10),
          Flexible(child: Text(l10n.pdfPasswordDialogTitle)),
        ],
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.pdfPasswordDialogMessage(widget.documentTitle)),
            const SizedBox(height: 16),
            TextField(
              key: const Key('pdf_password_input'),
              controller: _controller,
              autofocus: true,
              obscureText: _obscureText,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.done,
              onChanged: (_) {
                setState(() {
                  if (_showRetryError) {
                    _showRetryError = false;
                  }
                });
              },
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: l10n.pdfPasswordFieldLabel,
                hintText: l10n.pdfPasswordFieldHint,
                errorText: errorText,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  key: const Key('pdf_password_visibility_toggle'),
                  tooltip: _obscureText
                      ? l10n.pdfPasswordShowTooltip
                      : l10n.pdfPasswordHideTooltip,
                  icon: Icon(
                    _obscureText
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () => setState(() => _obscureText = !_obscureText),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('pdf_password_cancel'),
          onPressed: () => Navigator.of(context).pop<String?>(null),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('pdf_password_submit'),
          onPressed: _controller.text.isEmpty ? null : _submit,
          child: Text(l10n.pdfPasswordUnlockAction),
        ),
      ],
    );
  }
}
