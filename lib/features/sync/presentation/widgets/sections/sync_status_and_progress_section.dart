// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../state/sync_providers.dart';

enum SyncStatusTone { info, success, warning, error }

/// Offline-first privacy notice displayed at the top of the sync dialog.
class SyncOfflineNoticeBanner extends StatelessWidget {
  const SyncOfflineNoticeBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF132238) : const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? const Color(0xFF1E3A5F) : const Color(0xFFBFDBFE),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.shield_outlined,
            size: 18,
            color: isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.syncOfflineFirstNotice,
              style: TextStyle(
                fontSize: 12,
                color: isDark
                    ? const Color(0xFFDBEAFE)
                    : const Color(0xFF1E3A8A),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Cross-device sync provider mode selector (Disabled, Syncthing, WebDAV,
/// Google Drive).
class SyncModeSelectorSection extends StatelessWidget {
  const SyncModeSelectorSection({
    super.key,
    required this.selectedMode,
    required this.isBusy,
    required this.onSelectMode,
  });

  final SyncMode selectedMode;
  final bool isBusy;
  final ValueChanged<SyncMode> onSelectMode;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.syncModeSectionTitle,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 10),
        Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: SyncModeChip(
                    key: const Key('sync_mode_disabled'),
                    label: l10n.syncModeDisabled,
                    selected: selectedMode == SyncMode.disabled,
                    onTap: isBusy
                        ? null
                        : () => onSelectMode(SyncMode.disabled),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SyncModeChip(
                    key: const Key('sync_mode_syncthing'),
                    label: l10n.syncModeSyncthing,
                    selected: selectedMode == SyncMode.syncthingFolder,
                    onTap: isBusy
                        ? null
                        : () => onSelectMode(SyncMode.syncthingFolder),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: SyncModeChip(
                    key: const Key('sync_mode_webdav'),
                    label: l10n.syncModeWebDav,
                    selected: selectedMode == SyncMode.webdav,
                    onTap: isBusy ? null : () => onSelectMode(SyncMode.webdav),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SyncModeChip(
                    key: const Key('sync_mode_gdrive'),
                    label: l10n.syncModeGoogleDrive,
                    selected: selectedMode == SyncMode.googleDrive,
                    onTap: isBusy
                        ? null
                        : () => onSelectMode(SyncMode.googleDrive),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

/// Selectable chip used for sync provider mode and Google Drive storage scope.
class SyncModeChip extends StatelessWidget {
  const SyncModeChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = selected
        ? (isDark ? const Color(0xFF1D3461) : const Color(0xFFEFF6FF))
        : (isDark ? const Color(0xFF131822) : const Color(0xFFF8FAFC));
    final border = selected
        ? const Color(0xFF3B82F6)
        : (isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0));
    final fg = selected
        ? (isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8))
        : (isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155));

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      enabled: onTap != null,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: border, width: selected ? 1.5 : 1.0),
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  Icon(Icons.check_rounded, size: 15, color: fg),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Status feedback banner displaying the last operation message and timestamp.
class SyncStatusBanner extends StatelessWidget {
  const SyncStatusBanner({
    super.key,
    required this.message,
    required this.tone,
    required this.lastSyncedLabel,
  });

  final String? message;
  final SyncStatusTone tone;
  final String lastSyncedLabel;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Color bg;
    final Color border;
    final Color fg;
    final IconData icon;

    switch (tone) {
      case SyncStatusTone.success:
        bg = isDark ? const Color(0xFF0F291E) : const Color(0xFFECFDF5);
        border = isDark ? const Color(0xFF166534) : const Color(0xFFA7F3D0);
        fg = isDark ? const Color(0xFF86EFAC) : const Color(0xFF065F46);
        icon = Icons.check_circle_outline_rounded;
      case SyncStatusTone.warning:
        bg = isDark ? const Color(0xFF2B210B) : const Color(0xFFFFFBEB);
        border = isDark ? const Color(0xFF92400E) : const Color(0xFFFDE68A);
        fg = isDark ? const Color(0xFFFCD34D) : const Color(0xFF92400E);
        icon = Icons.warning_amber_rounded;
      case SyncStatusTone.error:
        bg = isDark ? const Color(0xFF2D1215) : const Color(0xFFFEF2F2);
        border = isDark ? const Color(0xFF991B1B) : const Color(0xFFFECACA);
        fg = isDark ? const Color(0xFFFCA5A5) : const Color(0xFF991B1B);
        icon = Icons.error_outline_rounded;
      case SyncStatusTone.info:
        bg = isDark ? const Color(0xFF131822) : const Color(0xFFF8FAFC);
        border = isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0);
        fg = isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155);
        icon = Icons.info_outline_rounded;
    }

    final subColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message != null) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 17, color: fg),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      message!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
            ],
            Text(
              lastSyncedLabel,
              style: TextStyle(fontSize: 11.5, color: subColor),
            ),
          ],
        ),
      ),
    );
  }
}

/// Live progress indicator and cooperative Cancel button for an active sync run.
class SyncProgressPanel extends StatelessWidget {
  const SyncProgressPanel({
    super.key,
    required this.progress,
    required this.isCancelling,
    required this.onCancel,
  });

  final SyncProgress? progress;
  final bool isCancelling;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final phaseLabel = isCancelling
        ? l10n.syncCancellingLabel
        : syncPhaseLabel(l10n, progress?.phase ?? SyncPhase.preparing);

    final totalNb = progress?.totalNotebooks ?? 0;
    final processedNb = progress?.processedNotebooks ?? 0;
    final counterText = totalNb > 0
        ? l10n.syncNotebookProgressCounter(processedNb, totalNb)
        : null;
    final currentTitle = progress?.currentNotebookTitle;

    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF131822) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        phaseLabel,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (counterText != null ||
                          (currentTitle != null && currentTitle.isNotEmpty))
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            [
                              ?counterText,
                              if (currentTitle != null &&
                                  currentTitle.isNotEmpty)
                                currentTitle,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: subColor),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: const Key('sync_cancel_button'),
                  onPressed: isCancelling ? null : onCancel,
                  icon: const Icon(Icons.close_rounded, size: 16),
                  label: Text(l10n.syncCancelButton),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: progress?.fraction),
          ],
        ),
      ),
    );
  }
}

/// Maps a [SyncPhase] value to its localized label.
String syncPhaseLabel(AppLocalizations l10n, SyncPhase phase) {
  switch (phase) {
    case SyncPhase.preparing:
      return l10n.syncPhasePreparing;
    case SyncPhase.scanningLocal:
      return l10n.syncPhaseScanningLocal;
    case SyncPhase.fetchingRemote:
      return l10n.syncPhaseFetchingRemote;
    case SyncPhase.syncingNotebooks:
      return l10n.syncPhaseSyncingNotebooks;
    case SyncPhase.finalizing:
      return l10n.syncPhaseFinalizing;
    case SyncPhase.cancelled:
      return l10n.syncPhaseCancelled;
    case SyncPhase.completed:
      return l10n.syncPhaseCompleted;
  }
}
