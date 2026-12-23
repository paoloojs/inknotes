// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../domain/inkpack_import_models.dart';

/// Shows a dialog letting the user choose `skip`, `overwrite`, or
/// `importAsCopy` for each colliding notebook found in an `.inkpack` archive.
///
/// Returns a per-notebook policy map when confirmed, or `null` when cancelled.
Future<Map<String, InkpackCollisionPolicy>?> showInkpackCollisionDialog(
  BuildContext context, {
  required List<InkpackCollisionEntry> collisions,
}) {
  return showDialog<Map<String, InkpackCollisionPolicy>>(
    context: context,
    builder: (_) => InkpackCollisionDialog(collisions: collisions),
  );
}

/// Modal dialog presenting colliding `.inkpack` notebooks with per-item and
/// apply-to-all resolution actions (`skip`, `overwrite`, `importAsCopy`).
class InkpackCollisionDialog extends StatefulWidget {
  const InkpackCollisionDialog({super.key, required this.collisions});

  final List<InkpackCollisionEntry> collisions;

  @override
  State<InkpackCollisionDialog> createState() => _InkpackCollisionDialogState();
}

class _InkpackCollisionDialogState extends State<InkpackCollisionDialog> {
  late final Map<String, InkpackCollisionPolicy> _policies;

  @override
  void initState() {
    super.initState();
    _policies = <String, InkpackCollisionPolicy>{
      for (final entry in widget.collisions)
        entry.notebookId: InkpackCollisionPolicy.importAsCopy,
    };
  }

  void _applyAll(InkpackCollisionPolicy policy) {
    setState(() {
      for (final entry in widget.collisions) {
        _policies[entry.notebookId] = policy;
      }
    });
  }

  String _policyLabel(AppLocalizations l10n, InkpackCollisionPolicy policy) =>
      switch (policy) {
        InkpackCollisionPolicy.skip => l10n.inkpackCollisionActionSkip,
        InkpackCollisionPolicy.overwrite =>
          l10n.inkpackCollisionActionOverwrite,
        InkpackCollisionPolicy.importAsCopy => l10n.inkpackCollisionActionCopy,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = isDark
        ? const Color(0xFF2B3548)
        : const Color(0xFFE2E8F0);
    final mutedColor = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);

    return AlertDialog(
      key: const Key('inkpack_collision_dialog'),
      scrollable: true,
      title: Text(l10n.inkpackCollisionDialogTitle),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.inkpackCollisionDialogSubtitle(widget.collisions.length),
              style: theme.textTheme.bodyMedium,
            ),
            if (widget.collisions.length > 1) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    l10n.inkpackCollisionApplyAllLabel,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: mutedColor,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final policy in InkpackCollisionPolicy.values)
                          ActionChip(
                            key: Key('inkpack_apply_all_${policy.name}'),
                            label: Text(_policyLabel(l10n, policy)),
                            onPressed: () => _applyAll(policy),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            for (var index = 0; index < widget.collisions.length; index++) ...[
              if (index > 0) const SizedBox(height: 8),
              () {
                final entry = widget.collisions[index];
                final selected =
                    _policies[entry.notebookId] ??
                    InkpackCollisionPolicy.importAsCopy;
                return Container(
                  key: Key('inkpack_collision_row_${entry.notebookId}'),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    border: Border.all(color: borderColor),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.incomingTitle,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${l10n.inkpackCollisionIncomingMeta(entry.incomingPageCount)} · '
                        '${l10n.inkpackCollisionExistingMeta(entry.existingTitle, entry.existingPageCount)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mutedColor,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final policy in InkpackCollisionPolicy.values)
                            ChoiceChip(
                              key: Key(
                                'inkpack_choice_${entry.notebookId}_${policy.name}',
                              ),
                              label: Text(_policyLabel(l10n, policy)),
                              selected: selected == policy,
                              onSelected: (_) {
                                setState(() {
                                  _policies[entry.notebookId] = policy;
                                });
                              },
                            ),
                        ],
                      ),
                    ],
                  ),
                );
              }(),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('inkpack_collision_cancel_button'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('inkpack_collision_confirm_button'),
          onPressed: () => Navigator.of(context)
              .pop(Map<String, InkpackCollisionPolicy>.unmodifiable(_policies)),
          child: Text(l10n.inkpackCollisionConfirmButton),
        ),
      ],
    );
  }
}

/// Formats localized import result feedback accounting for skipped collisions.
String formatInkpackImportFeedback(
  AppLocalizations l10n,
  InkpackImportResult result,
) {
  if (result.skippedDueToCollisionCount > 0) {
    return l10n.syncImportSuccessWithSkipped(
      result.importedNotebooks.length,
      result.importedPagesCount,
      result.skippedDueToCollisionCount,
    );
  }
  return l10n.syncImportSuccess(
    result.importedNotebooks.length,
    result.importedPagesCount,
  );
}
