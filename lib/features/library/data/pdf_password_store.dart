// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

/// Request metadata passed to the UI prompt callback when an encrypted PDF
/// requires a user password.
final class PdfPasswordRequest {
  const PdfPasswordRequest({
    required this.filePath,
    required this.documentTitle,
    required this.isRetry,
  });

  final String filePath;
  final String documentTitle;
  final bool isRetry;
}

/// Asynchronous callback invoked to ask the user for a PDF password.
///
/// Returning `null` signals cancellation (causing `pdfrx` to throw
/// [PdfPasswordException]).
typedef PdfPasswordPromptCallback = Future<String?> Function(
  PdfPasswordRequest request,
);

/// Strictly in-memory password cache and interactive prompt coordinator for
/// password-protected PDF documents opened via `pdfrx`.
///
/// Passwords are held only in process memory for the active session and are
/// never persisted to disk, SQLite, or preference files.
final class PdfPasswordStore {
  final Map<String, String> _passwords = <String, String>{};
  PdfPasswordPromptCallback? _promptCallback;

  /// Normalizes a filesystem path into a canonical cache key using POSIX `/`
  /// separators.
  static String normalizeKey(String filePath) =>
      filePath.replaceAll('\\', '/').trim();

  /// Registers or replaces the global UI callback used when a PDF requires a
  /// password and no valid cached entry is available.
  void setPromptCallback(PdfPasswordPromptCallback? callback) {
    _promptCallback = callback;
  }

  /// Clears the registered UI callback only when it matches [callback].
  void clearPromptCallback(PdfPasswordPromptCallback callback) {
    if (identical(_promptCallback, callback) || _promptCallback == callback) {
      _promptCallback = null;
    }
  }

  /// Caches a non-empty [password] in memory for [filePath].
  void remember(String filePath, String password) {
    final key = normalizeKey(filePath);
    if (key.isEmpty || password.isEmpty) return;
    _passwords[key] = password;
  }

  /// Looks up a previously remembered password for [filePath], or `null`.
  String? get(String filePath) {
    final key = normalizeKey(filePath);
    if (key.isEmpty) return null;
    return _passwords[key];
  }

  /// Evicts any cached password for [filePath].
  void invalidate(String filePath) {
    final key = normalizeKey(filePath);
    if (key.isEmpty) return;
    _passwords.remove(key);
  }

  /// Evicts all cached passwords from memory.
  void clear() {
    _passwords.clear();
  }

  /// Number of document paths currently cached in memory.
  int get cachedCount => _passwords.length;

  /// Creates a `pdfrx` [PdfPasswordProvider] matching `pdfrx`'s retry loop:
  ///
  /// 1. On the first invocation, returns a cached non-empty password for
  ///    [filePath] (or [aliasPath]) once without prompting.
  /// 2. If invoked again after a submitted password failed (cached or
  ///    user-entered), evicts the wrong password from both keys.
  /// 3. Prompts via [promptOverride] or the registered prompt callback with
  ///    `isRetry: false` on the first interactive prompt and `isRetry: true`
  ///    on subsequent interactive retries.
  /// 4. Returns `null` when cancelled or when no prompt callback is registered.
  /// 5. Caches any non-empty entered password under [filePath] (and [aliasPath]
  ///    if provided) before returning it.
  PdfPasswordProvider createPasswordProvider({
    required String filePath,
    String? aliasPath,
    String? documentTitle,
    PdfPasswordPromptCallback? promptOverride,
  }) {
    var triedCached = false;
    var hasSubmittedAttempt = false;
    var hasPrompted = false;

    final resolvedTitle =
        (documentTitle != null && documentTitle.trim().isNotEmpty)
        ? documentTitle.trim()
        : _extractDisplayName(filePath);

    return () async {
      if (hasSubmittedAttempt) {
        invalidate(filePath);
        if (aliasPath != null) {
          invalidate(aliasPath);
        }
      }

      if (!triedCached) {
        triedCached = true;
        final cached =
            get(filePath) ?? (aliasPath != null ? get(aliasPath) : null);
        if (cached != null && cached.isNotEmpty) {
          hasSubmittedAttempt = true;
          remember(filePath, cached);
          if (aliasPath != null) {
            remember(aliasPath, cached);
          }
          return cached;
        }
      }

      final callback = promptOverride ?? _promptCallback;
      if (callback == null) {
        return null;
      }

      final isRetry = hasPrompted;
      hasPrompted = true;

      final entered = await callback(
        PdfPasswordRequest(
          filePath: filePath,
          documentTitle: resolvedTitle,
          isRetry: isRetry,
        ),
      );
      if (entered == null) {
        return null;
      }

      hasSubmittedAttempt = true;
      if (entered.isNotEmpty) {
        remember(filePath, entered);
        if (aliasPath != null) {
          remember(aliasPath, entered);
        }
      }
      return entered;
    };
  }

  static String _extractDisplayName(String filePath) {
    final normalized = normalizeKey(filePath);
    if (normalized.isEmpty) return 'PDF';
    final name = p.posix.basename(normalized);
    return name.isEmpty ? normalized : name;
  }
}
