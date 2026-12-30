// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../../core/logging/local_log_service.dart';
import '../../../../../l10n/app_localizations.dart';
import '../../../../updates/data/update_checker_service.dart';
import 'settings_section_primitives.dart';

/// Strictly user-initiated About & Updates section for [SettingsDialog].
///
/// Makes zero network requests on mount; [onCheckForUpdates] is invoked only
/// when the user explicitly taps the check button.
class SettingsUpdatesSection extends StatefulWidget {
  const SettingsUpdatesSection({
    super.key,
    required this.currentVersion,
    required this.onCheckForUpdates,
    this.onLaunchReleaseUrl,
    this.logService,
  });

  final String currentVersion;
  final Future<UpdateCheckResult> Function(String currentVersion)
  onCheckForUpdates;
  final Future<bool> Function(Uri url)? onLaunchReleaseUrl;
  final LocalLogService? logService;

  @override
  State<SettingsUpdatesSection> createState() => _SettingsUpdatesSectionState();
}

class _SettingsUpdatesSectionState extends State<SettingsUpdatesSection> {
  bool _isCheckingUpdates = false;
  UpdateCheckResult? _updateResult;
  String? _updateErrorFallback;
  String? _launchErrorDetail;

  Future<void> _handleCheckForUpdates() async {
    if (_isCheckingUpdates) return;
    setState(() {
      _isCheckingUpdates = true;
      _updateErrorFallback = null;
      _launchErrorDetail = null;
    });
    try {
      final result = await widget.onCheckForUpdates(widget.currentVersion);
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
    final launcher =
        widget.onLaunchReleaseUrl ??
        ((uri) => launchUrl(uri, mode: LaunchMode.externalApplication));
    if (mounted && _launchErrorDetail != null) {
      setState(() => _launchErrorDetail = null);
    }
    try {
      final launched = await launcher(url);
      if (!launched) {
        (widget.logService ?? LocalLogService.instance).log(
          'Platform URL launcher returned false for release URL: $url',
          level: LogLevel.warn,
          source: 'SettingsUpdatesSection',
        );
        _reportLaunchFailure(url.toString());
      }
    } catch (error) {
      // Log platform URL launcher failures locally without crashing UI.
      (widget.logService ?? LocalLogService.instance).log(
        'Failed to open release URL: $error',
        level: LogLevel.warn,
        source: 'SettingsUpdatesSection',
      );
      _reportLaunchFailure('$error');
    }
  }

  void _reportLaunchFailure(String detail) {
    if (!mounted) return;
    setState(() => _launchErrorDetail = detail);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = AppLocalizations.of(context);
    if (messenger != null && l10n != null) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.settingsUpdateError(detail)),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = settingsSubTextColor(isDark: isDark);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsSectionHeader(title: l10n.settingsAboutUpdatesSection),
        const SizedBox(height: 6),
        Text(
          l10n.settingsCurrentVersionLabel(widget.currentVersion),
          key: const Key('settings_app_version_text'),
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.settingsUpdatesManualHint,
          style: TextStyle(fontSize: 11.5, color: subColor),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const Key('settings_check_updates_button'),
          onPressed: _isCheckingUpdates ? null : _handleCheckForUpdates,
          icon: const Icon(Icons.system_update_alt_rounded, size: 18),
          label: Text(l10n.settingsCheckUpdatesButton),
        ),
        if (_isCheckingUpdates ||
            _updateResult != null ||
            _updateErrorFallback != null) ...[
          const SizedBox(height: 10),
          Semantics(
            liveRegion: true,
            child: SettingsUpdateStatusBanner(
              key: const Key('settings_update_status_banner'),
              isChecking: _isCheckingUpdates,
              result: _updateResult,
              errorFallback: _updateErrorFallback,
              onOpenRelease: _handleOpenReleaseUrl,
            ),
          ),
        ],
        if (_launchErrorDetail != null) ...[
          const SizedBox(height: 8),
          SettingsStatusMessageBox(
            key: const Key('settings_release_url_launch_error'),
            message: l10n.settingsUpdateError(_launchErrorDetail!),
            tone: SettingsBannerTone.error,
          ),
        ],
      ],
    );
  }
}

/// Inline status card displaying checking, up-to-date, available release, or
/// error states for manual update checks.
class SettingsUpdateStatusBanner extends StatelessWidget {
  const SettingsUpdateStatusBanner({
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
      return SettingsLoadingBanner(message: l10n.settingsUpdateChecking);
    }

    final currentResult = result;
    if (currentResult == null) {
      return SettingsStatusMessageBox(
        message: l10n.settingsUpdateError(errorFallback ?? ''),
        tone: SettingsBannerTone.error,
      );
    }

    switch (currentResult.status) {
      case UpdateCheckStatus.upToDate:
        return SettingsStatusMessageBox(
          message: l10n.settingsUpdateUpToDate,
          tone: SettingsBannerTone.success,
        );
      case UpdateCheckStatus.updateAvailable:
        final bg = isDark ? const Color(0xFF132238) : const Color(0xFFEFF6FF);
        final border = isDark
            ? const Color(0xFF1E3A5F)
            : const Color(0xFFBFDBFE);
        final fg = isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8);
        final subColor = isDark
            ? const Color(0xFFCBD5E1)
            : const Color(0xFF334155);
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
        return SettingsStatusMessageBox(
          message: l10n.settingsUpdateError(currentResult.errorMessage ?? ''),
          tone: SettingsBannerTone.error,
        );
    }
  }
}
