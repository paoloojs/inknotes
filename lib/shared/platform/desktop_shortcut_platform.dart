// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';

/// Returns `true` on desktop platforms where hardware keyboard shortcuts are
/// primary (`windows`, `linux`, `macos`), and `false` on mobile/tablet touch
/// platforms (`android`, `iOS`, `fuchsia`).
bool isDesktopShortcutPlatform(TargetPlatform platform) => switch (platform) {
  TargetPlatform.windows ||
  TargetPlatform.linux ||
  TargetPlatform.macOS => true,
  TargetPlatform.android ||
  TargetPlatform.iOS ||
  TargetPlatform.fuchsia => false,
};

final RegExp _desktopShortcutSuffixPattern = RegExp(
  r'\s*\((?:'
  r'(?:Ctrl|Cmd|Alt|Shift)\+[^)]+'
  r'|PageUp|PageDown|PagSu|PagGiù|Esc|F\d{1,2}|\?'
  r'|(?:key|tasto)\s+\d+'
  r'|[A-Z0-9]'
  r')\)\s*$',
  caseSensitive: false,
);

/// Removes a trailing parenthesized desktop keyboard shortcut hint (such as
/// `(Ctrl+Z)`, `(Ctrl+F)`, `(1)`, `(E)`, `(L)`, `(PageUp)`, `(?)`) from [text].
String stripDesktopShortcutHint(String text) =>
    text.replaceFirst(_desktopShortcutSuffixPattern, '').trimRight();

/// Formats a toolbar or action [tooltip] for [platform], preserving keyboard
/// shortcut hints on desktop platforms and stripping them on Android/iOS.
String formatPlatformTooltip(String tooltip, TargetPlatform platform) {
  if (isDesktopShortcutPlatform(platform)) return tooltip;
  return stripDesktopShortcutHint(tooltip);
}

/// Returns the primary command modifier keycap label (`Cmd` on macOS, `Ctrl`
/// on Windows, Linux, and other platforms).
String primaryModifierKeyLabel(TargetPlatform platform) =>
    platform == TargetPlatform.macOS ? 'Cmd' : 'Ctrl';
