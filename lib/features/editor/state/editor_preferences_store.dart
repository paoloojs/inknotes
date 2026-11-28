import 'dart:convert';
import 'dart:io';

import '../../../core/ink_engine/ink_engine.dart';
import '../../../shared/platform/app_directories.dart';
import '../domain/advanced_lasso.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_objects.dart';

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
    } catch (_) {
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
    } catch (_) {
      // Non-fatal: never crash editing if storage is unavailable (e.g. tests).
    }
  }

  static Map<String, Object?> toJson(EditorToolState state) =>
      <String, Object?>{
        'version': currentVersion,
        'activeMode': state.activeMode.name,
        'lastPenMode': state.lastPenMode.name,
        'lastWritingMode': state.lastWritingMode.name,
        'penColorArgb': state.penColorArgb,
        'penColorFollowsTheme': state.penColorFollowsTheme,
        'penLineType': state.penLineType.name,
        'highlighterColorArgb': state.highlighterColorArgb,
        'penWidth': state.penWidth,
        'highlighterWidth': state.highlighterWidth,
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
        'selectedStickyColor': state.selectedStickyColor.name,
        'scrollDirection': state.scrollDirection.name,
        'rejectTouchForDrawing': state.rejectTouchForDrawing,
        'paperTemplate': state.paperTemplate.name,
        'pageBackground': state.pageBackground.name,
        'showDiagnostics': state.showDiagnostics,
        'language': state.language.name,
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
    final parsedLastPen =
        rawLastPen.isPenTool ? rawLastPen : defaults.lastPenMode;
    final rawLastWriting = _enumByName(
      EditorActiveMode.values,
      json['lastWritingMode'],
      parsedLastPen,
    );
    final parsedLastWriting = (rawLastWriting.isPenTool ||
            rawLastWriting == EditorActiveMode.highlighter)
        ? rawLastWriting
        : parsedLastPen;

    return EditorToolState(
      activeMode: parsedActive,
      lastPenMode: parsedLastPen,
      lastWritingMode: parsedLastWriting,
      penColorArgb: _asInt(json['penColorArgb'], defaults.penColorArgb),
      penColorFollowsTheme:
          _asBool(json['penColorFollowsTheme'], defaults.penColorFollowsTheme),
      penLineType: _enumByName(
        StrokeLineType.values,
        json['penLineType'],
        defaults.penLineType,
      ),
      highlighterColorArgb:
          _asInt(json['highlighterColorArgb'], defaults.highlighterColorArgb),
      penWidth: _asDouble(json['penWidth'], defaults.penWidth, 0.8, 18.0),
      highlighterWidth: _asDouble(
        json['highlighterWidth'],
        defaults.highlighterWidth,
        6.0,
        42.0,
      ),
      eraserMode: EraserMode.fromStorageName(json['eraserMode'] as String?),
      eraserRadius:
          _asDouble(json['eraserRadius'], defaults.eraserRadius, 4.0, 40.0),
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
      lassoFilterShapes:
          _asBool(json['lassoFilterShapes'], defaults.lassoFilterShapes),
      lassoFilterText:
          _asBool(json['lassoFilterText'], defaults.lassoFilterText),
      lassoFilterImages:
          _asBool(json['lassoFilterImages'], defaults.lassoFilterImages),
      lassoFilterStickyNotes: _asBool(
        json['lassoFilterStickyNotes'],
        defaults.lassoFilterStickyNotes,
      ),
      smoothing: _asDouble(json['smoothing'], defaults.smoothing, 0.0, 1.0),
      streamline: _asDouble(json['streamline'], defaults.streamline, 0.0, 1.0),
      pressureSensitivity: _asDouble(
        json['pressureSensitivity'],
        defaults.pressureSensitivity,
        0.0,
        1.0,
      ),
      simulatePressure:
          _asBool(json['simulatePressure'], defaults.simulatePressure),
      scribbleToEraseEnabled: _asBool(
        json['scribbleToEraseEnabled'],
        defaults.scribbleToEraseEnabled,
      ),
      scribbleEraseShapesAndHighlighters: _asBool(
        json['scribbleEraseShapesAndHighlighters'],
        defaults.scribbleEraseShapesAndHighlighters,
      ),
      holdToShapeEnabled:
          _asBool(json['holdToShapeEnabled'], defaults.holdToShapeEnabled),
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
      rejectTouchForDrawing: _asBool(
        json['rejectTouchForDrawing'],
        defaults.rejectTouchForDrawing,
      ),
      paperTemplate:
          PaperTemplate.fromStorageName(json['paperTemplate'] as String?),
      pageBackground:
          PageBackground.fromStorageName(json['pageBackground'] as String?),
      showDiagnostics:
          _asBool(json['showDiagnostics'], defaults.showDiagnostics),
      language: AppLanguage.fromStorageName(json['language'] as String?),
    );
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
