// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../logging/local_log_service.dart';
import 'incoming_file_path_parser.dart';

/// Platform channel delivering warm-start single-instance file-open paths from
/// native Windows (`WM_COPYDATA`) and Linux (`GApplication::open`) runners.
const String kDesktopFileOpenChannelName = 'inknotes/desktop_file_open';

/// Method invoked by native desktop runners on [kDesktopFileOpenChannelName].
const String kDesktopFileOpenMethodName = 'openFiles';

/// Method invoked by Dart on [kDesktopFileOpenChannelName] once listening to
/// signal readiness and drain buffered cold-start file-open paths.
const String kDesktopFileOpenGetPendingMethodName = 'getPendingFiles';

/// Callback invoked sequentially for each validated incoming desktop file.
typedef DesktopFileOpenHandler = FutureOr<void> Function(
  IncomingDesktopFile file,
);

/// Unified desktop cold-start and warm-start file-open queue and bridge.
///
/// - Buffers valid `.pdf` and `.inkpack` files seeded from `main(List<String>)`
///   or delivered via [kDesktopFileOpenChannelName] before the UI attaches.
/// - Drains buffered files deterministically in FIFO order once a handler
///   registers via [attachHandler].
/// - Deduplicates rapid repeated deliveries of the same file path within
///   [dedupeWindow].
/// - Acts as a safe no-op on non-desktop platforms (Android, iOS, Web).
final class DesktopFileOpenService {
  DesktopFileOpenService({
    MethodChannel? channel,
    IncomingFilePathParser? parser,
    bool? isSupportedOverride,
    this._dedupeWindow = defaultDedupeWindow,
    DateTime Function()? clock,
    LocalLogService? logger,
  }) : _channel = channel ?? const MethodChannel(kDesktopFileOpenChannelName),
       _parser = parser ?? IncomingFilePathParser(logger: logger),
       _isSupported =
           isSupportedOverride ??
           (!kIsWeb &&
               (Platform.isWindows || Platform.isLinux || Platform.isMacOS)),
       _clock = clock ?? DateTime.now,
       _logger = logger ?? LocalLogService.instance;

  /// Default time window during which duplicate deliveries of the same file
  /// path are suppressed.
  static const Duration defaultDedupeWindow = Duration(seconds: 2);

  /// Shared application-wide instance seeded by `main(List<String> args)`.
  static final DesktopFileOpenService instance = DesktopFileOpenService();

  final MethodChannel _channel;
  final IncomingFilePathParser _parser;
  final bool _isSupported;
  final Duration _dedupeWindow;
  final DateTime Function() _clock;
  final LocalLogService _logger;

  final List<IncomingDesktopFile> _pendingQueue = <IncomingDesktopFile>[];
  final Set<String> _pendingKeys = <String>{};
  final Map<String, DateTime> _recentDeliveries = <String, DateTime>{};

  DesktopFileOpenHandler? _handler;
  Future<void>? _activeDrain;
  Future<void>? _nativePendingFetch;
  bool _isListening = false;
  bool _isDisposed = false;

  /// Whether desktop file-open handoff is active on the current platform.
  bool get isSupported => _isSupported;

  /// Read-only snapshot of validated files waiting for a handler.
  List<IncomingDesktopFile> get pendingFiles =>
      List<IncomingDesktopFile>.unmodifiable(_pendingQueue);

  /// Whether a sequential drain of queued files is currently in flight.
  bool get isProcessing => _activeDrain != null;

  /// Seeds cold-start command-line arguments from `main(List<String> args)`.
  void seedInitialArgs(List<String> args) {
    if (!_isSupported || _isDisposed || args.isEmpty) return;
    _enqueueRawArgs(args);
  }

  /// Registers the [MethodChannel] listener for warm-start single-instance
  /// file deliveries and drains any cold-start paths buffered natively before
  /// Dart signaled readiness. Safe to call multiple times (idempotent).
  void startListening() {
    if (!_isSupported || _isListening || _isDisposed) return;
    _isListening = true;
    _channel.setMethodCallHandler(_handleMethodCall);
    final fetchFuture = _drainNativePendingFiles();
    _nativePendingFetch = fetchFuture;
    unawaited(
      fetchFuture.whenComplete(() {
        if (identical(_nativePendingFetch, fetchFuture)) {
          _nativePendingFetch = null;
        }
      }),
    );
  }

  Future<void> _drainNativePendingFiles() async {
    try {
      final raw = await _channel.invokeMethod<Object?>(
        kDesktopFileOpenGetPendingMethodName,
      );
      if (_isDisposed || raw == null) return;
      final rawArgs = _extractRawArgs(raw);
      if (rawArgs != null && rawArgs.isNotEmpty) {
        _enqueueRawArgs(rawArgs);
      }
    } on MissingPluginException {
      // Expected on platforms or tests without a native getPendingFiles handler.
    } on PlatformException catch (e, st) {
      _logger.recordError(
        e,
        st,
        context: 'DesktopFileOpenService._drainNativePendingFiles',
      );
    }
  }

