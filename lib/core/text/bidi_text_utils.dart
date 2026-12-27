// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Deterministic Unicode BiDi (UAX #9) first-strong direction detection and
/// First Strong Isolate (FSI/PDI) wrapping helpers shared across `core/`,
/// `features/editor/`, and `features/library/`.
library;

import 'dart:ui' show TextDirection;

/// Unicode First Strong Isolate (U+2068).
const String kBidiFsi = '\u2068';

/// Unicode Pop Directional Isolate (U+2069).
const String kBidiPdi = '\u2069';

const int _cpLri = 0x2066;
const int _cpRli = 0x2067;
const int _cpFsi = 0x2068;
const int _cpPdi = 0x2069;

/// Detects the base [TextDirection] of [text] using the Unicode Bidirectional
/// Algorithm (UAX #9) first-strong character rule.
///
/// Scans Unicode scalar values (`runes`) in order and returns:
/// - [TextDirection.rtl] on the first strong right-to-left character (Arabic,
///   Hebrew, Persian, Syriac, Thaana, N'Ko, Samaritan, Mandaic, Arabic/Hebrew
///   presentation forms, Adlam, and other strong RTL scripts, plus RLM/ALM).
/// - [TextDirection.ltr] on the first strong left-to-right letter (Latin,
///   Greek, Cyrillic, Armenian, Indic, Thai, CJK, Hangul, etc., plus LRM).
/// - [fallback] when [text] is empty or contains only neutral/weak characters
///   (digits, whitespace, punctuation, checklists `☐`/`☑`, or math symbols).
TextDirection detectTextDirection(
  String text, {
  TextDirection fallback = TextDirection.ltr,
}) {
  if (text.isEmpty) return fallback;
  for (final cp in text.runes) {
    if (_isStrongRtl(cp)) return TextDirection.rtl;
    if (_isStrongLtr(cp)) return TextDirection.ltr;
  }
  return fallback;
}

/// Wraps [text] in Unicode First Strong Isolate (`\u2068` FSI … `\u2069` PDI)
/// so dynamic user or document strings (RTL inside LTR UI or vice versa) never
/// corrupt surrounding punctuation or label ordering.
///
/// Returns an empty string unchanged and is strictly idempotent when [text] is
/// already enclosed in a single outer FSI…PDI isolate pair.
String isolateBidi(String text) {
  if (text.isEmpty) return text;
  if (_isAlreadyOuterIsolated(text)) return text;
  return '$kBidiFsi$text$kBidiPdi';
}

bool _isAlreadyOuterIsolated(String text) {
  if (text.length < 2 ||
      text.codeUnitAt(0) != _cpFsi ||
      text.codeUnitAt(text.length - 1) != _cpPdi) {
    return false;
  }
  var depth = 0;
  for (var i = 0; i < text.length; i++) {
    final cu = text.codeUnitAt(i);
    if (cu == _cpFsi || cu == _cpLri || cu == _cpRli) {
      depth++;
    } else if (cu == _cpPdi) {
      depth--;
      if (depth < 0) return false;
      if (depth == 0 && i < text.length - 1) {
        // Outer isolate closed before the end of the string (e.g.
        // `\u2068a\u2069 \u2068b\u2069`), so wrap the combined string.
        return false;
      }
    }
  }
  return depth == 0;
}

