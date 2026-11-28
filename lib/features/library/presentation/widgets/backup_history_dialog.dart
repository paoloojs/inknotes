import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../data/database_backup_service.dart';

/// Dedicated stateful dialog displaying local SQLite backups and allowing
/// manual snapshot creation without risking unmounted `setState` calls.
class BackupHistoryDialog extends StatefulWidget {
  const BackupHistoryDialog({
    super.key,
    required this.backupService,
    required this.initialBackups,
    required this.formatDateTime,
  });

  final DatabaseBackupService backupService;
  final List<DatabaseBackupInfo> initialBackups;
  final String Function(DateTime) formatDateTime;

  @override
  State<BackupHistoryDialog> createState() => _BackupHistoryDialogState();
}

class _BackupHistoryDialogState extends State<BackupHistoryDialog> {
  late List<DatabaseBackupInfo> _backups;
  bool _isCreating = false;
  bool _createdBackup = false;

  @override
  void initState() {
    super.initState();
    _backups = List<DatabaseBackupInfo>.of(widget.initialBackups);
  }

  Future<void> _handleCreateBackupNow() async {
    if (_isCreating) return;
    setState(() => _isCreating = true);
    try {
      final created = await widget.backupService.createBackupIfDue(force: true);
      final refreshed = await widget.backupService.listValidBackups();
      if (!mounted) return;
      setState(() {
        _backups = refreshed;
        if (created != null) {
          _createdBackup = true;
        }
      });
    } finally {
      if (mounted) {
        setState(() => _isCreating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mutedColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.backup_rounded, color: Color(0xFF14B8A6)),
          const SizedBox(width: 8),
          Text(l10n.backupsDialogTitle),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.backupsAutoInfo(
                widget.backupService.backupInterval.inHours,
                widget.backupService.maxBackups,
              ),
              style: TextStyle(
                fontSize: 12.5,
                color: mutedColor,
              ),
            ),
            const SizedBox(height: 12),
            if (_backups.isEmpty)
              Text(
                l10n.backupsEmpty,
                style: const TextStyle(fontSize: 13),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _backups.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, index) {
                    final b = _backups[index];
                    final kb = (b.sizeBytes / 1024).toStringAsFixed(1);
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.storage_rounded,
                        size: 18,
                        color: mutedColor,
                      ),
                      title: Text(
                        widget.formatDateTime(b.createdAt),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '${b.file.uri.pathSegments.last} · $kb KB',
                        style: const TextStyle(fontSize: 11),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(_createdBackup),
          child: Text(l10n.commonClose),
        ),
        FilledButton.icon(
          onPressed: _isCreating ? null : _handleCreateBackupNow,
          icon: _isCreating
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_alt_rounded, size: 16),
          label: Text(l10n.backupsNowButton),
        ),
      ],
    );
  }
}
