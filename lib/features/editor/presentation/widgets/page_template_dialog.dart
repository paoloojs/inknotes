// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/l10n_helpers.dart';
import '../../domain/editor_tool_state.dart';
import '../../domain/page_model.dart';

/// Opens the modal dialog allowing the user to customize a page's background
/// paper color (when non-PDF) and ruling template.
Future<PageStyle?> showPageTemplateDialog(
  BuildContext context, {
  required int pageIndex,
  required EditorPageSession page,
}) {
  final l10n = AppLocalizations.of(context)!;
  var selectedBg = page.background;
  var selectedTemplate = page.template;

  return showDialog<PageStyle>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) {
        final previewBg = page.hasPdf ? PageBackground.white : selectedBg;
        return AlertDialog(
          title: Text(l10n.editorEditPageTemplateTitle(pageIndex + 1)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!page.hasPdf) ...[
                    Text(
                      l10n.editorPageBackgroundLabel,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final bg in PageBackground.values)
                          ChoiceChip(
                            label: Text(localizedPageBackgroundLabel(l10n, bg)),
                            avatar: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: Color(bg.colorArgb),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: const Color(0xFF94A3B8),
                                ),
                              ),
                            ),
                            selected: selectedBg == bg,
                            onSelected: (_) =>
                                setDialogState(() => selectedBg = bg),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],
                  Text(
                    l10n.editorPaperRulingLabel,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in PaperTemplate.values)
                        _TemplatePreviewOption(
                          key: Key('template_option_${t.name}'),
                          template: t,
                          background: previewBg,
                          label: localizedPaperTemplateLabel(l10n, t),
                          selected: selectedTemplate == t,
                          onTap: () =>
                              setDialogState(() => selectedTemplate = t),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(
                PageStyle(template: selectedTemplate, background: selectedBg),
              ),
              child: Text(l10n.commonApply),
            ),
          ],
        );
      },
    ),
  );
}

