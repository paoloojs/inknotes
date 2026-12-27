// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Pure-Dart AST-to-plain-text flattener for LaTeX expressions.
library;

import 'latex_ast.dart';
import 'latex_symbols.dart';

/// Converts a parsed [LatexNode] tree into a clean, human-readable plain-text
/// representation suitable for search indexing, clipboard copy, and
/// accessibility labels.
abstract final class LatexPlainTextFormatter {
  /// Flattens [node] and collapses consecutive whitespace into single spaces.
  static String format(LatexNode node) {
    final raw = flattenNode(node);
    return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Flattens [node] into screen-reader-friendly plain text without residual
  /// raw LaTeX backslashes (e.g., unknown command prefixes).
  static String formatForSemantics(LatexNode node) {
    final plain = format(node);
    if (!plain.contains(r'\')) return plain;
    return plain
        .replaceAll(RegExp(r'\\(?=[A-Za-z])'), '')
        .replaceAll(r'\', '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Flattens a single [LatexNode] without outer whitespace trimming.
  static String flattenNode(LatexNode node) {
    switch (node) {
      case LatexGroupNode(:final children):
        return _flattenSequence(children);

      case LatexTextNode(:final text):
        return text;

      case LatexFractionNode(:final numerator, :final denominator):
        final numText = flattenNode(numerator).trim();
        final denText = flattenNode(denominator).trim();
        final formattedNum = _needsParentheses(numerator, numText)
            ? '($numText)'
            : numText;
        final formattedDen = _needsParentheses(denominator, denText)
            ? '($denText)'
            : denText;
        return '$formattedNum/$formattedDen';

      case LatexSqrtNode(:final radicand, :final index):
        final radText = flattenNode(radicand).trim();
        final wrappedRad = _isSimpleToken(radicand, radText)
            ? radText
            : '($radText)';
        if (index != null) {
          final idxText = flattenNode(index).trim();
          if (idxText.isNotEmpty) {
            return '√[$idxText]($radText)';
          }
        }
        return '√$wrappedRad';

      case LatexScriptNode(:final base, :final superscript, :final subscript):
        final buf = StringBuffer(flattenNode(base));
        if (subscript != null) {
          final subText = flattenNode(subscript).trim();
          if (subText.isNotEmpty) {
            buf.write('_');
            buf.write(
              _isSimpleToken(subscript, subText) ? subText : '($subText)',
            );
          }
        }
        if (superscript != null) {
          final supText = flattenNode(superscript).trim();
          if (supText.isNotEmpty) {
            buf.write('^');
            buf.write(
              _isSimpleToken(superscript, supText) ? supText : '($supText)',
            );
          }
        }
        return buf.toString();

      case LatexDelimitedNode(:final left, :final right, :final body):
        final bodyText = flattenNode(body).trim();
        return '$left$bodyText$right';

      case LatexSpaceNode():
        return ' ';

      case LatexMatrixNode(:final kind, :final rows):
        final rowTexts = <String>[];
        for (final row in rows) {
          final cellTexts = row.map((cell) => flattenNode(cell).trim());
          rowTexts.add(cellTexts.join(', '));
        }
        final inner = rowTexts.join('; ');
        return switch (kind) {
          LatexMatrixKind.plain => inner,
          LatexMatrixKind.parens => '($inner)',
          LatexMatrixKind.brackets => '[$inner]',
          LatexMatrixKind.pipes => '|$inner|',
          LatexMatrixKind.cases => '{$inner}',
        };

      case LatexAccentNode(:final kind, :final body):
        final bodyText = flattenNode(body).trim();
        if (bodyText.isEmpty) return kind.name;
        return '${kind.name}($bodyText)';

      case LatexBinomNode(:final top, :final bottom):
        final topText = flattenNode(top).trim();
        final bottomText = flattenNode(bottom).trim();
        return 'binom($topText, $bottomText)';
    }
  }

  static String _flattenSequence(List<LatexNode> nodes) {
    if (nodes.isEmpty) return '';
    final buf = StringBuffer();
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      final prev = i > 0 ? nodes[i - 1] : null;
      final next = i + 1 < nodes.length ? nodes[i + 1] : null;

      if (node is LatexSpaceNode) {
        if (buf.isNotEmpty && !buf.toString().endsWith(' ')) {
          buf.write(' ');
        }
        continue;
      }

      if (node is LatexTextNode && node.isOperator) {
        final isLargeOp = LatexSymbols.largeOperatorChars.contains(node.text);
        final isUnarySign =
            (node.text == '-' || node.text == '+') &&
            (prev == null ||
                (prev is LatexTextNode &&
                    (prev.isOperator ||
                        prev.text == '(' ||
                        prev.text == '[' ||
                        prev.text == '{' ||
                        prev.text == ',')));
        if (isUnarySign) {
          buf.write(node.text);
        } else if (isLargeOp) {
          if (buf.isNotEmpty && !buf.toString().endsWith(' ')) {
            buf.write(' ');
          }
          buf.write(node.text);
          if (next != null && next is! LatexSpaceNode) {
            buf.write(' ');
          }
        } else {
          if (buf.isNotEmpty && !buf.toString().endsWith(' ')) {
            buf.write(' ');
          }
          buf.write(node.text);
          if (next != null && next is! LatexSpaceNode) {
            buf.write(' ');
          }
        }
        continue;
      }

      if (node is LatexTextNode && node.isFunction) {
        buf.write(node.text);
        if (next != null && !_startsWithOpeningPunctuation(next)) {
          buf.write(' ');
        }
        continue;
      }

      final text = flattenNode(node);
      buf.write(text);

      // Add a space after a scripted large operator or limit function
      // (e.g. `\sum_{i=1}^n x_i`, `\lim_{x \to 0} f(x)`).
      if (node is LatexScriptNode && next != null && next is! LatexSpaceNode) {
        if (LatexSymbols.supportsStackedLimits(node.base)) {
          buf.write(' ');
        } else if (node.base is LatexTextNode &&
            (node.base as LatexTextNode).isFunction &&
            !_startsWithOpeningPunctuation(next)) {
          buf.write(' ');
        }
      }
    }
    return buf.toString();
  }

  static bool _startsWithOpeningPunctuation(LatexNode node) {
    if (node is LatexDelimitedNode) return true;
    if (node is LatexSpaceNode) return true;
    if (node is LatexTextNode) {
      return node.text == '(' ||
          node.text == '[' ||
          node.text == '{' ||
          node.text == ',' ||
          node.text == '.' ||
          node.text == ';';
    }
    return false;
  }

  static bool _isSimpleToken(LatexNode node, String flatText) {
    if (flatText.isEmpty) return true;
    if (flatText.length == 1) return true;
    if (node is LatexTextNode && !node.isOperator) {
      return !flatText.contains(' ');
    }
    if (node is LatexGroupNode && node.children.length == 1) {
      return _isSimpleToken(node.children.first, flatText);
    }
    return false;
  }

  static bool _needsParentheses(LatexNode node, String flatText) {
    if (flatText.isEmpty) return false;
    if (node is LatexDelimitedNode) return false;
    if (node is LatexTextNode) return false;
    if (node is LatexGroupNode) {
      if (node.children.length <= 1) {
        return node.children.isNotEmpty &&
            _needsParentheses(node.children.first, flatText);
      }
      return true;
    }
    if (node is LatexFractionNode) return true;
    return false;
  }
}
