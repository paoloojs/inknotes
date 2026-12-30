// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/core/logging/local_log_service.dart';
import 'package:ink_notes/features/library/data/library_integrity_service.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings/settings_appearance_section.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings/settings_data_navigation_section.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings/settings_diagnostics_section.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings/settings_integrity_banner.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings/settings_section_primitives.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings/settings_stylus_gestures_section.dart';
import 'package:ink_notes/features/library/presentation/widgets/settings/settings_updates_section.dart';
import 'package:ink_notes/features/updates/data/update_checker_service.dart';
import 'package:ink_notes/l10n/app_localizations.dart';
import 'package:ink_notes/l10n/app_localizations_en.dart';
import 'package:ink_notes/l10n/app_localizations_it.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapLocalized(
  Widget child, {
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
}) {
  return MaterialApp(
    locale: locale,
    theme: ThemeData(brightness: brightness),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Scaffold(
      body: Center(
        child: SizedBox(width: 420, child: SingleChildScrollView(child: child)),
      ),
    ),
  );
}

void main() {
  group('settings pure helpers', () {
    test('settingsSubTextColor distinguishes light and dark themes', () {
      expect(
        settingsSubTextColor(isDark: true),
        isNot(settingsSubTextColor(isDark: false)),
      );
    });

    test('resolveSettingsBannerColors resolves all tones in light & dark', () {
      for (final isDark in const [false, true]) {
        final info = resolveSettingsBannerColors(
          SettingsBannerTone.info,
          isDark: isDark,
        );
        final success = resolveSettingsBannerColors(
          SettingsBannerTone.success,
          isDark: isDark,
        );
        final error = resolveSettingsBannerColors(
          SettingsBannerTone.error,
          isDark: isDark,
        );

        expect(info.icon, Icons.info_outline_rounded);
        expect(success.icon, Icons.check_circle_outline_rounded);
        expect(error.icon, Icons.warning_amber_rounded);
        expect(info.background, isNot(success.background));
        expect(success.background, isNot(error.background));
      }
    });

    test('formatPalmCooldownLabel formats off and ms values in EN and IT', () {
      final en = AppLocalizationsEn();
      final it = AppLocalizationsIt();

      expect(formatPalmCooldownLabel(en, 0), en.settingsPalmCooldownOff);
      expect(formatPalmCooldownLabel(en, -50), en.settingsPalmCooldownOff);
      expect(
        formatPalmCooldownLabel(en, 900),
        en.settingsPalmCooldownMsValue(900),
      );

      expect(formatPalmCooldownLabel(it, 0), it.settingsPalmCooldownOff);
      expect(
        formatPalmCooldownLabel(it, 1100),
        it.settingsPalmCooldownMsValue(1100),
      );
    });

    test('clampPalmCooldownValue clamps out-of-range values cleanly', () {
      expect(clampPalmCooldownValue(-100, minMs: 0, maxMs: 1500), 0.0);
      expect(clampPalmCooldownValue(600, minMs: 0, maxMs: 1500), 600.0);
      expect(clampPalmCooldownValue(5000, minMs: 0, maxMs: 1500), 1500.0);
    });

    test('formatExportedLogUri handles null, file URIs, and content URIs', () {
      expect(formatExportedLogUri(null), isNull);

      final fileUri = Uri.file('/tmp/inknotes.log');
      expect(formatExportedLogUri(fileUri), fileUri.toFilePath());

      final contentUri = Uri.parse(
        'content://com.android.externalstorage/documents/inknotes.log',
      );
      expect(formatExportedLogUri(contentUri), contentUri.toString());
    });
  });

  group('SettingsAppearanceSection', () {
    testWidgets('emits ThemeMode changes and language chip taps', (
      WidgetTester tester,
    ) async {
      ThemeMode? selectedTheme;
      String? selectedLang;

      await tester.pumpWidget(
        _wrapLocalized(
          SettingsAppearanceSection(
            currentMode: ThemeMode.dark,
            onThemeModeChanged: (mode) => selectedTheme = mode,
            languageOptions: [
              SettingsOptionChipItem(
                key: const Key('language_option_system'),
                label: 'System',
                selected: true,
                onTap: () => selectedLang = 'system',
              ),
              SettingsOptionChipItem(
                key: const Key('language_option_en'),
                label: 'English',
                selected: false,
                onTap: () => selectedLang = 'en',
              ),
              SettingsOptionChipItem(
                key: const Key('language_option_it'),
                label: 'Italiano',
                selected: false,
                onTap: () => selectedLang = 'it',
              ),
            ],
          ),
          brightness: Brightness.dark,
        ),
      );

      final l10n = AppLocalizations.of(
        tester.element(find.byType(SettingsAppearanceSection)),
      )!;

      await tester.tap(
        find.widgetWithText(SettingsThemeOptionTile, l10n.settingsThemeLight),
      );
      expect(selectedTheme, ThemeMode.light);

      await tester.tap(
        find.widgetWithText(SettingsThemeOptionTile, l10n.settingsThemeSystem),
      );
      expect(selectedTheme, ThemeMode.system);

      await tester.tap(find.byKey(const Key('language_option_it')));
      expect(selectedLang, 'it');
    });
  });

  group('SettingsStylusGesturesSection', () {
    testWidgets(
      'triggers side button, cooldown slider, and gesture switch callbacks',
      (WidgetTester tester) async {
        String? tappedButton;
        int? updatedCooldown;
        bool? multiFinger;
        bool? lockScroll;

        await tester.pumpWidget(
          _wrapLocalized(
            SettingsStylusGesturesSection(
              sideButtonOptions: [
                SettingsOptionChipItem(
                  key: const Key('settings_stylus_side_button_none'),
                  label: 'None',
                  selected: true,
                  onTap: () => tappedButton = 'none',
                ),
                SettingsOptionChipItem(
                  key: const Key('settings_stylus_side_button_eraser'),
                  label: 'Eraser',
                  selected: false,
                  onTap: () => tappedButton = 'eraser',
                ),
                SettingsOptionChipItem(
                  key: const Key('settings_stylus_side_button_lasso'),
                  label: 'Lasso',
                  selected: false,
                  onTap: () => tappedButton = 'lasso',
                ),
              ],
              palmCooldownMs: 0,
              minPalmCooldownMs: 0,
              maxPalmCooldownMs: 1500,
              onPalmCooldownChanged: (v) => updatedCooldown = v,
              multiFingerUndoRedoEnabled: true,
              onMultiFingerUndoRedoChanged: (v) => multiFinger = v,
              lockScrollAxisAtFitZoom: false,
              onLockScrollAxisAtFitZoomChanged: (v) => lockScroll = v,
            ),
          ),
        );

        final l10n = AppLocalizations.of(
          tester.element(find.byType(SettingsStylusGesturesSection)),
        )!;
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('settings_palm_cooldown_value')),
              )
              .data,
          l10n.settingsPalmCooldownOff,
        );

        await tester.tap(
          find.byKey(const Key('settings_stylus_side_button_eraser')),
        );
        expect(tappedButton, 'eraser');

        final slider = tester.widget<Slider>(
          find.byKey(const Key('settings_palm_cooldown_slider')),
        );
        slider.onChanged?.call(700.0);
        expect(updatedCooldown, 700);

        await tester.tap(
          find.byKey(const Key('settings_multi_finger_undo_switch')),
        );
        expect(multiFinger, isFalse);

        await tester.tap(
          find.byKey(const Key('settings_lock_scroll_axis_switch')),
        );
        expect(lockScroll, isTrue);
      },
    );
  });

  group('SettingsDataNavigationSection', () {
    testWidgets(
      'hides sync tile when onOpenSync is null and pops before callbacks',
      (WidgetTester tester) async {
        var backupsOpened = 0;
        var syncOpened = 0;

        await tester.pumpWidget(
          _wrapLocalized(
            SettingsDataNavigationSection(onOpenBackups: () => backupsOpened++),
          ),
        );
        expect(find.byKey(const Key('settings_open_sync_tile')), findsNothing);

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  key: const Key('open_dialog_btn'),
                  onPressed: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) => AlertDialog(
                        content: SettingsDataNavigationSection(
                          onOpenBackups: () => backupsOpened++,
                          onOpenSync: () => syncOpened++,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_dialog_btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('settings_open_sync_tile')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('settings_open_sync_tile')));
        await tester.pumpAndSettle();

        expect(syncOpened, 1);
        expect(find.byType(AlertDialog), findsNothing);

        await tester.tap(find.byKey(const Key('open_dialog_btn')));
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(SettingsDataNavigationSection)),
        )!;
        await tester.tap(find.text(l10n.settingsBackupsTitle));
        await tester.pumpAndSettle();

        expect(backupsOpened, 1);
        expect(find.byType(AlertDialog), findsNothing);
      },
    );
  });

  group('SettingsUpdatesSection & SettingsUpdateStatusBanner', () {
    testWidgets(
      'makes zero calls on mount, shows loading/up-to-date/error states, and logs release launcher failure',
      (WidgetTester tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('ink_settings_updates_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tempDir != null && await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });
        final logService = LocalLogService(rootDirectory: tempDir);

        var checkCount = 0;
        var nextCompleter = Completer<UpdateCheckResult>();

        await tester.pumpWidget(
          _wrapLocalized(
            SettingsUpdatesSection(
              currentVersion: '0.9.7',
              logService: logService,
              onCheckForUpdates: (_) {
                checkCount++;
                return nextCompleter.future;
              },
              onLaunchReleaseUrl: (_) async {
                throw StateError('launcher unavailable');
              },
            ),
          ),
        );

        final l10n = AppLocalizations.of(
          tester.element(find.byType(SettingsUpdatesSection)),
        )!;

        // Zero calls on mount and no status banner yet.
        expect(checkCount, 0);
        expect(
          find.byKey(const Key('settings_update_status_banner')),
          findsNothing,
        );

        // Tap Check -> shows loading banner while future is pending.
        await tester.tap(
          find.byKey(const Key('settings_check_updates_button')),
        );
        await tester.pump();
        expect(checkCount, 1);
        expect(find.text(l10n.settingsUpdateChecking), findsOneWidget);

        // Resolve with updateAvailable -> opens release URL and logs failure safely.
        nextCompleter.complete(
          UpdateCheckResult.updateAvailable(
            currentVersion: '0.9.7',
            latestVersion: '0.9.8',
            releaseUrl: Uri.parse(
              'https://github.com/paoloojs/inknotes/releases/tag/v0.9.8',
            ),
            releaseNotesSummary: 'Modular settings refactor',
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(l10n.settingsUpdateAvailable('0.9.8')),
          findsOneWidget,
        );
        expect(find.text('Modular settings refactor'), findsOneWidget);

        await tester.tap(find.byKey(const Key('settings_open_release_button')));
        await tester.pumpAndSettle();

        final logs = await tester.runAsync(logService.readLogs);
        expect(logs, contains('Failed to open release URL'));

        // Next check resolves with thrown error -> renders error banner.
        nextCompleter = Completer<UpdateCheckResult>();
        await tester.tap(
          find.byKey(const Key('settings_check_updates_button')),
        );
        await tester.pump();
        nextCompleter.completeError(StateError('offline'));
        await tester.pumpAndSettle();
        expect(
          find.text(l10n.settingsUpdateError('Bad state: offline')),
          findsOneWidget,
        );

        // Next check resolves with upToDate -> renders up-to-date banner.
        nextCompleter = Completer<UpdateCheckResult>();
        await tester.tap(
          find.byKey(const Key('settings_check_updates_button')),
        );
        await tester.pump();
        nextCompleter.complete(
          const UpdateCheckResult.upToDate(currentVersion: '0.9.7'),
        );
        await tester.pumpAndSettle();
        expect(find.text(l10n.settingsUpdateUpToDate), findsOneWidget);
      },
    );
  });

  group('SettingsLibraryIntegrityBanner & SettingsDiagnosticsSection', () {
    testWidgets(
      'renders scanning, repairing, error, healthy, repairable, and repair summary states',
      (WidgetTester tester) async {
        final now = DateTime.utc(2026, 12, 22);

        // 1. Scanning state
        await tester.pumpWidget(
          _wrapLocalized(
            SettingsLibraryIntegrityBanner(
              isScanning: true,
              isRepairing: false,
              report: null,
              repairResult: null,
              errorMessage: null,
              onRepair: () {},
            ),
          ),
        );
        final l10n = AppLocalizations.of(
          tester.element(find.byType(SettingsLibraryIntegrityBanner)),
        )!;
        expect(find.text(l10n.settingsIntegrityScanning), findsOneWidget);

        // 2. Repairing state
        await tester.pumpWidget(
          _wrapLocalized(
            SettingsLibraryIntegrityBanner(
              isScanning: false,
              isRepairing: true,
              report: null,
              repairResult: null,
              errorMessage: null,
              onRepair: () {},
            ),
          ),
        );
        expect(find.text(l10n.settingsIntegrityRepairing), findsOneWidget);

        // 3. Error state
        await tester.pumpWidget(
          _wrapLocalized(
            SettingsLibraryIntegrityBanner(
              isScanning: false,
              isRepairing: false,
              report: null,
              repairResult: null,
              errorMessage: 'disk error',
              onRepair: () {},
            ),
          ),
        );
        expect(
          find.text(l10n.settingsIntegrityError('disk error')),
          findsOneWidget,
        );

        // 4. Repair summary + issues report with repair button
        var repairTapped = 0;
        final issuesReport = LibraryIntegrityReport(
          scannedAt: now,
          checkedFolders: 1,
          checkedNotebooks: 2,
          checkedPages: 4,
          orphanFiles: const [
            OrphanFileIssue(
              relativePath: 'notebooks/orphan.bin',
              absolutePath: '/tmp/notebooks/orphan.bin',
              sizeBytes: 12,
            ),
          ],
          missingFiles: const [
            MissingFileIssue(
              kind: MissingFileKind.pageInk,
              notebookId: 'nb-1',
              pageId: 'p-1',
              relativePath: 'notebooks/nb-1/pages/p-1.ink',
            ),
          ],
        );
        final repairResult = LibraryIntegrityRepairResult(
          repairedAt: now,
          restoredPages: const [
            RestoredPageRecord(
              notebookId: 'nb-1',
              pageId: 'p-2',
              inkFileRelPath: 'notebooks/nb-1/pages/p-2.ink',
            ),
          ],
          unresolvedMissingFiles: issuesReport.missingFiles,
        );

        await tester.pumpWidget(
          _wrapLocalized(
            SettingsLibraryIntegrityBanner(
              isScanning: false,
              isRepairing: false,
              report: issuesReport,
              repairResult: repairResult,
              errorMessage: null,
              onRepair: () => repairTapped++,
            ),
            brightness: Brightness.dark,
          ),
        );

        expect(
          find.byKey(const Key('settings_integrity_repair_summary')),
          findsOneWidget,
        );
        expect(
          find.text(l10n.settingsIntegrityRepairSummary(1, 0)),
          findsOneWidget,
        );
        expect(
          find.text(l10n.settingsIntegrityUnresolvedNotice(1)),
          findsOneWidget,
        );
        expect(find.text(l10n.settingsIntegrityIssuesFound(2)), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('settings_repair_library_button')),
        );
        expect(repairTapped, 1);

        // 5. Healthy report hides repair button
        final healthyReport = LibraryIntegrityReport(
          scannedAt: now,
          checkedFolders: 1,
          checkedNotebooks: 2,
          checkedPages: 4,
        );
        await tester.pumpWidget(
          _wrapLocalized(
            SettingsLibraryIntegrityBanner(
              isScanning: false,
              isRepairing: false,
              report: healthyReport,
              repairResult: null,
              errorMessage: null,
              onRepair: () {},
            ),
          ),
        );
        expect(find.text(l10n.settingsIntegrityHealthy(2, 4)), findsOneWidget);
        expect(
          find.byKey(const Key('settings_repair_library_button')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'SettingsDiagnosticsSection surfaces log export and verify errors cleanly',
      (WidgetTester tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('ink_settings_diag_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tempDir != null && await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });
        final logService = LocalLogService(rootDirectory: tempDir);
        await tester.runAsync(() async {
          logService.log('Diagnostic line', source: 'UnitTest');
        });

        await tester.pumpWidget(
          _wrapLocalized(
            SettingsDiagnosticsSection(
              logService: logService,
              onExportLogs: (Uint8List bytes, String name) async {
                throw StateError('write failed');
              },
              resolveIntegrityService: () =>
                  throw StateError('service unavailable'),
            ),
          ),
        );

        final l10n = AppLocalizations.of(
          tester.element(find.byType(SettingsDiagnosticsSection)),
        )!;

        final exportBtn = find.byKey(const Key('settings_export_logs_button'));
        await tester.tap(exportBtn);
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
          if (tester.widget<ButtonStyleButton>(exportBtn).onPressed != null) {
            break;
          }
        }
        await tester.pumpAndSettle();
        expect(
          find.text(l10n.settingsLogsExportError('Bad state: write failed')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('settings_verify_library_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            l10n.settingsIntegrityError('Bad state: service unavailable'),
          ),
          findsOneWidget,
        );
      },
    );
  });
}
