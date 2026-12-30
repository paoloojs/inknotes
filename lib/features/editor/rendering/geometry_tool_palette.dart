// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:material_ui/material_ui.dart';

/// Surface-aware color palette used by `GeometryToolPainter` for dark and light
/// paper/whiteboard backgrounds.
final class GeometryToolPalette {
  const GeometryToolPalette({
    required this.bodyFill,
    required this.border,
    required this.shadow,
    required this.guideLine,
    required this.majorTick,
    required this.midTick,
    required this.minorTick,
    required this.label,
    required this.subtleLabel,
    required this.badgeBg,
    required this.badgeText,
    required this.accent,
    required this.cardinalFill,
    required this.cardinalBorder,
  });

  factory GeometryToolPalette.forSurface({required bool isDark}) {
    if (isDark) {
      return GeometryToolPalette(
        bodyFill: const Color(0xFF1E293B).withValues(alpha: 0.80),
        border: const Color(0xFF94A3B8).withValues(alpha: 0.72),
        shadow: Colors.black.withValues(alpha: 0.42),
        guideLine: const Color(0xFF64748B).withValues(alpha: 0.35),
        majorTick: const Color(0xFFF8FAFC).withValues(alpha: 0.92),
        midTick: const Color(0xFFCBD5E1).withValues(alpha: 0.74),
        minorTick: const Color(0xFF94A3B8).withValues(alpha: 0.52),
        label: const Color(0xFFE2E8F0),
        subtleLabel: const Color(0xFF94A3B8),
        badgeBg: const Color(0xFF0F172A).withValues(alpha: 0.90),
        badgeText: const Color(0xFFF1F5F9),
        accent: const Color(0xFF60A5FA),
        cardinalFill: const Color(0xFF10B981),
        cardinalBorder: const Color(0xFF6EE7B7),
      );
    }
    return GeometryToolPalette(
      bodyFill: const Color(0xFFF1F5F9).withValues(alpha: 0.84),
      border: const Color(0xFF475569).withValues(alpha: 0.72),
      shadow: Colors.black.withValues(alpha: 0.14),
      guideLine: const Color(0xFF94A3B8).withValues(alpha: 0.40),
      majorTick: const Color(0xFF0F172A).withValues(alpha: 0.90),
      midTick: const Color(0xFF334155).withValues(alpha: 0.72),
      minorTick: const Color(0xFF64748B).withValues(alpha: 0.54),
      label: const Color(0xFF1E293B),
      subtleLabel: const Color(0xFF475569),
      badgeBg: Colors.white.withValues(alpha: 0.92),
      badgeText: const Color(0xFF0F172A),
      accent: const Color(0xFF2563EB),
      cardinalFill: const Color(0xFF059669),
      cardinalBorder: const Color(0xFF34D399),
    );
  }

  final Color bodyFill;
  final Color border;
  final Color shadow;
  final Color guideLine;
  final Color majorTick;
  final Color midTick;
  final Color minorTick;
  final Color label;
  final Color subtleLabel;
  final Color badgeBg;
  final Color badgeText;
  final Color accent;
  final Color cardinalFill;
  final Color cardinalBorder;
}
