import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../../library/state/library_providers.dart';
import '../domain/advanced_lasso.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_objects.dart';
import 'editor_preferences_store.dart';

/// Persistent local JSON store for editor preferences (`<root>/preferences.json`).
final editorPreferencesStoreProvider = Provider<EditorPreferencesStore>((ref) {
  final dirs = ref.watch(appDirectoriesProvider);
  return EditorPreferencesStore(directories: dirs);
});

/// Riverpod notifier owning toolbar & editor preferences (low-frequency UI state)
/// with automatic startup hydration and debounced JSON persistence.
final class EditorToolNotifier extends Notifier<EditorToolState> {
  static const Duration saveDebounce = Duration(milliseconds: 350);

  Timer? _saveTimer;
  Future<void>? _hydrationFuture;
  Future<void>? _activeSaveFuture;
  EditorToolState _latestState = const EditorToolState();
  bool _hasUserMutated = false;
  bool _hasPendingSave = false;

  @override
  EditorToolState build() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _activeSaveFuture = null;
    _latestState = const EditorToolState();
    _hasUserMutated = false;
    _hasPendingSave = false;

    final store = ref.watch(editorPreferencesStoreProvider);
    ref.onDispose(() {
      _saveTimer?.cancel();
      _saveTimer = null;
      if (_hasPendingSave) {
        _hasPendingSave = false;
        unawaited(_enqueueSave(store, _latestState));
      }
    });

