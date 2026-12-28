// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:path/path.dart' as p;

/// Package name declared in `pubspec.yaml`, used to resolve `package:` URIs
/// back to repository-relative `lib/...` paths.
const String kInkNotesPackageName = 'ink_notes';

/// Kind of Dart library directive extracted by [scanDartDirectives].
enum DirectiveKind { importDirective, exportDirective }

/// Single `import` or `export` URI discovered in a Dart source file.
final class DartDirective {
  const DartDirective({
    required this.kind,
    required this.uri,
    required this.line,
  });

  final DirectiveKind kind;
  final String uri;
  final int line;

  String get keyword =>
      kind == DirectiveKind.importDirective ? 'import' : 'export';
}

enum _TokenKind { identifier, stringLiteral, symbol }

final class _Token {
  const _Token(this.kind, this.text, this.line);

  final _TokenKind kind;
  final String text;
  final int line;
}

/// Resolves a Dart directive [uri] appearing inside [sourcePosixPath] (e.g.
/// `lib/features/library/domain/notebook.dart`) into a normalized POSIX
/// `lib/...` path when it targets the local `ink_notes` package.
///
/// Returns `null` for SDK (`dart:...`) and third-party (`package:...`) URIs.
String? resolveInternalLibPath(
  String sourcePosixPath,
  String uri, {
  String packageName = kInkNotesPackageName,
}) {
  final trimmed = uri.trim();
  if (trimmed.isEmpty) return null;

  final pkgPrefix = 'package:$packageName/';
  if (trimmed.startsWith(pkgPrefix)) {
    final normalized = p.posix.normalize(
      'lib/${trimmed.substring(pkgPrefix.length)}',
    );
    return normalized.startsWith('lib/') ? normalized : null;
  }

  // Any other URI scheme (dart:, package:<other>, http:, etc.) is external.
  final colonIndex = trimmed.indexOf(':');
  final slashIndex = trimmed.indexOf('/');
  if (colonIndex > 0 && (slashIndex == -1 || colonIndex < slashIndex)) {
    return null;
  }

  final dir = p.posix.dirname(sourcePosixPath);
  final resolved = p.posix.normalize(p.posix.join(dir, trimmed));
  return resolved.startsWith('lib/') ? resolved : null;
}

/// Scans [source] and returns all top-level `import` and `export` directive
/// URIs (including conditional `if (...) '...'` URIs), ignoring line comments,
/// nested block comments, and string literals in code or documentation.
List<DartDirective> scanDartDirectives(String source) {
  final tokens = _tokenizeTopLevel(source);
  final results = <DartDirective>[];

  var i = 0;
  var atStatementStart = true;

  while (i < tokens.length) {
    final token = tokens[i];

    // Skip top-level metadata annotations (`@deprecated`, `@pragma('...')`)
    // before directives while keeping statement-start state intact.
    if (atStatementStart &&
        token.kind == _TokenKind.symbol &&
        token.text == '@') {
      i++;
      while (i < tokens.length && tokens[i].kind == _TokenKind.identifier) {
        i++;
        if (i < tokens.length &&
            tokens[i].kind == _TokenKind.symbol &&
            tokens[i].text == '.') {
          i++;
        } else {
          break;
        }
      }
      if (i < tokens.length &&
          tokens[i].kind == _TokenKind.symbol &&
          tokens[i].text == '(') {
        i = _skipBalanced(tokens, i, '(', ')');
      }
      continue;
    }

    if (atStatementStart &&
        token.kind == _TokenKind.identifier &&
        (token.text == 'import' || token.text == 'export') &&
        i + 1 < tokens.length &&
        tokens[i + 1].kind == _TokenKind.stringLiteral) {
      final kind = token.text == 'import'
          ? DirectiveKind.importDirective
          : DirectiveKind.exportDirective;
      final directiveLine = token.line;
      results.add(
        DartDirective(kind: kind, uri: tokens[i + 1].text, line: directiveLine),
      );
      i += 2;

      // Consume the rest of the directive up to `;`, capturing conditional
      // `if (...) 'uri'` targets as well.
      while (i < tokens.length) {
        final cur = tokens[i];
        if (cur.kind == _TokenKind.symbol && cur.text == ';') {
          i++;
          break;
        }
        if (cur.kind == _TokenKind.identifier &&
            cur.text == 'if' &&
            i + 1 < tokens.length &&
            tokens[i + 1].kind == _TokenKind.symbol &&
            tokens[i + 1].text == '(') {
          i = _skipBalanced(tokens, i + 1, '(', ')');
          if (i < tokens.length && tokens[i].kind == _TokenKind.stringLiteral) {
            results.add(
              DartDirective(
                kind: kind,
                uri: tokens[i].text,
                line: tokens[i].line,
              ),
            );
            i++;
          }
          continue;
        }
        i++;
      }
      atStatementStart = true;
      continue;
    }

    if (token.kind == _TokenKind.symbol && token.text == ';') {
      atStatementStart = true;
    } else if (token.kind == _TokenKind.symbol && token.text == '{') {
      i = _skipBalanced(tokens, i, '{', '}');
      atStatementStart = true;
      continue;
    } else {
      atStatementStart = false;
    }
    i++;
  }

  return results;
}

