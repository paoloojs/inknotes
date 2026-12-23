// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Pure-Dart character-stream scanner and lexical lookahead helpers for LaTeX
/// parsing.
library;

import 'latex_symbols.dart';

/// Mutable cursor over a LaTeX source string providing non-throwing lexical
/// scanning, lookahead predicates, and literal group readers.
final class LatexScanner {
  LatexScanner(this._input);

  final String _input;

  /// Current zero-based code-unit cursor offset inside the input string.
  int pos = 0;

  int get length => _input.length;

  bool get isAtEnd => pos >= _input.length;

  int get peekCodeUnit => _input.codeUnitAt(pos);

  String get peekChar => _input[pos];

  String consumeChar() => _input[pos++];

  void advance([int count = 1]) {
    pos += count;
  }

  /// Advances past ASCII spaces, tabs, and line breaks.
  void skipWhitespace() {
    while (!isAtEnd) {
      if (isAsciiWhitespace(peekCodeUnit)) {
        pos++;
      } else {
        break;
      }
    }
  }

  /// Whether the cursor is positioned at a LaTeX row-break command (`\\`).
  bool lookingAtRowBreak() =>
      pos + 1 < _input.length &&
      _input.codeUnitAt(pos) == 0x5C /* \ */ &&
      _input.codeUnitAt(pos + 1) == 0x5C /* \ */;

  /// Whether the cursor is positioned at `\<commandName>` and not a longer
  /// alphabetic prefix (e.g. `\right` does not match `\rightarrow`).
  bool lookingAtCommand(String commandName) {
    final needed = 1 + commandName.length;
    if (pos + needed > _input.length) return false;
    if (_input.codeUnitAt(pos) != 0x5C /* \ */ ) return false;
    for (var i = 0; i < commandName.length; i++) {
      if (_input.codeUnitAt(pos + 1 + i) != commandName.codeUnitAt(i)) {
        return false;
      }
    }
    if (pos + needed < _input.length &&
        isAsciiLetter(_input.codeUnitAt(pos + needed))) {
      return false;
    }
    return true;
  }

  /// Whether the cursor is positioned at a matrix cell, row, or `\end`
  /// separator. Caller must ensure `!isAtEnd`.
  bool isAtMatrixBoundary() =>
      peekChar == '&' || lookingAtRowBreak() || lookingAtCommand('end');

  /// Reads a numeric literal with an optional decimal fraction (`123`, `3.14`).
  /// Caller must ensure `!isAtEnd && isDigit(peekCodeUnit)`.
  String readNumber() {
    final start = pos;
    while (!isAtEnd && isDigit(peekCodeUnit)) {
      pos++;
    }
    if (!isAtEnd &&
        peekChar == '.' &&
        pos + 1 < _input.length &&
        isDigit(_input.codeUnitAt(pos + 1))) {
      pos++;
      while (!isAtEnd && isDigit(peekCodeUnit)) {
        pos++;
      }
    }
    return _input.substring(start, pos);
  }

  /// Reads a contiguous ASCII alphabetic command name starting at [pos].
  String readCommandName() {
    final start = pos;
    while (!isAtEnd && isAsciiLetter(peekCodeUnit)) {
      pos++;
    }
    return _input.substring(start, pos);
  }

  /// Reads a delimiter token following `\left` or `\right` (e.g. `(`, `[`, `.`,
  /// `\{`, `\|`, `\langle`). Returns `null` if no valid delimiter is present.
  String? readDelimiter() {
    skipWhitespace();
    if (isAtEnd) return null;

    final ch = peekChar;
    if (ch == '.') {
      pos++;
      return '';
    }
    if (ch == '(' ||
        ch == ')' ||
        ch == '[' ||
        ch == ']' ||
        ch == '|' ||
        ch == '/' ||
        ch == '<' ||
        ch == '>') {
      pos++;
      return ch;
    }
    if (ch == r'\') {
      if (pos + 1 >= _input.length) return null;
      final next = _input[pos + 1];
      if (next == '{' || next == '}') {
        pos += 2;
        return next;
      }
      if (next == '|') {
        pos += 2;
        return '∥';
      }
      if (isAsciiLetter(next.codeUnitAt(0))) {
        final start = pos + 1;
        var end = start;
        while (end < _input.length && isAsciiLetter(_input.codeUnitAt(end))) {
          end++;
        }
        final cmd = _input.substring(start, end);
        final mapped = LatexSymbols.delimiterCommands[cmd];
        if (mapped != null) {
          pos = end;
          return mapped;
        }
      }
    }
    return null;
  }

