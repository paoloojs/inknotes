// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform/desktop_file_open_service.dart';
import '../features/editor/state/editor_providers.dart';
import '../features/library/data/pdf_password_store.dart';
import '../features/library/presentation/library_screen.dart';
import '../features/library/presentation/widgets/pdf_password_dialog.dart';
import '../features/library/state/library_providers.dart';
import '../l10n/app_localizations.dart';
import '../l10n/l10n_helpers.dart';
import '../shared/theme/app_theme.dart';
import '../shared/theme/theme_provider.dart';
import 'desktop_file_open_coordinator.dart';

class InkNotesApp extends ConsumerStatefulWidget {
  const InkNotesApp({
    super.key,
    this.home,
    this.localeOverride,
    this.onDesktopImportPdf,
    this.onDesktopOpenNotebook,
  });

  /// Optional override for focused widget tests (defaults to [LibraryScreen]).
  final Widget? home;

  /// Optional locale override for deterministic widget tests.
  final Locale? localeOverride;

  /// Optional override for `.pdf` desktop handoff ingestion (primarily used for
  /// deterministic headless widget tests).
  final DesktopImportPdfCallback? onDesktopImportPdf;

  /// Optional override invoked after a desktop `.pdf` handoff creates a
  /// notebook (primarily used for deterministic widget tests).
  final DesktopOpenNotebookCallback? onDesktopOpenNotebook;

  @override
  ConsumerState<InkNotesApp> createState() => _InkNotesAppState();
}

class _InkNotesAppState extends ConsumerState<InkNotesApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  PdfPasswordStore? _passwordStore;
  DesktopFileOpenService? _desktopFileOpenService;
  late final DesktopFileOpenCoordinator _desktopFileOpenCoordinator;

  @override
  void initState() {
    super.initState();
    final store = ref.read(pdfPasswordStoreProvider);
    _passwordStore = store;
    store.setPromptCallback(_promptPdfPassword);

    _desktopFileOpenCoordinator = DesktopFileOpenCoordinator(
      ref: ref,
      navigatorKey: _navigatorKey,
      onImportPdf: widget.onDesktopImportPdf,
      onOpenNotebook: widget.onDesktopOpenNotebook,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final service = ref.read(desktopFileOpenServiceProvider);
      _desktopFileOpenService = service;
      service.startListening();
      service.attachHandler(_desktopFileOpenCoordinator.handleFile);
    });
  }

  @override
  void dispose() {
    _desktopFileOpenService?.detachHandler(
      _desktopFileOpenCoordinator.handleFile,
    );
    _passwordStore?.clearPromptCallback(_promptPdfPassword);
    super.dispose();
  }

  Future<String?> _promptPdfPassword(PdfPasswordRequest request) async {
    final navContext = _navigatorKey.currentContext;
    if (navContext == null || !navContext.mounted) return null;
    return showPdfPasswordDialog(
      navContext,
      documentTitle: request.documentTitle,
      isRetry: request.isRetry,
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    final appLanguage = ref.watch(editorToolProvider.select((s) => s.language));

    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'InkNotes',
      debugShowCheckedModeBanner: false,
      locale: widget.localeOverride ?? localeForAppLanguage(appLanguage),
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
      home: widget.home ?? const LibraryScreen(),
    );
  }
}
