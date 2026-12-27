// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

import '../../../core/ink_engine/ink_engine.dart';
import '../../../core/logging/local_log_service.dart';
import '../../../shared/platform/app_directories.dart';
import '../domain/advanced_lasso.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_objects.dart';
import '../domain/stylus_gesture_policy.dart';

/// Lightweight atomic JSON persistence for [EditorToolState] stored at
/// `<root>/preferences.json` (zero extra dependencies).
///
/// Missing, unreadable, or corrupted files silently fall back to
/// `const EditorToolState()` so app startup never fails.
final class EditorPreferencesStore {
  const EditorPreferencesStore({required this._directories});

  static const int currentVersion = 1;

  final AppDirectories _directories;

  /// Loads persisted editor preferences or returns defaults on any error.
  Future<EditorToolState> load() async {
    try {
      final file = await _directories.preferencesFile();
      if (!await file.exists()) {
        return const EditorToolState();
      }
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) {
        return const EditorToolState();
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return const EditorToolState();
      }
      return fromJson(decoded);
    } catch (e, st) {
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'EditorPreferencesStore.load',
      );
      return const EditorToolState();
    }
  }

  /// Atomically writes [state] to `<root>/preferences.json` via temp-file swap.
  Future<void> save(EditorToolState state) async {
    try {
      final file = await _directories.preferencesFile();
      final parent = file.parent;
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }
      final encoded = const JsonEncoder.withIndent('  ').convert(toJson(state));
      final tmpFile = File('${file.path}.tmp');
      await tmpFile.writeAsString(encoded, flush: true);
      try {
        await tmpFile.rename(file.path);
      } on FileSystemException {
        // Fallback on platforms where rename over an existing file can fail.
        await file.writeAsString(encoded, flush: true);
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      }
    } catch (e, st) {
      // Non-fatal: never crash editing if storage is unavailable (e.g. tests).
      LocalLogService.instance.recordError(
        e,
        st,
        context: 'EditorPreferencesStore.save',
      );
    }
  }

  static Map<String, Object?> toJson(EditorToolState state) =>
      <String, Object?>{
        'version': currentVersion,
        'activeMode': state.activeMode.name,
        'lastPenMode': state.lastPenMode.name,
        'lastWritingMode': state.lastWritingMode.name,
        'activePenSlotIndex': state.activePenSlotIndex,
        'penSlots': <Map<String, Object?>>[
          for (final slot in state.penSlots)
            <String, Object?>{
              'penMode': slot.penMode.name,
              'colorArgb': slot.colorArgb,
              'colorFollowsTheme': slot.colorFollowsTheme,
              'width': slot.width,
              'lineType': slot.lineType.name,
              'pressureSensitivity': slot.pressureSensitivity,
              'holdToShapeEnabled': slot.holdToShapeEnabled,
              'streamline': slot.streamline,
              'customColors': slot.customColors,
            },
        ],
        'penColorArgb': state.penColorArgb,
        'penColorFollowsTheme': state.penColorFollowsTheme,
        'penLineType': state.penLineType.name,
        'highlighterColorArgb': state.highlighterColorArgb,
        'highlighterCustomColors': state.highlighterCustomColors,
        'penWidth': state.penWidth,
        'highlighterWidth': state.highlighterWidth,
        'highlighterTip': state.highlighterTip.name,
        'eraserMode': state.eraserMode.name,
        'eraserRadius': state.eraserRadius,
        'eraseHighlightersOnly': state.eraseHighlightersOnly,
        'eraserAutoDeselect': state.eraserAutoDeselect,
        'lassoMode': state.lassoMode.name,
        'lassoFullSelectionOnly': state.lassoFullSelectionOnly,
        'lassoFilterInk': state.lassoFilterInk,
        'lassoFilterShapes': state.lassoFilterShapes,
        'lassoFilterText': state.lassoFilterText,
        'lassoFilterImages': state.lassoFilterImages,
        'lassoFilterStickyNotes': state.lassoFilterStickyNotes,
        'smoothing': state.smoothing,
        'streamline': state.streamline,
        'pressureSensitivity': state.pressureSensitivity,
        'simulatePressure': state.simulatePressure,
        'scribbleToEraseEnabled': state.scribbleToEraseEnabled,
        'scribbleEraseShapesAndHighlighters':
            state.scribbleEraseShapesAndHighlighters,
        'holdToShapeEnabled': state.holdToShapeEnabled,
        'selectedShapeKind': state.selectedShapeKind.name,
        'shapeColorArgb': state.shapeColorArgb,
        'shapeColorFollowsTheme': state.shapeColorFollowsTheme,
        'shapeStrokeWidth': state.shapeStrokeWidth,
        'shapeLineStyle': state.shapeLineStyle.name,
        'shapeFillColorArgb': state.shapeFillColorArgb,
        'shapeCustomColors': state.shapeCustomColors,
        'selectedStickyColor': state.selectedStickyColor.name,
        'scrollDirection': state.scrollDirection.name,
        'pageLayoutMode': state.pageLayoutMode.name,
        'rejectTouchForDrawing': state.rejectTouchForDrawing,
        'stylusSideButtonAction': state.stylusSideButtonAction.name,
        if (state.stylusButtonBinding.isCustom)
          'stylusButtonBinding': state.stylusButtonBinding.toJson(),
        'palmCooldownMs': state.palmCooldownMs,
        'multiFingerUndoRedoEnabled': state.multiFingerUndoRedoEnabled,
        'lockZoom': state.lockZoom,
        'lockScrollAxisAtFitZoom': state.lockScrollAxisAtFitZoom,
        'keepScreenOn': state.keepScreenOn,
        'paperTemplate': state.paperTemplate.name,
        'pageBackground': state.pageBackground.name,
        'pdfReadingFilter': state.pdfReadingFilter.name,
        'showDiagnostics': state.showDiagnostics,
        'language': state.language.name,
        'toolbar': state.toolbarPreferences.toJson(),
        'textBoxDefaults': state.textBoxDefaults.toJson(),
      };

  static EditorToolState fromJson(Map<String, dynamic> json) {
    const defaults = EditorToolState();

    final parsedActive = _enumByName(
      EditorActiveMode.values,
      json['activeMode'],
      defaults.activeMode,
    );
    final rawLastPen = _enumByName(
      EditorActiveMode.values,
      json['lastPenMode'],
      defaults.lastPenMode,
    );
    final parsedLastPen = rawLastPen.isPenTool
        ? rawLastPen
        : defaults.lastPenMode;
    final rawLastWriting = _enumByName(
      EditorActiveMode.values,
      json['lastWritingMode'],
      parsedLastPen,
    );
    final parsedLastWriting =
        (rawLastWriting.isPenTool ||
            rawLastWriting == EditorActiveMode.highlighter)
        ? rawLastWriting
        : parsedLastPen;

    final parsedPenColorArgb = _asInt(
      json['penColorArgb'],
      defaults.penColorArgb,
    );
    final parsedPenColorFollowsTheme = _asBool(
      json['penColorFollowsTheme'],
      defaults.penColorFollowsTheme,
    );
    final parsedPenLineType = _enumByName(
      StrokeLineType.values,
      json['penLineType'],
      defaults.penLineType,
    );
    final parsedPenWidth = _asDouble(
      json['penWidth'],
      defaults.penWidth,
      0.8,
      18.0,
    );
    final parsedPressureSensitivity = _asDouble(
      json['pressureSensitivity'],
      defaults.pressureSensitivity,
      0.0,
      1.0,
    );
    final parsedStreamline = _asDouble(
      json['streamline'],
      defaults.streamline,
      0.0,
      1.0,
    );
    final parsedHoldToShape = _asBool(
      json['holdToShapeEnabled'],
      defaults.holdToShapeEnabled,
    );

    final parsedPenSlots = _parsePenSlots(
      json['penSlots'],
      fallbackSlot0: PenSlotConfig(
        penMode: parsedLastPen,
        colorArgb: parsedPenColorArgb,
        colorFollowsTheme: parsedPenColorFollowsTheme,
        width: parsedPenWidth,
        lineType: parsedPenLineType,
        pressureSensitivity: parsedPressureSensitivity,
        holdToShapeEnabled: parsedHoldToShape,
        streamline: parsedStreamline,
      ),
      fallbackHoldToShape: parsedHoldToShape,
      fallbackStreamline: parsedStreamline,
    );
    final parsedActiveSlotIndex = _asInt(
      json['activePenSlotIndex'],
      defaults.activePenSlotIndex,
    ).clamp(0, EditorToolState.penSlotCount - 1);

    return EditorToolState(
      activeMode: parsedActive,
      lastPenMode: parsedLastPen,
      lastWritingMode: parsedLastWriting,
      penSlots: parsedPenSlots,
      activePenSlotIndex: parsedActiveSlotIndex,
      penColorArgb: parsedPenColorArgb,
      penColorFollowsTheme: parsedPenColorFollowsTheme,
      penLineType: parsedPenLineType,
      highlighterColorArgb: _asInt(
        json['highlighterColorArgb'],
        defaults.highlighterColorArgb,
      ),
      highlighterCustomColors: _asIntList(json['highlighterCustomColors']),
      penWidth: parsedPenWidth,
      highlighterWidth: _asDouble(
        json['highlighterWidth'],
        defaults.highlighterWidth,
        6.0,
        42.0,
      ),
      highlighterTip: HighlighterTip.fromStorageName(
        json['highlighterTip'] is String
            ? json['highlighterTip'] as String
            : null,
      ),
      eraserMode: EraserMode.fromStorageName(json['eraserMode'] as String?),
      eraserRadius: _asDouble(
        json['eraserRadius'],
        defaults.eraserRadius,
        4.0,
        40.0,
      ),
      eraseHighlightersOnly: _asBool(
        json['eraseHighlightersOnly'],
        defaults.eraseHighlightersOnly,
      ),
      eraserAutoDeselect: _asBool(
        json['eraserAutoDeselect'],
        defaults.eraserAutoDeselect,
      ),
      lassoMode: LassoMode.fromStorageName(json['lassoMode'] as String?),
      lassoFullSelectionOnly: _asBool(
        json['lassoFullSelectionOnly'],
        defaults.lassoFullSelectionOnly,
      ),
      lassoFilterInk: _asBool(json['lassoFilterInk'], defaults.lassoFilterInk),
      lassoFilterShapes: _asBool(
        json['lassoFilterShapes'],
        defaults.lassoFilterShapes,
      ),
      lassoFilterText: _asBool(
        json['lassoFilterText'],
        defaults.lassoFilterText,
      ),
      lassoFilterImages: _asBool(
        json['lassoFilterImages'],
        defaults.lassoFilterImages,
      ),
      lassoFilterStickyNotes: _asBool(
        json['lassoFilterStickyNotes'],
        defaults.lassoFilterStickyNotes,
      ),
      smoothing: _asDouble(json['smoothing'], defaults.smoothing, 0.0, 1.0),
      streamline: parsedStreamline,
      pressureSensitivity: parsedPressureSensitivity,
      simulatePressure: _asBool(
        json['simulatePressure'],
        defaults.simulatePressure,
      ),
      scribbleToEraseEnabled: _asBool(
        json['scribbleToEraseEnabled'],
        defaults.scribbleToEraseEnabled,
      ),
      scribbleEraseShapesAndHighlighters: _asBool(
        json['scribbleEraseShapesAndHighlighters'],
        defaults.scribbleEraseShapesAndHighlighters,
      ),
      holdToShapeEnabled: parsedHoldToShape,
      selectedShapeKind: _enumByName(
        PresetShapeKind.values,
        json['selectedShapeKind'],
        defaults.selectedShapeKind,
      ),
      shapeColorArgb: _asInt(json['shapeColorArgb'], defaults.shapeColorArgb),
      shapeColorFollowsTheme: _asBool(
        json['shapeColorFollowsTheme'],
        defaults.shapeColorFollowsTheme,
      ),
      shapeStrokeWidth: _asDouble(
        json['shapeStrokeWidth'],
        defaults.shapeStrokeWidth,
        1.0,
        14.0,
      ),
      shapeLineStyle: _enumByName(
        StrokeLineType.values,
        json['shapeLineStyle'],
        defaults.shapeLineStyle,
      ),
      shapeFillColorArgb: json['shapeFillColorArgb'] is int
          ? json['shapeFillColorArgb'] as int
          : (json['shapeFillColorArgb'] is num
                ? (json['shapeFillColorArgb'] as num).toInt()
                : null),
      shapeCustomColors: _asIntList(json['shapeCustomColors']),
      selectedStickyColor: _enumByName(
        StickyNoteColor.values,
        json['selectedStickyColor'],
        defaults.selectedStickyColor,
      ),
      scrollDirection: _enumByName(
        PageScrollDirection.values,
        json['scrollDirection'],
        defaults.scrollDirection,
      ),
      pageLayoutMode: EditorPageLayoutMode.fromStorageName(
        json['pageLayoutMode'] is String
            ? json['pageLayoutMode'] as String
            : null,
      ),
      rejectTouchForDrawing: _asBool(
        json['rejectTouchForDrawing'],
        defaults.rejectTouchForDrawing,
      ),
      stylusSideButtonAction: StylusSideButtonAction.fromStorageName(
        json['stylusSideButtonAction'] is String
            ? json['stylusSideButtonAction'] as String
            : null,
      ),
      stylusButtonBinding: StylusButtonBinding.fromJson(
        json['stylusButtonBinding'],
      ),
      palmCooldownMs: _asClampedInt(
        json['palmCooldownMs'],
        defaults.palmCooldownMs,
        kMinPalmCooldownMs,
        kMaxPalmCooldownMs,
      ),
      multiFingerUndoRedoEnabled: _asBool(
        json['multiFingerUndoRedoEnabled'],
        defaults.multiFingerUndoRedoEnabled,
      ),
      lockZoom: _asBool(json['lockZoom'], defaults.lockZoom),
      lockScrollAxisAtFitZoom: _asBool(
        json['lockScrollAxisAtFitZoom'],
        defaults.lockScrollAxisAtFitZoom,
      ),
      keepScreenOn: _asBool(json['keepScreenOn'], defaults.keepScreenOn),
      paperTemplate: PaperTemplate.fromStorageName(
        json['paperTemplate'] as String?,
      ),
      pageBackground: PageBackground.fromStorageName(
        json['pageBackground'] as String?,
      ),
      pdfReadingFilter: PdfReadingFilter.fromStorageName(
        json['pdfReadingFilter'] as String?,
      ),
      showDiagnostics: _asBool(
        json['showDiagnostics'],
        defaults.showDiagnostics,
      ),
      language: AppLanguage.fromStorageName(json['language'] as String?),
      toolbarPreferences: ToolbarPreferences.fromJson(json['toolbar']),
      textBoxDefaults: TextBoxDefaults.fromJson(json['textBoxDefaults']),
    );
  }

  static List<PenSlotConfig> _parsePenSlots(
    Object? raw, {
    required PenSlotConfig fallbackSlot0,
    required bool fallbackHoldToShape,
    required double fallbackStreamline,
  }) {
    final defaults = <PenSlotConfig>[
      fallbackSlot0,
      EditorToolState.defaultPenSlots[1].copyWith(
        holdToShapeEnabled: fallbackHoldToShape,
        streamline: fallbackStreamline,
      ),
      EditorToolState.defaultPenSlots[2].copyWith(
        holdToShapeEnabled: fallbackHoldToShape,
        streamline: fallbackStreamline,
      ),
    ];
    if (raw is! List) return List<PenSlotConfig>.unmodifiable(defaults);

    final parsed = <PenSlotConfig>[];
    for (var i = 0; i < EditorToolState.penSlotCount; i++) {
      final fallback = defaults[i];
      if (i >= raw.length || raw[i] is! Map) {
        parsed.add(fallback);
        continue;
      }
      final map = raw[i] as Map;
      final rawMode = _enumByName(
        EditorActiveMode.values,
        map['penMode'],
        fallback.penMode,
      );
      parsed.add(
        PenSlotConfig(
          penMode: rawMode.isPenTool ? rawMode : fallback.penMode,
          colorArgb: _asInt(map['colorArgb'], fallback.colorArgb),
          colorFollowsTheme: _asBool(
            map['colorFollowsTheme'],
            fallback.colorFollowsTheme,
          ),
          width: _asDouble(map['width'], fallback.width, 0.8, 18.0),
          lineType: _enumByName(
            StrokeLineType.values,
            map['lineType'],
            fallback.lineType,
          ),
          pressureSensitivity: _asDouble(
            map['pressureSensitivity'],
            fallback.pressureSensitivity,
            0.0,
            1.0,
          ),
          holdToShapeEnabled: _asBool(
            map['holdToShapeEnabled'],
            fallback.holdToShapeEnabled,
          ),
          streamline: _asDouble(
            map['streamline'],
            fallback.streamline,
            0.0,
            1.0,
          ),
          customColors: _asIntList(map['customColors']),
        ),
      );
    }
    return List<PenSlotConfig>.unmodifiable(parsed);
  }

  static List<int> _asIntList(Object? raw) {
    if (raw is! List) return const <int>[];
    final out = <int>[];
    for (final item in raw) {
      if (item is int) {
        final opaque = 0xFF000000 | (item & 0x00FFFFFF);
        if (!out.contains(opaque)) {
          out.add(opaque);
          if (out.length >= 12) break;
        }
      }
    }
    return List<int>.unmodifiable(out);
  }

  static T _enumByName<T extends Enum>(
    List<T> values,
    Object? raw,
    T fallback,
  ) {
    if (raw is! String) return fallback;
    for (final v in values) {
      if (v.name == raw) return v;
    }
    return fallback;
  }

  static int _asInt(Object? raw, int fallback) =>
      raw is int ? raw : (raw is num ? raw.toInt() : fallback);

  static int _asClampedInt(Object? raw, int fallback, int min, int max) {
    if (raw is! num || !raw.isFinite) return fallback;
    return raw.toInt().clamp(min, max);
  }

  static bool _asBool(Object? raw, bool fallback) =>
      raw is bool ? raw : fallback;

  static double _asDouble(
    Object? raw,
    double fallback,
    double min,
    double max,
  ) {
    if (raw is! num || !raw.isFinite) return fallback;
    return raw.toDouble().clamp(min, max);
  }
}