  /// Reads the literal body of text-mode commands (`\text`, `\mathrm`,
  /// `\textrm`, `\mathbf`, `\operatorname`), preserving whitespace and
  /// unescaping common punctuation sequences inside braced groups.
  String readTextCommandBody() {
    skipWhitespace();
    if (isAtEnd) {
      return '';
    }

    if (peekChar != '{') {
      return consumeChar();
    }

    // Consume opening `{` and read literal text preserving whitespace.
    pos++;
    final buf = StringBuffer();
    var braceDepth = 1;
    while (!isAtEnd && braceDepth > 0) {
      final ch = peekChar;
      if (ch == r'\' && pos + 1 < _input.length) {
        final next = _input[pos + 1];
        if (next == '{' ||
            next == '}' ||
            next == '%' ||
            next == '_' ||
            next == '&' ||
            next == r'$' ||
            next == '#' ||
            next == ' ') {
          buf.write(next);
          pos += 2;
          continue;
        }
        if (next == r'\') {
          buf.write(' ');
          pos += 2;
          continue;
        }
      }
      if (ch == '{') {
        braceDepth++;
        buf.write(ch);
        pos++;
      } else if (ch == '}') {
        braceDepth--;
        if (braceDepth > 0) {
          buf.write(ch);
        }
        pos++;
      } else {
        buf.write(ch);
        pos++;
      }
    }

    return buf.toString();
  }

  /// Reads the raw argument of `\mathbb` (braced or single-character), stopping
  /// safely on unmatched delimiters or matrix separators.
  String readBlackboardBoldRaw({required bool inMatrixEnvironment}) {
    skipWhitespace();
    if (isAtEnd) {
      return '';
    }

    final ch = peekChar;
    if (ch == '}' ||
        ch == ']' ||
        (inMatrixEnvironment && isAtMatrixBoundary())) {
      return '';
    }

    if (ch == '{') {
      pos++; // consume `{`
      final buf = StringBuffer();
      var braceDepth = 1;
      while (!isAtEnd && braceDepth > 0) {
        final cur = peekChar;
        if (cur == '{') {
          braceDepth++;
          buf.write(cur);
          pos++;
        } else if (cur == '}') {
          braceDepth--;
          if (braceDepth > 0) {
            buf.write(cur);
          }
          pos++;
        } else {
          buf.write(cur);
          pos++;
        }
      }
      return buf.toString().trim();
    }

    pos++;
    return ch;
  }

  /// Reads a braced environment name (e.g. `{pmatrix}`) following `\begin` or
  /// `\end`. Restores [pos] when no opening `{` follows.
  ({String? name, bool closed}) readBracedEnvName() {
    final savedPos = pos;
    skipWhitespace();
    if (isAtEnd || peekChar != '{') {
      pos = savedPos;
      return (name: null, closed: false);
    }
    pos++; // consume `{`
    final start = pos;
    while (!isAtEnd && peekChar != '}') {
      pos++;
    }
    final raw = _input.substring(start, pos).trim();
    if (!isAtEnd && peekChar == '}') {
      pos++; // consume `}`
      return (name: raw, closed: true);
    }
    return (name: raw, closed: false);
  }

  /// Non-destructively peeks at `\end{...}` starting at [pos], returning the
  /// trimmed environment name (or `null` if unbraced) and the offset immediately
  /// after the command.
  ({String? name, int endPos}) peekEndCommand() {
    var i = pos + 4; // skip `\end`
    while (i < _input.length && isAsciiWhitespace(_input.codeUnitAt(i))) {
      i++;
    }
    if (i >= _input.length || _input[i] != '{') {
      return (name: null, endPos: pos + 4);
    }
    i++; // skip `{`
    final start = i;
    while (i < _input.length && _input[i] != '}') {
      i++;
    }
    final name = _input.substring(start, i).trim();
    if (i < _input.length && _input[i] == '}') {
      i++; // skip `}`
    }
    return (name: name, endPos: i);
  }

  static bool isAsciiWhitespace(int codeUnit) =>
      codeUnit == 0x20 ||
      codeUnit == 0x09 ||
      codeUnit == 0x0A ||
      codeUnit == 0x0D;

  static bool isAsciiLetter(int codeUnit) =>
      (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
      (codeUnit >= 0x61 && codeUnit <= 0x7A);

  static bool isDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

  static bool isMathOperatorChar(String ch) =>
      ch == '+' || ch == '-' || ch == '=' || ch == '<' || ch == '>';
}
