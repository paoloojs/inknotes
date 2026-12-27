// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/logging/local_log_service.dart';
import '../../../../core/widgets/stylus_probe_dialog.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../shared/theme/theme_provider.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../../editor/domain/stylus_gesture_policy.dart';
import '../../../editor/state/editor_providers.dart';
import '../../../updates/data/update_checker_service.dart';
import '../../../updates/state/update_checker_providers.dart';
import '../../data/library_integrity_service.dart';
import '../../state/library_providers.dart';
import 'settings/settings_appearance_section.dart';
import 'settings/settings_data_navigation_section.dart';
import 'settings/settings_diagnostics_section.dart';
import 'settings/settings_section_primitives.dart';
import 'settings/settings_stylus_gestures_section.dart';
import 'settings/settings_updates_section.dart';

/// Clean Settings dialog allowing the user to switch the app ThemeMode
/// (Dark, Light, System), app Language (System, English, Italiano), configure
/// Stylus & Touch Gestures, access Sync / local SQLite backup status, and
/// manually check for app updates.
class SettingsDialog extends ConsumerWidget {
  const SettingsDialog({
    super.key,
    required this.onOpenBackups,
    this.onOpenSync,
    this.onLaunchReleaseUrl,
    this.logService,
    this.onExportLogs,
    this.integrityService,
  });

  final VoidCallback onOpenBackups;
  final VoidCallback? onOpenSync;
  final Future<bool> Function(Uri url)? onLaunchReleaseUrl;
  final LocalLogService? logService;
  final Future<String?> Function(Uint8List bytes, String suggestedFileName)?
  onExportLogs;
  final LibraryIntegrityService? integrityService;

  LibraryIntegrityService _resolveIntegrityService(WidgetRef ref) {
    final injected = integrityService;
    if (injected != null) return injected;
    return LibraryIntegrityService(
      database: ref.read(localDatabaseProvider),
      directories: ref.read(appDirectoriesProvider),
      storage: ref.read(pageStorageServiceProvider),
      logService: logService ?? LocalLogService.instance,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final currentMode = ref.watch(themeModeProvider);
    final themeNotifier = ref.read(themeModeProvider.notifier);
    final currentLang = ref.watch(editorToolProvider.select((s) => s.language));
    final stylusSideButtonAction = ref.watch(
      editorToolProvider.select((s) => s.stylusSideButtonAction),
    );
    final stylusButtonBinding = ref.watch(
      editorToolProvider.select((s) => s.stylusButtonBinding),
    );
    final palmCooldownMs = ref.watch(
      editorToolProvider.select((s) => s.palmCooldownMs),
    );
    final multiFingerUndoRedoEnabled = ref.watch(
      editorToolProvider.select((s) => s.multiFingerUndoRedoEnabled),
    );
    final lockScrollAxisAtFitZoom = ref.watch(
      editorToolProvider.select((s) => s.lockScrollAxisAtFitZoom),
    );
    final currentVersion =
        ref.watch(appVersionProvider).asData?.value ?? kFallbackAppVersion;
    final editorNotifier = ref.read(editorToolProvider.notifier);

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.settings_outlined),
          const SizedBox(width: 8),
          Text(l10n.settingsTitle),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1 & 2. Theme & Language
              SettingsAppearanceSection(
                currentMode: currentMode,
                onThemeModeChanged: themeNotifier.setThemeMode,
                languageOptions: [
                  SettingsOptionChipItem(
                    key: const Key('language_option_system'),
                    label: l10n.settingsLanguageSystem,
                    selected: currentLang == AppLanguage.system,
                    onTap: () => editorNotifier.setLanguage(AppLanguage.system),
                  ),
                  SettingsOptionChipItem(
                    key: const Key('language_option_en'),
                    label: l10n.settingsLanguageEnglish,
                    selected: currentLang == AppLanguage.en,
                    onTap: () => editorNotifier.setLanguage(AppLanguage.en),
                  ),
                  SettingsOptionChipItem(
                    key: const Key('language_option_it'),
                    label: l10n.settingsLanguageItalian,
                    selected: currentLang == AppLanguage.it,
                    onTap: () => editorNotifier.setLanguage(AppLanguage.it),
                  ),
                ],
              ),

              const Divider(height: 24),

              // 3. Stylus & Touch Gestures
              SettingsStylusGesturesSection(
                sideButtonOptions: [
                  SettingsOptionChipItem(
                    key: const Key('settings_stylus_side_button_none'),
                    label: l10n.settingsStylusSideButtonNone,
                    selected:
                        stylusSideButtonAction == StylusSideButtonAction.none,
                    onTap: () => editorNotifier.setStylusSideButtonAction(
                      StylusSideButtonAction.none,
                    ),
                  ),
                  SettingsOptionChipItem(
                    key: const Key('settings_stylus_side_button_eraser'),
                    label: l10n.settingsStylusSideButtonEraser,
                    selected:
                        stylusSideButtonAction == StylusSideButtonAction.eraser,
                    onTap: () => editorNotifier.setStylusSideButtonAction(
                      StylusSideButtonAction.eraser,
                    ),
                  ),
                  SettingsOptionChipItem(
                    key: const Key('settings_stylus_side_button_lasso'),
                    label: l10n.settingsStylusSideButtonLasso,
                    selected:
                        stylusSideButtonAction == StylusSideButtonAction.lasso,
                    onTap: () => editorNotifier.setStylusSideButtonAction(
                      StylusSideButtonAction.lasso,
                    ),
                  ),
                ],
                stylusButtonBinding: stylusButtonBinding,
                onOpenStylusProbe: () => showStylusProbeDialog(
                  context,
                  initialBinding: ref
                      .read(editorToolProvider)
                      .stylusButtonBinding,
                  onBindingChanged: editorNotifier.setStylusButtonBinding,
                ),
                palmCooldownMs: palmCooldownMs,
                minPalmCooldownMs: kMinPalmCooldownMs,
                maxPalmCooldownMs: kMaxPalmCooldownMs,
                onPalmCooldownChanged: editorNotifier.setPalmCooldownMs,
                multiFingerUndoRedoEnabled: multiFingerUndoRedoEnabled,
                onMultiFingerUndoRedoChanged:
                    editorNotifier.setMultiFingerUndoRedoEnabled,
                lockScrollAxisAtFitZoom: lockScrollAxisAtFitZoom,
                onLockScrollAxisAtFitZoomChanged:
                    editorNotifier.setLockScrollAxisAtFitZoom,
              ),

              const Divider(height: 24),

              // 4 & 5. Sync & Backups navigation entries
              SettingsDataNavigationSection(
                onOpenBackups: onOpenBackups,
                onOpenSync: onOpenSync,
              ),

              const Divider(height: 24),

              // 6. About & Updates (strictly user-initiated, zero auto-checks)
              SettingsUpdatesSection(
                currentVersion: currentVersion,
                onCheckForUpdates: (version) => ref
                    .read(updateCheckerServiceProvider)
                    .checkForUpdates(currentVersion: version),
                onLaunchReleaseUrl: onLaunchReleaseUrl,
                logService: logService,
              ),

              const Divider(height: 24),

              // 7. Diagnostics (strictly local rotated logs, zero telemetry)
              SettingsDiagnosticsSection(
                resolveIntegrityService: () => _resolveIntegrityService(ref),
                logService: logService,
                onExportLogs: onExportLogs,
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonDone),
        ),
      ],
    );
  }
}
