// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Pure-Dart resilient recursive-descent LaTeX expression and script parser.
library;

import 'latex_ast.dart';
import 'latex_command_parser.dart';
import 'latex_scanner.dart';
import 'latex_symbols.dart';

/// Recursive-descent LaTeX parser converting raw LaTeX source into an immutable
/// [LatexGroupNode] AST.
///
/// Strictly resilient: never throws on malformed, truncated, deeply nested, or
/// unknown input; unbalanced or unrecognized tokens degrade gracefully into
/// literal [LatexTextNode]s while guaranteeing forward progress on every step.
final class LatexParser implements LatexParseContext {
  LatexParser(String input) : scanner = LatexScanner(input);

  static const int maxDepth = 64;

  @override
  final LatexScanner scanner;

  @override
  final List<String> envStack = <String>[];

  int _matrixEnvDepth = 0;
  int _braceGroupDepth = 0;

  late final LatexCommandParser _commands = LatexCommandParser(this);

  @override
  bool get inMatrixEnvironment => _matrixEnvDepth > 0;

  @override
  bool get inBracedGroup => _braceGroupDepth > 0;

  @override
  void pushEnvironment(String envName, {required bool isMatrix}) {
    envStack.add(envName);
    if (isMatrix) {
      _matrixEnvDepth++;
    }
  }

  @override
  void popEnvironment({required bool isMatrix}) {
    if (isMatrix) {
      _matrixEnvDepth--;
    }
    envStack.removeLast();
  }

  /// Parses the full input into a root [LatexGroupNode].
  LatexGroupNode parseRoot() {
    final nodes = parseSequence(
      depth: 0,
      stopAtCloseBrace: false,
      stopAtRightCommand: false,
      stopAtCloseBracket: false,
    );
    return LatexGroupNode(List<LatexNode>.unmodifiable(nodes));
  }

  @override
  List<LatexNode> parseSequence({
    required int depth,
    required bool stopAtCloseBrace,
    required bool stopAtRightCommand,
    required bool stopAtCloseBracket,
    bool stopBeforeCloseBrace = false,
    bool stopAtMatrixSeparators = false,
    bool stopAtEndCommand = false,
  }) {
    final nodes = <LatexNode>[];

    while (!scanner.isAtEnd) {
      scanner.skipWhitespace();
      if (scanner.isAtEnd) break;

      final ch = scanner.peekChar;
      if (stopAtCloseBrace && ch == '}') {
        scanner.advance();
        break;
      }
      if (stopBeforeCloseBrace && ch == '}') {
        break;
      }
      if (stopAtCloseBracket && ch == ']') {
        scanner.advance();
        break;
      }
      if (stopAtRightCommand && scanner.lookingAtCommand('right')) {
        break;
      }
      if (stopAtMatrixSeparators &&
          (ch == '&' || scanner.lookingAtRowBreak())) {
        break;
      }
      if (stopAtEndCommand && scanner.lookingAtCommand('end')) {
        break;
      }

      final startPos = scanner.pos;
      final node = _parseAtomWithScripts(depth);
      if (node != null) {
        nodes.add(node);
      }
      // Absolute safety guard: guarantee forward progress on every iteration.
      if (scanner.pos == startPos) {
        nodes.add(LatexTextNode(scanner.consumeChar()));
      }
    }

    return nodes;
  }

  LatexNode? _parseAtomWithScripts(int depth) {
    scanner.skipWhitespace();
    if (scanner.isAtEnd) return null;

    final ch = scanner.peekChar;

    // Handle bare leading '^' or '_' gracefully (e.g. `^{14}C` or malformed `^`).
    if (ch == '^' || ch == '_') {
      return _parseBareScript(depth);
    }

    final base = _parsePrimaryAtom(depth);
    if (base == null) return null;

    return _attachScripts(base, depth);
  }

  LatexNode _parseBareScript(int depth) {
    final ch = scanner.consumeChar();
    scanner.skipWhitespace();
    if (scanner.isAtEnd ||
        scanner.peekChar == '}' ||
        scanner.peekChar == ']' ||
        (inMatrixEnvironment && scanner.isAtMatrixBoundary())) {
      return LatexTextNode(ch);
    }
    final arg = parseArgument(depth + 1);
    final scriptNode = ch == '^'
        ? LatexScriptNode(base: const LatexTextNode(''), superscript: arg)
        : LatexScriptNode(base: const LatexTextNode(''), subscript: arg);
    return _attachScripts(scriptNode, depth);
  }

