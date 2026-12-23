// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/logging/local_log_service.dart';
import '../../../../../l10n/app_localizations.dart';
import '../../../data/library_integrity_service.dart';
import 'settings_integrity_banner.dart';
import 'settings_section_primitives.dart';

/// Converts a saved [Uri] returned by `FilePicker.saveFile` into a human-
/// readable display path, or `null` when the user cancelled.
String? formatExportedLogUri(Uri? savedUri) {
  if (savedUri == null) return null;
  return savedUri.isScheme('file')
      ? savedUri.toFilePath()
      : savedUri.toString();
}

/// Local Diagnostics section (rotated diagnostic log export + non-destructive
/// library integrity verify & repair) for [SettingsDialog].
class SettingsDiagnosticsSection extends StatefulWidget {
  const SettingsDiagnosticsSection({
    super.key,
    required this.resolveIntegrityService,
    this.logService,
    this.onExportLogs,
  });

  final LibraryIntegrityService Function() resolveIntegrityService;
  final LocalLogService? logService;
  final Future<String?> Function(Uint8List bytes, String suggestedFileName)?
  onExportLogs;

  @override
  State<SettingsDiagnosticsSection> createState() =>
      _SettingsDiagnosticsSectionState();
}

class _SettingsDiagnosticsSectionState
    extends State<SettingsDiagnosticsSection> {
  bool _isExportingLogs = false;
  String? _logExportMessage;
  SettingsBannerTone _logExportTone = SettingsBannerTone.info;

  bool _isVerifyingLibrary = false;
  bool _isRepairingLibrary = false;
  LibraryIntegrityReport? _integrityReport;
  LibraryIntegrityRepairResult? _integrityRepairResult;
  String? _integrityError;

  Future<void> _handleVerifyLibrary() async {
    if (_isVerifyingLibrary || _isRepairingLibrary) return;
    setState(() {
      _isVerifyingLibrary = true;
      _integrityError = null;
      _integrityRepairResult = null;
    });
    try {
      final service = widget.resolveIntegrityService();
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
      final service = widget.resolveIntegrityService();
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
          _logExportTone = SettingsBannerTone.info;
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
        displayPath = formatExportedLogUri(savedUri);
      }

      if (!mounted) return;
      if (displayPath == null || displayPath.trim().isEmpty) {
        return;
      }

      setState(() {
        _logExportMessage = l10n.settingsLogsExportedMessage(displayPath!);
        _logExportTone = SettingsBannerTone.success;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _logExportMessage = l10n.settingsLogsExportError('$e');
        _logExportTone = SettingsBannerTone.error;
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

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsSectionHeader(
          title: l10n.settingsDiagnosticsSection,
          hint: l10n.settingsDiagnosticsHint,
          hintFontSize: 11.5,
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
          SettingsStatusMessageBox(
            key: const Key('settings_export_logs_status_banner'),
            message: _logExportMessage!,
            tone: _logExportTone,
            liveRegion: true,
          ),
        ],
        if (_isVerifyingLibrary ||
            _isRepairingLibrary ||
            _integrityReport != null ||
            _integrityRepairResult != null ||
            _integrityError != null) ...[
          const SizedBox(height: 10),
          SettingsLibraryIntegrityBanner(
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
    );
  }
}
