import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../data/update_checker_service.dart';

/// Provides the manual, zero-telemetry GitHub Releases update checker.
///
/// Offline-first invariant: instantiating [UpdateCheckerService] performs zero
/// network requests; checks run only when explicitly triggered by the user.
final updateCheckerServiceProvider = Provider<UpdateCheckerService>(
  (ref) => UpdateCheckerService(),
);

/// Resolves the installed application version from local package metadata,
/// falling back to [kFallbackAppVersion] if platform info is unavailable.
///
/// Offline-first invariant: reads local bundle metadata only — zero network
/// requests.
final appVersionProvider = FutureProvider<String>((ref) async {
  try {
    final info = await PackageInfo.fromPlatform();
    final v = info.version.trim();
    return v.isEmpty ? kFallbackAppVersion : v;
  } catch (_) {
    return kFallbackAppVersion;
  }
});
