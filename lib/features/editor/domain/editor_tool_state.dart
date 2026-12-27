// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import '../../../core/document_model/page_style.dart';
import '../../../core/ink_engine/ink_engine.dart';
import '../../../core/stylus/stylus_button_binding.dart';
import '../state/page_layout_mode.dart';
import 'advanced_lasso.dart';
import 'page_objects.dart';
import 'precision_eraser.dart';
import 'stylus_gesture_policy.dart';
import 'text_box_defaults.dart';
import 'toolbar_preferences.dart';

export '../../../core/document_model/page_style.dart'
    show PageBackground, PageStyle, PaperTemplate;
export '../../../core/stylus/stylus_button_binding.dart'
    show StylusButtonBinding;
export '../state/page_layout_mode.dart' show EditorPageLayoutMode;
export 'stylus_gesture_policy.dart' show StylusSideButtonAction;
export 'text_box_defaults.dart' show TextBoxDefaults;
export 'toolbar_preferences.dart'
    show StudyHubTool, ToolbarPreferences, ToolbarSlotId;

/// Eraser cutting behavior: partial-stroke splitting vs whole-stroke removal.
enum EraserMode {
  /// Splits intersected strokes cleanly around the eraser radius.
  precision,

  /// Removes any entire stroke touched by the eraser trail.
  wholeStroke;

  static EraserMode fromStorageName(String? value) {
    if (value == null) return EraserMode.wholeStroke;
    for (final m in EraserMode.values) {
      if (m.name == value) return m;
    }
    return EraserMode.wholeStroke;
  }
}

/// User-selected application UI language (`system` follows device locale).
enum AppLanguage {
  system,
  en,
  it;

  static AppLanguage fromStorageName(String? value) {
    if (value == null) return AppLanguage.system;
    for (final lang in AppLanguage.values) {
      if (lang.name == value) return lang;
    }
    return AppLanguage.system;
  }
}

/// Screen-only color filter applied to rendered PDF background pages
/// (never alters vector PDF exports).
enum PdfReadingFilter {
  original,
  night,
  sepia;

  static PdfReadingFilter fromStorageName(String? value) {
    if (value == null) return PdfReadingFilter.original;
    for (final f in PdfReadingFilter.values) {
      if (f.name == value) return f;
    }
    return PdfReadingFilter.original;
  }

  /// Returns the 4x5 RGBA `ColorFilter.matrix` coefficients for screen-only
  /// PDF reading modes, or `null` for [PdfReadingFilter.original].
  List<double>? get colorMatrix => switch (this) {
    PdfReadingFilter.original => null,
    // Low-glare inverted dark slate: maps white (255) -> ~#1C222D and
    // black (0) -> ~#E5E7EB so technical diagrams and text stay legible.
    PdfReadingFilter.night => const <double>[
      -0.82,
      0.0,
      0.0,
      0.0,
      232.0,
      0.0,
      -0.80,
      0.0,
      0.0,
      234.0,
      0.0,
      0.0,
      -0.76,
      0.0,
      238.0,
      0.0,
      0.0,
      0.0,
      1.0,
      0.0,
    ],
    // Warm low-blue-light sepia paper tint preserving black text contrast.
    PdfReadingFilter.sepia => const <double>[
      0.96,
      0.04,
      0.0,
      0.0,
      6.0,
      0.02,
      0.91,
      0.02,
      0.0,
      0.0,
      0.0,
      0.03,
      0.77,
      0.0,
      -4.0,
      0.0,
      0.0,
      0.0,
      1.0,
      0.0,
    ],
  };
}

/// Scroll axis preference for navigating pages inside the editor.
enum PageScrollDirection { vertical, horizontal }

/// Active interactive mode in the editor toolbar.
enum EditorActiveMode {
  ballpoint,
  fountainPen,
  brushPen,
  pencil,
  highlighter,
  strokeEraser,
  lasso,
  shape,
  laser,
  textBox,
  stickyNote,
  insertSpace,
  studyTape;

  bool get isPenTool =>
      this == EditorActiveMode.ballpoint ||
      this == EditorActiveMode.fountainPen ||
      this == EditorActiveMode.brushPen ||
      this == EditorActiveMode.pencil;

