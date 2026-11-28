import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../features/editor/state/editor_providers.dart';
import '../features/library/presentation/library_screen.dart';
import '../l10n/app_localizations.dart';
import '../l10n/l10n_helpers.dart';
import '../shared/theme/app_theme.dart';
import '../shared/theme/theme_provider.dart';

class InkNotesApp extends ConsumerWidget {
  const InkNotesApp({
    super.key,
    this.home,
    this.localeOverride,
  });

  /// Optional override for focused widget tests (defaults to [LibraryScreen]).
  final Widget? home;

  /// Optional locale override for deterministic widget tests.
  final Locale? localeOverride;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final appLanguage = ref.watch(editorToolProvider.select((s) => s.language));

    return MaterialApp(
      title: 'InkNotes',
      debugShowCheckedModeBanner: false,
      locale: localeOverride ?? localeForAppLanguage(appLanguage),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: home ?? const LibraryScreen(),
    );
  }
}
