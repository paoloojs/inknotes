// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ink_engine/ink_engine.dart';
import '../../../core/logging/local_log_service.dart';
import '../../library/state/library_providers.dart';
import '../domain/advanced_lasso.dart';
import '../domain/editor_tool_state.dart';
import '../domain/page_objects.dart';
import '../domain/stylus_gesture_policy.dart';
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
    final next = prev.then((_) async {
      try {
        await store.save(snapshot);
      } catch (e, st) {
        LocalLogService.instance.recordError(
          e,
          st,
          context: 'EditorToolNotifier._enqueueSave',
        );
      }
    });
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
    final merged = loaded.copyWith(readOnlyMode: state.readOnlyMode);
    _latestState = merged;
    state = merged;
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

  List<PenSlotConfig> _withUpdatedActiveSlot(
    PenSlotConfig Function(PenSlotConfig slot) transform,
  ) {
    final source = state.penSlots.length == EditorToolState.penSlotCount
        ? state.penSlots
        : EditorToolState.defaultPenSlots;
    final idx = state.activePenSlotIndex.clamp(0, source.length - 1);
    final updated = List<PenSlotConfig>.of(source);
    updated[idx] = transform(updated[idx]);
    return List<PenSlotConfig>.unmodifiable(updated);
  }

  /// Switches to one of the 3 persisted independent pen slots (`0`, `1`, or `2`),
  /// applying its pen type, color, thickness, line style, pressure profile,
  /// stabilization (`streamline`), and hold-for-straight-line setting.
  void selectPenSlot(int index) {
    final source = state.penSlots.length == EditorToolState.penSlotCount
        ? state.penSlots
        : EditorToolState.defaultPenSlots;
    final idx = index.clamp(0, source.length - 1);
    final slot = source[idx];
    final penMode = slot.penMode.isPenTool
        ? slot.penMode
        : EditorActiveMode.fountainPen;
    _update(
      state.copyWith(
        activeMode: penMode,
        lastPenMode: penMode,
        lastWritingMode: penMode,
        activePenSlotIndex: idx,
        penColorArgb: slot.colorArgb,
        penColorFollowsTheme: slot.colorFollowsTheme,
        penWidth: slot.width,
        penLineType: slot.lineType,
        pressureSensitivity: slot.pressureSensitivity,
        holdToShapeEnabled: slot.holdToShapeEnabled,
        streamline: slot.streamline,
      ),
    );
  }

  void selectMode(EditorActiveMode mode) {
    final isWriting = mode.isPenTool || mode == EditorActiveMode.highlighter;
    final studyTool = switch (mode) {
      EditorActiveMode.insertSpace => StudyHubTool.insertSpace,
      EditorActiveMode.studyTape => StudyHubTool.studyTape,
      EditorActiveMode.laser => StudyHubTool.laser,
      _ => null,
    };
    _update(
      state.copyWith(
        activeMode: mode,
        lastPenMode: mode.isPenTool ? mode : state.lastPenMode,
        lastWritingMode: isWriting ? mode : state.lastWritingMode,
        penSlots: mode.isPenTool
            ? _withUpdatedActiveSlot((s) => s.copyWith(penMode: mode))
            : state.penSlots,
        toolbarPreferences: studyTool != null
            ? state.toolbarPreferences.copyWith(lastStudyHubTool: studyTool)
            : state.toolbarPreferences,
      ),
    );
  }

  void activatePen() {
    final slot = state.activePenSlot;
    final penMode = slot.penMode.isPenTool ? slot.penMode : state.lastPenMode;
    _update(
      state.copyWith(
        activeMode: penMode,
        lastPenMode: penMode,
        lastWritingMode: penMode,
        penColorArgb: slot.colorArgb,
        penColorFollowsTheme: slot.colorFollowsTheme,
        penWidth: slot.width,
        penLineType: slot.lineType,
        pressureSensitivity: slot.pressureSensitivity,
        holdToShapeEnabled: slot.holdToShapeEnabled,
        streamline: slot.streamline,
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
        penSlots: _withUpdatedActiveSlot((s) => s.copyWith(penMode: penMode)),
      ),
    );
  }

  /// Restores the most recent writing tool (pen or highlighter) when
  /// Eraser Auto-Deselect is enabled.
  void returnToPreviousWritingTool() {
    if (state.activeMode != EditorActiveMode.strokeEraser) return;
    final target =
        (state.lastWritingMode.isPenTool ||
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
        state.copyWith(shapeColorArgb: argb, shapeColorFollowsTheme: false),
      );
    } else {
      _update(
        state.copyWith(
          penColorArgb: argb,
          penColorFollowsTheme: false,
          penSlots: _withUpdatedActiveSlot(
            (s) => s.copyWith(colorArgb: argb, colorFollowsTheme: false),
          ),
        ),
      );
    }
  }

  void setAdaptivePenColor() {
    _update(
      state.copyWith(
        penColorArgb: 0xFF1A1D24,
        penColorFollowsTheme: true,
        penSlots: _withUpdatedActiveSlot(
          (s) => s.copyWith(colorArgb: 0xFF1A1D24, colorFollowsTheme: true),
        ),
      ),
    );
  }

  /// Adds [argb] to the active pen slot's saved custom colors (deduplicated,
  /// max 12) and selects it as the active pen color.
  void addCustomPenColor(int argb) {
    final opaque = 0xFF000000 | (argb & 0x00FFFFFF);
    _update(
      state.copyWith(
        penColorArgb: opaque,
        penColorFollowsTheme: false,
        penSlots: _withUpdatedActiveSlot((s) {
          final nextColors = <int>[
            for (final c in s.customColors)
              if (c != opaque) c,
            opaque,
          ];
          if (nextColors.length > 12) {
            nextColors.removeRange(0, nextColors.length - 12);
          }
          return s.copyWith(
            colorArgb: opaque,
            colorFollowsTheme: false,
            customColors: List<int>.unmodifiable(nextColors),
          );
        }),
      ),
    );
  }

  /// Removes [argb] from the active pen slot's saved custom colors.
  void removeCustomPenColor(int argb) {
    final opaque = 0xFF000000 | (argb & 0x00FFFFFF);
    _update(
      state.copyWith(
        penSlots: _withUpdatedActiveSlot(
          (s) => s.copyWith(
            customColors: List<int>.unmodifiable(
              s.customColors.where((c) => c != opaque),
            ),
          ),
        ),
      ),
    );
  }

  /// Sets the highlighter color directly (even if another mode was active).
  void setHighlighterColor(int argb) {
    final opaque = 0xFF000000 | (argb & 0x00FFFFFF);
    _update(state.copyWith(highlighterColorArgb: opaque));
  }

  /// Sets the highlighter stroke width directly (`6.0..42.0` pt).
  void setHighlighterWidth(double width) {
    _update(state.copyWith(highlighterWidth: width.clamp(6.0, 42.0)));
  }

  /// Sets the highlighter nib tip geometry (`round`, `chisel`, `rectangle`).
  void setHighlighterTip(HighlighterTip tip) {
    if (state.highlighterTip == tip) return;
    _update(state.copyWith(highlighterTip: tip));
  }

  /// Adds [argb] to the saved custom highlighter palette and selects it.
  void addCustomHighlighterColor(int argb) {
    final opaque = 0xFF000000 | (argb & 0x00FFFFFF);
    final nextColors = <int>[
      for (final c in state.highlighterCustomColors)
        if (c != opaque) c,
      opaque,
    ];
    if (nextColors.length > 12) {
      nextColors.removeRange(0, nextColors.length - 12);
    }
    _update(
      state.copyWith(
        highlighterColorArgb: opaque,
        highlighterCustomColors: List<int>.unmodifiable(nextColors),
      ),
    );
  }

  /// Removes [argb] from the saved custom highlighter palette.
  void removeCustomHighlighterColor(int argb) {
    final opaque = 0xFF000000 | (argb & 0x00FFFFFF);
    _update(
      state.copyWith(
        highlighterCustomColors: List<int>.unmodifiable(
          state.highlighterCustomColors.where((c) => c != opaque),
        ),
      ),
    );
  }

  void setPenLineType(StrokeLineType lineType) {
    _update(
      state.copyWith(
        penLineType: lineType,
        penSlots: _withUpdatedActiveSlot((s) => s.copyWith(lineType: lineType)),
      ),
    );
  }

  void setStrokeWidth(double width) {
    if (state.activeMode == EditorActiveMode.highlighter) {
      _update(state.copyWith(highlighterWidth: width.clamp(6.0, 42.0)));
    } else if (state.activeMode == EditorActiveMode.shape) {
      _update(state.copyWith(shapeStrokeWidth: width.clamp(1.0, 14.0)));
    } else {
      final clamped = width.clamp(0.8, 18.0);
      _update(
        state.copyWith(
          penWidth: clamped,
          penSlots: _withUpdatedActiveSlot((s) => s.copyWith(width: clamped)),
        ),
      );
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
    final clamped = value.clamp(0.0, 1.0);
    _update(
      state.copyWith(
        streamline: clamped,
        penSlots: _withUpdatedActiveSlot(
          (s) => s.copyWith(streamline: clamped),
        ),
      ),
    );
  }

  void setPressureSensitivity(double value) {
    final clamped = value.clamp(0.0, 1.0);
    _update(
      state.copyWith(
        pressureSensitivity: clamped,
        penSlots: _withUpdatedActiveSlot(
          (s) => s.copyWith(pressureSensitivity: clamped),
        ),
      ),
    );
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
    _update(
      state.copyWith(
        holdToShapeEnabled: value,
        penSlots: _withUpdatedActiveSlot(
          (s) => s.copyWith(holdToShapeEnabled: value),
        ),
      ),
    );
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
      state.copyWith(shapeColorArgb: argb, shapeColorFollowsTheme: false),
    );
  }

  void setAdaptiveShapeColor() {
    _update(
      state.copyWith(shapeColorArgb: 0xFF1A1D24, shapeColorFollowsTheme: true),
    );
  }

  void setShapeStrokeWidth(double width) {
    _update(state.copyWith(shapeStrokeWidth: width.clamp(1.0, 14.0)));
  }

  void setShapeLineStyle(StrokeLineType lineStyle) {
    _update(state.copyWith(shapeLineStyle: lineStyle));
  }

  void setCartesianAxesMode(CartesianAxesMode mode) {
    _update(state.copyWith(cartesianAxesMode: mode));
  }

  void setCurlyBracketOrientation(CurlyBracketOrientation orientation) {
    _update(state.copyWith(curlyBracketOrientation: orientation));
  }

  void setPolylineClosed(bool closed) {
    _update(state.copyWith(polylineClosed: closed));
  }

  void setShapeFillColor(int? argb) {
    if (argb == null) {
      _update(state.copyWith(clearShapeFill: true));
    } else {
      _update(
        state.copyWith(shapeFillColorArgb: 0xFF000000 | (argb & 0x00FFFFFF)),
      );
    }
  }

  void addCustomShapeColor(int argb, {bool applyToFill = false}) {
    final opaque = 0xFF000000 | (argb & 0x00FFFFFF);
    final nextColors = <int>[
      for (final c in state.shapeCustomColors)
        if (c != opaque) c,
      opaque,
    ];
    if (nextColors.length > 12) {
      nextColors.removeRange(0, nextColors.length - 12);
    }
    _update(
      applyToFill
          ? state.copyWith(
              shapeFillColorArgb: opaque,
              shapeCustomColors: List<int>.unmodifiable(nextColors),
            )
          : state.copyWith(
              shapeColorArgb: opaque,
              shapeColorFollowsTheme: false,
              shapeCustomColors: List<int>.unmodifiable(nextColors),
            ),
    );
  }

  void removeCustomShapeColor(int argb) {
    final opaque = 0xFF000000 | (argb & 0x00FFFFFF);
    _update(
      state.copyWith(
        shapeCustomColors: List<int>.unmodifiable(
          state.shapeCustomColors.where((c) => c != opaque),
        ),
      ),
    );
  }

  void setSelectedStickyColor(StickyNoteColor color) {
    _update(state.copyWith(selectedStickyColor: color));
  }

  void setScrollDirection(PageScrollDirection direction) {
    _update(state.copyWith(scrollDirection: direction));
  }

  void setPageLayoutMode(EditorPageLayoutMode mode) {
    if (state.pageLayoutMode == mode) return;
    _update(state.copyWith(pageLayoutMode: mode));
  }

  void togglePageLayoutMode() {
    final next = state.pageLayoutMode == EditorPageLayoutMode.twoPageSpread
        ? EditorPageLayoutMode.singlePage
        : EditorPageLayoutMode.twoPageSpread;
    _update(state.copyWith(pageLayoutMode: next));
  }

  void togglePalmRejection() {
    _update(
      state.copyWith(rejectTouchForDrawing: !state.rejectTouchForDrawing),
    );
  }

  void setStylusSideButtonAction(StylusSideButtonAction action) {
    if (state.stylusSideButtonAction == action) return;
    _update(state.copyWith(stylusSideButtonAction: action));
  }

  /// Persists a per-device learned hardware binding for the stylus side button.
  void setStylusButtonBinding(StylusButtonBinding binding) {
    if (state.stylusButtonBinding == binding) return;
    _update(state.copyWith(stylusButtonBinding: binding));
  }

  /// Clears any learned custom stylus button binding, restoring defaults.
  void resetStylusButtonBinding() {
    setStylusButtonBinding(StylusButtonBinding.none);
  }

  void setPalmCooldownMs(int ms) {
    final clamped = ms.clamp(kMinPalmCooldownMs, kMaxPalmCooldownMs);
    if (state.palmCooldownMs == clamped) return;
    _update(state.copyWith(palmCooldownMs: clamped));
  }

  void setMultiFingerUndoRedoEnabled(bool enabled) {
    if (state.multiFingerUndoRedoEnabled == enabled) return;
    _update(state.copyWith(multiFingerUndoRedoEnabled: enabled));
  }

  void toggleReadOnlyMode() {
    state = state.copyWith(readOnlyMode: !state.readOnlyMode);
    _latestState = state;
  }

  void setReadOnlyMode(bool value) {
    if (state.readOnlyMode == value) return;
    state = state.copyWith(readOnlyMode: value);
    _latestState = state;
  }

  void toggleLockZoom() {
    _update(state.copyWith(lockZoom: !state.lockZoom));
  }

  void setLockZoom(bool value) {
    if (state.lockZoom == value) return;
    _update(state.copyWith(lockZoom: value));
  }

  void setLockScrollAxisAtFitZoom(bool enabled) {
    if (state.lockScrollAxisAtFitZoom == enabled) return;
    _update(state.copyWith(lockScrollAxisAtFitZoom: enabled));
  }

  void toggleKeepScreenOn() {
    _update(state.copyWith(keepScreenOn: !state.keepScreenOn));
  }

  void setKeepScreenOn(bool value) {
    if (state.keepScreenOn == value) return;
    _update(state.copyWith(keepScreenOn: value));
  }

  void setPaperTemplate(PaperTemplate template) {
    _update(state.copyWith(paperTemplate: template));
  }

  void setPageBackground(PageBackground background) {
    _update(state.copyWith(pageBackground: background));
  }

  void setPdfReadingFilter(PdfReadingFilter filter) {
    if (state.pdfReadingFilter == filter) return;
    _update(state.copyWith(pdfReadingFilter: filter));
  }

  void toggleDiagnostics() {
    _update(state.copyWith(showDiagnostics: !state.showDiagnostics));
  }

  void setLanguage(AppLanguage language) {
    if (state.language == language) return;
    _update(state.copyWith(language: language));
  }

  /// Updates the sticky tool remembered by the "Sheet & Study" hub.
  void setLastStudyHubTool(StudyHubTool tool) {
    if (state.toolbarPreferences.lastStudyHubTool == tool) return;
    _update(
      state.copyWith(
        toolbarPreferences: state.toolbarPreferences.copyWith(
          lastStudyHubTool: tool,
        ),
      ),
    );
  }

  /// Updates the ordered list of optional favorite toolbar slots predisposed
  /// for first-level pinning on wide viewports.
  void setToolbarPinnedSlots(List<ToolbarSlotId> slots) {
    final normalized = <ToolbarSlotId>[];
    for (final slot in slots) {
      if (!normalized.contains(slot)) {
        normalized.add(slot);
      }
    }
    final nextPrefs = state.toolbarPreferences.copyWith(
      pinnedSlots: normalized,
    );
    if (nextPrefs == state.toolbarPreferences) return;
    _update(state.copyWith(toolbarPreferences: nextPrefs));
  }

  /// Persists the default formatting applied to newly created [TextPageObject]s.
  void setTextBoxDefaults(TextBoxDefaults defaults) {
    if (state.textBoxDefaults == defaults) return;
    _update(state.copyWith(textBoxDefaults: defaults));
  }

  /// Saves a custom ARGB color to the persistent text color palette (max 12).
  void addCustomTextColor(int argb) {
    final opaque = 0xFF000000 | (argb & 0x00FFFFFF);
    final nextColors = <int>[
      for (final c in state.textBoxDefaults.customColors)
        if (c != opaque) c,
      opaque,
    ];
    if (nextColors.length > 12) {
      nextColors.removeRange(0, nextColors.length - 12);
    }
    _update(
      state.copyWith(
        textBoxDefaults: state.textBoxDefaults.copyWith(
          customColors: List<int>.unmodifiable(nextColors),
        ),
      ),
    );
  }
}

final editorToolProvider =
    NotifierProvider<EditorToolNotifier, EditorToolState>(
      EditorToolNotifier.new,
    );
