import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/logging/local_log_service.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../shared/theme/theme_provider.dart';
import '../../../editor/domain/editor_tool_state.dart';
import '../../../editor/domain/stylus_gesture_policy.dart';
import '../../../editor/state/editor_providers.dart';
import '../../../updates/data/update_checker_service.dart';
import '../../../updates/state/update_checker_providers.dart';
import '../../data/library_integrity_service.dart';
import '../../state/library_providers.dart';

/// Clean Settings dialog allowing the user to switch the app ThemeMode
/// (Dark, Light, System), app Language (System, English, Italiano), configure
/// Stylus & Touch Gestures, access Sync / local SQLite backup status, and
/// manually check for app updates.
class SettingsDialog extends ConsumerStatefulWidget {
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

  @override
  ConsumerState<SettingsDialog> createState() => _SettingsDialogState();
}

enum _LogExportBannerTone { info, success, error }

class _SettingsDialogState extends ConsumerState<SettingsDialog> {
  bool _isCheckingUpdates = false;
  UpdateCheckResult? _updateResult;
  String? _updateErrorFallback;

  bool _isExportingLogs = false;
  String? _logExportMessage;
  _LogExportBannerTone _logExportTone = _LogExportBannerTone.info;

  bool _isVerifyingLibrary = false;
  bool _isRepairingLibrary = false;
  LibraryIntegrityReport? _integrityReport;
  LibraryIntegrityRepairResult? _integrityRepairResult;
  String? _integrityError;

  LibraryIntegrityService _resolveIntegrityService() {
    final injected = widget.integrityService;
    if (injected != null) return injected;
    return LibraryIntegrityService(
      database: ref.read(localDatabaseProvider),
      directories: ref.read(appDirectoriesProvider),
      storage: ref.read(pageStorageServiceProvider),
      logService: widget.logService ?? LocalLogService.instance,
    );
  }

