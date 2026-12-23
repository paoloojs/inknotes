// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/shared/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// Configures a fixed deterministic test surface at `devicePixelRatio = 1.0`
/// and resets the test view automatically during tearDown.
void configureGoldenSurface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// Wraps [home] in a deterministic [MaterialApp] matching InkNotes' real
/// Material 3 theme and localization delegates (`Locale('en')`, light theme).
Widget buildGoldenApp({required Widget home, ThemeData? theme}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('en'),
    localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    theme: theme ?? AppTheme.light(),
    home: home,
  );
}
