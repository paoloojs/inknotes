// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../library/domain/notebook.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';

/// Notice emitted when a persisted page `.ink` payload was found corrupt
/// (and either restored from backup or quarantined) or exceeded the safety
/// decompression cap (left untouched on disk) during lazy hydration.
final class PageCorruptionNotice {
  const PageCorruptionNotice({
    required this.pageId,
    required this.pageIndex,
    required this.restoredFromBackup,
    this.quarantinedPath,
    this.payloadTooLarge = false,
    this.maxAllowedBytes,
    this.unsupportedFormatVersion = false,
    this.foundFormatVersion,
    this.maxSupportedFormatVersion,
  });

  final String pageId;
  final int pageIndex;
  final bool restoredFromBackup;
  final String? quarantinedPath;
  final bool payloadTooLarge;
  final int? maxAllowedBytes;
  final bool unsupportedFormatVersion;
  final int? foundFormatVersion;
  final int? maxSupportedFormatVersion;
}

/// Result of loading persisted notebook metadata and lightweight page stubs.
final class LoadedNotebookStubs {
  const LoadedNotebookStubs({
    required this.title,
    required this.defaultStyle,
    required this.sessions,
    required this.savedPageIndex,
    this.notebookType,
    this.pdfUnlockCancelled = false,
  });

  static const LoadedNotebookStubs empty = LoadedNotebookStubs(
    title: null,
    defaultStyle: null,
    sessions: <EditorPageSession>[],
    savedPageIndex: 0,
  );

  final String? title;
  final PageStyle? defaultStyle;
  final List<EditorPageSession> sessions;
  final int savedPageIndex;
  final NotebookType? notebookType;
  final bool pdfUnlockCancelled;
}
