// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../data/notebook_export_helper.dart';

/// Non-dismissible progress dialog displaying live per-notebook progress during
/// bulk PDF export.
class BulkPdfExportProgressDialog extends StatelessWidget {
  const BulkPdfExportProgressDialog({
    super.key,
    required this.progressListenable,
  });

  final ValueListenable<BulkPdfExportProgress> progressListenable;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: ValueListenableBuilder<BulkPdfExportProgress>(
        valueListenable: progressListenable,
        builder: (ctx, progress, _) {
          final l10n = AppLocalizations.of(ctx)!;
          return AlertDialog(
            title: Text(l10n.libraryBulkExportProgressTitle),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(value: progress.fraction),
                  const SizedBox(height: 12),
                  Text(
                    l10n.libraryBulkExportProgressDetail(
                      progress.completedCount,
                      progress.totalCount,
                      progress.currentNotebookTitle,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
