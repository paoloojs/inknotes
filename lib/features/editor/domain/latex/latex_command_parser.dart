// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Backslash command and `\begin{...}...\end{...}` environment parsing for the
/// pure-Dart LaTeX engine.
library;

import 'latex_ast.dart';
import 'latex_scanner.dart';
import 'latex_symbols.dart';

/// Narrow recursive-parsing callback interface implemented by `LatexParser` so
/// command and environment parsing stays strictly acyclic and independently
/// testable.
abstract interface class LatexParseContext {
  LatexScanner get scanner;

  bool get inMatrixEnvironment;

  bool get inBracedGroup;

  List<String> get envStack;

  List<LatexNode> parseSequence({
    required int depth,
    required bool stopAtCloseBrace,
    required bool stopAtRightCommand,
    required bool stopAtCloseBracket,
    bool stopBeforeCloseBrace = false,
    bool stopAtMatrixSeparators = false,
    bool stopAtEndCommand = false,
  });

  LatexNode parseArgument(int depth);

  LatexNode collapseNodes(List<LatexNode> children);

  void pushEnvironment(String envName, {required bool isMatrix});

  void popEnvironment({required bool isMatrix});
}

/// Parses backslash commands (`\frac`, `\sqrt`, `\left...\right`, `\binom`,
/// accents, `\mathbb`, `\text`, Greek/STEM symbols, functions) and LaTeX
/// environments (`matrix`, `pmatrix`, `bmatrix`, `vmatrix`, `cases`, and
/// graceful unknown-environment fallbacks).
final class LatexCommandParser {
  const LatexCommandParser(this._context);

  final LatexParseContext _context;

  LatexScanner get _scanner => _context.scanner;