int _skipBalanced(
  List<_Token> tokens,
  int startIndex,
  String open,
  String close,
) {
  var depth = 0;
  var i = startIndex;
  while (i < tokens.length) {
    final t = tokens[i];
    if (t.kind == _TokenKind.symbol) {
      if (t.text == open) {
        depth++;
      } else if (t.text == close) {
        depth--;
        if (depth == 0) return i + 1;
      }
    }
    i++;
  }
  return i;
}

List<_Token> _tokenizeTopLevel(String source) {
  final tokens = <_Token>[];
  final length = source.length;
  var i = 0;
  var line = 1;

  int advanceNewline(int pos) {
    if (source.codeUnitAt(pos) == 0x0D &&
        pos + 1 < length &&
        source.codeUnitAt(pos + 1) == 0x0A) {
      line++;
      return pos + 2;
    }
    line++;
    return pos + 1;
  }

  while (i < length) {
    final code = source.codeUnitAt(i);

    // Whitespace
    if (code == 0x20 || code == 0x09 || code == 0x0C) {
      i++;
      continue;
    }
    if (code == 0x0A || code == 0x0D) {
      i = advanceNewline(i);
      continue;
    }

    // Line comment `// ...`
    if (code == 0x2F && i + 1 < length && source.codeUnitAt(i + 1) == 0x2F) {
      i += 2;
      while (i < length) {
        final c = source.codeUnitAt(i);
        if (c == 0x0A || c == 0x0D) break;
        i++;
      }
      continue;
    }

    // Nested block comment `/* ... */`
    if (code == 0x2F && i + 1 < length && source.codeUnitAt(i + 1) == 0x2A) {
      var depth = 1;
      i += 2;
      while (i < length && depth > 0) {
        final c = source.codeUnitAt(i);
        if (c == 0x0A || c == 0x0D) {
          i = advanceNewline(i);
        } else if (c == 0x2F &&
            i + 1 < length &&
            source.codeUnitAt(i + 1) == 0x2A) {
          depth++;
          i += 2;
        } else if (c == 0x2A &&
            i + 1 < length &&
            source.codeUnitAt(i + 1) == 0x2F) {
          depth--;
          i += 2;
        } else {
          i++;
        }
      }
      continue;
    }

    // Raw string `r'...'`, `r"..."`, `r'''...'''`, `r"""..."""`
    final isRawString =
        code == 0x72 &&
        i + 1 < length &&
        (source.codeUnitAt(i + 1) == 0x27 || source.codeUnitAt(i + 1) == 0x22);
    if (isRawString || code == 0x27 || code == 0x22) {
      final tokenLine = line;
      final isRaw = isRawString;
      if (isRaw) i++;
      final quote = source.codeUnitAt(i);
      final isTriple =
          i + 2 < length &&
          source.codeUnitAt(i + 1) == quote &&
          source.codeUnitAt(i + 2) == quote;
      i += isTriple ? 3 : 1;
      final contentStart = i;
      var contentEnd = i;

      while (i < length) {
        final c = source.codeUnitAt(i);
        if (c == 0x0A || c == 0x0D) {
          i = advanceNewline(i);
          if (!isTriple) {
            contentEnd = i;
            break;
          }
          continue;
        }
        if (!isRaw && c == 0x5C) {
          i += (i + 1 < length) ? 2 : 1;
          continue;
        }
        if (isTriple) {
          if (c == quote &&
              i + 2 < length &&
              source.codeUnitAt(i + 1) == quote &&
              source.codeUnitAt(i + 2) == quote) {
            contentEnd = i;
            i += 3;
            break;
          }
        } else if (c == quote) {
          contentEnd = i;
          i++;
          break;
        }
        i++;
      }

      tokens.add(
        _Token(
          _TokenKind.stringLiteral,
          source.substring(contentStart, contentEnd),
          tokenLine,
        ),
      );
      continue;
    }

    // Identifier
    if (_isIdentStart(code)) {
      final tokenLine = line;
      final start = i;
      i++;
      while (i < length && _isIdentPart(source.codeUnitAt(i))) {
        i++;
      }
      tokens.add(
        _Token(_TokenKind.identifier, source.substring(start, i), tokenLine),
      );
      continue;
    }

    // Single-character symbol
    tokens.add(_Token(_TokenKind.symbol, source[i], line));
    i++;
  }

  return tokens;
}

bool _isIdentStart(int c) =>
    (c >= 0x41 && c <= 0x5A) || // A-Z
    (c >= 0x61 && c <= 0x7A) || // a-z
    c == 0x5F || // _
    c == 0x24; // $

bool _isIdentPart(int c) => _isIdentStart(c) || (c >= 0x30 && c <= 0x39);