class _TemplatePreviewOption extends StatelessWidget {
  const _TemplatePreviewOption({
    super.key,
    required this.template,
    required this.background,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final PaperTemplate template;
  final PageBackground background;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: 84,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? scheme.primaryContainer.withValues(alpha: 0.45)
                : scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 1.8 : 1.0,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  width: 56,
                  height: 44,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: const Color(0xFF94A3B8).withValues(alpha: 0.45),
                      width: 0.75,
                    ),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: CustomPaint(
                    painter: _TemplateMiniPreviewPainter(template, background),
                  ),
                ),
              ),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.15,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? scheme.primary : scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _TemplateMiniPreviewPainter extends CustomPainter {
  const _TemplateMiniPreviewPainter(this.template, this.background);

  final PaperTemplate template;
  final PageBackground background;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Color(background.colorArgb),
    );
    if (template == PaperTemplate.blank) return;

    final isDark = background.isDark;
    final lineColor = isDark
        ? const Color(0xFF64748B).withValues(alpha: 0.65)
        : const Color(0xFF94A3B8).withValues(alpha: 0.72);
    final stroke = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7;

    switch (template) {
      case PaperTemplate.blank:
        return;
      case PaperTemplate.dotted:
        final dot = Paint()..color = lineColor;
        for (var y = 7.0; y < size.height - 4; y += 8.0) {
          for (var x = 7.0; x < size.width - 4; x += 8.0) {
            canvas.drawCircle(Offset(x, y), 0.9, dot);
          }
        }
      case PaperTemplate.lined:
      case PaperTemplate.linedWide:
        final step = template == PaperTemplate.linedWide ? 9.5 : 6.5;
        for (var y = 8.0; y < size.height - 4; y += step) {
          canvas.drawLine(Offset(4, y), Offset(size.width - 4, y), stroke);
        }
        canvas.drawLine(
          const Offset(12, 0),
          Offset(12, size.height),
          Paint()
            ..color = const Color(0xFFF87171).withValues(alpha: 0.50)
            ..strokeWidth = 0.75,
        );
      case PaperTemplate.grid:
      case PaperTemplate.gridSmall:
        final step = template == PaperTemplate.gridSmall ? 6.0 : 9.0;
        for (var x = 5.0; x < size.width - 3; x += step) {
          canvas.drawLine(Offset(x, 4), Offset(x, size.height - 4), stroke);
        }
        for (var y = 5.0; y < size.height - 3; y += step) {
          canvas.drawLine(Offset(4, y), Offset(size.width - 4, y), stroke);
        }
      case PaperTemplate.hexagonal:
        const r = 6.0;
        final hexW = math.sqrt(3) * r;
        final path = Path();
        var row = 0;
        for (var cy = 8.0; cy <= size.height - 5; cy += r * 1.5) {
          final xOff = row.isOdd ? hexW * 0.5 : 0.0;
          for (var cx = 8.0 + xOff; cx <= size.width - 5; cx += hexW) {
            for (var i = 0; i < 6; i++) {
              final a = (math.pi / 180.0) * (60 * i - 30);
              final pt = Offset(cx + r * math.cos(a), cy + r * math.sin(a));
              i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
            }
            path.close();
          }
          row++;
        }
        canvas.drawPath(path, stroke);
      case PaperTemplate.engineeringGrid:
        final base = isDark ? const Color(0xFF5EEAD4) : const Color(0xFF2E7D6B);
        final minor = Paint()
          ..color = base.withValues(alpha: isDark ? 0.22 : 0.28)
          ..strokeWidth = 0.45;
        final major = Paint()
          ..color = base.withValues(alpha: isDark ? 0.55 : 0.65)
          ..strokeWidth = 0.9;
        const step = 4.6;
        final cols = ((size.width - 10) / step).floor();
        final rows = ((size.height - 10) / step).floor();
        final w = cols * step, h = rows * step;
        final l = (size.width - w) * 0.5, t = (size.height - h) * 0.5;
        for (var i = 1; i < cols; i++) {
          final x = l + i * step;
          canvas.drawLine(
            Offset(x, t),
            Offset(x, t + h),
            i % 5 == 0 ? major : minor,
          );
        }
        for (var j = 1; j < rows; j++) {
          final y = t + j * step;
          canvas.drawLine(
            Offset(l, y),
            Offset(l + w, y),
            j % 5 == 0 ? major : minor,
          );
        }
        canvas.drawRect(
          Rect.fromLTWH(l, t, w, h),
          Paint()
            ..color = base.withValues(alpha: isDark ? 0.65 : 0.78)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
      case PaperTemplate.isometric:
        const step = 10.0, pad = 4.0;
        final dx = step * math.sqrt(3) * 0.5, slope = 1.0 / math.sqrt(3);
        final r = size.width - pad, b = size.height - pad;
        final path = Path();
        for (var x = pad; x <= r + 0.01; x += dx) {
          path
            ..moveTo(x, pad)
            ..lineTo(x, b);
        }
        for (var m = -6; m <= 10; m++) {
          final yL = pad + m * step;
          final x0 = math.max(pad, pad + (pad - yL) / slope);
          final x1 = math.min(r, pad + (b - yL) / slope);
          if (x1 > x0) {
            path
              ..moveTo(x0, yL + slope * (x0 - pad))
              ..lineTo(x1, yL + slope * (x1 - pad));
          }
          final u0 = math.max(pad, pad + (yL - b) / slope);
          final u1 = math.min(r, pad + (yL - pad) / slope);
          if (u1 > u0) {
            path
              ..moveTo(u0, yL - slope * (u0 - pad))
              ..lineTo(u1, yL - slope * (u1 - pad));
          }
        }
        canvas.drawPath(path, stroke..strokeWidth = 0.55);
      case PaperTemplate.cornell:
        const pad = 4.0;
        final hY = size.height * 0.22, sY = size.height * 0.78;
        final cueX = pad + (size.width - pad * 2) * 0.32;
        for (var y = hY + 5.5; y <= sY - 2; y += 5.5) {
          canvas.drawLine(Offset(cueX, y), Offset(size.width - pad, y), stroke);
        }
        canvas.drawLine(
          Offset(pad, sY + 4.5),
          Offset(size.width - pad, sY + 4.5),
          stroke,
        );
        final div = Paint()
          ..color = (isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569))
              .withValues(alpha: 0.75)
          ..strokeWidth = 1.05;
        canvas.drawLine(Offset(pad, hY), Offset(size.width - pad, hY), div);
        canvas.drawLine(Offset(pad, sY), Offset(size.width - pad, sY), div);
        canvas.drawLine(Offset(cueX, hY), Offset(cueX, sY), div);
    }
  }

  @override
  bool shouldRepaint(covariant _TemplateMiniPreviewPainter old) =>
      old.template != template || old.background != background;
}