  bool get isObjectTool =>
      this == EditorActiveMode.shape ||
      this == EditorActiveMode.textBox ||
      this == EditorActiveMode.stickyNote ||
      this == EditorActiveMode.studyTape;
}

/// Configuration for one of the 3 independent pen slots in the editor toolbar.
final class PenSlotConfig {
  const PenSlotConfig({
    required this.penMode,
    required this.colorArgb,
    required this.colorFollowsTheme,
    required this.width,
    this.lineType = StrokeLineType.solid,
    this.pressureSensitivity = 0.72,
    this.holdToShapeEnabled = true,
    this.streamline = 0.0,
    this.customColors = const <int>[],
  });

  final EditorActiveMode penMode;
  final int colorArgb;
  final bool colorFollowsTheme;
  final double width;
  final StrokeLineType lineType;
  final double pressureSensitivity;
  final bool holdToShapeEnabled;
  final double streamline;
  final List<int> customColors;

  PenSlotConfig copyWith({
    EditorActiveMode? penMode,
    int? colorArgb,
    bool? colorFollowsTheme,
    double? width,
    StrokeLineType? lineType,
    double? pressureSensitivity,
    bool? holdToShapeEnabled,
    double? streamline,
    List<int>? customColors,
  }) => PenSlotConfig(
    penMode: penMode ?? this.penMode,
    colorArgb: colorArgb ?? this.colorArgb,
    colorFollowsTheme: colorFollowsTheme ?? this.colorFollowsTheme,
    width: width ?? this.width,
    lineType: lineType ?? this.lineType,
    pressureSensitivity: pressureSensitivity ?? this.pressureSensitivity,
    holdToShapeEnabled: holdToShapeEnabled ?? this.holdToShapeEnabled,
    streamline: streamline ?? this.streamline,
    customColors: customColors ?? this.customColors,
  );