bool _isStrongRtl(int cp) {
  // Explicit right-to-left directional marks (RLM, ALM).
  if (cp == 0x200F || cp == 0x061C) return true;

  // Hebrew strong letters & punctuation (excluding combining NSM marks).
  if (cp >= 0x05D0 && cp <= 0x05FF) return true;
  if (cp == 0x05BE || cp == 0x05C0 || cp == 0x05C3 || cp == 0x05C6) {
    return true;
  }

  // Arabic, Persian, Urdu, Kurdish, etc. (excluding Arabic-Indic digits
  // 0x0660..0x0669, Extended Arabic-Indic digits 0x06F0..0x06F9, and NSM
  // combining marks).
  if (cp >= 0x061B && cp <= 0x064A) return true;
  if (cp >= 0x0671 && cp <= 0x06D5) return true;
  if (cp >= 0x06FA && cp <= 0x06FF) return true;
  if (cp == 0x0608 ||
      cp == 0x060B ||
      cp == 0x060D ||
      (cp >= 0x066D && cp <= 0x066F) ||
      cp == 0x06E5 ||
      cp == 0x06E6 ||
      cp == 0x06EE ||
      cp == 0x06EF) {
    return true;
  }

  // Syriac (excluding NSM 0x0711 and 0x0730..0x074A).
  if (cp >= 0x0700 && cp <= 0x074F) {
    return cp != 0x0711 && !(cp >= 0x0730 && cp <= 0x074A);
  }

  // Arabic Supplement.
  if (cp >= 0x0750 && cp <= 0x077F) return true;

  // Thaana (excluding combining vowel signs 0x07A6..0x07B0).
  if (cp >= 0x0780 && cp <= 0x07A5) return true;
  if (cp == 0x07B1) return true;

  // N'Ko (letters + N'Ko digits which are strong R in UAX #9; excluding NSM
  // 0x07EB..0x07F3 and 0x07FD).
  if (cp >= 0x07C0 && cp <= 0x07EA) return true;
  if (cp == 0x07F4 || cp == 0x07F5 || cp == 0x07FA) return true;

  // Samaritan & Mandaic (excluding combining marks).
  if (cp >= 0x0800 && cp <= 0x083E) {
    return !(cp >= 0x0816 && cp <= 0x082D);
  }
  if (cp >= 0x0840 && cp <= 0x085E) {
    return !(cp >= 0x0859 && cp <= 0x085B);
  }

  // Syriac Supplement & Arabic Extended-B / Extended-A (excluding NSM).
  if (cp >= 0x0860 && cp <= 0x08D2) return true;

  // Hebrew & Arabic Presentation Forms (excluding NSM 0xFB1E and ornate
  // parentheses 0xFD3E..0xFD3F which are neutral ON).
  if (cp >= 0xFB1D && cp <= 0xFB4F) return cp != 0xFB1E;
  if (cp >= 0xFB50 && cp <= 0xFDFF) return cp != 0xFD3E && cp != 0xFD3F;
  if (cp >= 0xFE70 && cp <= 0xFEFC) return true;

  // Supplementary strong RTL blocks (Cypriot/Phoenician/Aramaic/Rohingya,
  // Mende Kikakui, Adlam, Arabic Mathematical Alphabetic Symbols).
  if (cp >= 0x10800 && cp <= 0x10FFF) return true;
  if (cp >= 0x1E800 && cp <= 0x1EFFF) return true;

  return false;
}

bool _isStrongLtr(int cp) {
  // Fast path for ASCII Latin letters.
  if ((cp >= 0x0041 && cp <= 0x005A) || (cp >= 0x0061 && cp <= 0x007A)) {
    return true;
  }

  // Explicit left-to-right mark (LRM).
  if (cp == 0x200E) return true;

  // Latin-1 Supplement, Latin Extended-A/B, IPA Extensions (excluding
  // multiplication `×` 0x00D7 and division `÷` 0x00F7 math symbols).
  if (cp == 0x00AA || cp == 0x00B5 || cp == 0x00BA) return true;
  if (cp >= 0x00C0 && cp <= 0x00D6) return true;
  if (cp >= 0x00D8 && cp <= 0x00F6) return true;
  if (cp >= 0x00F8 && cp <= 0x02B8) return true;

  // Greek, Cyrillic, Armenian (excluding combining marks).
  if (cp >= 0x0370 && cp <= 0x058F) {
    return !(cp >= 0x0483 && cp <= 0x0489);
  }

  // Indic, Thai, Lao, Tibetan, Myanmar, Georgian, Hangul Jamo, Ethiopic,
  // Cherokee, Canadian Aboriginal, Runic, Khmer, Latin Extended Additional,
  // Greek Extended (excluding Mongolian/Ogham spaces and neutral symbols).
  if (cp >= 0x0900 && cp <= 0x1FFF) {
    return cp != 0x1680 && !(cp >= 0x1800 && cp <= 0x180E);
  }

  // Glagolitic, Latin Extended-C, Coptic, Georgian Supplement, Tifinagh,
  // Ethiopic Extended.
  if (cp >= 0x2C00 && cp <= 0x2DFF) return true;

  // Hiragana, Katakana, Bopomofo, Hangul Compatibility Jamo, CJK Unified
  // Ideographs, Yi, Hangul Syllables.
  if (cp >= 0x3041 && cp <= 0x30FF) return true;
  if (cp >= 0x3105 && cp <= 0x318E) return true;
  if (cp >= 0x3400 && cp <= 0x9FFF) return true;
  if (cp >= 0xA000 && cp <= 0xD7AF) return true;
  if (cp >= 0xF900 && cp <= 0xFAFF) return true;

  // Fullwidth Latin letters & Halfwidth Katakana/Hangul.
  if ((cp >= 0xFF21 && cp <= 0xFF3A) ||
      (cp >= 0xFF41 && cp <= 0xFF5A) ||
      (cp >= 0xFF66 && cp <= 0xFFDC)) {
    return true;
  }

  // Mathematical Alphanumeric Symbols & supplementary CJK ideographs.
  if (cp >= 0x1D400 && cp <= 0x1D7FF) return true;
  if (cp >= 0x20000 && cp <= 0x2FA1F) return true;

  return false;
}
