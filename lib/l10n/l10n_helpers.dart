import 'package:material_ui/material_ui.dart';

import '../core/ink_engine/ink_engine.dart';
import '../features/editor/domain/advanced_lasso.dart';
import '../features/editor/domain/editor_tool_state.dart';
import '../features/editor/domain/page_objects.dart';
import '../features/library/data/library_repository.dart';
import '../features/library/domain/page_record.dart';
import 'app_localizations.dart';

/// Maps persisted [AppLanguage] to a Flutter [Locale] (`null` = system default).
Locale? localeForAppLanguage(AppLanguage language) => switch (language) {
      AppLanguage.system => null,
      AppLanguage.en => const Locale('en'),
      AppLanguage.it => const Locale('it'),
    };

String localizedPaperTemplateLabel(AppLocalizations l10n, PaperTemplate t) =>
    switch (t) {
      PaperTemplate.blank => l10n.templateBlank,
      PaperTemplate.lined => l10n.templateLined,
      PaperTemplate.linedWide => l10n.templateLinedWide,
      PaperTemplate.grid => l10n.templateGrid,
      PaperTemplate.gridSmall => l10n.templateGridSmall,
      PaperTemplate.dotted => l10n.templateDotted,
      PaperTemplate.hexagonal => l10n.templateHexagonal,
      PaperTemplate.engineeringGrid => l10n.templateEngineeringGrid,
      PaperTemplate.isometric => l10n.templateIsometric,
      PaperTemplate.cornell => l10n.templateCornell,
    };

String localizedPageBackgroundLabel(AppLocalizations l10n, PageBackground bg) =>
    switch (bg) {
      PageBackground.white => l10n.backgroundWhite,
      PageBackground.cream => l10n.backgroundCream,
      PageBackground.dark => l10n.backgroundDark,
    };

String localizedPdfReadingFilterLabel(
  AppLocalizations l10n,
  PdfReadingFilter filter,
) =>
    switch (filter) {
      PdfReadingFilter.original => l10n.pdfFilterOriginal,
      PdfReadingFilter.night => l10n.pdfFilterNight,
      PdfReadingFilter.sepia => l10n.pdfFilterSepia,
    };

String localizedScrollDirectionLabel(
  AppLocalizations l10n,
  PageScrollDirection dir,
) =>
    switch (dir) {
      PageScrollDirection.vertical => l10n.scrollVertical,
      PageScrollDirection.horizontal => l10n.scrollHorizontal,
    };

String localizedPenLabel(AppLocalizations l10n, EditorActiveMode mode) =>
    switch (mode) {
      EditorActiveMode.ballpoint => l10n.penBallpoint,
      EditorActiveMode.fountainPen => l10n.penFountain,
      EditorActiveMode.brushPen => l10n.penBrush,
      EditorActiveMode.pencil => l10n.penPencil,
      _ => l10n.penGeneric,
    };

String localizedLineTypeLabel(AppLocalizations l10n, StrokeLineType t) =>
    switch (t) {
      StrokeLineType.solid => l10n.lineSolid,
      StrokeLineType.dashed => l10n.lineDashed,
      StrokeLineType.dotted => l10n.lineDotted,
    };

String localizedEraserModeLabel(AppLocalizations l10n, EraserMode mode) =>
    switch (mode) {
      EraserMode.precision => l10n.eraserModePrecision,
      EraserMode.wholeStroke => l10n.eraserModeWholeStroke,
    };

String localizedLassoModeLabel(AppLocalizations l10n, LassoMode mode) =>
    switch (mode) {
      LassoMode.freehand => l10n.lassoModeFreehand,
      LassoMode.rectangular => l10n.lassoModeRectangular,
    };

String localizedShapeKindLabel(AppLocalizations l10n, PresetShapeKind kind) =>
    switch (kind) {
      PresetShapeKind.line => l10n.shapeLine,
      PresetShapeKind.arrow => l10n.shapeArrow,
      PresetShapeKind.parabola => l10n.shapeParabola,
      PresetShapeKind.square => l10n.shapeSquare,
      PresetShapeKind.roundedRect => l10n.shapeRoundedRect,
      PresetShapeKind.circle => l10n.shapeCircle,
      PresetShapeKind.triangle => l10n.shapeTriangle,
      PresetShapeKind.rightTriangle => l10n.shapeRightTriangle,
      PresetShapeKind.diamond => l10n.shapeDiamond,
      PresetShapeKind.pentagon => l10n.shapePentagon,
      PresetShapeKind.hexagon => l10n.shapeHexagon,
      PresetShapeKind.cartesianAxes => l10n.shapeCartesianAxes,
      PresetShapeKind.vector => l10n.shapeVector,
      PresetShapeKind.curlyBracket => l10n.shapeCurlyBracket,
      PresetShapeKind.polyline => l10n.shapePolyline,
      PresetShapeKind.cuboid => l10n.shapeCuboid,
      PresetShapeKind.squarePyramid => l10n.shapeSquarePyramid,
      PresetShapeKind.triangularPrism => l10n.shapeTriangularPrism,
      PresetShapeKind.sphere => l10n.shapeSphere,
      PresetShapeKind.cone => l10n.shapeCone,
      PresetShapeKind.cylinder => l10n.shapeCylinder,
      PresetShapeKind.hollowCylinder => l10n.shapeHollowCylinder,
      PresetShapeKind.paraboloid => l10n.shapeParaboloid,
      PresetShapeKind.frustum => l10n.shapeFrustum,
    };

String localizedStickyNoteColorLabel(
  AppLocalizations l10n,
  StickyNoteColor color,
) =>
    switch (color) {
      StickyNoteColor.yellow => l10n.stickyColorYellow,
      StickyNoteColor.blue => l10n.stickyColorBlue,
      StickyNoteColor.pink => l10n.stickyColorPink,
    };

String localizedSortOptionLabel(
  AppLocalizations l10n,
  LibrarySortOption option,
) =>
    switch (option) {
      LibrarySortOption.modifiedDesc => l10n.sortModifiedDesc,
      LibrarySortOption.nameAsc => l10n.sortNameAsc,
      LibrarySortOption.typeAsc => l10n.sortTypeAsc,
    };

String localizedTrashTitle(AppLocalizations l10n, TrashItem item) {
  switch (item.kind) {
    case TrashItemKind.folder:
    case TrashItemKind.notebook:
      return item.title ?? '';
    case TrashItemKind.page:
      return l10n.trashPageTitle((item.pageIndex ?? 0) + 1);
  }
}

String localizedTrashSubtitle(AppLocalizations l10n, TrashItem item) {
  switch (item.kind) {
    case TrashItemKind.folder:
      return l10n.trashKindFolder;
    case TrashItemKind.notebook:
      return item.hasPdf
          ? l10n.trashKindPdfNotebook
          : l10n.trashKindNotebook;
    case TrashItemKind.page:
      return l10n.trashPageFromNotebook(item.parentNotebookTitle ?? '');
  }
}
