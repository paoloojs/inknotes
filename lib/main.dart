// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'core/logging/local_log_service.dart';
import 'core/platform/desktop_file_open_service.dart';
import 'shared/platform/app_directories.dart';

void main(List<String> args) {
  runZonedGuarded<void>(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      // Initialize strictly local rotated logging under the app support
      // directory without ever blocking or failing app startup.
      try {
        final rootDir = await AppDirectories().rootDir();
        await LocalLogService.instance.initialize(rootDir);
      } catch (_) {
        // Proceed even if local log directory setup fails.
      }

      // Buffer any cold-start file arguments and start listening on the
      // desktop single-instance MethodChannel before the first frame mounts.
      DesktopFileOpenService.instance.seedInitialArgs(args);
      DesktopFileOpenService.instance.startListening();

      final previousFlutterOnError = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        final contextDesc = details.context?.toDescription();
        final contextTag = (contextDesc != null && contextDesc.isNotEmpty)
            ? 'FlutterError ($contextDesc)'
            : 'FlutterError';
        LocalLogService.instance.recordError(
          details.exception,
          details.stack,
          context: contextTag,
          fatal: false,
        );
        if (previousFlutterOnError != null) {
          previousFlutterOnError(details);
        } else {
          FlutterError.presentError(details);
        }
      };

      final previousPlatformOnError = PlatformDispatcher.instance.onError;
      PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
        LocalLogService.instance.recordError(
          error,
          stack,
          context: 'PlatformDispatcher',
          fatal: true,
        );
        if (previousPlatformOnError != null) {
          return previousPlatformOnError(error, stack);
        }
        if (kDebugMode) {
          FlutterError.dumpErrorToConsole(
            FlutterErrorDetails(exception: error, stack: stack),
          );
        }
        return true;
      };

      runApp(const ProviderScope(child: InkNotesApp()));
    },
    (Object error, StackTrace stack) {
      LocalLogService.instance.recordError(
        error,
        stack,
        context: 'ZoneError',
        fatal: true,
      );
      if (kDebugMode) {
        FlutterError.dumpErrorToConsole(
          FlutterErrorDetails(exception: error, stack: stack),
        );
      }
    },
  );
}
