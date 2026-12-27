// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../stylus/stylus_probe_telemetry.dart';

export '../stylus/stylus_probe_telemetry.dart' show StylusProbeTelemetry;

/// Interactive local test pad capturing raw stylus/pointer events and painting
/// a zero-rebuild live nib position, pressure halo, and tilt/orientation cue.
class StylusProbePad extends StatelessWidget {
  const StylusProbePad({
    super.key,
    required this.telemetryListenable,
    required this.isLearning,
    required this.onPointerEvent,
  });

  final ValueListenable<StylusProbeTelemetry> telemetryListenable;
  final bool isLearning;
  final void Function(PointerEvent event, {required bool isDown})
  onPointerEvent;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = isLearning
        ? const Color(0xFF2563EB)
        : (isDark
              ? Colors.white.withValues(alpha: 0.16)
              : Colors.black.withValues(alpha: 0.16));
    final fillColor = isLearning
        ? const Color(0xFF2563EB).withValues(alpha: isDark ? 0.14 : 0.08)
        : (isDark
              ? Colors.white.withValues(alpha: 0.04)
              : const Color(0xFFF8FAFC));

    return Listener(
      key: const Key('stylus_probe_test_pad'),
      behavior: HitTestBehavior.opaque,
      onPointerHover: (e) => onPointerEvent(e, isDown: false),
      onPointerDown: (e) => onPointerEvent(e, isDown: true),
      onPointerMove: (e) => onPointerEvent(e, isDown: true),
      onPointerUp: (e) => onPointerEvent(e, isDown: false),
      onPointerCancel: (e) => onPointerEvent(e, isDown: false),
      child: Container(
        height: 96,
        width: double.infinity,
        decoration: BoxDecoration(
          color: fillColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor, width: isLearning ? 1.8 : 1.1),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  painter: _StylusProbePadPainter(
                    telemetryListenable: telemetryListenable,
                    isDark: isDark,
                    accentColor: theme.colorScheme.primary,
                  ),
                ),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Text(
                    isLearning
                        ? l10n.stylusProbePadLearningPrompt
                        : l10n.stylusProbePadPrompt,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: isLearning
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: isLearning
                          ? (isDark
                                ? const Color(0xFF93C5FD)
                                : const Color(0xFF1D4ED8))
                          : (isDark ? Colors.white60 : const Color(0xFF64748B)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _StylusProbePadPainter extends CustomPainter {
  _StylusProbePadPainter({
    required this.telemetryListenable,
    required this.isDark,
    required this.accentColor,
  }) : super(repaint: telemetryListenable);

  final ValueListenable<StylusProbeTelemetry> telemetryListenable;
  final bool isDark;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: 0.05)
      ..strokeWidth = 1.0;
    const step = 24.0;
    for (var x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final t = telemetryListenable.value;
    final pos = t.localPosition;
    if (pos == null || !pos.dx.isFinite || !pos.dy.isFinite) return;

    final haloRadius = 6.0 + t.normalizedPressure * 18.0;
    canvas.drawCircle(
      pos,
      haloRadius,
      Paint()
        ..color = accentColor.withValues(alpha: t.isPointerDown ? 0.24 : 0.12)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      pos,
      haloRadius,
      Paint()
        ..color = accentColor.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    // Visualize stylus tilt/orientation vector when hardware reports tilt.
    if (t.tiltRadians.abs() > 0.01) {
      final len = (t.tiltRadians.abs() / (math.pi * 0.5)).clamp(0.15, 1.0) * 28;
      final tip = Offset(
        pos.dx + math.sin(t.orientationRadians) * len,
        pos.dy - math.cos(t.orientationRadians) * len,
      );
      canvas.drawLine(
        pos,
        tip,
        Paint()
          ..color = const Color(0xFFF59E0B)
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round,
      );
    }

    canvas.drawCircle(
      pos,
      2.6,
      Paint()
        ..color = accentColor
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(covariant _StylusProbePadPainter oldDelegate) =>
      oldDelegate.telemetryListenable != telemetryListenable ||
      oldDelegate.isDark != isDark ||
      oldDelegate.accentColor != accentColor;
}

/// Compact live telemetry table displaying hardware pointer & key values.
class StylusProbeTelemetryPanel extends StatelessWidget {
  const StylusProbeTelemetryPanel({
    super.key,
    required this.telemetryListenable,
  });

  final ValueListenable<StylusProbeTelemetry> telemetryListenable;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = isDark ? Colors.white60 : const Color(0xFF475569);
    final none = l10n.stylusProbeNoneValue;

    return ValueListenableBuilder<StylusProbeTelemetry>(
      valueListenable: telemetryListenable,
      builder: (context, t, _) {
        final pos = t.localPosition;
        final coordsText = pos == null
            ? none
            : '${pos.dx.toStringAsFixed(1)}, ${pos.dy.toStringAsFixed(1)}';
        final pressureText = t.hasPointerSample
            ? '${t.pressure.toStringAsFixed(2)} '
                  '(${t.pressureMin.toStringAsFixed(2)}..${t.pressureMax.toStringAsFixed(2)})'
            : none;
        final tiltText = t.hasPointerSample
            ? '${t.tiltDegrees.toStringAsFixed(1)}°'
            : none;
        final orientText = t.hasPointerSample
            ? '${t.orientationDegrees.toStringAsFixed(1)}°'
            : none;
        final flags = t.decodedButtonFlags;
        final buttonsText = t.hasPointerSample ? t.buttonsHex : none;
        final flagsText = flags.isEmpty ? none : flags.join(', ');

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.04)
                : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.08),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _CompactMetricCell(
                      label: l10n.stylusProbeDeviceLabel,
                      valueKey: const Key('stylus_probe_device_kind'),
                      value: t.deviceKind?.name ?? none,
                      mutedColor: muted,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _CompactMetricCell(
                      label: l10n.stylusProbeCoordsLabel,
                      valueKey: const Key('stylus_probe_coordinates'),
                      value: coordsText,
                      mutedColor: muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: _CompactMetricCell(
                      label: l10n.stylusProbeTiltLabel,
                      valueKey: const Key('stylus_probe_tilt_value'),
                      value: tiltText,
                      mutedColor: muted,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _CompactMetricCell(
                      label: l10n.stylusProbeOrientationLabel,
                      valueKey: const Key('stylus_probe_orientation_value'),
                      value: orientText,
                      mutedColor: muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              _TelemetryRow(
                label: l10n.stylusProbePressureLabel,
                valueKey: const Key('stylus_probe_pressure_value'),
                value: pressureText,
                mutedColor: muted,
              ),
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 4),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    key: const Key('stylus_probe_pressure_bar'),
                    value: t.normalizedPressure,
                    minHeight: 5,
                  ),
                ),
              ),
              _TelemetryRow(
                label: l10n.stylusProbeButtonsLabel,
                valueKey: const Key('stylus_probe_buttons_value'),
                value: buttonsText,
                mutedColor: muted,
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  flagsText,
                  key: const Key('stylus_probe_buttons_flags'),
                  style: TextStyle(
                    fontSize: 10.5,
                    color: muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: 2),
              _TelemetryRow(
                label: l10n.stylusProbeLastKeyLabel,
                valueKey: const Key('stylus_probe_last_key_value'),
                value: t.formatLastKeySummary(none),
                mutedColor: muted,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CompactMetricCell extends StatelessWidget {
  const _CompactMetricCell({
    required this.label,
    required this.valueKey,
    required this.value,
    required this.mutedColor,
  });

  final String label;
  final Key valueKey;
  final String value;
  final Color mutedColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: mutedColor,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            value,
            key: valueKey,
            textAlign: TextAlign.right,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _TelemetryRow extends StatelessWidget {
  const _TelemetryRow({
    required this.label,
    required this.valueKey,
    required this.value,
    required this.mutedColor,
  });

  final String label;
  final Key valueKey;
  final String value;
  final Color mutedColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: mutedColor,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              key: valueKey,
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
