// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:math' as math;

/// Perceptually uniform OKLab color coordinates (Björn Ottosson).
final class OklabColor {
  const OklabColor({required this.l, required this.a, required this.b});

  /// Perceptual lightness (`0.0` black .. `1.0` white).
  final double l;

  /// Green–red opponent axis.
  final double a;

  /// Blue–yellow opponent axis.
  final double b;
}

/// Cylindrical OKLCH color coordinates (`L`, `C`, `H` in degrees `[0, 360)`).
final class OklchColor {
  const OklchColor({required this.l, required this.c, required this.hDeg});

  /// Perceptual lightness (`0.0` .. `1.0`).
  final double l;

  /// Perceptual chroma (`>= 0.0`).
  final double c;

  /// Hue angle in degrees (`[0.0, 360.0)`).
  final double hDeg;
}

/// Pure-Dart sRGB ↔ Linear RGB ↔ OKLab ↔ OKLCH conversions and perceptual
/// highlighter tint calibration for both light paper (multiply-inverse /
/// `darken` compositing) and dark paper / PDF Night filter (screen-inverse /
/// `lighten` compositing).
abstract final class OklchHighlighterColor {
  static const double _degPerRad = 180.0 / math.pi;
  static const double _radPerDeg = math.pi / 180.0;
  static const double _defaultOpacity = 0.38;

  /// Converts a normalized sRGB channel (`0.0..1.0`) to linear-light RGB.
  static double srgbToLinear(double c) {
    final clamped = c.clamp(0.0, 1.0);
    return clamped <= 0.04045
        ? clamped / 12.92
        : math.pow((clamped + 0.055) / 1.055, 2.4).toDouble();
  }

  /// Converts a linear-light RGB channel (`0.0..1.0`) to sRGB.
  static double linearToSrgb(double c) {
    final clamped = c.clamp(0.0, 1.0);
    return clamped <= 0.0031308
        ? 12.92 * clamped
        : 1.055 * math.pow(clamped, 1.0 / 2.4).toDouble() - 0.055;
  }

  /// Converts linear RGB `(r, g, b)` to [OklabColor].
  static OklabColor linearRgbToOklab(double r, double g, double b) {
    final l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b;
    final m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b;
    final s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b;

    final lCbrt = _cbrt(l);
    final mCbrt = _cbrt(m);
    final sCbrt = _cbrt(s);

    return OklabColor(
      l: 0.2104542553 * lCbrt + 0.7936177850 * mCbrt - 0.0040720468 * sCbrt,
      a: 1.9779984951 * lCbrt - 2.4285922050 * mCbrt + 0.4505937099 * sCbrt,
      b: 0.0259040371 * lCbrt + 0.7827717662 * mCbrt - 0.8086757660 * sCbrt,
    );
  }

  /// Converts [OklabColor] to linear RGB (unclamped so gamut tests stay exact).
  static ({double r, double g, double b}) oklabToLinearRgb(OklabColor lab) {
    final lCbrt = lab.l + 0.3963377774 * lab.a + 0.2158037573 * lab.b;
    final mCbrt = lab.l - 0.1055613458 * lab.a - 0.0638541728 * lab.b;
    final sCbrt = lab.l - 0.0894841775 * lab.a - 1.2914855480 * lab.b;

    final l = lCbrt * lCbrt * lCbrt;
    final m = mCbrt * mCbrt * mCbrt;
    final s = sCbrt * sCbrt * sCbrt;

    return (
      r: 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
      g: -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
      b: -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
    );
  }

  /// Converts [OklabColor] to cylindrical [OklchColor].
  static OklchColor oklabToOklch(OklabColor lab) {
    final c = math.sqrt(lab.a * lab.a + lab.b * lab.b);
    if (c < 1e-10) {
      return OklchColor(l: lab.l, c: 0.0, hDeg: 0.0);
    }
    var h = math.atan2(lab.b, lab.a) * _degPerRad;
    if (h < 0.0) h += 360.0;
    return OklchColor(l: lab.l, c: c, hDeg: h);
  }

  /// Converts cylindrical [OklchColor] to [OklabColor].
  static OklabColor oklchToOklab(OklchColor lch) {
    final rad = lch.hDeg * _radPerDeg;
    return OklabColor(
      l: lch.l,
      a: lch.c * math.cos(rad),
      b: lch.c * math.sin(rad),
    );
  }

  /// Converts a 32-bit ARGB sRGB integer to [OklabColor].
  static OklabColor argbToOklab(int argb) {
    final r = srgbToLinear(((argb >> 16) & 0xFF) / 255.0);
    final g = srgbToLinear(((argb >> 8) & 0xFF) / 255.0);
    final b = srgbToLinear((argb & 0xFF) / 255.0);
    return linearRgbToOklab(r, g, b);
  }