  /// Parses a backslash-prefixed command starting at the `\` character.
  LatexNode parseCommand(int depth) {
    // Consume `\`
    _scanner.advance();
    if (_scanner.isAtEnd) {
      return const LatexTextNode(r'\');
    }

    // Single-character non-letter command (e.g. `\,`, `\:`, `\;`, `\ `, `\{`, `\}`, `\%`, `\_`, `\\`)
    if (!LatexScanner.isAsciiLetter(_scanner.peekCodeUnit)) {
      return LatexSymbols.resolveSingleCharCommand(_scanner.consumeChar());
    }

    final name = _scanner.readCommandName();

    // Accent commands (`\vec`, `\hat`, `\overline`, `\bar`, `\dot`, `\ddot`, `\tilde`, ...)
    final accentKind = LatexSymbols.accentCommands[name];
    if (accentKind != null) {
      return LatexAccentNode(
        kind: accentKind,
        body: _context.parseArgument(depth + 1),
      );
    }

    // Structural & special commands
    switch (name) {
      case 'frac':
      case 'dfrac':
      case 'tfrac':
        final numerator = _context.parseArgument(depth + 1);
        final denominator = _context.parseArgument(depth + 1);
        return LatexFractionNode(
          numerator: numerator,
          denominator: denominator,
        );

      case 'binom':
      case 'dbinom':
      case 'tbinom':
        final top = _context.parseArgument(depth + 1);
        final bottom = _context.parseArgument(depth + 1);
        return LatexBinomNode(top: top, bottom: bottom);

      case 'mathbb':
        return _parseBlackboardBold();

      case 'begin':
        return _parseBeginEnvironment(depth);

      case 'end':
        final parsed = _scanner.readBracedEnvName();
        if (parsed.name == null) {
          return const LatexTextNode(r'\end');
        }
        return LatexTextNode(
          parsed.closed ? '\\end{${parsed.name}}' : '\\end{${parsed.name}',
        );

      case 'limits':
      case 'nolimits':
        return const LatexTextNode('');

      case 'sqrt':
        return _parseSqrt(depth);

      case 'left':
        return _parseLeftRight(depth);

      case 'right':
        // Stray `\right` without a matching `\left`: degrade gracefully.
        final delim = _scanner.readDelimiter();
        return LatexTextNode(delim ?? r'\right');

      case 'text':
      case 'mathrm':
      case 'textrm':
      case 'mathbf':
        return LatexTextNode(
          _scanner.readTextCommandBody(),
          isMathItalic: false,
          isFunction: false,
        );

      case 'operatorname':
        return LatexTextNode(
          _scanner.readTextCommandBody(),
          isMathItalic: false,
          isFunction: true,
        );

      case 'quad':
        return const LatexSpaceNode(1.0);

      case 'qquad':
        return const LatexSpaceNode(2.0);
    }

    // Known Greek & STEM symbol map
    final symbolNode = LatexSymbols.resolveSymbolCommand(name);
    if (symbolNode != null) {
      return symbolNode;
    }

    // Known standard math functions (`\sin`, `\cos`, `\lim`, ...)
    if (LatexSymbols.standardFunctions.contains(name)) {
      return LatexTextNode(name, isFunction: true);
    }

    // Unknown command: degrade gracefully to literal text
    return LatexTextNode('\\$name');
  }

  LatexNode _parseSqrt(int depth) {
    _scanner.skipWhitespace();
    LatexNode? indexNode;
    if (!_scanner.isAtEnd && _scanner.peekChar == '[') {
      _scanner.advance();
      final idxChildren = _context.parseSequence(
        depth: depth + 1,
        stopAtCloseBrace: false,
        stopAtRightCommand: false,
        stopAtCloseBracket: true,
      );
      if (idxChildren.length == 1) {
        indexNode = idxChildren.first;
      } else if (idxChildren.isNotEmpty) {
        indexNode = LatexGroupNode(List<LatexNode>.unmodifiable(idxChildren));
      }
    }
    final radicand = _context.parseArgument(depth + 1);
    return LatexSqrtNode(radicand: radicand, index: indexNode);
  }

  LatexNode _parseLeftRight(int depth) {
    final leftDelim = _scanner.readDelimiter();
    if (leftDelim == null) {
      return const LatexTextNode(r'\left');
    }

    final bodyChildren = _context.parseSequence(
      depth: depth + 1,
      stopAtCloseBrace: false,
      stopAtRightCommand: true,
      stopAtCloseBracket: false,
      stopBeforeCloseBrace: _context.inBracedGroup,
      stopAtMatrixSeparators: _context.inMatrixEnvironment,
      stopAtEndCommand: _context.inMatrixEnvironment,
    );

    var rightDelim = '';
    if (!_scanner.isAtEnd && _scanner.lookingAtCommand('right')) {
      _scanner.advance(6); // consume `\right`
      rightDelim = _scanner.readDelimiter() ?? '';
    }

    final body = _context.collapseNodes(bodyChildren);
    return LatexDelimitedNode(left: leftDelim, right: rightDelim, body: body);
  }

  LatexNode _parseBlackboardBold() {
    final raw = _scanner.readBlackboardBoldRaw(
      inMatrixEnvironment: _context.inMatrixEnvironment,
    );
    if (raw.isEmpty) {
      return const LatexTextNode('', isMathItalic: false);
    }
    return LatexTextNode(
      LatexSymbols.mapBlackboardBold(raw),
      isMathItalic: false,
    );
  }

  LatexNode _parseBeginEnvironment(int depth) {
    final parsed = _scanner.readBracedEnvName();
    if (parsed.name == null) {
      return const LatexTextNode(r'\begin');
    }
    if (!parsed.closed) {
      return LatexTextNode('\\begin{${parsed.name}');
    }
    final envName = parsed.name!;
    final matrixKind = LatexSymbols.matrixKindForEnvironment(envName);
    if (matrixKind != null) {
      return _parseMatrixEnvironment(matrixKind, envName, depth);
    }
    return _parseUnknownEnvironment(envName, depth);
  }

  LatexNode _parseMatrixEnvironment(
    LatexMatrixKind kind,
    String envName,
    int depth,
  ) {
    _context.pushEnvironment(envName, isMatrix: true);
    try {
      final rows = <List<LatexNode>>[];
      var currentRow = <LatexNode>[];

      while (!_scanner.isAtEnd) {
        final cellStart = _scanner.pos;
        final cellChildren = _context.parseSequence(
          depth: depth + 1,
          stopAtCloseBrace: false,
          stopAtRightCommand: false,
          stopAtCloseBracket: false,
          stopAtMatrixSeparators: true,
          stopAtEndCommand: true,
        );

        final cellNode = _context.collapseNodes(cellChildren);
        final cellIsEmpty = cellChildren.isEmpty;

        _scanner.skipWhitespace();
        if (_scanner.isAtEnd) {
          if (currentRow.isNotEmpty || !cellIsEmpty) {
            currentRow.add(cellNode);
            rows.add(List<LatexNode>.unmodifiable(currentRow));
            currentRow = <LatexNode>[];
          }
          break;
        }

        if (_scanner.peekChar == '&') {
          _scanner.advance();
          currentRow.add(cellNode);
          continue;
        }

        if (_scanner.lookingAtRowBreak()) {
          _scanner.advance(2); // consume `\\`
          currentRow.add(cellNode);
          rows.add(List<LatexNode>.unmodifiable(currentRow));
          currentRow = <LatexNode>[];
          continue;
        }

        if (_scanner.lookingAtCommand('end')) {
          final endInfo = _scanner.peekEndCommand();
          if (!_matchesOuterEnvironment(endInfo.name, envName)) {
            _scanner.pos = endInfo.endPos;
          }
          if (currentRow.isNotEmpty || !cellIsEmpty) {
            currentRow.add(cellNode);
            rows.add(List<LatexNode>.unmodifiable(currentRow));
            currentRow = <LatexNode>[];
          }
          break;
        }

        if (_scanner.pos == cellStart) {
          break;
        }
      }

      if (currentRow.isNotEmpty) {
        currentRow.add(const LatexGroupNode(<LatexNode>[]));
        rows.add(List<LatexNode>.unmodifiable(currentRow));
      }

      return LatexMatrixNode(
        kind: kind,
        rows: List<List<LatexNode>>.unmodifiable(rows),
      );
    } finally {
      _context.popEnvironment(isMatrix: true);
    }
  }

  LatexNode _parseUnknownEnvironment(String envName, int depth) {
    _context.pushEnvironment(envName, isMatrix: false);
    try {
      final children = _context.parseSequence(
        depth: depth + 1,
        stopAtCloseBrace: false,
        stopAtRightCommand: false,
        stopAtCloseBracket: false,
        stopAtMatrixSeparators: false,
        stopAtEndCommand: true,
      );
      _scanner.skipWhitespace();
      if (!_scanner.isAtEnd && _scanner.lookingAtCommand('end')) {
        final endInfo = _scanner.peekEndCommand();
        if (!_matchesOuterEnvironment(endInfo.name, envName)) {
          _scanner.pos = endInfo.endPos;
        }
      }
      return LatexGroupNode(List<LatexNode>.unmodifiable(children));
    } finally {
      _context.popEnvironment(isMatrix: false);
    }
  }

  bool _matchesOuterEnvironment(String? endName, String currentEnvName) {
    final stack = _context.envStack;
    return endName != null &&
        endName != currentEnvName &&
        stack.length > 1 &&
        stack.sublist(0, stack.length - 1).contains(endName);
  }
}
