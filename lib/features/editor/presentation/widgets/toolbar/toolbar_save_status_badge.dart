// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../state/notebook_editor_controller.dart';

/// Discreet fixed-size micro-indicator showing live debounced autosave status
/// (`Saving…` / `Saved` / clickable `Error + Retry`) driven by its own
/// [ValueListenable] so it never rebuilds the canvas or triggers layout reflow
/// during normal `idle` / `saving` / `saved` transitions.
class ToolbarSaveStatusBadge extends StatelessWidget {
  const ToolbarSaveStatusBadge({
    super.key,
    required this.saveStatus,
    required this.isDark,
    this.onRetry,
  });

  static const double fixedWidth = 112.0;
  static const double fixedHeight = 28.0;

  final ValueListenable<NotebookSaveStatus> saveStatus;
  final bool isDark;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final savingColor = isDark
        ? const Color(0xFF93C5FD)
        : const Color(0xFF2563EB);
    final savedColor = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);
    final pillBg = isDark
        ? const Color(0xFF181F2B).withValues(alpha: 0.90)
        : Colors.white.withValues(alpha: 0.90);
    final pillBorder = isDark
        ? const Color(0xFF2B3548)
        : const Color(0xFFE2E8F0);
    final errorBg = isDark
        ? const Color(0xFF3F161B).withValues(alpha: 0.96)
        : const Color(0xFFFEF2F2).withValues(alpha: 0.96);
    final errorBorder = isDark
        ? const Color(0xFFEF4444)
        : const Color(0xFFFCA5A5);
    final errorFg = isDark ? const Color(0xFFFCA5A5) : const Color(0xFFB91C1C);
    final retryBg = isDark ? const Color(0xFF7F1D1D) : const Color(0xFFFEE2E2);

    return ValueListenableBuilder<NotebookSaveStatus>(
      valueListenable: saveStatus,
      builder: (context, status, _) {
        if (status == NotebookSaveStatus.error) {
          return ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: fixedWidth,
              minHeight: fixedHeight,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1.0,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onRetry,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    key: const Key('editor_save_error_badge'),
                    constraints: const BoxConstraints(minHeight: fixedHeight),
                    padding: const EdgeInsets.fromLTRB(9, 2, 4, 2),
                    decoration: BoxDecoration(
                      color: errorBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: errorBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          size: 14,
                          color: errorFg,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            l10n.saveStatusFailed,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: errorFg,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Semantics(
                          container: true,
                          button: true,
                          enabled: onRetry != null,
                          label: l10n.saveStatusRetry,
                          onTap: onRetry,
                          excludeSemantics: true,
                          child: InkWell(
                            key: const Key('editor_save_retry_button'),
                            onTap: onRetry,
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: retryBg,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                l10n.saveStatusRetry,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: errorFg,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        final isIdle = status == NotebookSaveStatus.idle;
        final isSaving = status == NotebookSaveStatus.saving;
        final color = isSaving ? savingColor : savedColor;

        return ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: fixedWidth,
            maxWidth: fixedWidth,
            minHeight: fixedHeight,
          ),
          child: AnimatedOpacity(
            opacity: isIdle ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 160),
            child: isIdle
                ? const SizedBox.shrink()
                : Align(
                    alignment: Alignment.centerLeft,
                    widthFactor: 1.0,
                    child: Semantics(
                      liveRegion: true,
                      label: isSaving
                          ? l10n.saveStatusSaving
                          : l10n.saveStatusSaved,
                      excludeSemantics: true,
                      child: Container(
                        constraints: const BoxConstraints(
                          minHeight: fixedHeight,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: pillBg,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: pillBorder),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isSaving)
                              SizedBox(
                                width: 11,
                                height: 11,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                  color: color,
                                ),
                              )
                            else
                              Icon(
                                Icons.cloud_done_outlined,
                                size: 14,
                                color: color,
                              ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                isSaving
                                    ? l10n.saveStatusSaving
                                    : l10n.saveStatusSaved,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: color,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}