  /// Converts a 32-bit ARGB sRGB integer to [OklchColor].
  static OklchColor argbToOklch(int argb) => oklabToOklch(argbToOklab(argb));

  /// Converts [OklabColor] to a 32-bit ARGB sRGB integer.
  static int oklabToArgb(OklabColor lab, {int alpha = 0xFF}) {
    if (!lab.l.isFinite || !lab.a.isFinite || !lab.b.isFinite) {
      return alpha.clamp(0, 255) << 24;
    }
    final lin = oklabToLinearRgb(lab);
    return _linearRgbToArgb(lin.r, lin.g, lin.b, alpha: alpha);
  }

  /// Converts [OklchColor] to a gamut-mapped 32-bit ARGB sRGB integer,
  /// preserving exact lightness `L` and hue `H` while reducing chroma only as
  /// far as needed to stay inside the sRGB gamut.
  static int oklchToArgb(OklchColor lch, {int alpha = 0xFF}) {
    if (!lch.l.isFinite || !lch.c.isFinite || !lch.hDeg.isFinite) {
      return alpha.clamp(0, 255) << 24;
    }
    final clampedL = lch.l.clamp(0.0, 1.0);
    final targetC = math.max(0.0, lch.c);
    final rad = lch.hDeg * _radPerDeg;
    final cosH = math.cos(rad);
    final sinH = math.sin(rad);

    final direct = oklabToLinearRgb(
      OklabColor(l: clampedL, a: targetC * cosH, b: targetC * sinH),
    );
    if (_isInGamut(direct.r, direct.g, direct.b)) {
      return _linearRgbToArgb(direct.r, direct.g, direct.b, alpha: alpha);
    }

    var lo = 0.0;
    var hi = targetC;
    for (var i = 0; i < 14; i++) {
      final mid = 0.5 * (lo + hi);
      final probe = oklabToLinearRgb(
        OklabColor(l: clampedL, a: mid * cosH, b: mid * sinH),
      );
      if (_isInGamut(probe.r, probe.g, probe.b)) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final mapped = oklabToLinearRgb(
      OklabColor(l: clampedL, a: lo * cosH, b: lo * sinH),
    );
    return _linearRgbToArgb(mapped.r, mapped.g, mapped.b, alpha: alpha);
  }

  /// Computes the perceptually calibrated **opaque** (`0xFFRRGGBB`) highlighter
  /// tint for [baseArgb] so that compositing it with `BlendMode.darken` on
  /// light paper (multiply-inverse target) or `BlendMode.lighten` on dark
  /// paper / PDF Night filter (screen-inverse target) keeps underlying text
  /// crisp and produces zero overlap streaks across repeated same-color passes.
  ///
  /// Handles both the predefined highlighter palette and arbitrary custom HSV
  /// colors (including saturated primaries, near-neutrals, and very dark tones).
  static int calibrateTintArgb(
    int baseArgb, {
    required bool isDarkBackground,
    double opacity = _defaultOpacity,
  }) {
    final opaqueBase = 0xFF000000 | (baseArgb & 0x00FFFFFF);
    final baseR = srgbToLinear(((opaqueBase >> 16) & 0xFF) / 255.0);
    final baseG = srgbToLinear(((opaqueBase >> 8) & 0xFF) / 255.0);
    final baseB = srgbToLinear((opaqueBase & 0xFF) / 255.0);

    final baseLch = oklabToOklch(linearRgbToOklab(baseR, baseG, baseB));
    final effOpacity = opacity.isFinite ? opacity.clamp(0.15, 0.85) : 0.38;
    final strength = (effOpacity / _defaultOpacity).clamp(0.55, 1.35);
    final isNeutral = baseLch.c < 0.025;

    if (!isDarkBackground) {
      // Light paper: solve inverse-multiply perceptual tint for BlendMode.darken.
      // Baseline linear multiply over white paper: 1 - a * (1 - baseLin).
      final mixAlpha = (effOpacity * 1.15).clamp(0.22, 0.72);
      final mulLch = oklabToOklch(
        linearRgbToOklab(
          1.0 - mixAlpha * (1.0 - baseR),
          1.0 - mixAlpha * (1.0 - baseG),
          1.0 - mixAlpha * (1.0 - baseB),
        ),
      );

      if (isNeutral) {
        final targetL = (0.855 + baseLch.l.clamp(0.0, 1.0) * 0.068).clamp(
          0.84,
          0.925,
        );
        return oklchToArgb(
          OklchColor(
            l: targetL,
            c: math.min(baseLch.c, 0.012),
            hDeg: baseLch.hDeg,
          ),
        );
      }

      // Yellow hues (~70..120 deg) naturally read brighter; allow higher L so
      // yellow never turns muddy olive while blues/reds stay legible over black.
      final yellowBoost = _hueWindowWeight(
        baseLch.hDeg,
        centerDeg: 95.0,
        halfWidthDeg: 35.0,
      );
      final minL = 0.865 + yellowBoost * 0.045;
      final maxL = 0.925 + yellowBoost * 0.025;
      final targetL = mulLch.l.clamp(minL, maxL);

      final maxC = (0.115 + yellowBoost * 0.028) * strength.clamp(0.75, 1.15);
      final minC = 0.048 * strength.clamp(0.65, 1.15);
      final desiredC = math.max(mulLch.c, baseLch.c * 0.52 * strength);
      final targetC = desiredC.clamp(minC, maxC);

      return oklchToArgb(
        OklchColor(l: targetL, c: targetC, hDeg: baseLch.hDeg),
      );
    }

    // Dark paper / PDF Night filter: solve inverse-screen perceptual tint for
    // BlendMode.lighten over dark slate (~#1C222D) with bright text (~#F1F5F9).
    const darkPaperLin = 0.014;
    final screenAlpha = (effOpacity * 0.95).clamp(0.20, 0.65);
    final scrLch = oklabToOklch(
      linearRgbToOklab(
        darkPaperLin + screenAlpha * baseR * (1.0 - darkPaperLin),
        darkPaperLin + screenAlpha * baseG * (1.0 - darkPaperLin),
        darkPaperLin + screenAlpha * baseB * (1.0 - darkPaperLin),
      ),
    );

    if (isNeutral) {
      final targetL = (0.35 + baseLch.l.clamp(0.0, 1.0) * 0.11).clamp(
        0.34,
        0.46,
      );
      return oklchToArgb(
        OklchColor(
          l: targetL,
          c: math.min(baseLch.c, 0.012),
          hDeg: baseLch.hDeg,
        ),
      );
    }

    final yellowBoost = _hueWindowWeight(
      baseLch.hDeg,
      centerDeg: 95.0,
      halfWidthDeg: 35.0,
    );
    final minL = 0.39 + yellowBoost * 0.04;
    final maxL = 0.47 + yellowBoost * 0.04;
    final targetL = scrLch.l.clamp(minL, maxL);

    final maxC = (0.125 + yellowBoost * 0.015) * strength.clamp(0.75, 1.15);
    final minC = 0.055 * strength.clamp(0.65, 1.15);
    final desiredC = math.max(scrLch.c, baseLch.c * 0.62 * strength);
    final targetC = desiredC.clamp(minC, maxC);

    return oklchToArgb(OklchColor(l: targetL, c: targetC, hDeg: baseLch.hDeg));
  }

  static double _hueWindowWeight(
    double hueDeg, {
    required double centerDeg,
    required double halfWidthDeg,
  }) {
    var diff = (hueDeg - centerDeg).abs() % 360.0;
    if (diff > 180.0) diff = 360.0 - diff;
    if (diff >= halfWidthDeg) return 0.0;
    final t = 1.0 - diff / halfWidthDeg;
    return t * t * (3.0 - 2.0 * t);
  }

  static bool _isInGamut(double r, double g, double b) =>
      r >= -1e-6 &&
      r <= 1.0 + 1e-6 &&
      g >= -1e-6 &&
      g <= 1.0 + 1e-6 &&
      b >= -1e-6 &&
      b <= 1.0 + 1e-6;

  static int _linearRgbToArgb(
    double r,
    double g,
    double b, {
    int alpha = 0xFF,
  }) {
    final safeR = r.isFinite ? linearToSrgb(r) : 0.0;
    final safeG = g.isFinite ? linearToSrgb(g) : 0.0;
    final safeB = b.isFinite ? linearToSrgb(b) : 0.0;
    final ri = (safeR * 255.0).round().clamp(0, 255);
    final gi = (safeG * 255.0).round().clamp(0, 255);
    final bi = (safeB * 255.0).round().clamp(0, 255);
    final ai = alpha.clamp(0, 255);
    return (ai << 24) | (ri << 16) | (gi << 8) | bi;
  }

  static double _cbrt(double x) => x < 0.0
      ? -math.pow(-x, 1.0 / 3.0).toDouble()
      : math.pow(x, 1.0 / 3.0).toDouble();
}
