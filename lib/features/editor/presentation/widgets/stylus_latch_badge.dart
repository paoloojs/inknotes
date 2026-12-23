// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../domain/stylus_gesture_policy.dart';

/// Compact non-interactive floating pill indicating when a stylus side-button
/// or eraser-tail latch is temporarily overriding the active editor tool.
class StylusLatchBadge extends StatelessWidget {
  const StylusLatchBadge({super.key, required this.activeLatch});

  final ValueListenable<StylusSideButtonAction?> activeLatch;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<StylusSideButtonAction?>(
      valueListenable: activeLatch,
      builder: (context, latch, _) {
        if (latch == null || latch == StylusSideButtonAction.none) {
          return const SizedBox.shrink();
        }

        final l10n = AppLocalizations.of(context)!;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final isEraser = latch == StylusSideButtonAction.eraser;
        final accent = isEraser
            ? (isDark ? const Color(0xFFF59E0B) : const Color(0xFFD97706))
            : (isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB));
        final bg = isDark
            ? const Color(0xFF181F2B).withValues(alpha: 0.92)
            : Colors.white.withValues(alpha: 0.94);
        final fg = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
        final icon = isEraser
            ? Icons.cleaning_services_rounded
            : Icons.gesture_rounded;
        final label = isEraser
            ? l10n.stylusLatchEraserBadge
            : l10n.stylusLatchLassoBadge;

        return IgnorePointer(
          child: Container(
            key: const Key('stylus_latch_badge'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: accent.withValues(alpha: isDark ? 0.72 : 0.65),
                width: 1.25,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.12),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: accent),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: fg,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
