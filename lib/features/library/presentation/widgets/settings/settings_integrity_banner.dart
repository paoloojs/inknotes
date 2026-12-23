// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/app_localizations.dart';
import '../../../data/library_integrity_service.dart';
import 'settings_section_primitives.dart';

/// Status and repair summary banner for local library integrity checks.
class SettingsLibraryIntegrityBanner extends StatelessWidget {
  const SettingsLibraryIntegrityBanner({
    super.key,
    required this.isScanning,
    required this.isRepairing,
    required this.report,
    required this.repairResult,
    required this.errorMessage,
    required this.onRepair,
  });

  final bool isScanning;
  final bool isRepairing;
  final LibraryIntegrityReport? report;
  final LibraryIntegrityRepairResult? repairResult;
  final String? errorMessage;
  final VoidCallback onRepair;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final strings = AppLocalizations.of(context)!;

    if (isScanning || isRepairing) {
      return SettingsLoadingBanner(
        message: isRepairing
            ? strings.settingsIntegrityRepairing
            : strings.settingsIntegrityScanning,
      );
    }

    if (errorMessage != null) {
      return SettingsStatusMessageBox(
        message: strings.settingsIntegrityError(errorMessage!),
        tone: SettingsBannerTone.error,
        liveRegion: true,
      );
    }

    final currentReport = report;
    final currentRepair = repairResult;
    if (currentReport == null && currentRepair == null) {
      return const SizedBox.shrink();
    }

    final isHealthy = currentReport?.isHealthy ?? false;
    final palette = resolveSettingsBannerColors(
      isHealthy ? SettingsBannerTone.success : SettingsBannerTone.error,
      isDark: isDark,
    );
    final subColor = isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155);

    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: palette.background,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: palette.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (currentRepair != null) ...[
              Row(
                key: const Key('settings_integrity_repair_summary'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.build_circle_outlined,
                    size: 17,
                    color: palette.foreground,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.settingsIntegrityRepairSummary(
                            currentRepair.restoredPages.length,
                            currentRepair.quarantinedOrphans.length,
                          ),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: palette.foreground,
                          ),
                        ),
                        if (currentRepair.hasUnresolvedIssues) ...[
                          const SizedBox(height: 2),
                          Text(
                            strings.settingsIntegrityUnresolvedNotice(
                              currentRepair.totalUnresolved,
                            ),
                            style: TextStyle(fontSize: 11.5, color: subColor),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (currentReport != null) const SizedBox(height: 8),
            ],
            if (currentReport != null)
              Column(
                key: const Key('settings_integrity_scan_summary'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(palette.icon, size: 17, color: palette.foreground),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          isHealthy
                              ? strings.settingsIntegrityHealthy(
                                  currentReport.checkedNotebooks,
                                  currentReport.checkedPages,
                                )
                              : strings.settingsIntegrityIssuesFound(
                                  currentReport.totalIssues,
                                ),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: palette.foreground,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (currentReport.hasIssues) ...[
                    const SizedBox(height: 6),
                    Text(
                      '• ${strings.settingsIntegrityMissingFiles(currentReport.missingFiles.length)}\n'
                      '• ${strings.settingsIntegrityOrphanFiles(currentReport.orphanFiles.length)}\n'
                      '• ${strings.settingsIntegrityRecoverableCorrupt(currentReport.recoverableCorruptPages.length)}\n'
                      '• ${strings.settingsIntegrityUnrecoverableCorrupt(currentReport.unrecoverableCorruptPages.length)}',
                      style: TextStyle(fontSize: 11.5, color: subColor),
                    ),
                  ],
                  if (currentReport.hasRepairableIssues) ...[
                    const SizedBox(height: 8),
                    Text(
                      strings.settingsIntegrityRepairHint,
                      style: TextStyle(fontSize: 11, color: subColor),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      key: const Key('settings_repair_library_button'),
                      onPressed: onRepair,
                      icon: const Icon(Icons.healing_outlined, size: 16),
                      label: Text(strings.settingsRepairLibraryButton),
                    ),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }
}