  Future<void> _handleVerifyLibrary() async {
    if (_isVerifyingLibrary || _isRepairingLibrary) return;
    setState(() {
      _isVerifyingLibrary = true;
      _integrityError = null;
      _integrityRepairResult = null;
    });
    try {
      final service = _resolveIntegrityService();
      final report = await service.scan();
      if (!mounted) return;
      setState(() {
        _integrityReport = report;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _integrityError = '$e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isVerifyingLibrary = false;
        });
      }
    }
  }

  Future<void> _handleRepairLibrary() async {
    if (_isVerifyingLibrary || _isRepairingLibrary) return;
    final currentReport = _integrityReport;
    if (currentReport == null || !currentReport.hasRepairableIssues) return;
    setState(() {
      _isRepairingLibrary = true;
      _integrityError = null;
    });
    try {
      final service = _resolveIntegrityService();
      final repairResult = await service.repair(report: currentReport);
      final updatedReport = await service.scan();
      if (!mounted) return;
      setState(() {
        _integrityRepairResult = repairResult;
        _integrityReport = updatedReport;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _integrityError = '$e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isRepairingLibrary = false;
        });
      }
    }
  }

  Future<void> _handleCheckForUpdates(String currentVersion) async {
    if (_isCheckingUpdates) return;
    setState(() {
      _isCheckingUpdates = true;
      _updateErrorFallback = null;
    });
    try {
      final service = ref.read(updateCheckerServiceProvider);
      final result = await service.checkForUpdates(
        currentVersion: currentVersion,
      );
      if (!mounted) return;
      setState(() {
        _updateResult = result;
        _updateErrorFallback = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _updateResult = null;
        _updateErrorFallback = '$e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isCheckingUpdates = false;
        });
      }
    }
  }

  Future<void> _handleOpenReleaseUrl(Uri url) async {
    final launcher = widget.onLaunchReleaseUrl ??
        ((uri) => launchUrl(uri, mode: LaunchMode.externalApplication));
    try {
      await launcher(url);
    } catch (_) {
      // Ignore platform URL launcher errors cleanly.
    }
  }

  Future<void> _handleExportLogs() async {
    if (_isExportingLogs) return;
    final l10n = AppLocalizations.of(context)!;
    final service = widget.logService ?? LocalLogService.instance;

    setState(() {
      _isExportingLogs = true;
      _logExportMessage = null;
    });

    try {
      final combinedLogs = await service.readLogs();
      if (!mounted) return;
      if (combinedLogs.trim().isEmpty) {
        setState(() {
          _logExportMessage = l10n.settingsLogsEmptyMessage;
          _logExportTone = _LogExportBannerTone.info;
        });
        return;
      }

      final bytes = Uint8List.fromList(utf8.encode(combinedLogs));
      final suggestedName = service.suggestedExportFileName();
      String? displayPath;

      if (widget.onExportLogs != null) {
        displayPath = await widget.onExportLogs!(bytes, suggestedName);
      } else {
        final savedUri = await FilePicker.saveFile(
          dialogTitle: l10n.settingsExportLogsDialogTitle,
          fileName: suggestedName,
          bytes: bytes,
          mimeType: 'text/plain',
        );
        if (savedUri != null) {
          displayPath = savedUri.isScheme('file')
              ? savedUri.toFilePath()
              : savedUri.toString();
        }
      }

      if (!mounted) return;
      if (displayPath == null || displayPath.trim().isEmpty) {
        return;
      }

      setState(() {
        _logExportMessage = l10n.settingsLogsExportedMessage(displayPath!);
        _logExportTone = _LogExportBannerTone.success;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _logExportMessage = l10n.settingsLogsExportError('$e');
        _logExportTone = _LogExportBannerTone.error;
      });
    } finally {
      if (mounted) {
        setState(() {
          _isExportingLogs = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final currentMode = ref.watch(themeModeProvider);
    final themeNotifier = ref.read(themeModeProvider.notifier);
    final currentLang = ref.watch(editorToolProvider.select((s) => s.language));
    final stylusSideButtonAction = ref.watch(
      editorToolProvider.select((s) => s.stylusSideButtonAction),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final palmCooldownLabel = palmCooldownMs <= 0
        ? l10n.settingsPalmCooldownOff
        : l10n.settingsPalmCooldownMsValue(palmCooldownMs);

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
              // 1. Theme selector
              Semantics(
                header: true,
                child: Text(
                  l10n.settingsThemeSection,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.settingsThemeHint,
                style: TextStyle(fontSize: 12, color: subColor),
              ),
              const SizedBox(height: 10),
              _ThemeOptionTile(
                icon: Icons.dark_mode_rounded,
                title: l10n.settingsThemeDark,
                subtitle: l10n.settingsThemeDarkSub,
                selected: currentMode == ThemeMode.dark,
                onTap: () => themeNotifier.setThemeMode(ThemeMode.dark),
              ),
              const SizedBox(height: 6),
              _ThemeOptionTile(
                icon: Icons.light_mode_rounded,
                title: l10n.settingsThemeLight,
                subtitle: l10n.settingsThemeLightSub,
                selected: currentMode == ThemeMode.light,
                onTap: () => themeNotifier.setThemeMode(ThemeMode.light),
              ),
              const SizedBox(height: 6),
              _ThemeOptionTile(
                icon: Icons.brightness_auto_rounded,
                title: l10n.settingsThemeSystem,
                subtitle: l10n.settingsThemeSystemSub,
                selected: currentMode == ThemeMode.system,
                onTap: () => themeNotifier.setThemeMode(ThemeMode.system),
              ),

              const Divider(height: 24),

              // 2. Language selector (System / English / Italiano)
              Semantics(
                header: true,
                child: Text(
                  l10n.settingsLanguageSection,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.settingsLanguageHint,
                style: TextStyle(fontSize: 12, color: subColor),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _OptionChip(
                      key: const Key('language_option_system'),
                      label: l10n.settingsLanguageSystem,
                      selected: currentLang == AppLanguage.system,
                      onTap: () => editorNotifier.setLanguage(
                        AppLanguage.system,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _OptionChip(
                      key: const Key('language_option_en'),
                      label: l10n.settingsLanguageEnglish,
                      selected: currentLang == AppLanguage.en,
                      onTap: () => editorNotifier.setLanguage(AppLanguage.en),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _OptionChip(
                      key: const Key('language_option_it'),
                      label: l10n.settingsLanguageItalian,
                      selected: currentLang == AppLanguage.it,
                      onTap: () => editorNotifier.setLanguage(AppLanguage.it),
                    ),
                  ),
                ],
              ),

              const Divider(height: 24),

              // 3. Stylus & Touch Gestures
              Semantics(
                header: true,
                child: Text(
                  l10n.settingsStylusGesturesSection,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.settingsStylusGesturesHint,
                style: TextStyle(fontSize: 12, color: subColor),
              ),
              const SizedBox(height: 12),
              Text(
                l10n.settingsStylusSideButtonLabel,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                key: const Key('settings_stylus_side_button'),
                children: [
                  Expanded(
                    child: _OptionChip(
                      key: const Key('settings_stylus_side_button_none'),
                      label: l10n.settingsStylusSideButtonNone,
                      selected:
                          stylusSideButtonAction == StylusSideButtonAction.none,
                      onTap: () => editorNotifier.setStylusSideButtonAction(
                        StylusSideButtonAction.none,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _OptionChip(
                      key: const Key('settings_stylus_side_button_eraser'),
                      label: l10n.settingsStylusSideButtonEraser,
                      selected: stylusSideButtonAction ==
                          StylusSideButtonAction.eraser,
                      onTap: () => editorNotifier.setStylusSideButtonAction(
                        StylusSideButtonAction.eraser,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _OptionChip(
                      key: const Key('settings_stylus_side_button_lasso'),
                      label: l10n.settingsStylusSideButtonLasso,
                      selected: stylusSideButtonAction ==
                          StylusSideButtonAction.lasso,
                      onTap: () => editorNotifier.setStylusSideButtonAction(
                        StylusSideButtonAction.lasso,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.settingsPalmCooldownLabel,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    palmCooldownLabel,
                    key: const Key('settings_palm_cooldown_value'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: isDark
                          ? const Color(0xFF93C5FD)
                          : const Color(0xFF1D4ED8),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              Semantics(
                label: l10n.settingsPalmCooldownLabel,
                child: Slider(
                  key: const Key('settings_palm_cooldown_slider'),
                  min: kMinPalmCooldownMs.toDouble(),
                  max: kMaxPalmCooldownMs.toDouble(),
                  divisions: 15,
                  value: palmCooldownMs
                      .clamp(kMinPalmCooldownMs, kMaxPalmCooldownMs)
                      .toDouble(),
                  label: palmCooldownLabel,
                  semanticFormatterCallback: (v) {
                    final ms = v.round();
                    return ms <= 0
                        ? l10n.settingsPalmCooldownOff
                        : l10n.settingsPalmCooldownMsValue(ms);
                  },
                  onChanged: (v) =>
                      editorNotifier.setPalmCooldownMs(v.round()),
                ),
              ),
              Text(
                l10n.settingsPalmCooldownHint,
                style: TextStyle(fontSize: 11.5, color: subColor),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                key: const Key('settings_multi_finger_undo_switch'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  l10n.settingsMultiFingerUndoRedoTitle,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  l10n.settingsMultiFingerUndoRedoSub,
                  style: TextStyle(fontSize: 11.5, color: subColor),
                ),
                value: multiFingerUndoRedoEnabled,
                onChanged: editorNotifier.setMultiFingerUndoRedoEnabled,
              ),
              Semantics(
                toggled: lockScrollAxisAtFitZoom,
                label: l10n.settingsLockScrollAxisTitle,
                child: SwitchListTile(
                  key: const Key('settings_lock_scroll_axis_switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    l10n.settingsLockScrollAxisTitle,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    l10n.settingsLockScrollAxisSub,
                    style: TextStyle(fontSize: 11.5, color: subColor),
                  ),
                  value: lockScrollAxisAtFitZoom,
                  onChanged: editorNotifier.setLockScrollAxisAtFitZoom,
                ),
              ),

              const Divider(height: 24),

              // 4. Sync & Portable Archive entry
              if (widget.onOpenSync != null)
                Semantics(
                  button: true,
                  child: ListTile(
                    key: const Key('settings_open_sync_tile'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.sync_rounded),
                    title: Text(
                      l10n.settingsSyncTitle,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      l10n.settingsSyncSub,
                      style: TextStyle(fontSize: 11.5, color: subColor),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.of(context).pop();
                      widget.onOpenSync!();
                    },
                  ),
                ),

              // 5. Backups entry
              Semantics(
                button: true,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.backup_outlined),
                  title: Text(
                    l10n.settingsBackupsTitle,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    l10n.settingsBackupsSub,
                    style: TextStyle(fontSize: 11.5, color: subColor),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.of(context).pop();
                    widget.onOpenBackups();
                  },
                ),
              ),

              const Divider(height: 24),

              // 6. About & Updates (strictly user-initiated, zero auto-checks)
              Semantics(
                header: true,
                child: Text(
                  l10n.settingsAboutUpdatesSection,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.settingsCurrentVersionLabel(currentVersion),
                key: const Key('settings_app_version_text'),
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.settingsUpdatesManualHint,
                style: TextStyle(fontSize: 11.5, color: subColor),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: const Key('settings_check_updates_button'),
                onPressed: _isCheckingUpdates
                    ? null
                    : () => _handleCheckForUpdates(currentVersion),
                icon: const Icon(Icons.system_update_alt_rounded, size: 18),
                label: Text(l10n.settingsCheckUpdatesButton),
              ),
              if (_isCheckingUpdates ||
                  _updateResult != null ||
                  _updateErrorFallback != null) ...[
                const SizedBox(height: 10),
                Semantics(
                  liveRegion: true,
                  child: _UpdateStatusBanner(
                    key: const Key('settings_update_status_banner'),
                    isChecking: _isCheckingUpdates,
                    result: _updateResult,
                    errorFallback: _updateErrorFallback,
                    onOpenRelease: _handleOpenReleaseUrl,
                  ),
                ),
              ],

              const Divider(height: 24),

              // 7. Diagnostics (strictly local rotated logs, zero telemetry)
              Semantics(
                header: true,
                child: Text(
                  l10n.settingsDiagnosticsSection,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.settingsDiagnosticsHint,
                style: TextStyle(fontSize: 11.5, color: subColor),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('settings_export_logs_button'),
                    onPressed: _isExportingLogs ? null : _handleExportLogs,
                    icon: const Icon(Icons.description_outlined, size: 18),
                    label: Text(l10n.settingsExportLogsButton),
                  ),
                  OutlinedButton.icon(
                    key: const Key('settings_verify_library_button'),
                    onPressed: (_isVerifyingLibrary || _isRepairingLibrary)
                        ? null
                        : _handleVerifyLibrary,
                    icon: const Icon(Icons.verified_outlined, size: 18),
                    label: Text(l10n.settingsVerifyLibraryButton),
                  ),
                ],
              ),
              if (_logExportMessage != null) ...[
                const SizedBox(height: 10),
                _LogExportStatusBanner(
                  key: const Key('settings_export_logs_status_banner'),
                  message: _logExportMessage!,
                  tone: _logExportTone,
                ),
              ],
              if (_isVerifyingLibrary ||
                  _isRepairingLibrary ||
                  _integrityReport != null ||
                  _integrityRepairResult != null ||
                  _integrityError != null) ...[
                const SizedBox(height: 10),
                _LibraryIntegrityBanner(
                  key: const Key('settings_integrity_status_banner'),
                  isScanning: _isVerifyingLibrary,
                  isRepairing: _isRepairingLibrary,
                  report: _integrityReport,
                  repairResult: _integrityRepairResult,
                  errorMessage: _integrityError,
                  onRepair: _handleRepairLibrary,
                ),
              ],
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

class _OptionChip extends StatelessWidget {
  const _OptionChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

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

class _ThemeOptionTile extends StatelessWidget {
  const _ThemeOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = selected
        ? (isDark ? const Color(0xFF1D3461) : const Color(0xFFEFF6FF))
        : (isDark ? const Color(0xFF131822) : const Color(0xFFF8FAFC));
    final border = selected
        ? const Color(0xFF3B82F6)
        : (isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0));

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border, width: selected ? 1.5 : 1.0),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: selected
                      ? const Color(0xFF60A5FA)
                      : (isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF475569)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                if (selected)
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 19,
                    color: Color(0xFF3B82F6),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UpdateStatusBanner extends StatelessWidget {
  const _UpdateStatusBanner({
    super.key,
    required this.isChecking,
    required this.result,
    required this.errorFallback,
    required this.onOpenRelease,
  });

  final bool isChecking;
  final UpdateCheckResult? result;
  final String? errorFallback;
  final Future<void> Function(Uri url) onOpenRelease;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (isChecking) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF131822) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0),
          ),
        ),
        child: Row(
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.settingsUpdateChecking,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isDark
                      ? const Color(0xFFCBD5E1)
                      : const Color(0xFF334155),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final currentResult = result;
    if (currentResult == null) {
      return _buildMessageBox(
        bg: isDark ? const Color(0xFF2B210B) : const Color(0xFFFFFBEB),
        border: isDark ? const Color(0xFF92400E) : const Color(0xFFFDE68A),
        fg: isDark ? const Color(0xFFFCD34D) : const Color(0xFF92400E),
        icon: Icons.warning_amber_rounded,
        message: l10n.settingsUpdateError(errorFallback ?? ''),
      );
    }

    switch (currentResult.status) {
      case UpdateCheckStatus.upToDate:
        return _buildMessageBox(
          bg: isDark ? const Color(0xFF0F291E) : const Color(0xFFECFDF5),
          border: isDark ? const Color(0xFF166534) : const Color(0xFFA7F3D0),
          fg: isDark ? const Color(0xFF86EFAC) : const Color(0xFF065F46),
          icon: Icons.check_circle_outline_rounded,
          message: l10n.settingsUpdateUpToDate,
        );
      case UpdateCheckStatus.updateAvailable:
        final bg = isDark ? const Color(0xFF132238) : const Color(0xFFEFF6FF);
        final border =
            isDark ? const Color(0xFF1E3A5F) : const Color(0xFFBFDBFE);
        final fg = isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8);
        final subColor =
            isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155);
        final notesSummary = currentResult.releaseNotesSummary?.trim();
        final releaseUrl = currentResult.releaseUrl;

        return Container(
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
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.new_releases_outlined, size: 17, color: fg),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.settingsUpdateAvailable(
                        currentResult.latestVersion ?? '',
                      ),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ),
              if (notesSummary != null && notesSummary.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  notesSummary,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: subColor),
                ),
              ],
              if (releaseUrl != null) ...[
                const SizedBox(height: 8),
                FilledButton.icon(
                  key: const Key('settings_open_release_button'),
                  onPressed: () => onOpenRelease(releaseUrl),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: Text(l10n.settingsUpdateOpenReleaseButton),
                ),
              ],
            ],
          ),
        );
      case UpdateCheckStatus.error:
        return _buildMessageBox(
          bg: isDark ? const Color(0xFF2B210B) : const Color(0xFFFFFBEB),
          border: isDark ? const Color(0xFF92400E) : const Color(0xFFFDE68A),
          fg: isDark ? const Color(0xFFFCD34D) : const Color(0xFF92400E),
          icon: Icons.warning_amber_rounded,
          message: l10n.settingsUpdateError(currentResult.errorMessage ?? ''),
        );
    }
  }

  Widget _buildMessageBox({
    required Color bg,
    required Color border,
    required Color fg,
    required IconData icon,
    required String message,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LogExportStatusBanner extends StatelessWidget {
  const _LogExportStatusBanner({
    super.key,
    required this.message,
    required this.tone,
  });

  final String message;
  final _LogExportBannerTone tone;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final (Color bg, Color border, Color fg, IconData icon) = switch (tone) {
      _LogExportBannerTone.success => (
          isDark ? const Color(0xFF0F291E) : const Color(0xFFECFDF5),
          isDark ? const Color(0xFF166534) : const Color(0xFFA7F3D0),
          isDark ? const Color(0xFF86EFAC) : const Color(0xFF065F46),
          Icons.check_circle_outline_rounded,
        ),
      _LogExportBannerTone.error => (
          isDark ? const Color(0xFF2B210B) : const Color(0xFFFFFBEB),
          isDark ? const Color(0xFF92400E) : const Color(0xFFFDE68A),
          isDark ? const Color(0xFFFCD34D) : const Color(0xFF92400E),
          Icons.warning_amber_rounded,
        ),
      _LogExportBannerTone.info => (
          isDark ? const Color(0xFF131822) : const Color(0xFFF8FAFC),
          isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0),
          isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
          Icons.info_outline_rounded,
        ),
    };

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
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 17, color: fg),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LibraryIntegrityBanner extends StatelessWidget {
  const _LibraryIntegrityBanner({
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
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF131822) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark ? const Color(0xFF283244) : const Color(0xFFE2E8F0),
          ),
        ),
        child: Row(
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isRepairing
                    ? strings.settingsIntegrityRepairing
                    : strings.settingsIntegrityScanning,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isDark
                      ? const Color(0xFFCBD5E1)
                      : const Color(0xFF334155),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (errorMessage != null) {
      return _LogExportStatusBanner(
        message: strings.settingsIntegrityError(errorMessage!),
        tone: _LogExportBannerTone.error,
      );
    }

    final currentReport = report;
    final currentRepair = repairResult;
    if (currentReport == null && currentRepair == null) {
      return const SizedBox.shrink();
    }

    final isHealthy = currentReport?.isHealthy ?? false;
    final bg = isHealthy
        ? (isDark ? const Color(0xFF0F291E) : const Color(0xFFECFDF5))
        : (isDark ? const Color(0xFF2B210B) : const Color(0xFFFFFBEB));
    final border = isHealthy
        ? (isDark ? const Color(0xFF166534) : const Color(0xFFA7F3D0))
        : (isDark ? const Color(0xFF92400E) : const Color(0xFFFDE68A));
    final fg = isHealthy
        ? (isDark ? const Color(0xFF86EFAC) : const Color(0xFF065F46))
        : (isDark ? const Color(0xFFFCD34D) : const Color(0xFF92400E));
    final subColor =
        isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155);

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
            if (currentRepair != null) ...[
              Row(
                key: const Key('settings_integrity_repair_summary'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.build_circle_outlined,
                    size: 17,
                    color: fg,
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
                            color: fg,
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
                      Icon(
                        isHealthy
                            ? Icons.check_circle_outline_rounded
                            : Icons.warning_amber_rounded,
                        size: 17,
                        color: fg,
                      ),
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
                            color: fg,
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
