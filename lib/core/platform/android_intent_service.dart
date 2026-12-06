import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../features/library/data/library_repository.dart';
import '../../features/library/domain/notebook.dart';

/// Platform channel connecting Android `MainActivity` VIEW/SEND/SEND_MULTIPLE
/// intents with Dart.
const String kAndroidIntentsChannelName = 'inknotes/android_intents';

/// Normalized category of files delivered by an Android incoming intent.
enum IncomingIntentKind {
  pdf,
  images,
}

/// Single resolved local file staged by Android for import into InkNotes.
final class IncomingIntentFile {
  const IncomingIntentFile({
    required this.path,
    required this.mimeType,
    required this.displayName,
  });

  static const Set<String> _imageExtensions = <String>{
    '.png',
    '.jpg',
    '.jpeg',
    '.webp',
    '.gif',
    '.bmp',
    '.heic',
    '.heif',
  };

  final String path;
  final String mimeType;
  final String displayName;

  bool get isPdf {
    final mime = mimeType.trim().toLowerCase();
    if (mime == 'application/pdf') return true;
    return _hasExtension(path, const <String>['.pdf']) ||
        _hasExtension(displayName, const <String>['.pdf']);
  }

  bool get isImage {
    final mime = mimeType.trim().toLowerCase();
    if (mime.startsWith('image/')) return true;
    return _hasExtension(path, _imageExtensions) ||
        _hasExtension(displayName, _imageExtensions);
  }

  /// Safely parses a platform-channel map into an [IncomingIntentFile],
  /// returning `null` if malformed or missing a non-empty `path`.
  static IncomingIntentFile? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final rawPath = raw['path'];
    if (rawPath is! String) return null;
    final trimmedPath = rawPath.trim();
    if (trimmedPath.isEmpty) return null;

    final rawMime = raw['mimeType'];
    final mimeType = rawMime is String ? rawMime.trim() : '';

    final rawName = raw['displayName'];
    final fallbackName = p.posix.basename(trimmedPath.replaceAll('\\', '/'));
    final displayName =
        (rawName is String && rawName.trim().isNotEmpty)
            ? rawName.trim()
            : fallbackName;

    return IncomingIntentFile(
      path: trimmedPath,
      mimeType: mimeType,
      displayName: displayName,
    );
  }

  static bool _hasExtension(String value, Iterable<String> extensions) {
    final ext = p.posix.extension(value.replaceAll('\\', '/')).toLowerCase();
    return extensions.contains(ext);
  }
}

/// Validated payload parsed from an Android `VIEW`, `SEND`, or `SEND_MULTIPLE`
/// intent.
final class IncomingIntentPayload {
  const IncomingIntentPayload({
    required this.action,
    required this.files,
    required this.kind,
  });

  final String action;
  final List<IncomingIntentFile> files;
  final IncomingIntentKind kind;

  bool get isEmpty => files.isEmpty;

  /// Safely parses a platform-channel map into an [IncomingIntentPayload].
  ///
  /// Strips any `android.intent.action.` prefix from `action`, keeps only valid
  /// PDF or image files, prioritizes PDFs if any are present, and returns
  /// `null` when the payload is malformed or contains no supported files.
  static IncomingIntentPayload? fromMap(Object? raw) {
    if (raw is! Map) return null;

    final rawFiles = raw['files'];
    if (rawFiles is! List) return null;

    const actionPrefix = 'android.intent.action.';
    final rawAction = raw['action'];
    var action = rawAction is String ? rawAction.trim() : '';
    if (action.startsWith(actionPrefix)) {
      action = action.substring(actionPrefix.length);
    }
    action = action.toUpperCase();
    if (action.isEmpty) {
      action = 'SEND';
    }

    final pdfFiles = <IncomingIntentFile>[];
    final imageFiles = <IncomingIntentFile>[];
    for (final entry in rawFiles) {
      final file = IncomingIntentFile.fromMap(entry);
      if (file == null) continue;
      if (file.isPdf) {
        pdfFiles.add(file);
      } else if (file.isImage) {
        imageFiles.add(file);
      }
    }

    if (pdfFiles.isNotEmpty) {
      return IncomingIntentPayload(
        action: action,
        files: List<IncomingIntentFile>.unmodifiable(pdfFiles),
        kind: IncomingIntentKind.pdf,
      );
    }
    if (imageFiles.isNotEmpty) {
      return IncomingIntentPayload(
        action: action,
        files: List<IncomingIntentFile>.unmodifiable(imageFiles),
        kind: IncomingIntentKind.images,
      );
    }
    return null;
  }
}