  LatexNode _attachScripts(LatexNode base, int depth) {
    var currentBase = base;
    LatexNode? superscript;
    LatexNode? subscript;
    bool? explicitStackLimits;

    // If base was already a script node from bare script, merge cleanly.
    if (currentBase is LatexScriptNode &&
        (currentBase.superscript == null || currentBase.subscript == null)) {
      superscript = currentBase.superscript;
      subscript = currentBase.subscript;
      if (currentBase.stackLimits) {
        explicitStackLimits = true;
      }
      currentBase = currentBase.base;
    }

    while (!scanner.isAtEnd) {
      final savedPos = scanner.pos;
      scanner.skipWhitespace();
      if (scanner.isAtEnd) {
        scanner.pos = savedPos;
        break;
      }

      if (scanner.lookingAtCommand('limits')) {
        scanner.advance(7); // consume `\limits`
        explicitStackLimits = true;
        continue;
      }
      if (scanner.lookingAtCommand('nolimits')) {
        scanner.advance(9); // consume `\nolimits`
        explicitStackLimits = false;
        continue;
      }

      final ch = scanner.peekChar;
      if (ch == '^') {
        scanner.advance();
        final arg = parseArgument(depth + 1);
        if (superscript == null) {
          superscript = arg;
        } else {
          // Malformed double superscript (e.g. `x^2^3`): wrap cleanly.
          final stack =
              explicitStackLimits ??
              LatexSymbols.supportsStackedLimits(currentBase);
          currentBase = LatexScriptNode(
            base: currentBase,
            superscript: superscript,
            subscript: subscript,
            stackLimits: stack,
          );
          explicitStackLimits = null;
          superscript = arg;
          subscript = null;
        }
      } else if (ch == '_') {
        scanner.advance();
        final arg = parseArgument(depth + 1);
        if (subscript == null) {
          subscript = arg;
        } else {
          // Malformed double subscript (e.g. `x_a_b`): wrap cleanly.
          final stack =
              explicitStackLimits ??
              LatexSymbols.supportsStackedLimits(currentBase);
          currentBase = LatexScriptNode(
            base: currentBase,
            superscript: superscript,
            subscript: subscript,
            stackLimits: stack,
          );
          explicitStackLimits = null;
          superscript = null;
          subscript = arg;
        }
      } else {
        scanner.pos = savedPos;
        break;
      }
    }

    if (superscript != null || subscript != null) {
      final stack =
          explicitStackLimits ??
          LatexSymbols.supportsStackedLimits(currentBase);
      return LatexScriptNode(
        base: currentBase,
        superscript: superscript,
        subscript: subscript,
        stackLimits: stack,
      );
    }
    return currentBase;
  }

  LatexNode? _parsePrimaryAtom(int depth) {
    scanner.skipWhitespace();
    if (scanner.isAtEnd) return null;

    if (depth >= maxDepth) {
      return LatexTextNode(scanner.consumeChar());
    }

    final ch = scanner.peekChar;

    // Braced group `{ ... }`
    if (ch == '{') {
      scanner.advance();
      _braceGroupDepth++;
      try {
        final children = parseSequence(
          depth: depth + 1,
          stopAtCloseBrace: true,
          stopAtRightCommand: false,
          stopAtCloseBracket: false,
        );
        return LatexGroupNode(List<LatexNode>.unmodifiable(children));
      } finally {
        _braceGroupDepth--;
      }
    }

    // Stray closing brace at top-level or inside non-brace context
    if (ch == '}') {
      scanner.advance();
      return const LatexTextNode('}');
    }

    // Command starting with `\`
    if (ch == r'\') {
      return _commands.parseCommand(depth);
    }

    // Numbers (digits with optional decimal point followed by digits)
    if (LatexScanner.isDigit(scanner.peekCodeUnit)) {
      return LatexTextNode(scanner.readNumber());
    }

    // Single ASCII letter -> math italic variable
    if (LatexScanner.isAsciiLetter(scanner.peekCodeUnit)) {
      scanner.advance();
      return LatexTextNode(ch, isMathItalic: true);
    }

    // Standard math operators
    if (LatexScanner.isMathOperatorChar(ch)) {
      scanner.advance();
      return LatexTextNode(ch, isOperator: true);
    }

    // Any other literal character (punctuation, unicode, parentheses, etc.)
    scanner.advance();
    return LatexTextNode(ch);
  }

  @override
  LatexNode parseArgument(int depth) {
    scanner.skipWhitespace();
    if (scanner.isAtEnd) return const LatexTextNode('');

    if (depth >= maxDepth) {
      return LatexTextNode(scanner.consumeChar());
    }

    final ch = scanner.peekChar;

    // Braced argument `{ ... }`
    if (ch == '{') {
      scanner.advance();
      _braceGroupDepth++;
      try {
        final children = parseSequence(
          depth: depth + 1,
          stopAtCloseBrace: true,
          stopAtRightCommand: false,
          stopAtCloseBracket: false,
        );
        return collapseNodes(children);
      } finally {
        _braceGroupDepth--;
      }
    }

    // Unexpected closing brace / bracket or matrix boundary when argument is missing
    if (ch == '}' ||
        ch == ']' ||
        (inMatrixEnvironment && scanner.isAtMatrixBoundary())) {
      return const LatexTextNode('');
    }

    // Command argument (e.g. `\frac\alpha\beta` or `x^\infty`)
    if (ch == r'\') {
      return _commands.parseCommand(depth);
    }

    // Single-character argument (standard LaTeX rule: `x_12` -> `x_1` then `2`)
    scanner.advance();
    if (LatexScanner.isAsciiLetter(ch.codeUnitAt(0))) {
      return LatexTextNode(ch, isMathItalic: true);
    }
    if (LatexScanner.isMathOperatorChar(ch)) {
      return LatexTextNode(ch, isOperator: true);
    }
    return LatexTextNode(ch);
  }

  @override
  LatexNode collapseNodes(List<LatexNode> children) {
    if (children.length == 1) return children.first;
    return LatexGroupNode(List<LatexNode>.unmodifiable(children));
  }
}
