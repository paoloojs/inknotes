// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'InkNotes';

  @override
  String get commonCancel => 'Cancel';

  @override
  String get commonCreate => 'Create';

  @override
  String get commonSave => 'Save';

  @override
  String get commonClose => 'Close';

  @override
  String get commonDone => 'Done';

  @override
  String get commonApply => 'Apply';

  @override
  String get commonDelete => 'Delete';

  @override
  String get commonRename => 'Rename';

  @override
  String get commonMoveToTrash => 'Move to Trash';

  @override
  String get commonPdf => 'PDF';

  @override
  String get commonWhiteboardBadge => 'WHITEBOARD';

  @override
  String get templateBlank => 'Blank';

  @override
  String get templateLined => 'Lined';

  @override
  String get templateLinedWide => 'Wide Ruled';

  @override
  String get templateGrid => 'Grid';

  @override
  String get templateGridSmall => 'Fine Grid';

  @override
  String get templateDotted => 'Dotted';

  @override
  String get templateHexagonal => 'Hexagonal';

  @override
  String get backgroundWhite => 'White';

  @override
  String get backgroundCream => 'Cream';

  @override
  String get backgroundDark => 'Dark';

  @override
  String get scrollVertical => 'Vertical';

  @override
  String get scrollHorizontal => 'Horizontal';

  @override
  String get penBallpoint => 'Ballpoint';

  @override
  String get penBallpointHint => 'Uniform';

  @override
  String get penFountain => 'Fountain Pen';

  @override
  String get penFountainHint => 'Elegant';

  @override
  String get penBrush => 'Brush Pen';

  @override
  String get penBrushHint => 'Calligraphic';

  @override
  String get penPencil => 'Pencil';

  @override
  String get penPencilHint => 'Graphite';

  @override
  String get penGeneric => 'Pen';

  @override
  String get lineSolid => 'Solid';

  @override
  String get lineDashed => 'Dashed';

  @override
  String get lineDotted => 'Dotted';

  @override
  String get shapeSquare => 'Square';

  @override
  String get shapeCircle => 'Circle';

  @override
  String get shapeTriangle => 'Triangle';

  @override
  String get shapeDiamond => 'Diamond';

  @override
  String get shapeArrow => 'Arrow';

  @override
  String get sortModifiedDesc => 'Date modified';

  @override
  String get sortNameAsc => 'Name (A-Z)';

  @override
  String get sortTypeAsc => 'File type';

  @override
  String get librarySearchHint => 'Search notebooks...';

  @override
  String get librarySettingsTooltip => 'Settings';

  @override
  String get libraryBackupsTooltip => 'Local SQLite database backups';

  @override
  String get libraryLabel => 'Library';

  @override
  String get libraryTrash => 'Trash';

  @override
  String libraryTrashCount(int count) {
    return 'Trash ($count)';
  }

  @override
  String get libraryNewNotebook => 'New notebook';

  @override
  String get libraryNewFolder => 'New folder';

  @override
  String get libraryImportPdf => 'Import PDF';

  @override
  String get libraryFilterAll => 'All';

  @override
  String get libraryFilterFavorites => 'Favorites';

  @override
  String libraryFilterFavoritesCount(int count) {
    return 'Favorites ($count)';
  }

  @override
  String get librarySortTooltip => 'Sort notebooks';

  @override
  String librarySortPrefix(String label) {
    return 'Sort: $label';
  }

  @override
  String get libraryFavoritesSearchResults => 'Favorites · Search results';

  @override
  String get libraryFavoriteNotebooks => 'Favorite notebooks';

  @override
  String get librarySearchResults => 'Search results';

  @override
  String get libraryAllNotebooks => 'All notebooks';

  @override
  String get libraryFoldersSection => 'Folders';

  @override
  String libraryFoldersLoadError(String error) {
    return 'Error loading folders: $error';
  }

  @override
  String libraryNotebooksLoadError(String error) {
    return 'Error loading notebooks: $error';
  }

  @override
  String libraryEmptySearch(String query) {
    return 'No notebooks found for \"$query\"';
  }

  @override
  String get libraryEmptyFavorites => 'No favorite notebooks yet';

  @override
  String get libraryEmptyFolder => 'No notebooks in this folder';

  @override
  String get libraryEmptyFavoritesHint =>
      'Tap the star on any notebook to add it to Favorites.';

  @override
  String get libraryEmptyFolderHint =>
      'Create a new freehand notebook or import a PDF to annotate.';

  @override
  String get libraryShowAllNotebooks => 'Show all notebooks';

  @override
  String get libraryCreateNotebookBtn => 'Create notebook';

  @override
  String get libraryNewFolderTitle => 'New folder';

  @override
  String get libraryNewFolderLabel => 'Folder name';

  @override
  String get libraryNewFolderHint => 'e.g. University, Projects...';

  @override
  String get libraryRenameFolderTitle => 'Rename folder';

  @override
  String get libraryRenameFolderLabel => 'Name';

  @override
  String get libraryRenameNotebookTitle => 'Rename notebook';

  @override
  String get libraryRenameNotebookLabel => 'Title';

  @override
  String get libraryImportPdfDialogTitle => 'Import PDF as new notebook';

  @override
  String get libraryPdfPathReadError => 'Unable to read the selected PDF path.';

  @override
  String libraryPdfImportedMessage(String title) {
    return 'PDF imported into notebook \"$title\".';
  }

  @override
  String libraryPdfImportError(String error) {
    return 'PDF import error: $error';
  }

  @override
  String libraryNotebookMovedMessage(String title, String destination) {
    return '\"$title\" moved to $destination.';
  }

  @override
  String libraryFolderTrashedMessage(String name) {
    return 'Folder \"$name\" moved to Trash.';
  }

  @override
  String libraryNotebookTrashedMessage(String title) {
    return '\"$title\" moved to Trash.';
  }

  @override
  String get libraryNoPagesToExport => 'This notebook has no pages to export.';

  @override
  String get libraryExportPdfDialogTitle => 'Export vector PDF';

  @override
  String libraryPdfExportedMessage(String path) {
    return 'PDF exported to: $path';
  }

  @override
  String libraryPdfExportError(String error) {
    return 'PDF export error: $error';
  }

  @override
  String get libraryBackupCreatedMessage =>
      'Local backup created successfully.';

  @override
  String get notebookCardMoveTo => 'Move to...';

  @override
  String get notebookCardExportPdf => 'Export PDF';

  @override
  String get notebookCardAddFavorite => 'Add to Favorites';

  @override
  String get notebookCardRemoveFavorite => 'Remove from Favorites';

  @override
  String get notebookCardOptionsTooltip => 'Notebook options';

  @override
  String get createNotebookTitle => 'New notebook';

  @override
  String get createNotebookDefaultTitle => 'New notebook';

  @override
  String get createNotebookTitleLabel => 'Notebook title';

  @override
  String get createNotebookTitleHint => 'e.g. Calculus, Meeting Notes...';

  @override
  String get createNotebookCoverColor => 'Cover color';

  @override
  String get createNotebookDefaultBackground => 'Default paper background';

  @override
  String get createNotebookDefaultTemplate => 'Default paper template';

  @override
  String get moveNotebookTitle => 'Move notebook';

  @override
  String moveNotebookSubtitle(String title) {
    return 'Choose destination for \"$title\":';
  }

  @override
  String get moveNotebookRootTitle => 'Main Library (No folder)';

  @override
  String get moveNotebookRootLabel => 'Main Library';

  @override
  String get moveNotebookNoFoldersHint =>
      'No active folders. Create a folder from the Library to organize your notebooks.';

  @override
  String get moveNotebookCurrentBadge => 'Current';

  @override
  String get exportPdfTitle => 'Export vector PDF';

  @override
  String exportPdfNotebookSummary(String title, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Notebook: \"$title\" ($count pages)',
      one: 'Notebook: \"$title\" (1 page)',
    );
    return '$_temp0';
  }

  @override
  String get exportPdfIncludeTemplate => 'Include paper template';

  @override
  String get exportPdfIncludeTemplateSub =>
      'Exports lines, grid, dots, or hexagonal pattern as vector graphics';

  @override
  String get exportPdfIncludeBackground => 'Include paper background color';

  @override
  String get exportPdfIncludeBackgroundSub =>
      'Preserves cream or dark background (disable for white paper printing)';

  @override
  String get exportPdfChooseDestination => 'Choose destination...';

  @override
  String get trashEmptyTitle => 'Trash is empty';

  @override
  String get trashEmptySubtitle =>
      'Deleted folders, notebooks, and pages will appear here for recovery.';

  @override
  String trashItemCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '($count items)',
      one: '(1 item)',
    );
    return '$_temp0';
  }

  @override
  String get trashEmptyButton => 'Empty Trash';

  @override
  String get trashEmptyConfirmTitle => 'Empty Trash';

  @override
  String get trashEmptyConfirmBody =>
      'All items in Trash and their .ink/PDF files will be permanently deleted.';

  @override
  String get trashEmptyConfirmAction => 'Empty';

  @override
  String get trashEmptiedMessage => 'Trash emptied.';

  @override
  String trashDeletedOn(String subtitle, String date) {
    return '$subtitle · Deleted on $date';
  }

  @override
  String get trashRestore => 'Restore';

  @override
  String trashRestoredMessage(String title) {
    return '\"$title\" restored.';
  }

  @override
  String get trashDeleteForeverTooltip => 'Delete permanently';

  @override
  String trashDeletedForeverMessage(String title) {
    return '\"$title\" permanently deleted.';
  }

  @override
  String trashLoadError(String error) {
    return 'Trash error: $error';
  }

  @override
  String get trashKindFolder => 'Folder';

  @override
  String get trashKindNotebook => 'Notebook';

  @override
  String get trashKindPdfNotebook => 'PDF Notebook';

  @override
  String trashPageTitle(int pageNumber) {
    return 'Page $pageNumber';
  }

  @override
  String trashPageFromNotebook(String notebookTitle) {
    return 'From \"$notebookTitle\"';
  }

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsThemeSection => 'App theme';

  @override
  String get settingsThemeHint =>
      'Paper surface remains configurable independently for each page.';

  @override
  String get settingsThemeDark => 'Dark (Default)';

  @override
  String get settingsThemeDarkSub =>
      'Comfortable dark interface for long sessions';

  @override
  String get settingsThemeLight => 'Light';

  @override
  String get settingsThemeLightSub => 'High-contrast light interface';

  @override
  String get settingsThemeSystem => 'System';

  @override
  String get settingsThemeSystemSub => 'Automatically follows device theme';

  @override
  String get settingsLanguageSection => 'Language';

  @override
  String get settingsLanguageHint =>
      'Choose the interface language (saved automatically).';

  @override
  String get settingsLanguageSystem => 'System';

  @override
  String get settingsLanguageEnglish => 'English';

  @override
  String get settingsLanguageItalian => 'Italiano';

  @override
  String get settingsBackupsTitle => 'Local SQLite backups';

  @override
  String get settingsBackupsSub =>
      'View automatic snapshots or create a manual backup';

  @override
  String get backupsDialogTitle => 'Local SQLite backups';

  @override
  String backupsAutoInfo(int hours, int maxBackups) {
    return 'Automatic backups active every ${hours}h (keeping last $maxBackups snapshots).';
  }

  @override
  String get backupsEmpty => 'No backups available yet.';

  @override
  String get backupsNowButton => 'Backup now';

  @override
  String get editorLoadingNotebook => 'Loading notebook...';

  @override
  String get editorInsertImageDialogTitle => 'Insert image onto page';

  @override
  String get editorImagePathReadError =>
      'Unable to read the selected image path.';

  @override
  String get editorImageInsertedMessage => 'Image inserted onto page.';

  @override
  String editorImageInsertError(String error) {
    return 'Error inserting image: $error';
  }

  @override
  String editorEditPageTemplateTitle(int pageNumber) {
    return 'Paper template — Page $pageNumber';
  }

  @override
  String get editorPageBackgroundLabel => 'Paper background';

  @override
  String get editorPaperRulingLabel => 'Paper ruling template';

  @override
  String editorSinglePageExportTitle(String title, int pageNumber) {
    return '$title - Page $pageNumber';
  }

  @override
  String editorExportSinglePageDialogTitle(int pageNumber) {
    return 'Export page $pageNumber as PDF';
  }

  @override
  String editorPageExportedMessage(int pageNumber, String path) {
    return 'Page $pageNumber exported to: $path';
  }

  @override
  String editorPageExportError(String error) {
    return 'Error exporting PDF page: $error';
  }

  @override
  String get editorImportPdfDialogTitle => 'Import PDF into notebook';

  @override
  String editorPdfPagesImportedMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Imported $count PDF pages into notebook.',
      one: 'Imported 1 PDF page into notebook.',
    );
    return '$_temp0';
  }

  @override
  String get editorPdfNoPagesMessage => 'The selected PDF contains no pages.';

  @override
  String editorPdfImportError(String error) {
    return 'Error importing PDF: $error';
  }

  @override
  String editorVectorPdfExportedMessage(String path) {
    return 'Vector PDF exported to: $path';
  }

  @override
  String editorVectorPdfExportError(String error) {
    return 'Error exporting PDF: $error';
  }

  @override
  String get toolbarBackToLibrary => 'Back to Library';

  @override
  String get toolbarPageThumbnails => 'Page thumbnails';

  @override
  String get toolbarPreviousPage => 'Previous page (PageUp)';

  @override
  String get toolbarNextPage => 'Next page (PageDown)';

  @override
  String get toolbarNewPage => 'New page';

  @override
  String get toolbarImportPdfBackground => 'Import PDF as page backgrounds';

  @override
  String get toolbarExportVectorPdf => 'Export vector PDF';

  @override
  String get toolbarUndo => 'Undo current page (Ctrl+Z)';

  @override
  String get toolbarRedo => 'Redo current page (Ctrl+Y)';

  @override
  String toolbarPenTooltip(String penName) {
    return 'Pen ($penName) — click to configure type, pressure & stabilization';
  }

  @override
  String get toolbarHighlighter => 'Highlighter';

  @override
  String get toolbarEraser => 'Eraser';

  @override
  String toolbarEraserTooltip(String modeName) {
    return 'Eraser ($modeName) — tap again to configure mode, size & options';
  }

  @override
  String get toolbarLasso => 'Lasso';

  @override
  String toolbarLassoTooltip(String modeName) {
    return 'Lasso ($modeName) — tap again to configure mode & filters';
  }

  @override
  String get toolbarShapes => 'Shapes';

  @override
  String toolbarShapesTooltip(String shapeName) {
    return 'Preset shapes ($shapeName)';
  }

  @override
  String get toolbarLaser => 'Laser';

  @override
  String get toolbarText => 'Text';

  @override
  String get toolbarPhoto => 'Photo';

  @override
  String get toolbarStickyNote => 'Sticky';

  @override
  String toolbarDeleteSelection(int count) {
    return 'Delete ($count)';
  }

  @override
  String get toolbarAdaptiveInkTooltip =>
      'Adaptive ink (black on light paper, white on dark paper)';

  @override
  String get toolbarPalmRejectOnTooltip =>
      'Palm Rejection ON: touch pans/zooms, only stylus/mouse draws';

  @override
  String get toolbarPalmRejectOffTooltip =>
      'Palm Rejection OFF: touch also draws (2 fingers to pan/zoom)';

  @override
  String get toolbarPalmRejectOnLabel => 'Palm Reject ON';

  @override
  String get toolbarPalmRejectOffLabel => 'Touch Draws';

  @override
  String get toolbarTuningTooltip => 'Page, eraser & highlighter settings';

  @override
  String get toolbarFitPageTooltip => 'Fit page to screen';

  @override
  String get toolbarDiagnosticsTooltip => 'Show/hide input diagnostics';

  @override
  String get toolbarClearPageTooltip =>
      'Clear strokes on current page (Ctrl+Z)';

  @override
  String get pageMenuTooltip => 'Current page actions';

  @override
  String pageMenuTileTooltip(int pageNumber) {
    return 'Page $pageNumber actions';
  }

  @override
  String get pageMenuAddBefore => 'Add page before';

  @override
  String get pageMenuAddAfter => 'Add page after';

  @override
  String get pageMenuDuplicate => 'Duplicate page';

  @override
  String get pageMenuRotate90 => 'Rotate page (90°)';

  @override
  String get pageMenuAddBookmark => 'Add bookmark';

  @override
  String get pageMenuRemoveBookmark => 'Remove bookmark';

  @override
  String get pageMenuEditTemplate => 'Edit paper template';

  @override
  String get pageMenuExportSinglePdf => 'Export page as PDF';

  @override
  String pageMenuScrollDirection(String direction) {
    return 'Scroll: $direction';
  }

  @override
  String get pageMenuDelete => 'Delete page';

  @override
  String get pageTemplateQuickTooltip => 'Current page background template';

  @override
  String get penPopoverThickness => 'Thickness';

  @override
  String get penPopoverPressureSensitivity => 'Pressure sensitivity';

  @override
  String get penPopoverStabilization => 'Stroke stabilization';

  @override
  String get penPopoverLineType => 'Line:';

  @override
  String get penPopoverScribbleTitle => 'Scribble to erase';

  @override
  String get penPopoverScribbleSub =>
      'Scribble back and forth over strokes to erase them';

  @override
  String get penPopoverScribbleShapesTitle => 'Erase shapes & highlighters';

  @override
  String get penPopoverScribbleShapesSub =>
      'Also erases preset shapes and highlighter strokes';

  @override
  String get penPopoverHoldToShapeTitle => 'Draw and hold';

  @override
  String get penPopoverHoldToShapeSub =>
      'Hold tip still ~450ms to snap lines, circles & polygons';

  @override
  String get shapePopoverHeader => 'Preset shapes — drag on page to insert';

  @override
  String get shapePopoverBorderColorAuto => 'Border color (Auto):';

  @override
  String get shapePopoverBorderColor => 'Border color:';

  @override
  String get shapePopoverAutoTooltip =>
      'Auto (black on light paper, white on dark paper)';

  @override
  String get shapePopoverWhiteTooltip => 'White';

  @override
  String get shapePopoverBorderWidth => 'Border width';

  @override
  String get eraserModePrecision => 'Precision';

  @override
  String get eraserModePrecisionHint => 'Partial stroke';

  @override
  String get eraserModeWholeStroke => 'Standard';

  @override
  String get eraserModeWholeStrokeHint => 'Whole stroke';

  @override
  String get eraserPopoverSize => 'Eraser size';

  @override
  String get eraserSizeSmall => 'S';

  @override
  String get eraserSizeMedium => 'M';

  @override
  String get eraserSizeLarge => 'L';

  @override
  String get eraserPopoverHighlightersTitle => 'Erase highlighters only';

  @override
  String get eraserPopoverHighlightersSub =>
      'Keep pen ink untouched while erasing highlights';

  @override
  String get eraserPopoverAutoDeselectTitle => 'Auto-deselect';

  @override
  String get eraserPopoverAutoDeselectSub =>
      'Return to previous writing tool after erasing';

  @override
  String get eraserPopoverClearPage => 'Clear page';

  @override
  String get eraserPopoverClearPageHint => 'Undoable (Ctrl+Z)';

  @override
  String get lassoModeFreehand => 'Freehand';

  @override
  String get lassoModeFreehandHint => 'Draw loop';

  @override
  String get lassoModeRectangular => 'Rectangle';

  @override
  String get lassoModeRectangularHint => 'Drag box';

  @override
  String get lassoPopoverFiltersTitle => 'Include in selection';

  @override
  String get lassoFilterInk => 'Ink';

  @override
  String get lassoFilterShapes => 'Shapes';

  @override
  String get lassoFilterText => 'Text';

  @override
  String get lassoFilterImages => 'Images';

  @override
  String get lassoFilterStickyNotes => 'Sticky Notes';

  @override
  String get lassoFullSelectionTitle => 'Full selection only';

  @override
  String get lassoFullSelectionSub =>
      'Select only items completely enclosed inside the lasso';

  @override
  String get lassoTapHint =>
      'Tip: tap directly on any stroke or object to select it.';

  @override
  String get lassoActionDuplicate => 'Duplicate';

  @override
  String get lassoActionRecolor => 'Recolor';

  @override
  String get lassoActionLock => 'Lock';

  @override
  String get lassoActionUnlock => 'Unlock';

  @override
  String get lassoActionScreenshot => 'Screenshot';

  @override
  String get lassoActionCut => 'Cut';

  @override
  String get lassoActionCopy => 'Copy';

  @override
  String get lassoActionPaste => 'Paste';

  @override
  String get lassoActionDelete => 'Delete';

  @override
  String get lassoScreenshotDialogTitle => 'Save Lasso screenshot (PNG)';

  @override
  String lassoScreenshotSavedMessage(String path) {
    return 'Screenshot saved to: $path';
  }

  @override
  String lassoScreenshotErrorMessage(String error) {
    return 'Screenshot error: $error';
  }

  @override
  String get lassoCopiedMessage => 'Selection copied to clipboard.';

  @override
  String get lassoCutMessage => 'Selection cut to clipboard.';

  @override
  String get lassoLockedBadgeTooltip => 'Locked object (unlock to edit)';

  @override
  String get tuningEraserRadius => 'Eraser radius';

  @override
  String get tuningEraseHighlightersOnly => 'Erase highlighters only';

  @override
  String get tuningHighlighterWidth => 'Highlighter thickness';

  @override
  String get tuningCurveSmoothing => 'Curve smoothing (Catmull-Rom)';

  @override
  String get tuningSimulatePressure =>
      'Simulate pressure from speed (mouse/tablet fallback)';

  @override
  String get tuningPaperBackground => 'Paper background:';

  @override
  String get tuningTemplate => 'Template:';

  @override
  String thumbnailsPageCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count pages',
      one: '1 page',
    );
    return '$_temp0';
  }

  @override
  String get thumbnailsCloseTooltip => 'Close pages panel';

  @override
  String get thumbnailsFilterAll => 'All';

  @override
  String thumbnailsFilterBookmarks(int count) {
    return 'Bookmarks ($count)';
  }

  @override
  String get thumbnailsAddPageBtn => 'Page';

  @override
  String get thumbnailsNoBookmarks =>
      'No bookmarked pages.\nUse the \"...\" menu on a page to add one.';

  @override
  String get zoomOutTooltip => 'Zoom out';

  @override
  String get zoomResetInPlaceTooltip => 'Reset zoom to 100% in place';

  @override
  String get zoomInTooltip => 'Zoom in';

  @override
  String get zoomFitPageTooltip => 'Fit and center page';

  @override
  String get zoomLockTooltip =>
      'Lock zoom scale (2-finger drag pans without zooming)';

  @override
  String get zoomUnlockTooltip => 'Zoom locked — tap to unlock';

  @override
  String toolbarPenSlotTooltip(int slot, String pen) {
    return 'Pen slot $slot: $pen (key $slot)';
  }

  @override
  String get toolbarReadOnlyLabel => 'Read-Only';

  @override
  String get toolbarReadOnlyOnTooltip =>
      'Read-Only mode active — tap to resume editing';

  @override
  String get toolbarReadOnlyOffTooltip =>
      'Read-Only mode (safe scroll & zoom without accidental marks)';

  @override
  String get toolbarKeepScreenOnTitle => 'Keep screen on';

  @override
  String get toolbarKeepScreenOnTooltip =>
      'Prevent screen sleep while studying';

  @override
  String get saveStatusSaving => 'Saving…';

  @override
  String get saveStatusSaved => 'Saved';

  @override
  String get backToPageLabel => 'Back to page';

  @override
  String get backToPageTooltip => 'Re-center the active page';

  @override
  String diagPage(int current, int total) {
    return 'Page $current/$total';
  }

  @override
  String diagInput(String kind) {
    return 'Input: $kind';
  }

  @override
  String get diagInputStylus => 'Stylus';

  @override
  String get diagInputStylusEraser => 'Stylus (Eraser)';

  @override
  String get diagInputTouch => 'Touch';

  @override
  String get diagInputMouse => 'Mouse';

  @override
  String get diagInputTrackpad => 'Trackpad';

  @override
  String diagPressure(String tag, String value) {
    return 'Pressure ($tag): $value';
  }

  @override
  String diagStrokes(int count) {
    return 'Strokes: $count';
  }

  @override
  String diagPoints(int raw, int committed) {
    return 'Pts: $raw→$committed';
  }

  @override
  String diagRejectedTouches(int count) {
    return 'Ignored touch: $count';
  }

  @override
  String get objectTextPlaceholder => 'Text...';

  @override
  String get objectTextHint => 'Type text...';

  @override
  String get objectStickyHint => 'Quick note...';

  @override
  String get objectFontDecrease => 'Decrease font size';

  @override
  String get objectFontIncrease => 'Increase font size';

  @override
  String get objectBold => 'Bold';

  @override
  String get objectItalic => 'Italic';

  @override
  String get objectAlignLeft => 'Align left';

  @override
  String get objectAlignCenter => 'Align center';

  @override
  String get objectAlignRight => 'Align right';

  @override
  String get objectFontMinus => 'Font -';

  @override
  String get objectFontPlus => 'Font +';

  @override
  String get objectAutoAdaptive => 'Auto (adaptive to paper)';

  @override
  String get objectBorderThinner => 'Thinner border';

  @override
  String get objectBorderThicker => 'Thicker border';

  @override
  String get objectLock => 'Lock object';

  @override
  String get objectUnlock => 'Unlock object';

  @override
  String get objectDelete => 'Delete object';

  @override
  String get objectBringToFront => 'Bring to front';

  @override
  String get objectSendToBack => 'Send to back';

  @override
  String get objectTextColor => 'Text color';

  @override
  String get sidebarTabThumbnails => 'Pages';

  @override
  String get sidebarTabOutline => 'Outline';

  @override
  String get sidebarTabBookmarks => 'Bookmarks';

  @override
  String get sidebarReorderTooltip => 'Drag to reorder page';

  @override
  String get outlineSectionManual => 'Manual outline';

  @override
  String get outlineSectionPdf => 'PDF table of contents';

  @override
  String outlineSetCurrentHeadingBtn(int page) {
    return 'Edit page $page heading';
  }

  @override
  String outlineAddCurrentHeadingBtn(int page) {
    return 'Add heading for page $page';
  }

  @override
  String get outlineEmptyState =>
      'No outline headings or PDF bookmarks yet.\nAdd a heading to any page to build a quick table of contents.';

  @override
  String outlineDialogTitle(int page) {
    return 'Page $page outline heading';
  }

  @override
  String get outlineDialogHint => 'e.g. Chapter 2 — Thermodynamics';

  @override
  String get outlineRemoveBtn => 'Remove';

  @override
  String get pageMenuEditOutlineTitle => 'Set outline heading…';

  @override
  String get pageMenuGoToPage => 'Go to page… (Ctrl+G)';

  @override
  String get jumpToPageTitle => 'Go to page';

  @override
  String jumpToPageLabel(int total) {
    return 'Page number (1–$total)';
  }

  @override
  String jumpToPageInvalidError(int total) {
    return 'Enter a page number between 1 and $total';
  }

  @override
  String get jumpToPageConfirm => 'Go';

  @override
  String get toolbarGoToPageTooltip => 'Go to page… (Ctrl+G)';

  @override
  String get toolbarSearchTooltip => 'Search in notebook (Ctrl+F)';

  @override
  String get searchNotebookHint => 'Search titles, text, notes, PDF…';

  @override
  String searchResultsCount(int current, int total) {
    return '$current / $total';
  }

  @override
  String get searchNoResults => 'No matches found';

  @override
  String get searchPreviousTooltip => 'Previous match';

  @override
  String get searchNextTooltip => 'Next match';

  @override
  String get searchCloseTooltip => 'Close search (Esc)';

  @override
  String get searchMatchKindOutline => 'Outline';

  @override
  String get searchMatchKindText => 'Text';

  @override
  String get searchMatchKindSticky => 'Note';

  @override
  String get searchMatchKindPdf => 'PDF';

  @override
  String searchPageBadge(int page) {
    return 'p. $page';
  }

  @override
  String get pdfReadingFilterLabel => 'PDF reading filter';

  @override
  String get pdfReadingFilterHint =>
      'Screen-only — PDF exports remain original';

  @override
  String get pdfFilterOriginal => 'Original';

  @override
  String get pdfFilterNight => 'Night';

  @override
  String get pdfFilterSepia => 'Sepia';

  @override
  String get stickyColorYellow => 'Yellow';

  @override
  String get stickyColorBlue => 'Sky blue';

  @override
  String get stickyColorPink => 'Pink';

  @override
  String penSlotTitle(int slot) {
    return 'Pen $slot';
  }

  @override
  String get penPopoverHoldStraightLine => 'Hold for straight line';

  @override
  String get penPopoverHoldStraightLineTooltip =>
      'Hold the stylus still at the end of a stroke to snap into a straight line or geometric shape';

  @override
  String get penPopoverStabilizationTooltip =>
      'Smooths hand tremor while drawing (0% = zero-lag raw response)';

  @override
  String get penPopoverColorLabel => 'Color';

  @override
  String get penPopoverAddCustomColorTooltip => 'Add custom color';

  @override
  String get penPopoverColorWheelTooltip => 'Custom color picker';

  @override
  String get penPopoverRemoveCustomColorHint => 'Long-press to remove';

  @override
  String get penPopoverDecreaseTooltip => 'Decrease';

  @override
  String get penPopoverIncreaseTooltip => 'Increase';

  @override
  String get highlighterPopoverTitle => 'Highlighter';

  @override
  String get highlighterPreviewSample => 'Highlight your notes';

  @override
  String get toolbarHighlighterTooltip => 'Highlighter — tap again for options';

  @override
  String get colorPickerTitle => 'Custom Color';

  @override
  String get colorPickerHexLabel => 'Hex';

  @override
  String get colorPickerSaveToPalette => 'Save & Apply';

  @override
  String get colorPickerApply => 'Apply';

  @override
  String get shapeLine => 'Line';

  @override
  String get shapeParabola => 'Parabola';

  @override
  String get shapeRoundedRect => 'Rounded Rect';

  @override
  String get shapeRightTriangle => 'Right Triangle';

  @override
  String get shapePentagon => 'Pentagon';

  @override
  String get shapeHexagon => 'Hexagon';

  @override
  String get shapeCartesianAxes => 'Axes (L)';

  @override
  String get shapeCuboid => 'Cuboid';

  @override
  String get shapeSquarePyramid => 'Square Pyramid';

  @override
  String get shapeTriangularPrism => 'Triangular Prism';

  @override
  String get shapeSphere => 'Sphere';

  @override
  String get shapeCone => 'Cone';

  @override
  String get shapeCylinder => 'Cylinder';

  @override
  String get shapeHollowCylinder => 'Hollow Cylinder';

  @override
  String get shapeParaboloid => 'Paraboloid';

  @override
  String get shapeFrustum => 'Frustum';

  @override
  String get shapePage2D => '2D Shapes';

  @override
  String get shapePage3D => '3D STEM';

  @override
  String get shapePopoverBorderStyle => 'Border style';

  @override
  String get shapePopoverFillColor => 'Fill color';

  @override
  String get shapePopoverNoFill => 'No fill';

  @override
  String get shapeBarBorderColor => 'Border color';

  @override
  String get shapeBarDuplicate => 'Duplicate';

  @override
  String shapeBarBorderStyle(String style) {
    return 'Border style: $style';
  }

  @override
  String get shapeBarBorderWidth => 'Border width';

  @override
  String get shapeBarFillColor => 'Fill color';

  @override
  String get shapeBarRotateTooltip => 'Drag to rotate (snaps at 15°)';

  @override
  String get templateEngineeringGrid => 'Engineering 5×5';

  @override
  String get templateIsometric => 'Isometric';

  @override
  String get templateCornell => 'Cornell Notes';

  @override
  String get createNotebookPageSize => 'Page size';

  @override
  String get createNotebookOrientation => 'Orientation';

  @override
  String get pageSizeA4 => 'A4';

  @override
  String get pageSizeA5 => 'A5';

  @override
  String get pageSizeUsLetter => 'US Letter';

  @override
  String get pageSizeWidescreen => '16:9';

  @override
  String get pageOrientationPortrait => 'Portrait';

  @override
  String get pageOrientationLandscape => 'Landscape';

  @override
  String get libraryViewGridTooltip => 'Grid view';

  @override
  String get libraryViewListTooltip => 'List view';

  @override
  String get libraryKeepFoldersOnTop => 'Keep folders on top';

  @override
  String get librarySectionPinned => 'Pinned';

  @override
  String get librarySectionNotebooks => 'Notebooks';

  @override
  String get notebookCardPin => 'Pin to top';

  @override
  String get notebookCardUnpin => 'Unpin';

  @override
  String get notebookCardPinnedTooltip => 'Pinned notebook';

  @override
  String get toolbarShortcutsTooltip => 'Keyboard shortcuts (?)';

  @override
  String get shortcutsDialogTitle => 'Keyboard Shortcuts';

  @override
  String get shortcutsDialogSubtitle =>
      'Single-key shortcuts pause automatically while typing in text boxes or search.';

  @override
  String get shortcutsSectionTools => 'Tools';

  @override
  String get shortcutsSectionNavigationZoom => 'Navigation & Zoom';

  @override
  String get shortcutsSectionEditingView => 'Editing & View';

  @override
  String get shortcutPenSlots => 'Select Pen Slot 1 / 2 / 3';

  @override
  String get shortcutHighlighter => 'Highlighter';

  @override
  String get shortcutEraser => 'Eraser';

  @override
  String get shortcutLasso => 'Lasso selection';

  @override
  String get shortcutShapes => 'Shapes tool';

  @override
  String get shortcutTextBox => 'Text Box';

  @override
  String get shortcutSearch => 'Search in notebook';

  @override
  String get shortcutGoToPage => 'Jump to page';

  @override
  String get shortcutZoomIn => 'Zoom in';

  @override
  String get shortcutZoomOut => 'Zoom out';

  @override
  String get shortcutZoomReset => 'Reset zoom (100% / fit)';

  @override
  String get shortcutUndo => 'Undo';

  @override
  String get shortcutRedo => 'Redo';

  @override
  String get shortcutCopyCutPaste => 'Copy / Cut / Paste selection';

  @override
  String get shortcutDeleteSelection => 'Delete selection';

  @override
  String get shortcutFullscreenZen => 'Toggle fullscreen / Zen toolbar';

  @override
  String get shortcutHelpDialog => 'Show keyboard shortcuts';

  @override
  String get editorExitZenTooltip => 'Exit Zen mode (F11)';

  @override
  String get toolbarInsertSpace => 'Space';

  @override
  String get toolbarInsertSpaceTooltip =>
      'Insert or compact vertical space (I)';

  @override
  String get shortcutInsertSpace => 'Insert vertical space';

  @override
  String spaceCutDeltaLabel(String delta) {
    return '$delta pt';
  }

  @override
  String get toolbarGeometryTools => 'Ruler';

  @override
  String get toolbarGeometryToolsTooltip =>
      'Virtual ruler, set squares & protractor (R)';

  @override
  String get geometryToolRuler => 'Ruler';

  @override
  String get geometryToolSetSquare45 => '45° Square';

  @override
  String get geometryToolSetSquare3060 => '30°/60° Square';

  @override
  String get geometryToolProtractor => 'Protractor';

  @override
  String get geometryToolRotate45 => '+45°';

  @override
  String get geometryToolRotate90 => '+90°';

  @override
  String get geometryToolRotate45Tooltip => 'Rotate +45°';

  @override
  String get geometryToolRotate90Tooltip => 'Rotate +90°';

  @override
  String get geometryToolRotateHandleTooltip =>
      'Drag to rotate (snaps to 0°/45°/90°)';

  @override
  String get geometryToolHideTooltip => 'Hide geometry tool (R)';

  @override
  String get shortcutGeometryTool => 'Toggle virtual ruler & geometry tools';

  @override
  String geometryReadoutCm(String value) {
    return '$value cm';
  }

  @override
  String geometryReadoutDeg(String value) {
    return '$value°';
  }

  @override
  String get createNotebookTypeLabel => 'Document type';

  @override
  String get notebookTypeStandard => 'Notebook';

  @override
  String get notebookTypeWhiteboard => 'Infinite Whiteboard';

  @override
  String get whiteboardBadge => 'Whiteboard';

  @override
  String get whiteboardCanvasHint =>
      'Unbounded 2D canvas — pan & zoom freely (15%–500%)';

  @override
  String get whiteboardFitToContent => 'Fit to content';

  @override
  String get whiteboardFitToContentTooltip => 'Fit all content in view (F)';

  @override
  String get whiteboardToggleMinimap => 'Minimap';

  @override
  String get whiteboardToggleMinimapTooltip => 'Show/hide minimap (M)';

  @override
  String get whiteboardMinimapTitle => 'Overview';

  @override
  String get shortcutFitToContent => 'Fit whiteboard to content';

  @override
  String get shortcutToggleMinimap => 'Toggle whiteboard minimap';

  @override
  String get toolbarEquation => 'Equation';

  @override
  String get toolbarEquationTooltip => 'Insert LaTeX equation (Q)';

  @override
  String get toolbarStudyTape => 'Tape';

  @override
  String get toolbarStudyTapeTooltip =>
      'Study Tape — tap to cover and reveal notes (K)';

  @override
  String get equationDialogTitle => 'LaTeX Equation';

  @override
  String get equationDialogEditTitle => 'Edit LaTeX Equation';

  @override
  String get equationDialogInputLabel => 'LaTeX expression';

  @override
  String get equationDialogInputHint =>
      'e.g. \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}';

  @override
  String get equationDialogPreviewLabel => 'Live preview';

  @override
  String get equationDialogPreviewEmpty =>
      'Type a LaTeX formula or tap a symbol chip below';

  @override
  String get equationDialogQuickSymbols => 'STEM symbols';

  @override
  String get equationDialogFontSize => 'Size';

  @override
  String get equationDialogColor => 'Color';

  @override
  String get equationDialogInsert => 'Insert';

  @override
  String get objectEditEquation => 'Edit LaTeX';

  @override
  String get studyTapeShowAll => 'Show all tape';

  @override
  String get studyTapeHideAll => 'Hide all tape';

  @override
  String get studyTapeRevealTooltip => 'Tap to reveal';

  @override
  String get studyTapeHideTooltip => 'Tap to hide';

  @override
  String get shortcutEquation => 'Insert LaTeX equation';

  @override
  String get shortcutStudyTape => 'Study Tape tool';

  @override
  String get shapeSectionStem => 'STEM Shapes';

  @override
  String get shapeVector => 'Vector';

  @override
  String get shapeCurlyBracket => 'Curly Bracket';

  @override
  String get shapePolyline => 'Polyline';

  @override
  String get shapeAxesFourQuadrant => '4 Quadrants';

  @override
  String get shapeAxesFirstQuadrant => '1st Quadrant';

  @override
  String get shapeBracketLeft => 'Left';

  @override
  String get shapeBracketRight => 'Right';

  @override
  String get shapeBracketTop => 'Top';

  @override
  String get shapeBracketBottom => 'Bottom';

  @override
  String get shapePolylineOpen => 'Open';

  @override
  String get shapePolylineClosed => 'Closed';

  @override
  String polylineHintStatus(int count) {
    return 'Tap to add vertices ($count) • Double-tap or Enter to finish';
  }

  @override
  String get polylineConfirmAction => 'Finish';

  @override
  String get polylineCloseLoopAction => 'Close shape';

  @override
  String get polylineUndoVertexAction => 'Undo point';

  @override
  String get exportPdfPageRangeLabel => 'Page range';

  @override
  String get exportPdfRangeAll => 'All';

  @override
  String exportPdfRangeCurrent(int page) {
    return 'Current ($page)';
  }

  @override
  String exportPdfRangeBookmarked(int count) {
    return 'Bookmarked ($count)';
  }

  @override
  String get exportPdfRangeCustom => 'Custom';

  @override
  String get exportPdfRangeCustomHint => 'e.g. 1-3, 5, 8';

  @override
  String exportPdfRangeCustomInvalid(int maxPage) {
    return 'Enter valid pages between 1 and $maxPage';
  }

  @override
  String get exportPdfStudyTapeLabel => 'Study Tape';

  @override
  String get exportPdfStudyTapeCurrent => 'Current state';

  @override
  String get exportPdfStudyTapeHidden => 'All hidden (worksheet)';

  @override
  String get exportPdfStudyTapeRevealed => 'All revealed';

  @override
  String get exportPdfStudyTapeExclude => 'Exclude tape';

  @override
  String get exportPdfWhiteboardTiling => 'Multi-page A4 tiling';

  @override
  String get exportPdfWhiteboardTilingSub =>
      'Split large whiteboards across printable A4 tiles, skipping empty areas';

  @override
  String get exportPdfRasterize => 'Rasterized PDF (compatibility)';

  @override
  String get exportPdfRasterizeSub =>
      'Render pages as high-DPI images for legacy printers and PDF viewers';

  @override
  String get librarySelectModeTooltip => 'Select notebooks';

  @override
  String get librarySelectModeLabel => 'Select';

  @override
  String librarySelectedCount(int count) {
    return '$count selected';
  }

  @override
  String get librarySelectAll => 'Select all';

  @override
  String get libraryClearSelection => 'Clear';

  @override
  String get libraryBulkExportPdf => 'Bulk Export PDF';

  @override
  String libraryBulkExportSummary(int count) {
    return 'Export $count selected notebooks to a folder';
  }

  @override
  String get libraryBulkExportPickFolder => 'Choose folder';

  @override
  String get libraryBulkExportProgressTitle => 'Exporting notebooks…';

  @override
  String libraryBulkExportProgressDetail(
    int completed,
    int total,
    String title,
  ) {
    return '$completed of $total: $title';
  }

  @override
  String libraryBulkExportDoneMessage(int count, String folder) {
    return 'Exported $count PDF files to $folder';
  }

  @override
  String libraryBulkExportPartialMessage(int succeeded, int failed) {
    return 'Exported $succeeded PDFs ($failed failed)';
  }

  @override
  String get settingsStylusGesturesSection => 'Stylus & Touch Gestures';

  @override
  String get settingsStylusGesturesHint =>
      'Optimize stylus barrel buttons, palm rejection, and quick touch gestures';

  @override
  String get settingsStylusSideButtonLabel => 'Stylus side button';

  @override
  String get settingsStylusSideButtonNone => 'Disabled';

  @override
  String get settingsStylusSideButtonEraser => 'Hold to Erase';

  @override
  String get settingsStylusSideButtonLasso => 'Hold to Lasso';

  @override
  String get settingsPalmCooldownLabel => 'Palm rejection cooldown';

  @override
  String get settingsPalmCooldownHint =>
      'Ignore accidental touch input briefly after lifting or hovering the stylus';

  @override
  String get settingsPalmCooldownOff => 'Off';

  @override
  String settingsPalmCooldownMsValue(int ms) {
    return '$ms ms';
  }

  @override
  String get settingsMultiFingerUndoRedoTitle =>
      '2-finger tap Undo / 3-finger tap Redo';

  @override
  String get settingsMultiFingerUndoRedoSub =>
      'Tap with 2 or 3 fingers to undo or redo without affecting pinch-zoom (paused in Read-Only)';

  @override
  String get stylusLatchEraserBadge => 'Eraser (side button)';

  @override
  String get stylusLatchLassoBadge => 'Lasso (side button)';

  @override
  String get pdfPasswordDialogTitle => 'Password-Protected PDF';

  @override
  String pdfPasswordDialogMessage(String title) {
    return 'Enter the password to unlock \"$title\". Passwords are kept in memory only for this session.';
  }

  @override
  String get pdfPasswordFieldLabel => 'Password';

  @override
  String get pdfPasswordFieldHint => 'Enter PDF password';

  @override
  String get pdfPasswordShowTooltip => 'Show password';

  @override
  String get pdfPasswordHideTooltip => 'Hide password';

  @override
  String get pdfPasswordIncorrectError =>
      'Incorrect password. Please try again.';

  @override
  String get pdfPasswordUnlockAction => 'Unlock';

  @override
  String get pdfPasswordCancelledMessage => 'PDF unlock cancelled.';

  @override
  String intentImportedPdfMessage(String title) {
    return 'Imported PDF \"$title\"';
  }

  @override
  String intentImportedImagesMessage(int count) {
    return 'Imported $count shared image(s) into a new notebook';
  }

  @override
  String get intentImportedImagesDefaultTitle => 'Shared Images';

  @override
  String intentImportErrorMessage(String error) {
    return 'Could not import shared file: $error';
  }

  @override
  String intentFileTooLargeMessage(int maxMb) {
    return 'Shared file exceeds the $maxMb MB import limit and could not be imported.';
  }

  @override
  String get saveStatusFailed => 'Save failed';

  @override
  String get saveStatusRetry => 'Retry';

  @override
  String pageCorruptRestoredMessage(int page) {
    return 'Page $page ink file was corrupted and automatically restored from backup.';
  }

  @override
  String pageCorruptQuarantinedMessage(int page) {
    return 'Page $page ink file was corrupted and moved to quarantine.';
  }

  @override
  String pagePayloadTooLargeMessage(int page, int maxMb) {
    return 'Page $page ink file exceeds the $maxMb MB safety limit and was left untouched on disk.';
  }

  @override
  String pageUnsupportedFormatVersionMessage(
    int page,
    int foundVersion,
    int maxVersion,
  ) {
    return 'Page $page was saved with a newer InkNotes format (v$foundVersion, supported up to v$maxVersion). Update InkNotes to view or edit it; the original file was left untouched.';
  }

  @override
  String get settingsSyncTitle => 'Sync & Portable Backup';

  @override
  String get settingsSyncSub =>
      'Export/import .inkpack archives, Syncthing folder, or manual WebDAV sync';

  @override
  String get syncDialogTitle => 'Sync & Portable Backup';

  @override
  String get syncOfflineFirstNotice =>
      'Offline-first: InkNotes never sends background network traffic. Sync runs only when you tap Sync Now.';

  @override
  String get syncInkpackSectionTitle => 'Portable Archive (.inkpack)';

  @override
  String get syncInkpackSectionHint =>
      'Lossless ZIP backup of notebooks, strokes, PDFs, and images with SHA-256 integrity checks.';

  @override
  String get syncExportLibraryButton => 'Export Library (.inkpack)';

  @override
  String get syncImportArchiveButton => 'Import .inkpack';

  @override
  String syncExportSuccess(int notebooks, int pages, String path) {
    return 'Exported $notebooks notebook(s) and $pages page(s) to $path';
  }

  @override
  String syncImportSuccess(int notebooks, int pages) {
    return 'Imported $notebooks notebook(s) ($pages page(s))';
  }

  @override
  String get syncModeSectionTitle => 'Cross-Device Sync Provider';

  @override
  String get syncModeDisabled => 'Off (Local Only)';

  @override
  String get syncModeSyncthing => 'Syncthing Folder';

  @override
  String get syncModeWebDav => 'WebDAV (Manual)';

  @override
  String get syncSyncthingFolderLabel => 'External sync folder path';

  @override
  String get syncSyncthingPickFolder => 'Choose folder';

  @override
  String get syncSyncthingHint =>
      'Syncs notebook manifests and pages safely while keeping library.sqlite strictly local.';

  @override
  String get syncWebDavUrlLabel => 'WebDAV Server URL (HTTPS)';

  @override
  String get syncWebDavUrlHint =>
      'https://cloud.example.com/remote.php/dav/files/user/';

  @override
  String get syncWebDavUsernameLabel => 'Username';

  @override
  String get syncWebDavPasswordLabel => 'Password (session memory only)';

  @override
  String get syncWebDavPasswordHint => 'Never saved in plaintext on disk';

  @override
  String get syncWebDavCustomCaTitle => 'Custom CA Certificate (optional)';

  @override
  String get syncWebDavCustomCaHint =>
      'Trust a private root CA (.pem / .crt) for self-hosted Nextcloud, Synology, or LAN WebDAV servers without disabling TLS verification.';

  @override
  String get syncWebDavCustomCaNone => 'Using system root certificates only';

  @override
  String syncWebDavCustomCaConfigured(String fileName) {
    return 'Active CA: $fileName';
  }

  @override
  String get syncWebDavCustomCaImportButton => 'Import CA (.pem / .crt)';

  @override
  String get syncWebDavCustomCaRemoveButton => 'Remove CA';

  @override
  String syncWebDavCustomCaImportedStatus(String fileName) {
    return 'Custom CA certificate imported ($fileName).';
  }

  @override
  String get syncWebDavCustomCaRemovedStatus =>
      'Custom CA certificate removed.';

  @override
  String get syncWebDavCustomCaErrorPrivateKey =>
      'Refused: the selected file contains a PRIVATE KEY. Import only the public CA certificate (.pem / .crt).';

  @override
  String get syncWebDavCustomCaErrorTooLarge =>
      'The selected CA certificate file exceeds the 256 KB limit.';

  @override
  String get syncWebDavCustomCaErrorInvalid =>
      'Invalid CA certificate file. Choose a valid PEM-encoded X.509 certificate (.pem or .crt).';

  @override
  String get syncTestConnectionButton => 'Test Connection';

  @override
  String get syncNowButton => 'Sync Now';

  @override
  String get syncConnectionOk => 'Connection succeeded';

  @override
  String syncConnectionFailed(String error) {
    return 'Connection failed: $error';
  }

  @override
  String syncCompletedSummary(int uploaded, int downloaded, int conflicts) {
    return 'Sync complete: $uploaded uploaded, $downloaded downloaded, $conflicts conflict copy(ies)';
  }

  @override
  String syncCompletedSummaryWithDeletes(
    int uploaded,
    int downloaded,
    int deleted,
    int conflicts,
  ) {
    return 'Sync complete: $uploaded uploaded, $downloaded downloaded, $deleted deleted, $conflicts conflict copy(ies)';
  }

  @override
  String syncErrorMessage(String error) {
    return 'Sync error: $error';
  }

  @override
  String syncLastSyncedLabel(String time) {
    return 'Last synced: $time';
  }

  @override
  String get syncNeverSyncedLabel => 'Not synced yet';

  @override
  String get syncMissingConfigError =>
      'Configure a valid folder or server URL first';

  @override
  String get syncModeGoogleDrive => 'Google Drive (Opt-in)';

  @override
  String get syncGDriveScopeLabel => 'Storage scope';

  @override
  String get syncGDriveScopeAppData => 'App Data (Hidden)';

  @override
  String get syncGDriveScopeDriveFile => 'InkNotes Folder (drive.file)';

  @override
  String get syncGDriveClientIdLabel => 'OAuth Client ID (optional override)';

  @override
  String get syncGDriveClientIdHint =>
      'Leave empty to use build-time INKNOTES_GDRIVE_CLIENT_ID';

  @override
  String get syncGDriveClientSecretLabel =>
      'OAuth Client Secret (optional override)';

  @override
  String get syncGDriveClientSecretHint =>
      'Leave empty to use build-time INKNOTES_GDRIVE_CLIENT_SECRET';

  @override
  String get syncGDriveMissingClientId =>
      'Google Drive OAuth Client ID is not configured. Provide a Client ID above or build with --dart-define=INKNOTES_GDRIVE_CLIENT_ID=...';

  @override
  String get syncGDriveConnectButton => 'Connect Google Drive';

  @override
  String get syncGDriveDisconnectButton => 'Disconnect';

  @override
  String get syncGDriveConnectedStatus =>
      'Connected to Google Drive (session token in memory)';

  @override
  String get syncGDriveDisconnectedStatus => 'Disconnected from Google Drive';

  @override
  String get syncGDriveScopeChangedReconnect =>
      'Storage scope changed: reconnect to Google Drive to authorize the new location.';

  @override
  String get syncGDriveNotConnectedError => 'Connect to Google Drive first';

  @override
  String get settingsAboutUpdatesSection => 'About & Updates';

  @override
  String settingsCurrentVersionLabel(String version) {
    return 'Current version: v$version';
  }

  @override
  String get settingsUpdatesManualHint =>
      'Manual check only — InkNotes never checks for updates automatically in the background.';

  @override
  String get settingsCheckUpdatesButton => 'Check for updates';

  @override
  String get settingsUpdateChecking => 'Checking GitHub Releases…';

  @override
  String get settingsUpdateUpToDate => 'You are up to date.';

  @override
  String settingsUpdateAvailable(String version) {
    return 'New version available: v$version';
  }

  @override
  String get settingsUpdateOpenReleaseButton => 'Open GitHub Release';

  @override
  String settingsUpdateError(String error) {
    return 'Update check failed: $error';
  }

  @override
  String get speedDialCreateTooltip => 'Create or import';

  @override
  String get speedDialCloseTooltip => 'Close menu';

  @override
  String get speedDialNewNotebook => 'New notebook';

  @override
  String get speedDialNewWhiteboard => 'New infinite whiteboard';

  @override
  String get speedDialImportPdf => 'Import PDF';

  @override
  String get speedDialImportInkpack => 'Import backup (.inkpack)';

  @override
  String get createWhiteboardTitle => 'New infinite whiteboard';

  @override
  String get createWhiteboardDefaultTitle => 'Untitled whiteboard';

  @override
  String get createNotebookCustomCoverColorTooltip => 'Custom cover color';

  @override
  String get notebookTypeBadgeNotebook => 'Notebook';

  @override
  String get toolbarZoomboxTooltip => 'Zoombox (writing magnifier)';

  @override
  String get zoomboxTitle => 'Zoombox';

  @override
  String get zoomboxMoveLeftTooltip => 'Move left';

  @override
  String get zoomboxMoveRightTooltip => 'Move right';

  @override
  String get zoomboxCarriageReturnTooltip => 'New line (carriage return)';

  @override
  String get zoomboxAutoAdvanceTooltip =>
      'Auto-advance when writing near right edge';

  @override
  String get zoomboxAutoAdvanceLabel => 'Auto';

  @override
  String get zoomboxZoomOutTooltip => 'Decrease magnification';

  @override
  String get zoomboxZoomInTooltip => 'Increase magnification';

  @override
  String get zoomboxCloseTooltip => 'Close Zoombox';

  @override
  String get toolbarTwoPageSpreadTooltip => 'Two-page spread view';

  @override
  String get toolbarSinglePageViewTooltip => 'Single-page view';

  @override
  String get spreadPreviousTooltip => 'Previous spread';

  @override
  String get spreadNextTooltip => 'Next spread';

  @override
  String get settingsDiagnosticsSection => 'Diagnostics';

  @override
  String get settingsDiagnosticsHint =>
      'Logs stay 100% local on this device (max 2 rotated files, 1 MB each) with zero telemetry.';

  @override
  String get settingsExportLogsButton => 'Export diagnostic logs';

  @override
  String get settingsExportLogsDialogTitle => 'Export diagnostic logs';

  @override
  String get settingsLogsEmptyMessage => 'No diagnostic logs recorded yet.';

  @override
  String settingsLogsExportedMessage(String path) {
    return 'Diagnostic logs exported to: $path';
  }

  @override
  String settingsLogsExportError(String error) {
    return 'Could not export diagnostic logs: $error';
  }

  @override
  String get settingsVerifyLibraryButton => 'Verify library';

  @override
  String get settingsRepairLibraryButton => 'Repair library';

  @override
  String get settingsIntegrityScanning => 'Verifying library integrity...';

  @override
  String get settingsIntegrityRepairing =>
      'Repairing library non-destructively...';

  @override
  String settingsIntegrityHealthy(int notebooks, int pages) {
    return 'Library healthy: checked $notebooks notebooks and $pages pages with 0 issues.';
  }

  @override
  String settingsIntegrityIssuesFound(int count) {
    return 'Found $count library integrity issue(s):';
  }

  @override
  String settingsIntegrityMissingFiles(int count) {
    return 'Missing files: $count';
  }

  @override
  String settingsIntegrityOrphanFiles(int count) {
    return 'Orphan files: $count';
  }

  @override
  String settingsIntegrityRecoverableCorrupt(int count) {
    return 'Recoverable corrupt pages (valid .bak): $count';
  }

  @override
  String settingsIntegrityUnrecoverableCorrupt(int count) {
    return 'Unrecoverable corrupt pages: $count';
  }

  @override
  String get settingsIntegrityRepairHint =>
      'Repair is non-destructive: restores pages from .bak and archives orphan files to local quarantine.';

  @override
  String settingsIntegrityRepairSummary(int restored, int quarantined) {
    return 'Repair complete: $restored page(s) restored, $quarantined orphan file(s) archived to quarantine.';
  }

  @override
  String settingsIntegrityUnresolvedNotice(int count) {
    return '$count item(s) still require attention (missing or corrupt without backup).';
  }

  @override
  String settingsIntegrityError(String error) {
    return 'Library integrity check failed: $error';
  }

  @override
  String get syncCancelButton => 'Cancel';

  @override
  String get syncCancellingLabel => 'Cancelling sync...';

  @override
  String get syncPhasePreparing => 'Preparing sync...';

  @override
  String get syncPhaseScanningLocal => 'Scanning local notebooks...';

  @override
  String get syncPhaseFetchingRemote => 'Fetching remote changes...';

  @override
  String get syncPhaseSyncingNotebooks => 'Syncing notebooks...';

  @override
  String get syncPhaseFinalizing => 'Finalizing sync...';

  @override
  String get syncPhaseCancelled => 'Sync cancelled.';

  @override
  String get syncPhaseCompleted => 'Sync completed.';

  @override
  String syncNotebookProgressCounter(int processed, int total) {
    return '$processed / $total notebooks';
  }

  @override
  String get syncCancelledIntact => 'Sync cancelled. Local data is intact.';

  @override
  String syncCancelledPartialSummary(int uploaded, int downloaded) {
    return 'Sync cancelled ($uploaded uploaded, $downloaded downloaded before stopping).';
  }

  @override
  String syncClockSkewWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Warning: $count remote items had clocks far in the future. Local edits were protected.',
      one: 'Warning: 1 remote item had a clock far in the future. Local edits were protected.',
    );
    return '$_temp0';
  }

  @override
  String syncCorruptStateWarning(String fileName) {
    return 'Warning: sync_state.json was corrupted and moved to quarantine ($fileName). Sync restarted safely with no data loss.';
  }

  @override
  String syncCorruptStatePartialWarning(String fileName, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count corrupted entries in sync_state.json were skipped',
      one: '1 corrupted entry in sync_state.json was skipped',
    );
    return 'Warning: $_temp0. The original file was moved to quarantine ($fileName) with no data loss.';
  }

  @override
  String get syncRemoteLockActiveWarning =>
      'Sync skipped: another device is currently syncing. Please try again in a few minutes.';

  @override
  String syncPreservedLocalPagesWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Warning: $count local pages were preserved because their remote files still exist on the server.',
      one: 'Warning: 1 local page was preserved because its remote file still exists on the server.',
    );
    return '$_temp0';
  }

  @override
  String syncManifestPreconditionWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Warning: $count notebooks changed remotely during sync and were skipped safely. Run Sync again to merge.',
      one: 'Warning: 1 notebook changed remotely during sync and was skipped safely. Run Sync again to merge.',
    );
    return '$_temp0';
  }

  @override
  String syncUnsupportedFormatVersionWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Warning: $count notebooks require a newer version of InkNotes and were skipped safely. Update InkNotes to sync them.',
      one: 'Warning: 1 notebook requires a newer version of InkNotes and was skipped safely. Update InkNotes to sync it.',
    );
    return '$_temp0';
  }

  @override
  String inkpackUnsupportedFormatVersionMessage(
    int foundVersion,
    int maxVersion,
  ) {
    return 'This archive requires a newer version of InkNotes (format v$foundVersion, supported up to v$maxVersion). Please update InkNotes before importing.';
  }

  @override
  String get toolbarElementsTooltip => 'Elements Library';

  @override
  String get elementsLibraryTitle => 'Elements Library';

  @override
  String get elementsSearchHint => 'Search elements or tags...';

  @override
  String get elementsCategoryAll => 'All';

  @override
  String get elementsCategoryGeneral => 'General';

  @override
  String get elementsEmptyTitle => 'No saved elements yet';

  @override
  String get elementsEmptyHint =>
      'Select strokes or objects with the Lasso or object menu and tap Save to Elements.';

  @override
  String get elementsNoSearchResults => 'No elements match your search';

  @override
  String get elementsSaveAction => 'Save to Elements';

  @override
  String get elementsSaveDialogTitle => 'Save to Elements';

  @override
  String get elementsTitleFieldLabel => 'Title';

  @override
  String get elementsTitleFieldHint => 'e.g. Op-Amp, Cartesian Axes...';

  @override
  String get elementsCategoryFieldLabel => 'Category';

  @override
  String get elementsCategoryFieldHint => 'e.g. Circuits, Math, Diagrams';

  @override
  String get elementsTagsFieldLabel => 'Tags (comma-separated)';

  @override
  String get elementsTagsFieldHint => 'e.g. stem, physics, vector';

  @override
  String elementsSavedMessage(String title) {
    return 'Saved \"$title\" to Elements Library';
  }

  @override
  String elementsInsertedMessage(String title) {
    return 'Inserted \"$title\"';
  }

  @override
  String get elementsRenameAction => 'Rename';

  @override
  String get elementsRenameDialogTitle => 'Rename element';

  @override
  String get elementsDeleteAction => 'Delete';

  @override
  String get elementsDeleteConfirmTitle => 'Delete element?';

  @override
  String elementsDeleteConfirmBody(String title) {
    return 'Remove \"$title\" from your local Elements Library?';
  }

  @override
  String elementsCountSummary(int strokes, int objects) {
    return '$strokes strokes · $objects objects';
  }

  @override
  String get toolbarInternalLinkTooltip => 'Insert internal link';

  @override
  String get internalLinkCreateTitle => 'Insert internal link';

  @override
  String get internalLinkEditTitle => 'Edit internal link';

  @override
  String get internalLinkLabelField => 'Link label';

  @override
  String get internalLinkLabelHint => 'e.g. See Theorem 2';

  @override
  String get internalLinkTargetNotebookField => 'Target notebook';

  @override
  String get internalLinkCurrentNotebookOption => 'Current notebook';

  @override
  String get internalLinkTargetPageField => 'Target page';

  @override
  String internalLinkPageOption(int number) {
    return 'Page $number';
  }

  @override
  String internalLinkPageOptionWithTitle(int number, String title) {
    return 'Page $number — $title';
  }

  @override
  String get internalLinkColorLabel => 'Badge color';

  @override
  String get internalLinkInsertAction => 'Insert link';

  @override
  String get internalLinkSaveAction => 'Save link';

  @override
  String internalLinkDefaultLabel(int number) {
    return 'Page $number';
  }

  @override
  String internalLinkFollowTooltip(String label) {
    return 'Open link: $label';
  }

  @override
  String internalLinkBackPillLabel(int page) {
    return 'Back to p. $page';
  }

  @override
  String get internalLinkBackPillTooltip => 'Return to previous page';

  @override
  String get internalLinkBrokenNotebookNotFound =>
      'Linked notebook no longer exists.';

  @override
  String get internalLinkBrokenNotebookInTrash =>
      'Linked notebook is in the Trash.';

  @override
  String get internalLinkBrokenPageNotFound => 'Linked page no longer exists.';

  @override
  String get internalLinkBrokenPageInTrash => 'Linked page is in the Trash.';

  @override
  String get internalLinkBrokenInvalidTarget =>
      'This internal link has no valid target.';

  @override
  String get settingsLockScrollAxisTitle => 'Cardinal scroll lock at fit zoom';

  @override
  String get settingsLockScrollAxisSub =>
      'Lock panning to horizontal or vertical directions when fitted to screen; free 360° pan resumes when zoomed in.';

  @override
  String get notebookImportedBadge => 'Imported';

  @override
  String get pageConflictBadge => 'Conflict';

  @override
  String pageConflictLabelWithTitle(String title) {
    return 'Conflict — $title';
  }

  @override
  String pageConflictLabelPage(int pageNumber) {
    return 'Conflict — Page $pageNumber';
  }

  @override
  String get inkpackCollisionDialogTitle => 'Existing notebooks found';

  @override
  String inkpackCollisionDialogSubtitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count notebooks in this archive already exist in your library. Choose how to handle them:',
      one: '1 notebook in this archive already exists in your library. Choose how to handle it:',
    );
    return '$_temp0';
  }

  @override
  String get inkpackCollisionApplyAllLabel => 'Apply to all';

  @override
  String get inkpackCollisionActionSkip => 'Skip';

  @override
  String get inkpackCollisionActionOverwrite => 'Overwrite';

  @override
  String get inkpackCollisionActionCopy => 'Import as copy';

  @override
  String inkpackCollisionIncomingMeta(int pages) {
    String _temp0 = intl.Intl.pluralLogic(
      pages,
      locale: localeName,
      other: '$pages pages',
      one: '1 page',
    );
    return 'Archive: $_temp0';
  }

  @override
  String inkpackCollisionExistingMeta(String title, int pages) {
    String _temp0 = intl.Intl.pluralLogic(
      pages,
      locale: localeName,
      other: '$pages pages',
      one: '1 page',
    );
    return 'Local: \"$title\" ($_temp0)';
  }

  @override
  String get inkpackCollisionConfirmButton => 'Continue import';

  @override
  String syncImportSuccessWithSkipped(int notebooks, int pages, int skipped) {
    return 'Imported $notebooks notebook(s) ($pages page(s)), skipped $skipped';
  }

  @override
  String get toolbarPenQuickSwitchTooltip => 'Switch pen slot (1 / 2 / 3)';

  @override
  String get toolbarInsertHubLabel => 'Insert & STEM';

  @override
  String get toolbarInsertHubTooltip =>
      'Insert sticky note, photo, LaTeX equation, elements, or internal link';

  @override
  String get toolbarStudyHubLabel => 'Sheet & Study';

  @override
  String toolbarStudyHubTooltip(String toolName) {
    return '$toolName — tap again or use chevron to switch study tool';
  }

  @override
  String get toolbarStudyHubChooserTooltip => 'Switch Sheet & Study tool';

  @override
  String get toolbarOverflowMenuTooltip => 'Document & page options';

  @override
  String get toolbarOverflowSectionDocument => 'Document & View';

  @override
  String get toolbarOverflowSectionPage => 'Current Page';

  @override
  String get toolbarOverflowSectionPreferences => 'Settings & Help';

  @override
  String get toolbarGeometryConfigureTooltip => 'Configure ruler & protractor';

  @override
  String get toolbarTextTooltip => 'Text box (T)';

  @override
  String get toolbarStickyNoteTooltip => 'Sticky note';

  @override
  String get toolbarLaserTooltip => 'Laser pointer';

  @override
  String get textBarFontSizeTooltip => 'Font size';

  @override
  String get textBarFormatTooltip => 'Text formatting';

  @override
  String get textBarUnderline => 'Underline';

  @override
  String get textBarStrikethrough => 'Strikethrough';

  @override
  String get textBarAlignmentTooltip => 'Text alignment';

  @override
  String get textBarListsTooltip => 'Lists';

  @override
  String get textBarListBullet => 'Bulleted list';

  @override
  String get textBarListNumbered => 'Numbered list';

  @override
  String get textBarListChecklist => 'Checklist';

  @override
  String get textBarHighlightAndBoxTooltip => 'Text highlight & box style';

  @override
  String get textBarHighlightLabel => 'Highlight';

  @override
  String get textBarBoxBackgroundLabel => 'Box fill';

  @override
  String get textBarBoxBorderLabel => 'Box border';

  @override
  String get textBarClearStyle => 'None';

  @override
  String get textBarMoreTooltip => 'More options';

  @override
  String get textBarPastePlainText => 'Paste plain text';

  @override
  String get textBarFontFamilyLabel => 'Font';

  @override
  String get textBarFontSans => 'Sans';

  @override
  String get textBarFontSerif => 'Serif';

  @override
  String get textBarFontMono => 'Mono';

  @override
  String get textBarIndentLabel => 'Indent';

  @override
  String get textBarIndentIncrease => 'Increase indent';

  @override
  String get textBarIndentDecrease => 'Decrease indent';

  @override
  String get textBarBoxStyleAction => 'Box style';

  @override
  String get textBarInsertInternalLink => 'Insert internal link';

  @override
  String get textBarSetDefaultStyle => 'Set as default style';

  @override
  String get textBarDefaultStyleSavedMessage => 'Default text box style saved.';

  @override
  String get textBarCustomColorTooltip => 'Custom color';

  @override
  String get highlighterTipLabel => 'Tip';

  @override
  String get highlighterTipRound => 'Round';

  @override
  String get highlighterTipChisel => 'Chisel 22°';

  @override
  String get highlighterTipRectangle => 'Rectangle';

  @override
  String get settingsStylusProbeTitle => 'Stylus Probe & Button Learning';

  @override
  String get settingsStylusProbeSubtitle =>
      'Inspect live stylus telemetry and learn your device\'s side button.';

  @override
  String get settingsStylusProbeOpenButton => 'Open Probe';

  @override
  String get settingsStylusBindingDefault => 'Default (S-Pen / USI / Wacom)';

  @override
  String settingsStylusBindingCustom(String binding) {
    return 'Custom: $binding';
  }

  @override
  String get stylusProbeDialogTitle => 'Stylus Probe';

  @override
  String get stylusProbeOfflineNote =>
      '100% local hardware inspection — zero telemetry or network access.';

  @override
  String get stylusProbePadPrompt =>
      'Hover or press your stylus on this test pad';

  @override
  String get stylusProbePadLearningPrompt =>
      'Press your stylus side button now (pointer button or Bluetooth/USI key)…';

  @override
  String get stylusProbeDeviceLabel => 'Device';

  @override
  String get stylusProbeCoordsLabel => 'Coordinates';

  @override
  String get stylusProbePressureLabel => 'Pressure';

  @override
  String get stylusProbeTiltLabel => 'Tilt';

  @override
  String get stylusProbeOrientationLabel => 'Orientation';

  @override
  String get stylusProbeButtonsLabel => 'Buttons';

  @override
  String get stylusProbeLastKeyLabel => 'Last key';

  @override
  String get stylusProbeNoneValue => '—';

  @override
  String get stylusProbeLearnButton => 'Learn Stylus Button';

  @override
  String get stylusProbeCancelLearnButton => 'Cancel learning';

  @override
  String get stylusProbeResetButton => 'Reset to default';

  @override
  String get stylusProbeActiveBindingLabel => 'Active button binding';

  @override
  String stylusProbeLearnedConfirmation(String binding) {
    return 'Saved custom stylus button: $binding';
  }

  @override
  String get stylusProbeResetConfirmation =>
      'Restored default stylus button detection.';

  @override
  String get stylusProbeIgnorePrimaryTipHint =>
      'Plain nib touch is ignored during learning so writing never triggers the side button.';

  @override
  String canvasSemanticsPage(int pageNumber, int totalPages) {
    return 'Page $pageNumber of $totalPages';
  }

  @override
  String canvasSemanticsPageWithTitle(
    int pageNumber,
    int totalPages,
    String title,
  ) {
    return 'Page $pageNumber of $totalPages — $title';
  }

  @override
  String get canvasSemanticsWhiteboard => 'Infinite whiteboard';

  @override
  String canvasSemanticsWhiteboardWithTitle(String title) {
    return 'Infinite whiteboard — $title';
  }

  @override
  String get canvasSemanticsTextBoxEmpty => 'Empty text box';

  @override
  String canvasSemanticsStickyNote(String text) {
    return 'Sticky note: $text';
  }

  @override
  String get canvasSemanticsStickyNoteEmpty => 'Empty sticky note';

  @override
  String canvasSemanticsEquation(String expression) {
    return 'Equation: $expression';
  }

  @override
  String get canvasSemanticsEquationEmpty => 'Empty equation';

  @override
  String canvasSemanticsInternalLink(String label, int pageNumber) {
    return 'Link: $label, page $pageNumber';
  }

  @override
  String canvasSemanticsInternalLinkDefault(int pageNumber) {
    return 'Link to page $pageNumber';
  }

  @override
  String canvasSemanticsInternalLinkCrossNotebook(
    String label,
    String notebookTitle,
    int pageNumber,
  ) {
    return 'Link: $label, $notebookTitle, page $pageNumber';
  }

  @override
  String canvasSemanticsInternalLinkCrossNotebookDefault(
    String notebookTitle,
    int pageNumber,
  ) {
    return 'Link to $notebookTitle, page $pageNumber';
  }

  @override
  String get canvasSemanticsStudyTapeHidden => 'Study tape hidden';

  @override
  String canvasSemanticsStudyTapeHiddenWithLabel(String label) {
    return 'Study tape hidden: $label';
  }

  @override
  String get canvasSemanticsStudyTapeRevealed => 'Study tape revealed';

  @override
  String canvasSemanticsStudyTapeRevealedWithLabel(String label) {
    return 'Study tape revealed: $label';
  }

  @override
  String canvasSemanticsShape(String shapeKind) {
    return 'Shape: $shapeKind';
  }

  @override
  String get canvasSemanticsImage => 'Image';

  @override
  String get desktopOpenInkpackConfirmTitle => 'Import backup archive?';

  @override
  String desktopOpenInkpackConfirmBody(
    String fileName,
    int notebooks,
    int pages,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      notebooks,
      locale: localeName,
      other: '$notebooks notebooks',
      one: '1 notebook',
    );
    String _temp1 = intl.Intl.pluralLogic(
      pages,
      locale: localeName,
      other: '$pages pages',
      one: '1 page',
    );
    return 'Do you want to import \"$fileName\" ($_temp0, $_temp1) into your library?';
  }

  @override
  String get desktopOpenInkpackConfirmButton => 'Import';

  @override
  String get objectEditText => 'Edit text';

  @override
  String get internalLinkTapPlaceTooltip =>
      'Link tool (tap page to place or drag links)';

  @override
  String get lassoScreenshotEmptyRegionError => 'Selected region is empty.';

  @override
  String get libraryClearSearch => 'Clear search';

  @override
  String get textBarFormatBadge => 'BI';

  @override
  String get shortcutKeyShift => 'Shift';

  @override
  String get shortcutKeyDelete => 'Del';

  @override
  String get shortcutKeyBackspace => 'Backspace';

  @override
  String get diagPressureHardware => 'HW';

  @override
  String get diagPressureSimulated => 'Sim';

  @override
  String diagPressureTelemetry(
    String mode,
    String raw,
    String min,
    String max,
    String norm,
    String filt,
  ) {
    return '$mode | raw $raw [$min..$max] | norm $norm | filt $filt';
  }

  @override
  String backupsCreateError(String error) {
    return 'Backup failed: $error';
  }
}
