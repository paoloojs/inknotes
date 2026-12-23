// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// WinAnsi / Latin-1 fallback sanitizer for Type-1 PDF fonts (`Times`,
/// `Helvetica`) used by vector PDF export when TrueType math font glyphs are
/// unavailable.
library;

/// Maps Unicode Greek and mathematical symbols to clean WinAnsi / Latin-1
/// characters so built-in Type-1 PDF fonts never throw on Unicode runes.
abstract final class PdfLatexWinAnsi {
  static String sanitize(String input) {
    final out = StringBuffer();
    for (final rune in input.runes) {
      final mapped = _unicodeToWinAnsi[rune];
      if (mapped != null) {
        out.write(mapped);
      } else if (rune >= 0x20 && rune <= 0x7E) {
        out.writeCharCode(rune);
      } else if (rune >= 0xA0 && rune <= 0xFF) {
        out.writeCharCode(rune);
      } else if (rune == 0x09 || rune == 0x0A || rune == 0x0D) {
        out.write(' ');
      } else {
        out.write('?');
      }
    }
    return out.toString();
  }

  static const Map<int, String> _unicodeToWinAnsi = <int, String>{
    // Math punctuation & operators
    0x2212: '-', // MINUS SIGN
    0x2013: '-', // EN DASH
    0x2014: '-', // EM DASH
    0x22C5: '\u00B7', // DOT OPERATOR -> MIDDLE DOT
    0x2219: '\u00B7', // BULLET OPERATOR
    0x2022: '\u00B7', // BULLET
    0x2032: "'", // PRIME
    0x2033: "''", // DOUBLE PRIME
    0x2026: '...', // HORIZONTAL ELLIPSIS
    0x22EF: '...', // MIDLINE ELLIPSIS
    0x2213: '-/+', // MINUS-OR-PLUS
    0x2202: 'd', // PARTIAL DIFFERENTIAL
    0x221D: '~', // PROPORTIONAL TO
    0x2227: '^', // LOGICAL AND
    0x2228: 'v', // LOGICAL OR
    0x2225: '||', // PARALLEL TO
    0x2245: '~=', // APPROXIMATELY EQUAL TO
    0x2261: '===', // IDENTICAL TO
    0x226A: '<<', // MUCH LESS-THAN
    0x226B: '>>', // MUCH GREATER-THAN
    0x27E8: '<', // LEFT ANGLE BRACKET
    0x27E9: '>', // RIGHT ANGLE BRACKET
    0x2016: '||', // DOUBLE VERTICAL LINE
    // Blackboard bold sets & multi-integrals
    0x211D: 'R',
    0x2115: 'N',
    0x2124: 'Z',
    0x211A: 'Q',
    0x2102: 'C',
    0x210D: 'H',
    0x2119: 'P',
    0x222C: 'iint',
    0x222E: 'oint',
    // Greek lowercase
    0x03B1: 'alpha',
    0x03B2: 'beta',
    0x03B3: 'gamma',
    0x03B4: 'delta',
    0x03B5: 'eps',
    0x03F5: 'eps',
    0x03B6: 'zeta',
    0x03B7: 'eta',
    0x03B8: 'theta',
    0x03D1: 'theta',
    0x03B9: 'iota',
    0x03BA: 'kappa',
    0x03BB: 'lambda',
    0x03BC: '\u00B5', // MICRO SIGN (native Latin-1 mu)
    0x03BD: 'nu',
    0x03BE: 'xi',
    0x03BF: 'o',
    0x03C0: 'pi',
    0x03C1: 'rho',
    0x03F1: 'rho',
    0x03C2: 'sigma',
    0x03C3: 'sigma',
    0x03C4: 'tau',
    0x03C5: 'upsilon',
    0x03C6: 'phi',
    0x03D5: 'phi',
    0x03C7: 'chi',
    0x03C8: 'psi',
    0x03C9: 'omega',
    // Greek uppercase
    0x0391: 'A',
    0x0392: 'B',
    0x0393: 'Gamma',
    0x0394: 'Delta',
    0x0395: 'E',
    0x0396: 'Z',
    0x0397: 'H',
    0x0398: 'Theta',
    0x0399: 'I',
    0x039A: 'K',
    0x039B: 'Lambda',
    0x039C: 'M',
    0x039D: 'N',
    0x039E: 'Xi',
    0x039F: 'O',
    0x03A0: 'Pi',
    0x03A1: 'P',
    0x03A3: 'Sigma',
    0x03A4: 'T',
    0x03A5: 'Y',
    0x03A6: 'Phi',
    0x03A7: 'X',
    0x03A8: 'Psi',
    0x03A9: 'Omega',
  };
}