/// Summary returned after importing an [IncomingIntentPayload] into the
/// library.
final class IncomingIntentImportResult {
  const IncomingIntentImportResult({
    required this.kind,
    required this.notebooks,
    required this.importedCount,
  });

  final IncomingIntentKind kind;
  final List<Notebook> notebooks;
  final int importedCount;

  Notebook? get primaryNotebook => notebooks.isEmpty ? null : notebooks.first;
}

/// Bridges Android `VIEW` / `SEND` / `SEND_MULTIPLE` intents over
/// [kAndroidIntentsChannelName] and imports staged PDFs or images into
/// [LibraryRepository].
///
/// Safely acts as a no-op on non-Android platforms.
final class AndroidIntentService {
  AndroidIntentService({
    MethodChannel? channel,
    bool? isAndroidOverride,
  })  : _channel = channel ?? const MethodChannel(kAndroidIntentsChannelName),
        _isAndroid = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  final MethodChannel _channel;
  final bool _isAndroid;
  final StreamController<IncomingIntentPayload> _controller =
      StreamController<IncomingIntentPayload>.broadcast();
  bool _isListening = false;
  bool _isDisposed = false;

  bool get isSupported => _isAndroid;

  Stream<IncomingIntentPayload> get incomingIntents => _controller.stream;

  /// Begins listening for warm-launch `onNewIntent` events from Android.
  ///
  /// No-op on non-Android platforms.
  void startListening() {
    if (!_isAndroid || _isListening || _isDisposed) return;
    _isListening = true;
    _channel.setMethodCallHandler(_handleMethodCall);
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    if (call.method != 'onNewIntent') return;
    final payload = IncomingIntentPayload.fromMap(call.arguments);
    if (payload != null && !payload.isEmpty && !_controller.isClosed) {
      _controller.add(payload);
    }
  }

  /// Queries any cold-launch intent staged by Android when the activity
  /// started. Returns `null` immediately on non-Android platforms or when no
  /// valid intent is pending.
  Future<IncomingIntentPayload?> getInitialIntent() async {
    if (!_isAndroid || _isDisposed) return null;
    try {
      final raw = await _channel.invokeMethod<Object?>('getInitialIntent');
      return IncomingIntentPayload.fromMap(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('AndroidIntentService.getInitialIntent failed: $e');
      return null;
    }
  }

  /// Imports [payload] into [repository], creating PDF notebook(s) for PDF
  /// intents or a single multi-page notebook for shared images.
  Future<IncomingIntentImportResult?> importPayload({
    required IncomingIntentPayload payload,
    required LibraryRepository repository,
    String? folderId,
    String defaultImagesNotebookTitle = 'Shared Images',
  }) async {
    if (payload.isEmpty) return null;

    switch (payload.kind) {
      case IncomingIntentKind.pdf:
        final imported = <Notebook>[];
        for (final file in payload.files) {
          final notebook = await repository.importPdfAsNotebook(
            sourcePdfPath: file.path,
            folderId: folderId,
          );
          imported.add(notebook);
        }
        return IncomingIntentImportResult(
          kind: IncomingIntentKind.pdf,
          notebooks: List<Notebook>.unmodifiable(imported),
          importedCount: imported.length,
        );

      case IncomingIntentKind.images:
        final title = _resolveImagesNotebookTitle(
          payload.files,
          fallback: defaultImagesNotebookTitle,
        );
        final notebook = await repository.importImagesAsNotebook(
          imagePaths: <String>[for (final f in payload.files) f.path],
          title: title,
          folderId: folderId,
        );
        return IncomingIntentImportResult(
          kind: IncomingIntentKind.images,
          notebooks: List<Notebook>.unmodifiable(<Notebook>[notebook]),
          importedCount: payload.files.length,
        );
    }
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    if (_isListening) {
      _isListening = false;
      _channel.setMethodCallHandler(null);
    }
    unawaited(_controller.close());
  }

  static String _resolveImagesNotebookTitle(
    List<IncomingIntentFile> files, {
    required String fallback,
  }) {
    if (files.length == 1) {
      final candidate = files.first.displayName.trim();
      if (candidate.isNotEmpty) {
        final stem = p.posix
            .basenameWithoutExtension(candidate.replaceAll('\\', '/'))
            .trim();
        if (stem.isNotEmpty) {
          return stem;
        }
      }
    }
    return fallback;
  }
}