    _hydrationFuture = _hydrateFromStore(store);
    return const EditorToolState();
  }

  /// Waits for initial preferences hydration from `<root>/preferences.json`.
  Future<void> ensureLoaded() => _hydrationFuture ?? Future<void>.value();

  Future<void> _enqueueSave(
    EditorPreferencesStore store,
    EditorToolState snapshot,
  ) {
    final prev = _activeSaveFuture ?? Future<void>.value();
    final next = prev.catchError((_) {}).then((_) => store.save(snapshot));
    _activeSaveFuture = next;
    return next;
  }

  /// Immediately writes any pending preference changes to disk and awaits
  /// any in-flight debounced save.
  Future<void> flushSave() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (_hasPendingSave) {
      _hasPendingSave = false;
      final store = ref.read(editorPreferencesStoreProvider);
      await _enqueueSave(store, state);
    } else if (_activeSaveFuture != null) {
      await _activeSaveFuture;
    }
  }

  Future<void> _hydrateFromStore(EditorPreferencesStore store) async {
    final loaded = await store.load();
    if (!ref.mounted || _hasUserMutated) return;
    _latestState = loaded;
    state = loaded;
  }

  void _update(EditorToolState next) {
    _hasUserMutated = true;
    _latestState = next;
    state = next;
    _hasPendingSave = true;
    _saveTimer?.cancel();
    final store = ref.read(editorPreferencesStoreProvider);
    _saveTimer = Timer(saveDebounce, () {
      _saveTimer = null;
      if (!ref.mounted || !_hasPendingSave) return;
      _hasPendingSave = false;
      unawaited(_enqueueSave(store, _latestState));
    });
  }

  void selectMode(EditorActiveMode mode) {
    final isWriting =
        mode.isPenTool || mode == EditorActiveMode.highlighter;
    _update(
      state.copyWith(
        activeMode: mode,
        lastPenMode: mode.isPenTool ? mode : state.lastPenMode,
        lastWritingMode: isWriting ? mode : state.lastWritingMode,
      ),
    );
  }

  void activatePen() {
    _update(
      state.copyWith(
        activeMode: state.lastPenMode,
        lastWritingMode: state.lastPenMode,
      ),
    );
  }

  void selectPenType(EditorActiveMode penMode) {
    if (!penMode.isPenTool) return;
    _update(
      state.copyWith(
        activeMode: penMode,
        lastPenMode: penMode,
        lastWritingMode: penMode,
      ),
    );
  }

  /// Restores the most recent writing tool (pen or highlighter) when
  /// Eraser Auto-Deselect is enabled.
  void returnToPreviousWritingTool() {
    if (state.activeMode != EditorActiveMode.strokeEraser) return;
    final target = (state.lastWritingMode.isPenTool ||
            state.lastWritingMode == EditorActiveMode.highlighter)
        ? state.lastWritingMode
        : state.lastPenMode;
    _update(state.copyWith(activeMode: target));
  }

  void setColor(int argb) {
    if (state.activeMode == EditorActiveMode.highlighter) {
      _update(state.copyWith(highlighterColorArgb: argb));
    } else if (state.activeMode == EditorActiveMode.shape) {
      _update(
        state.copyWith(
          shapeColorArgb: argb,
          shapeColorFollowsTheme: false,
        ),
      );
    } else {
      _update(
        state.copyWith(
          penColorArgb: argb,
          penColorFollowsTheme: false,
        ),
      );
    }
  }

  void setAdaptivePenColor() {
    _update(
      state.copyWith(
        penColorArgb: 0xFF1A1D24,
        penColorFollowsTheme: true,
      ),
    );
  }

  void setPenLineType(StrokeLineType lineType) {
    _update(state.copyWith(penLineType: lineType));
  }

  void setStrokeWidth(double width) {
    if (state.activeMode == EditorActiveMode.highlighter) {
      _update(state.copyWith(highlighterWidth: width.clamp(6.0, 42.0)));
    } else if (state.activeMode == EditorActiveMode.shape) {
      _update(state.copyWith(shapeStrokeWidth: width.clamp(1.0, 14.0)));
    } else {
      _update(state.copyWith(penWidth: width.clamp(0.8, 18.0)));
    }
  }

  void setEraserMode(EraserMode mode) {
    _update(state.copyWith(eraserMode: mode));
  }

  void setEraserRadius(double radius) {
    _update(state.copyWith(eraserRadius: radius.clamp(4.0, 40.0)));
  }

  void setEraseHighlightersOnly(bool value) {
    _update(state.copyWith(eraseHighlightersOnly: value));
  }

  void setEraserAutoDeselect(bool value) {
    _update(state.copyWith(eraserAutoDeselect: value));
  }

  void setLassoMode(LassoMode mode) {
    _update(state.copyWith(lassoMode: mode));
  }

  void setLassoFullSelectionOnly(bool value) {
    _update(state.copyWith(lassoFullSelectionOnly: value));
  }

  void setLassoFilterInk(bool value) {
    _update(state.copyWith(lassoFilterInk: value));
  }

  void setLassoFilterShapes(bool value) {
    _update(state.copyWith(lassoFilterShapes: value));
  }

  void setLassoFilterText(bool value) {
    _update(state.copyWith(lassoFilterText: value));
  }

  void setLassoFilterImages(bool value) {
    _update(state.copyWith(lassoFilterImages: value));
  }

  void setLassoFilterStickyNotes(bool value) {
    _update(state.copyWith(lassoFilterStickyNotes: value));
  }

  void setSmoothing(double value) {
    _update(state.copyWith(smoothing: value.clamp(0.0, 1.0)));
  }

  void setStreamline(double value) {
    _update(state.copyWith(streamline: value.clamp(0.0, 1.0)));
  }

  void setPressureSensitivity(double value) {
    _update(state.copyWith(pressureSensitivity: value.clamp(0.0, 1.0)));
  }

  void setSimulatePressure(bool value) {
    _update(state.copyWith(simulatePressure: value));
  }

  void setScribbleToErase(bool value) {
    _update(state.copyWith(scribbleToEraseEnabled: value));
  }

  void setScribbleEraseShapesAndHighlighters(bool value) {
    _update(state.copyWith(scribbleEraseShapesAndHighlighters: value));
  }

  void setHoldToShape(bool value) {
    _update(state.copyWith(holdToShapeEnabled: value));
  }

  void setSelectedShapeKind(PresetShapeKind kind) {
    _update(
      state.copyWith(
        selectedShapeKind: kind,
        activeMode: EditorActiveMode.shape,
      ),
    );
  }

  void setShapeColor(int argb) {
    _update(
      state.copyWith(
        shapeColorArgb: argb,
        shapeColorFollowsTheme: false,
      ),
    );
  }

  void setAdaptiveShapeColor() {
    _update(
      state.copyWith(
        shapeColorArgb: 0xFF1A1D24,
        shapeColorFollowsTheme: true,
      ),
    );
  }

  void setShapeStrokeWidth(double width) {
    _update(state.copyWith(shapeStrokeWidth: width.clamp(1.0, 14.0)));
  }

  void setSelectedStickyColor(StickyNoteColor color) {
    _update(state.copyWith(selectedStickyColor: color));
  }

  void setScrollDirection(PageScrollDirection direction) {
    _update(state.copyWith(scrollDirection: direction));
  }

  void togglePalmRejection() {
    _update(
      state.copyWith(rejectTouchForDrawing: !state.rejectTouchForDrawing),
    );
  }

  void setPaperTemplate(PaperTemplate template) {
    _update(state.copyWith(paperTemplate: template));
  }

  void setPageBackground(PageBackground background) {
    _update(state.copyWith(pageBackground: background));
  }

  void toggleDiagnostics() {
    _update(state.copyWith(showDiagnostics: !state.showDiagnostics));
  }

  void setLanguage(AppLanguage language) {
    if (state.language == language) return;
    _update(state.copyWith(language: language));
  }
}

final editorToolProvider =
    NotifierProvider<EditorToolNotifier, EditorToolState>(
  EditorToolNotifier.new,
);