  @override
  bool operator ==(Object other) {
    if (other is! PenSlotConfig ||
        penMode != other.penMode ||
        colorArgb != other.colorArgb ||
        colorFollowsTheme != other.colorFollowsTheme ||
        width != other.width ||
        lineType != other.lineType ||
        pressureSensitivity != other.pressureSensitivity ||
        holdToShapeEnabled != other.holdToShapeEnabled ||
        streamline != other.streamline ||
        customColors.length != other.customColors.length) {
      return false;
    }
    for (var i = 0; i < customColors.length; i++) {
      if (customColors[i] != other.customColors[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    penMode,
    colorArgb,
    colorFollowsTheme,
    width,
    lineType,
    pressureSensitivity,
    holdToShapeEnabled,
    streamline,
    Object.hashAll(customColors),
  );
}

/// Immutable state for the editor toolbar and drawing preferences.
final class EditorToolState {
  const EditorToolState({
    this.activeMode = EditorActiveMode.fountainPen,
    this.lastPenMode = EditorActiveMode.fountainPen,
    this.lastWritingMode = EditorActiveMode.fountainPen,
    this.penSlots = defaultPenSlots,
    this.activePenSlotIndex = 0,
    this.penColorArgb = 0xFF1A1D24,
    this.penColorFollowsTheme = true,
    this.penLineType = StrokeLineType.solid,
    this.highlighterColorArgb = 0xFFFFE066,
    this.highlighterCustomColors = const <int>[],
    this.penWidth = 2.6,
    this.highlighterWidth = 16.0,
    this.highlighterTip = HighlighterTip.round,
    this.eraserMode = EraserMode.wholeStroke,
    this.eraserRadius = 12.0,
    this.eraseHighlightersOnly = false,
    this.eraserAutoDeselect = false,
    this.lassoMode = LassoMode.freehand,
    this.lassoFullSelectionOnly = false,
    this.lassoFilterInk = true,
    this.lassoFilterShapes = true,
    this.lassoFilterText = true,
    this.lassoFilterImages = true,
    this.lassoFilterStickyNotes = true,
    this.smoothing = 0.35,
    this.streamline = 0.0,
    this.pressureSensitivity = 0.72,
    this.simulatePressure = true,
    this.scribbleToEraseEnabled = false,
    this.scribbleEraseShapesAndHighlighters = true,
    this.holdToShapeEnabled = true,
    this.selectedShapeKind = PresetShapeKind.square,
    this.shapeColorArgb = 0xFF1A1D24,
    this.shapeColorFollowsTheme = true,
    this.shapeStrokeWidth = 2.5,
    this.shapeLineStyle = StrokeLineType.solid,
    this.shapeFillColorArgb,
    this.shapeCustomColors = const <int>[],
    this.cartesianAxesMode = CartesianAxesMode.fourQuadrant,
    this.curlyBracketOrientation = CurlyBracketOrientation.left,
    this.polylineClosed = false,
    this.selectedStickyColor = StickyNoteColor.yellow,
    this.scrollDirection = PageScrollDirection.vertical,
    this.pageLayoutMode = EditorPageLayoutMode.singlePage,
    this.rejectTouchForDrawing = true,
    this.stylusSideButtonAction = StylusSideButtonAction.eraser,
    this.stylusButtonBinding = StylusButtonBinding.none,
    this.palmCooldownMs = kDefaultPalmCooldownMs,
    this.multiFingerUndoRedoEnabled = true,
    this.readOnlyMode = false,
    this.lockZoom = false,
    this.lockScrollAxisAtFitZoom = false,
    this.keepScreenOn = false,
    this.paperTemplate = PaperTemplate.dotted,
    this.pageBackground = PageBackground.white,
    this.pdfReadingFilter = PdfReadingFilter.original,
    this.showDiagnostics = false,
    this.language = AppLanguage.system,
    this.toolbarPreferences = const ToolbarPreferences(),
    this.textBoxDefaults = const TextBoxDefaults(),
  });

  static const int penSlotCount = 3;

  static const List<PenSlotConfig> defaultPenSlots = <PenSlotConfig>[
    PenSlotConfig(
      penMode: EditorActiveMode.fountainPen,
      colorArgb: 0xFF1A1D24,
      colorFollowsTheme: true,
      width: 2.6,
      lineType: StrokeLineType.solid,
      pressureSensitivity: 0.72,
    ),
    PenSlotConfig(
      penMode: EditorActiveMode.ballpoint,
      colorArgb: 0xFF1D4ED8,
      colorFollowsTheme: false,
      width: 2.2,
      lineType: StrokeLineType.solid,
      pressureSensitivity: 0.72,
    ),
    PenSlotConfig(
      penMode: EditorActiveMode.fountainPen,
      colorArgb: 0xFFDC2626,
      colorFollowsTheme: false,
      width: 2.2,
      lineType: StrokeLineType.solid,
      pressureSensitivity: 0.72,
    ),
  ];

  final EditorActiveMode activeMode;
  final EditorActiveMode lastPenMode;

  /// Most recent writing tool (pen or highlighter) used before switching to
  /// eraser, restored when [eraserAutoDeselect] is enabled.
  final EditorActiveMode lastWritingMode;

  /// 3 independent persisted quick-access pen slots (`1` / `2` / `3`).
  final List<PenSlotConfig> penSlots;

  /// Currently selected quick pen slot index (`0..2`).
  final int activePenSlotIndex;
  final int penColorArgb;
  final bool penColorFollowsTheme;
  final StrokeLineType penLineType;
  final int highlighterColorArgb;
  final List<int> highlighterCustomColors;
  final double penWidth;
  final double highlighterWidth;
  final HighlighterTip highlighterTip;
  final EraserMode eraserMode;
  final double eraserRadius;
  final bool eraseHighlightersOnly;

  /// When true, lifting the eraser pointer automatically restores
  /// [lastWritingMode] (previous pen or highlighter).
  final bool eraserAutoDeselect;

  /// Advanced Lasso mode (Freehand / Rectangular) & selection filters.
  final LassoMode lassoMode;
  final bool lassoFullSelectionOnly;
  final bool lassoFilterInk;
  final bool lassoFilterShapes;
  final bool lassoFilterText;
  final bool lassoFilterImages;
  final bool lassoFilterStickyNotes;
  final double smoothing;
  final double streamline;
  final double pressureSensitivity;
  final bool simulatePressure;

  /// Pen gesture: rapid back-and-forth scribbling over ink erases it.
  final bool scribbleToEraseEnabled;

  /// When true, scribble-to-erase also erases intersecting preset shapes and
  /// highlighter strokes in the same undoable action.
  final bool scribbleEraseShapesAndHighlighters;

  /// Pen gesture: holding the nib stationary ~550ms snaps to line/shape.
  final bool holdToShapeEnabled;

  /// Preset shape tool configuration.
  final PresetShapeKind selectedShapeKind;
  final int shapeColorArgb;
  final bool shapeColorFollowsTheme;
  final double shapeStrokeWidth;
  final StrokeLineType shapeLineStyle;
  final int? shapeFillColorArgb;
  final List<int> shapeCustomColors;
  final CartesianAxesMode cartesianAxesMode;
  final CurlyBracketOrientation curlyBracketOrientation;
  final bool polylineClosed;

  /// Default color for newly created sticky notes.
  final StickyNoteColor selectedStickyColor;

  /// Page scroll direction preference (Vertical / Horizontal).
  final PageScrollDirection scrollDirection;

  /// Page layout mode preference (Single-Page / Two-Page Spread).
  final EditorPageLayoutMode pageLayoutMode;

  /// Palm rejection: when true, `PointerDeviceKind.touch` is ignored for
  /// drawing and routed only to viewport pan/zoom, while `stylus` and `mouse`
  /// continue to draw.
  final bool rejectTouchForDrawing;

  /// Action triggered while holding a stylus side/barrel button.
  final StylusSideButtonAction stylusSideButtonAction;

  /// Optional per-device learned hardware binding for the stylus side button.
  final StylusButtonBinding stylusButtonBinding;

  /// Post-stylus touch suppression cooldown window in milliseconds (`0..1500`).
  final int palmCooldownMs;

  /// When true, quick 2-finger / 3-finger taps trigger Undo / Redo.
  final bool multiFingerUndoRedoEnabled;

  /// When true, all pointer input (mouse, touch, stylus) is routed strictly to
  /// safe viewport pan/scroll/zoom with zero drawing, erasing, lasso, or object
  /// mutations.
  final bool readOnlyMode;

  /// When true, freezes the viewport zoom scale so pinch/wheel zoom behave as
  /// pure pan/scroll without accidental zoom shifts.
  final bool lockZoom;

  /// When true, locks panning to the 4 cardinal directions (horizontal or
  /// vertical per gesture) when fitted to screen (`scale <= fitScale + 0.02`);
  /// free 360° panning resumes automatically when zoomed in or on infinite
  /// whiteboards.
  final bool lockScrollAxisAtFitZoom;

  /// When true, prevents the display from sleeping while the editor is open.
  final bool keepScreenOn;

  final PaperTemplate paperTemplate;
  final PageBackground pageBackground;

  /// Screen-only color filter applied to rendered PDF background pages.
  final PdfReadingFilter pdfReadingFilter;
  final bool showDiagnostics;
  final AppLanguage language;
  final ToolbarPreferences toolbarPreferences;
  final TextBoxDefaults textBoxDefaults;

  bool get isPenActive => activeMode.isPenTool;

  PenSlotConfig get activePenSlot {
    final slots = penSlots.isEmpty ? defaultPenSlots : penSlots;
    return slots[activePenSlotIndex.clamp(0, slots.length - 1)];
  }

  EditorActiveMode get selectedPenMode =>
      activeMode.isPenTool ? activeMode : lastPenMode;

  bool get isDrawingTool =>
      activeMode.isPenTool || activeMode == EditorActiveMode.highlighter;

  int get activeColorArgb => switch (activeMode) {
    EditorActiveMode.highlighter => highlighterColorArgb,
    EditorActiveMode.shape => shapeColorArgb,
    _ => penColorArgb,
  };

  double get activeStrokeWidth => switch (activeMode) {
    EditorActiveMode.highlighter => highlighterWidth,
    EditorActiveMode.shape => shapeStrokeWidth,
    _ => penWidth,
  };

  StrokeStyle toStrokeStyle({EditorActiveMode? overrideMode}) {
    final mode = overrideMode ?? activeMode;
    final toolType = switch (mode) {
      EditorActiveMode.ballpoint => InkToolType.ballpoint,
      EditorActiveMode.fountainPen => InkToolType.fountainPen,
      EditorActiveMode.brushPen => InkToolType.brushPen,
      EditorActiveMode.pencil => InkToolType.pencil,
      EditorActiveMode.highlighter => InkToolType.highlighter,
      EditorActiveMode.strokeEraser ||
      EditorActiveMode.lasso ||
      EditorActiveMode.shape ||
      EditorActiveMode.laser ||
      EditorActiveMode.textBox ||
      EditorActiveMode.stickyNote ||
      EditorActiveMode.insertSpace ||
      EditorActiveMode.studyTape => InkToolType.ballpoint,
    };

    final isHighlighter = toolType == InkToolType.highlighter;
    final isPencil = toolType == InkToolType.pencil;
    final effectiveWidth = isHighlighter
        ? highlighterWidth
        : (isPencil ? (penWidth * 0.75).clamp(0.8, 12.0) : penWidth);
    final effectiveOpacity = isHighlighter ? 0.38 : (isPencil ? 0.56 : 1.0);

    return StrokeStyle(
      toolType: toolType,
      colorArgb: isHighlighter ? highlighterColorArgb : penColorArgb,
      baseWidth: effectiveWidth,
      opacity: effectiveOpacity,
      smoothing: smoothing,
      streamline: streamline,
      pressureSensitivity: pressureSensitivity,
      simulatePressure: simulatePressure,
      colorFollowsTheme: isHighlighter ? false : penColorFollowsTheme,
      lineType: isHighlighter ? StrokeLineType.solid : penLineType,
      highlighterTip: isHighlighter ? highlighterTip : HighlighterTip.round,
    );
  }

  StrokeEraser toStrokeEraser() => StrokeEraser(
    radius: eraserRadius,
    eraseHighlightersOnly: eraseHighlightersOnly,
  );

  /// Creates the active [EraserStrategy] matching [eraserMode].
  EraserStrategy toEraser() => switch (eraserMode) {
    EraserMode.precision => PrecisionEraser(
      radius: eraserRadius,
      eraseHighlightersOnly: eraseHighlightersOnly,
    ),
    EraserMode.wholeStroke => toStrokeEraser(),
  };

  /// Returns the current [LassoFilterConfig] for the Advanced Lasso engine.
  LassoFilterConfig toLassoFilterConfig() => LassoFilterConfig(
    includeInk: lassoFilterInk,
    includeShapes: lassoFilterShapes,
    includeText: lassoFilterText,
    includeImages: lassoFilterImages,
    includeStickyNotes: lassoFilterStickyNotes,
    fullSelectionOnly: lassoFullSelectionOnly,
  );

  EditorToolState copyWith({
    EditorActiveMode? activeMode,
    EditorActiveMode? lastPenMode,
    EditorActiveMode? lastWritingMode,
    List<PenSlotConfig>? penSlots,
    int? activePenSlotIndex,
    int? penColorArgb,
    bool? penColorFollowsTheme,
    StrokeLineType? penLineType,
    int? highlighterColorArgb,
    List<int>? highlighterCustomColors,
    double? penWidth,
    double? highlighterWidth,
    HighlighterTip? highlighterTip,
    EraserMode? eraserMode,
    double? eraserRadius,
    bool? eraseHighlightersOnly,
    bool? eraserAutoDeselect,
    LassoMode? lassoMode,
    bool? lassoFullSelectionOnly,
    bool? lassoFilterInk,
    bool? lassoFilterShapes,
    bool? lassoFilterText,
    bool? lassoFilterImages,
    bool? lassoFilterStickyNotes,
    double? smoothing,
    double? streamline,
    double? pressureSensitivity,
    bool? simulatePressure,
    bool? scribbleToEraseEnabled,
    bool? scribbleEraseShapesAndHighlighters,
    bool? holdToShapeEnabled,
    PresetShapeKind? selectedShapeKind,
    int? shapeColorArgb,
    bool? shapeColorFollowsTheme,
    double? shapeStrokeWidth,
    StrokeLineType? shapeLineStyle,
    int? shapeFillColorArgb,
    bool clearShapeFill = false,
    List<int>? shapeCustomColors,
    CartesianAxesMode? cartesianAxesMode,
    CurlyBracketOrientation? curlyBracketOrientation,
    bool? polylineClosed,
    StickyNoteColor? selectedStickyColor,
    PageScrollDirection? scrollDirection,
    EditorPageLayoutMode? pageLayoutMode,
    bool? rejectTouchForDrawing,
    StylusSideButtonAction? stylusSideButtonAction,
    StylusButtonBinding? stylusButtonBinding,
    int? palmCooldownMs,
    bool? multiFingerUndoRedoEnabled,
    bool? readOnlyMode,
    bool? lockZoom,
    bool? lockScrollAxisAtFitZoom,
    bool? keepScreenOn,
    PaperTemplate? paperTemplate,
    PageBackground? pageBackground,
    PdfReadingFilter? pdfReadingFilter,
    bool? showDiagnostics,
    AppLanguage? language,
    ToolbarPreferences? toolbarPreferences,
    TextBoxDefaults? textBoxDefaults,
  }) => EditorToolState(
    activeMode: activeMode ?? this.activeMode,
    lastPenMode: lastPenMode ?? this.lastPenMode,
    lastWritingMode: lastWritingMode ?? this.lastWritingMode,
    penSlots: penSlots ?? this.penSlots,
    activePenSlotIndex: activePenSlotIndex ?? this.activePenSlotIndex,
    penColorArgb: penColorArgb ?? this.penColorArgb,
    penColorFollowsTheme: penColorFollowsTheme ?? this.penColorFollowsTheme,
    penLineType: penLineType ?? this.penLineType,
    highlighterColorArgb: highlighterColorArgb ?? this.highlighterColorArgb,
    highlighterCustomColors:
        highlighterCustomColors ?? this.highlighterCustomColors,
    penWidth: penWidth ?? this.penWidth,
    highlighterWidth: highlighterWidth ?? this.highlighterWidth,
    highlighterTip: highlighterTip ?? this.highlighterTip,
    eraserMode: eraserMode ?? this.eraserMode,
    eraserRadius: eraserRadius ?? this.eraserRadius,
    eraseHighlightersOnly: eraseHighlightersOnly ?? this.eraseHighlightersOnly,
    eraserAutoDeselect: eraserAutoDeselect ?? this.eraserAutoDeselect,
    lassoMode: lassoMode ?? this.lassoMode,
    lassoFullSelectionOnly:
        lassoFullSelectionOnly ?? this.lassoFullSelectionOnly,
    lassoFilterInk: lassoFilterInk ?? this.lassoFilterInk,
    lassoFilterShapes: lassoFilterShapes ?? this.lassoFilterShapes,
    lassoFilterText: lassoFilterText ?? this.lassoFilterText,
    lassoFilterImages: lassoFilterImages ?? this.lassoFilterImages,
    lassoFilterStickyNotes:
        lassoFilterStickyNotes ?? this.lassoFilterStickyNotes,
    smoothing: smoothing ?? this.smoothing,
    streamline: streamline ?? this.streamline,
    pressureSensitivity: pressureSensitivity ?? this.pressureSensitivity,
    simulatePressure: simulatePressure ?? this.simulatePressure,
    scribbleToEraseEnabled:
        scribbleToEraseEnabled ?? this.scribbleToEraseEnabled,
    scribbleEraseShapesAndHighlighters:
        scribbleEraseShapesAndHighlighters ??
        this.scribbleEraseShapesAndHighlighters,
    holdToShapeEnabled: holdToShapeEnabled ?? this.holdToShapeEnabled,
    selectedShapeKind: selectedShapeKind ?? this.selectedShapeKind,
    shapeColorArgb: shapeColorArgb ?? this.shapeColorArgb,
    shapeColorFollowsTheme:
        shapeColorFollowsTheme ?? this.shapeColorFollowsTheme,
    shapeStrokeWidth: shapeStrokeWidth ?? this.shapeStrokeWidth,
    shapeLineStyle: shapeLineStyle ?? this.shapeLineStyle,
    shapeFillColorArgb: clearShapeFill
        ? null
        : (shapeFillColorArgb ?? this.shapeFillColorArgb),
    shapeCustomColors: shapeCustomColors ?? this.shapeCustomColors,
    cartesianAxesMode: cartesianAxesMode ?? this.cartesianAxesMode,
    curlyBracketOrientation:
        curlyBracketOrientation ?? this.curlyBracketOrientation,
    polylineClosed: polylineClosed ?? this.polylineClosed,
    selectedStickyColor: selectedStickyColor ?? this.selectedStickyColor,
    scrollDirection: scrollDirection ?? this.scrollDirection,
    pageLayoutMode: pageLayoutMode ?? this.pageLayoutMode,
    rejectTouchForDrawing: rejectTouchForDrawing ?? this.rejectTouchForDrawing,
    stylusSideButtonAction:
        stylusSideButtonAction ?? this.stylusSideButtonAction,
    stylusButtonBinding: stylusButtonBinding ?? this.stylusButtonBinding,
    palmCooldownMs: palmCooldownMs ?? this.palmCooldownMs,
    multiFingerUndoRedoEnabled:
        multiFingerUndoRedoEnabled ?? this.multiFingerUndoRedoEnabled,
    readOnlyMode: readOnlyMode ?? this.readOnlyMode,
    lockZoom: lockZoom ?? this.lockZoom,
    lockScrollAxisAtFitZoom:
        lockScrollAxisAtFitZoom ?? this.lockScrollAxisAtFitZoom,
    keepScreenOn: keepScreenOn ?? this.keepScreenOn,
    paperTemplate: paperTemplate ?? this.paperTemplate,
    pageBackground: pageBackground ?? this.pageBackground,
    pdfReadingFilter: pdfReadingFilter ?? this.pdfReadingFilter,
    showDiagnostics: showDiagnostics ?? this.showDiagnostics,
    language: language ?? this.language,
    toolbarPreferences: toolbarPreferences ?? this.toolbarPreferences,
    textBoxDefaults: textBoxDefaults ?? this.textBoxDefaults,
  );

  static bool _listEquals<T>(List<T> a, List<T> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EditorToolState &&
          activeMode == other.activeMode &&
          lastPenMode == other.lastPenMode &&
          lastWritingMode == other.lastWritingMode &&
          _listEquals(penSlots, other.penSlots) &&
          activePenSlotIndex == other.activePenSlotIndex &&
          penColorArgb == other.penColorArgb &&
          penColorFollowsTheme == other.penColorFollowsTheme &&
          penLineType == other.penLineType &&
          highlighterColorArgb == other.highlighterColorArgb &&
          _listEquals(highlighterCustomColors, other.highlighterCustomColors) &&
          penWidth == other.penWidth &&
          highlighterWidth == other.highlighterWidth &&
          highlighterTip == other.highlighterTip &&
          eraserMode == other.eraserMode &&
          eraserRadius == other.eraserRadius &&
          eraseHighlightersOnly == other.eraseHighlightersOnly &&
          eraserAutoDeselect == other.eraserAutoDeselect &&
          lassoMode == other.lassoMode &&
          lassoFullSelectionOnly == other.lassoFullSelectionOnly &&
          lassoFilterInk == other.lassoFilterInk &&
          lassoFilterShapes == other.lassoFilterShapes &&
          lassoFilterText == other.lassoFilterText &&
          lassoFilterImages == other.lassoFilterImages &&
          lassoFilterStickyNotes == other.lassoFilterStickyNotes &&
          smoothing == other.smoothing &&
          streamline == other.streamline &&
          pressureSensitivity == other.pressureSensitivity &&
          simulatePressure == other.simulatePressure &&
          scribbleToEraseEnabled == other.scribbleToEraseEnabled &&
          scribbleEraseShapesAndHighlighters ==
              other.scribbleEraseShapesAndHighlighters &&
          holdToShapeEnabled == other.holdToShapeEnabled &&
          selectedShapeKind == other.selectedShapeKind &&
          shapeColorArgb == other.shapeColorArgb &&
          shapeColorFollowsTheme == other.shapeColorFollowsTheme &&
          shapeStrokeWidth == other.shapeStrokeWidth &&
          shapeLineStyle == other.shapeLineStyle &&
          shapeFillColorArgb == other.shapeFillColorArgb &&
          _listEquals(shapeCustomColors, other.shapeCustomColors) &&
          cartesianAxesMode == other.cartesianAxesMode &&
          curlyBracketOrientation == other.curlyBracketOrientation &&
          polylineClosed == other.polylineClosed &&
          selectedStickyColor == other.selectedStickyColor &&
          scrollDirection == other.scrollDirection &&
          pageLayoutMode == other.pageLayoutMode &&
          rejectTouchForDrawing == other.rejectTouchForDrawing &&
          stylusSideButtonAction == other.stylusSideButtonAction &&
          stylusButtonBinding == other.stylusButtonBinding &&
          palmCooldownMs == other.palmCooldownMs &&
          multiFingerUndoRedoEnabled == other.multiFingerUndoRedoEnabled &&
          readOnlyMode == other.readOnlyMode &&
          lockZoom == other.lockZoom &&
          lockScrollAxisAtFitZoom == other.lockScrollAxisAtFitZoom &&
          keepScreenOn == other.keepScreenOn &&
          paperTemplate == other.paperTemplate &&
          pageBackground == other.pageBackground &&
          pdfReadingFilter == other.pdfReadingFilter &&
          showDiagnostics == other.showDiagnostics &&
          language == other.language &&
          toolbarPreferences == other.toolbarPreferences &&
          textBoxDefaults == other.textBoxDefaults);

  @override
  int get hashCode => Object.hashAll(<Object?>[
    activeMode,
    lastPenMode,
    lastWritingMode,
    Object.hashAll(penSlots),
    activePenSlotIndex,
    penColorArgb,
    penColorFollowsTheme,
    penLineType,
    highlighterColorArgb,
    Object.hashAll(highlighterCustomColors),
    penWidth,
    highlighterWidth,
    highlighterTip,
    eraserMode,
    eraserRadius,
    eraseHighlightersOnly,
    eraserAutoDeselect,
    lassoMode,
    lassoFullSelectionOnly,
    lassoFilterInk,
    lassoFilterShapes,
    lassoFilterText,
    lassoFilterImages,
    lassoFilterStickyNotes,
    smoothing,
    streamline,
    pressureSensitivity,
    simulatePressure,
    scribbleToEraseEnabled,
    scribbleEraseShapesAndHighlighters,
    holdToShapeEnabled,
    selectedShapeKind,
    shapeColorArgb,
    shapeColorFollowsTheme,
    shapeStrokeWidth,
    shapeLineStyle,
    shapeFillColorArgb,
    Object.hashAll(shapeCustomColors),
    cartesianAxesMode,
    curlyBracketOrientation,
    polylineClosed,
    selectedStickyColor,
    scrollDirection,
    pageLayoutMode,
    rejectTouchForDrawing,
    stylusSideButtonAction,
    stylusButtonBinding,
    palmCooldownMs,
    multiFingerUndoRedoEnabled,
    readOnlyMode,
    lockZoom,
    lockScrollAxisAtFitZoom,
    keepScreenOn,
    paperTemplate,
    pageBackground,
    pdfReadingFilter,
    showDiagnostics,
    language,
    toolbarPreferences,
    textBoxDefaults,
  ]);

  static const List<int> penPalette = <int>[
    0xFF1A1D24, // Ink Black
    0xFF1D4ED8, // Royal Blue
    0xFFDC2626, // Crimson Red
    0xFF059669, // Emerald Green
    0xFF7C3AED, // Deep Violet
    0xFFEA580C, // Burnt Orange
  ];

  /// 8 fixed pen popover swatches (paired with Adaptive Ink as the 9th swatch).
  static const List<int> penPopoverFixedPalette = <int>[
    0xFF1A1D24, // Black
    0xFFDC2626, // Red
    0xFF06B6D4, // Cyan
    0xFF10B981, // Green
    0xFFFACC15, // Yellow
    0xFFF97316, // Orange
    0xFF8B5CF6, // Purple
    0xFF1D4ED8, // Blue
  ];

  static const List<int> shapePalette = <int>[
    0xFF1A1D24, // Ink Black
    0xFFFFFFFF, // Pure White (for dark paper)
    0xFF1D4ED8, // Royal Blue
    0xFFDC2626, // Crimson Red
    0xFF059669, // Emerald Green
    0xFF7C3AED, // Deep Violet
    0xFFEA580C, // Burnt Orange
  ];

  static const List<int> highlighterPalette = <int>[
    0xFFFFE066, // Warm Yellow
    0xFF86EFAC, // Mint Green
    0xFF93C5FD, // Sky Blue
    0xFFF9A8D4, // Soft Pink
    0xFFFDBA74, // Peach
  ];

  /// Dedicated 8-color palette for the Highlighter popover.
  static const List<int> highlighterPopoverPalette = <int>[
    0xFFF8FAFC, // White / Light
    0xFFCBD5E1, // Gray
    0xFFFFE066, // Yellow
    0xFF86EFAC, // Mint Green
    0xFF93C5FD, // Sky Blue
    0xFFF9A8D4, // Pink
    0xFFFDBA74, // Peach Orange
    0xFFC4B5FD, // Lavender
  ];
}