  /// Attaches the UI handler and immediately begins draining any buffered
  /// cold-start or early warm-start files in FIFO order.
  void attachHandler(DesktopFileOpenHandler handler) {
    if (!_isSupported || _isDisposed) return;
    _handler = handler;
    _scheduleDrain();
  }

  /// Detaches [handler] if it is currently active.
  void detachHandler(DesktopFileOpenHandler handler) {
    if (identical(_handler, handler)) {
      _handler = null;
    }
  }

  /// Waits for any in-flight native pending fetch and sequential drain to
  /// complete (useful in tests).
  Future<void> flush() async {
    while (_nativePendingFetch != null || _activeDrain != null) {
      final pendingFetch = _nativePendingFetch;
      if (pendingFetch != null) {
        await pendingFetch;
      }
      final activeDrain = _activeDrain;
      if (activeDrain != null) {
        await activeDrain;
      }
    }
  }

  /// Releases channel registrations and clears buffered entries.
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _handler = null;
    _pendingQueue.clear();
    _pendingKeys.clear();
    _recentDeliveries.clear();
    if (_isListening) {
      _isListening = false;
      _channel.setMethodCallHandler(null);
    }
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    if (_isDisposed) return;
    if (call.method != kDesktopFileOpenMethodName &&
        call.method != 'onOpenFiles') {
      _logger.log(
        'Ignored unknown desktop file-open method "${call.method}".',
        level: LogLevel.debug,
        source: 'DesktopFileOpenService',
      );
      return;
    }

    final rawArgs = _extractRawArgs(call.arguments);
    if (rawArgs == null) {
      _logger.log(
        'Ignored malformed desktop file-open payload '
        '(type=${call.arguments.runtimeType}).',
        level: LogLevel.warn,
        source: 'DesktopFileOpenService',
      );
      return;
    }
    if (rawArgs.isEmpty) return;
    _enqueueRawArgs(rawArgs);
  }

  List<String>? _extractRawArgs(Object? arguments) {
    if (arguments is String) {
      return <String>[arguments];
    }
    if (arguments is List) {
      final result = <String>[];
      for (final item in arguments) {
        if (item is String) {
          result.add(item);
        } else {
          _logger.log(
            'Skipped non-string entry in desktop file-open list '
            '(type=${item.runtimeType}).',
            level: LogLevel.warn,
            source: 'DesktopFileOpenService',
          );
        }
      }
      return result;
    }
    if (arguments is Map) {
      final nested = arguments['paths'] ?? arguments['files'];
      if (nested is String || nested is List) {
        return _extractRawArgs(nested);
      }
    }
    return null;
  }

  void _enqueueRawArgs(Iterable<String> rawArgs) {
    final parsed = _parser.parseAll(rawArgs);
    if (parsed.isEmpty) return;

    final now = _clock();
    _pruneExpiredDeliveries(now);

    var addedAny = false;
    for (final file in parsed) {
      final key = _parser.canonicalKey(file.path);
      if (_pendingKeys.contains(key)) {
        _logger.log(
          'Deduplicated already-queued desktop file: '
          '${LocalLogService.redactSensitivePaths(file.path)}',
          level: LogLevel.debug,
          source: 'DesktopFileOpenService',
        );
        continue;
      }
      final lastSeen = _recentDeliveries[key];
      if (lastSeen != null && now.difference(lastSeen) < _dedupeWindow) {
        _logger.log(
          'Deduplicated rapid desktop file delivery: '
          '${LocalLogService.redactSensitivePaths(file.path)}',
          level: LogLevel.debug,
          source: 'DesktopFileOpenService',
        );
        continue;
      }

      _recentDeliveries[key] = now;
      _pendingKeys.add(key);
      _pendingQueue.add(file);
      addedAny = true;
    }

    if (addedAny) {
      _scheduleDrain();
    }
  }

  void _pruneExpiredDeliveries(DateTime now) {
    if (_recentDeliveries.isEmpty) return;
    _recentDeliveries.removeWhere(
      (_, timestamp) => now.difference(timestamp) >= _dedupeWindow,
    );
  }

  void _scheduleDrain() {
    if (_activeDrain != null || _handler == null || _pendingQueue.isEmpty) {
      return;
    }
    late final Future<void> drainFuture;
    drainFuture = _drainLoop().whenComplete(() {
      if (identical(_activeDrain, drainFuture)) {
        _activeDrain = null;
      }
      if (!_isDisposed && _handler != null && _pendingQueue.isNotEmpty) {
        _scheduleDrain();
      }
    });
    _activeDrain = drainFuture;
    unawaited(drainFuture);
  }

  Future<void> _drainLoop() async {
    while (!_isDisposed && _handler != null && _pendingQueue.isNotEmpty) {
      final handler = _handler!;
      final nextFile = _pendingQueue.removeAt(0);
      _pendingKeys.remove(_parser.canonicalKey(nextFile.path));
      try {
        await handler(nextFile);
      } catch (e, st) {
        _logger.recordError(
          e,
          st,
          context: 'DesktopFileOpenService._drainLoop',
        );
      }
    }
  }
}
