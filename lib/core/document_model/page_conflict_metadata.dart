// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Pure-Dart helpers for interpreting structured page conflict metadata
/// (`PageSidecarData.isConflictCopy` / `conflictSourcePageIndex`) while staying
/// backwards-compatible with legacy `v0.9.5` sidecars that prefixed
/// `outlineTitle` with `"[Conflict] ..."` or `"[Conflict] Page N"`.
abstract final class PageConflictMetadata {
  static final RegExp _legacyPrefixPattern = RegExp(r'^\[Conflict\]\s*');
  static final RegExp _legacyDefaultPagePattern = RegExp(r'^Page\s+(\d+)$');

  /// Returns `true` when [rawOutlineTitle] starts with the legacy `"[Conflict]"`
  /// prefix written by pre-v0.9.6 clients.
  static bool hasLegacyPrefix(String? rawOutlineTitle) {
    if (rawOutlineTitle == null) return false;
    return _legacyPrefixPattern.hasMatch(rawOutlineTitle.trimLeft());
  }

  /// Returns `true` when a page is a conflict copy via either the structured
  /// [isConflictCopy] flag or a legacy `"[Conflict]"` outline prefix.
  static bool isEffectiveConflict({
    required bool isConflictCopy,
    String? rawOutlineTitle,
  }) => isConflictCopy || hasLegacyPrefix(rawOutlineTitle);

  /// Extracts a clean user outline title free of any legacy `"[Conflict]"` or
  /// synthesized `"[Conflict] Page N"` marker.
  static String? cleanOutlineTitle({
    required bool isConflictCopy,
    String? rawOutlineTitle,
  }) {
    final trimmed = rawOutlineTitle?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (!hasLegacyPrefix(trimmed)) {
      return trimmed;
    }
    final stripped = trimmed.replaceFirst(_legacyPrefixPattern, '').trim();
    if (stripped.isEmpty) return null;
    if (_legacyDefaultPagePattern.hasMatch(stripped)) {
      return null;
    }
    return stripped;
  }

  /// Resolves the 0-based source page index for a conflict copy, preferring the
  /// structured [conflictSourcePageIndex] and falling back to parsing legacy
  /// `"[Conflict] Page N"` titles when present.
  static int? effectiveSourcePageIndex({
    required bool isConflictCopy,
    int? conflictSourcePageIndex,
    String? rawOutlineTitle,
  }) {
    if (conflictSourcePageIndex != null && conflictSourcePageIndex >= 0) {
      return conflictSourcePageIndex;
    }
    final trimmed = rawOutlineTitle?.trim();
    if (trimmed == null || !hasLegacyPrefix(trimmed)) return null;
    final stripped = trimmed.replaceFirst(_legacyPrefixPattern, '').trim();
    final match = _legacyDefaultPagePattern.firstMatch(stripped);
    if (match == null) return null;
    final oneBased = int.tryParse(match.group(1)!);
    if (oneBased == null || oneBased < 1) return null;
    return oneBased - 1;
  }
}
