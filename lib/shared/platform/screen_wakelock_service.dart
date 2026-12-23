// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Platform abstraction for keeping the device screen awake during study and
/// note-taking sessions.
///
/// Implementations must degrade gracefully to a no-op when no platform channel
/// is registered (such as in headless unit and widget tests).
abstract class ScreenWakeLockService {
  const ScreenWakeLockService();

  /// Enables or disables the screen wake lock.
  Future<void> setEnabled(bool enabled);
}

/// Default production implementation backed by `wakelock_plus` (BSD-3-Clause)
/// with safe no-op fallback on [MissingPluginException] / [PlatformException].
final class WakelockPlusService extends ScreenWakeLockService {
  const WakelockPlusService();

  @override
  Future<void> setEnabled(bool enabled) async {
    try {
      await WakelockPlus.toggle(enable: enabled);
    } on MissingPluginException {
      // Safe no-op in unit/widget tests or platforms without the plugin channel.
    } on PlatformException catch (e, st) {
      // Non-fatal: never interrupt note editing if OS wake lock is unavailable.
      if (kDebugMode) {
        debugPrint('WakelockPlusService.setEnabled($enabled) failed: $e\n$st');
      }
    } catch (e, st) {
      // Defensive catch-all for unsupported headless environments.
      if (kDebugMode) {
        debugPrint('WakelockPlusService.setEnabled($enabled) failed: $e\n$st');
      }
    }
  }
}

/// No-op implementation handy for tests or headless sessions.
final class NoopScreenWakeLockService extends ScreenWakeLockService {
  const NoopScreenWakeLockService();

  @override
  Future<void> setEnabled(bool enabled) async {}
}

/// Riverpod provider exposing [ScreenWakeLockService] so tests can override it
/// with a spy or mock without touching native platform channels.
final screenWakeLockServiceProvider = Provider<ScreenWakeLockService>(
  (_) => const WakelockPlusService(),
);
