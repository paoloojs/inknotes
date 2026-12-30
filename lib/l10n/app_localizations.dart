import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_it.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('it'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'InkNotes'**
  String get appTitle;

  /// No description provided for @commonCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get commonCancel;

  /// No description provided for @commonCreate.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get commonCreate;

  /// No description provided for @commonSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get commonSave;

  /// No description provided for @commonClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get commonClose;

  /// No description provided for @commonDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get commonDone;

  /// No description provided for @commonApply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get commonApply;

  /// No description provided for @commonDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get commonDelete;

  /// No description provided for @commonRename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get commonRename;

  /// No description provided for @commonMoveToTrash.
  ///
  /// In en, this message translates to:
  /// **'Move to Trash'**
  String get commonMoveToTrash;

  /// No description provided for @commonPdf.
  ///
  /// In en, this message translates to:
  /// **'PDF'**
  String get commonPdf;

  /// No description provided for @commonWhiteboardBadge.
  ///
  /// In en, this message translates to:
  /// **'WHITEBOARD'**
  String get commonWhiteboardBadge;

  /// No description provided for @templateBlank.
  ///
  /// In en, this message translates to:
  /// **'Blank'**
  String get templateBlank;

  /// No description provided for @templateLined.
  ///
  /// In en, this message translates to:
  /// **'Lined'**
  String get templateLined;

  /// No description provided for @templateLinedWide.
  ///
  /// In en, this message translates to:
  /// **'Wide Ruled'**
  String get templateLinedWide;

  /// No description provided for @templateGrid.
  ///
  /// In en, this message translates to:
  /// **'Grid'**
  String get templateGrid;

  /// No description provided for @templateGridSmall.
  ///
  /// In en, this message translates to:
  /// **'Fine Grid'**
  String get templateGridSmall;

  /// No description provided for @templateDotted.
  ///
  /// In en, this message translates to:
  /// **'Dotted'**
  String get templateDotted;

  /// No description provided for @templateHexagonal.
  ///
  /// In en, this message translates to:
  /// **'Hexagonal'**
  String get templateHexagonal;

  /// No description provided for @backgroundWhite.
  ///
  /// In en, this message translates to:
  /// **'White'**
  String get backgroundWhite;

  /// No description provided for @backgroundCream.
  ///
  /// In en, this message translates to:
  /// **'Cream'**
  String get backgroundCream;

  /// No description provided for @backgroundDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get backgroundDark;

  /// No description provided for @scrollVertical.
  ///
  /// In en, this message translates to:
  /// **'Vertical'**
  String get scrollVertical;

  /// No description provided for @scrollHorizontal.
  ///
  /// In en, this message translates to:
  /// **'Horizontal'**
  String get scrollHorizontal;

  /// No description provided for @penBallpoint.
  ///
  /// In en, this message translates to:
  /// **'Ballpoint'**
  String get penBallpoint;

  /// No description provided for @penBallpointHint.
  ///
  /// In en, this message translates to:
  /// **'Uniform'**
  String get penBallpointHint;

  /// No description provided for @penFountain.
  ///
  /// In en, this message translates to:
  /// **'Fountain Pen'**
  String get penFountain;

  /// No description provided for @penFountainHint.
  ///
  /// In en, this message translates to:
  /// **'Elegant'**
  String get penFountainHint;

  /// No description provided for @penBrush.
  ///
  /// In en, this message translates to:
  /// **'Brush Pen'**
  String get penBrush;

  /// No description provided for @penBrushHint.
  ///
  /// In en, this message translates to:
  /// **'Calligraphic'**
  String get penBrushHint;

  /// No description provided for @penPencil.
  ///
  /// In en, this message translates to:
  /// **'Pencil'**
  String get penPencil;

  /// No description provided for @penPencilHint.
  ///
  /// In en, this message translates to:
  /// **'Graphite'**
  String get penPencilHint;

  /// No description provided for @penGeneric.
  ///
  /// In en, this message translates to:
  /// **'Pen'**
  String get penGeneric;

  /// No description provided for @lineSolid.
  ///
  /// In en, this message translates to:
  /// **'Solid'**
  String get lineSolid;

  /// No description provided for @lineDashed.
  ///
  /// In en, this message translates to:
  /// **'Dashed'**
  String get lineDashed;

  /// No description provided for @lineDotted.
  ///
  /// In en, this message translates to:
  /// **'Dotted'**
  String get lineDotted;

  /// No description provided for @shapeSquare.
  ///
  /// In en, this message translates to:
  /// **'Square'**
  String get shapeSquare;

  /// No description provided for @shapeCircle.
  ///
  /// In en, this message translates to:
  /// **'Circle'**
  String get shapeCircle;

  /// No description provided for @shapeTriangle.
  ///
  /// In en, this message translates to:
  /// **'Triangle'**
  String get shapeTriangle;

  /// No description provided for @shapeDiamond.
  ///
  /// In en, this message translates to:
  /// **'Diamond'**
  String get shapeDiamond;

  /// No description provided for @shapeArrow.
  ///
  /// In en, this message translates to:
  /// **'Arrow'**
  String get shapeArrow;

  /// No description provided for @sortModifiedDesc.
  ///
  /// In en, this message translates to:
  /// **'Date modified'**
  String get sortModifiedDesc;

  /// No description provided for @sortNameAsc.
  ///
  /// In en, this message translates to:
  /// **'Name (A-Z)'**
  String get sortNameAsc;

  /// No description provided for @sortTypeAsc.
  ///
  /// In en, this message translates to:
  /// **'File type'**
  String get sortTypeAsc;

  /// No description provided for @librarySearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search notebooks...'**
  String get librarySearchHint;

  /// No description provided for @librarySettingsTooltip.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get librarySettingsTooltip;

  /// No description provided for @libraryBackupsTooltip.
  ///
  /// In en, this message translates to:
  /// **'Local SQLite database backups'**
  String get libraryBackupsTooltip;

  /// No description provided for @libraryLabel.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get libraryLabel;

  /// No description provided for @libraryTrash.
  ///
  /// In en, this message translates to:
  /// **'Trash'**
  String get libraryTrash;

  /// No description provided for @libraryTrashCount.
  ///
  /// In en, this message translates to:
  /// **'Trash ({count})'**
  String libraryTrashCount(int count);

  /// No description provided for @libraryNewNotebook.
  ///
  /// In en, this message translates to:
  /// **'New notebook'**
  String get libraryNewNotebook;

  /// No description provided for @libraryNewFolder.
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get libraryNewFolder;

  /// No description provided for @libraryImportPdf.
  ///
  /// In en, this message translates to:
  /// **'Import PDF'**
  String get libraryImportPdf;

  /// No description provided for @libraryFilterAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get libraryFilterAll;

  /// No description provided for @libraryFilterFavorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get libraryFilterFavorites;

  /// No description provided for @libraryFilterFavoritesCount.
  ///
  /// In en, this message translates to:
  /// **'Favorites ({count})'**
  String libraryFilterFavoritesCount(int count);

  /// No description provided for @librarySortTooltip.
  ///
  /// In en, this message translates to:
  /// **'Sort notebooks'**
  String get librarySortTooltip;

  /// No description provided for @librarySortPrefix.
  ///
  /// In en, this message translates to:
  /// **'Sort: {label}'**
  String librarySortPrefix(String label);

  /// No description provided for @libraryFavoritesSearchResults.
  ///
  /// In en, this message translates to:
  /// **'Favorites · Search results'**
  String get libraryFavoritesSearchResults;

  /// No description provided for @libraryFavoriteNotebooks.
  ///
  /// In en, this message translates to:
  /// **'Favorite notebooks'**
  String get libraryFavoriteNotebooks;

  /// No description provided for @librarySearchResults.
  ///
  /// In en, this message translates to:
  /// **'Search results'**
  String get librarySearchResults;

  /// No description provided for @libraryAllNotebooks.
  ///
  /// In en, this message translates to:
  /// **'All notebooks'**
  String get libraryAllNotebooks;

  /// No description provided for @libraryFoldersSection.
  ///
  /// In en, this message translates to:
  /// **'Folders'**
  String get libraryFoldersSection;

  /// No description provided for @libraryFoldersLoadError.
  ///
  /// In en, this message translates to:
  /// **'Error loading folders: {error}'**
  String libraryFoldersLoadError(String error);

  /// No description provided for @libraryNotebooksLoadError.
  ///
  /// In en, this message translates to:
  /// **'Error loading notebooks: {error}'**
  String libraryNotebooksLoadError(String error);

  /// No description provided for @libraryEmptySearch.
  ///
  /// In en, this message translates to:
  /// **'No notebooks found for \"{query}\"'**
  String libraryEmptySearch(String query);

  /// No description provided for @libraryEmptyFavorites.
  ///
  /// In en, this message translates to:
  /// **'No favorite notebooks yet'**
  String get libraryEmptyFavorites;

  /// No description provided for @libraryEmptyFolder.
  ///
  /// In en, this message translates to:
  /// **'No notebooks in this folder'**
  String get libraryEmptyFolder;

  /// No description provided for @libraryEmptyFavoritesHint.
  ///
  /// In en, this message translates to:
  /// **'Tap the star on any notebook to add it to Favorites.'**
  String get libraryEmptyFavoritesHint;

  /// No description provided for @libraryEmptyFolderHint.
  ///
  /// In en, this message translates to:
  /// **'Create a new freehand notebook or import a PDF to annotate.'**
  String get libraryEmptyFolderHint;

  /// No description provided for @libraryShowAllNotebooks.
  ///
  /// In en, this message translates to:
  /// **'Show all notebooks'**
  String get libraryShowAllNotebooks;

  /// No description provided for @libraryCreateNotebookBtn.
  ///
  /// In en, this message translates to:
  /// **'Create notebook'**
  String get libraryCreateNotebookBtn;

  /// No description provided for @libraryNewFolderTitle.
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get libraryNewFolderTitle;

  /// No description provided for @libraryNewFolderLabel.
  ///
  /// In en, this message translates to:
  /// **'Folder name'**
  String get libraryNewFolderLabel;

  /// No description provided for @libraryNewFolderHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. University, Projects...'**
  String get libraryNewFolderHint;

  /// No description provided for @libraryRenameFolderTitle.
  ///
  /// In en, this message translates to:
  /// **'Rename folder'**
  String get libraryRenameFolderTitle;

  /// No description provided for @libraryRenameFolderLabel.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get libraryRenameFolderLabel;

  /// No description provided for @libraryRenameNotebookTitle.
  ///
  /// In en, this message translates to:
  /// **'Rename notebook'**
  String get libraryRenameNotebookTitle;

  /// No description provided for @libraryRenameNotebookLabel.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get libraryRenameNotebookLabel;

  /// No description provided for @libraryImportPdfDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Import PDF as new notebook'**
  String get libraryImportPdfDialogTitle;

  /// No description provided for @libraryPdfPathReadError.
  ///
  /// In en, this message translates to:
  /// **'Unable to read the selected PDF path.'**
  String get libraryPdfPathReadError;

  /// No description provided for @libraryPdfImportedMessage.
  ///
  /// In en, this message translates to:
  /// **'PDF imported into notebook \"{title}\".'**
  String libraryPdfImportedMessage(String title);

  /// No description provided for @libraryPdfImportError.
  ///
  /// In en, this message translates to:
  /// **'PDF import error: {error}'**
  String libraryPdfImportError(String error);

  /// No description provided for @libraryNotebookMovedMessage.
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" moved to {destination}.'**
  String libraryNotebookMovedMessage(String title, String destination);

  /// No description provided for @libraryFolderTrashedMessage.
  ///
  /// In en, this message translates to:
  /// **'Folder \"{name}\" moved to Trash.'**
  String libraryFolderTrashedMessage(String name);

  /// No description provided for @libraryNotebookTrashedMessage.
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" moved to Trash.'**
  String libraryNotebookTrashedMessage(String title);

  /// No description provided for @libraryNoPagesToExport.
  ///
  /// In en, this message translates to:
  /// **'This notebook has no pages to export.'**
  String get libraryNoPagesToExport;

  /// No description provided for @libraryExportPdfDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Export vector PDF'**
  String get libraryExportPdfDialogTitle;

  /// No description provided for @libraryPdfExportedMessage.
  ///
  /// In en, this message translates to:
  /// **'PDF exported to: {path}'**
  String libraryPdfExportedMessage(String path);

  /// No description provided for @libraryPdfExportError.
  ///
  /// In en, this message translates to:
  /// **'PDF export error: {error}'**
  String libraryPdfExportError(String error);

  /// No description provided for @libraryBackupCreatedMessage.
  ///
  /// In en, this message translates to:
  /// **'Local backup created successfully.'**
  String get libraryBackupCreatedMessage;

  /// No description provided for @notebookCardMoveTo.
  ///
  /// In en, this message translates to:
  /// **'Move to...'**
  String get notebookCardMoveTo;

  /// No description provided for @notebookCardExportPdf.
  ///
  /// In en, this message translates to:
  /// **'Export PDF'**
  String get notebookCardExportPdf;

  /// No description provided for @notebookCardAddFavorite.
  ///
  /// In en, this message translates to:
  /// **'Add to Favorites'**
  String get notebookCardAddFavorite;

  /// No description provided for @notebookCardRemoveFavorite.
  ///
  /// In en, this message translates to:
  /// **'Remove from Favorites'**
  String get notebookCardRemoveFavorite;

  /// No description provided for @notebookCardOptionsTooltip.
  ///
  /// In en, this message translates to:
  /// **'Notebook options'**
  String get notebookCardOptionsTooltip;

  /// No description provided for @createNotebookTitle.
  ///
  /// In en, this message translates to:
  /// **'New notebook'**
  String get createNotebookTitle;

  /// No description provided for @createNotebookDefaultTitle.
  ///
  /// In en, this message translates to:
  /// **'New notebook'**
  String get createNotebookDefaultTitle;

  /// No description provided for @createNotebookTitleLabel.
  ///
  /// In en, this message translates to:
  /// **'Notebook title'**
  String get createNotebookTitleLabel;

  /// No description provided for @createNotebookTitleHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. Calculus, Meeting Notes...'**
  String get createNotebookTitleHint;

  /// No description provided for @createNotebookCoverColor.
  ///
  /// In en, this message translates to:
  /// **'Cover color'**
  String get createNotebookCoverColor;

  /// No description provided for @createNotebookDefaultBackground.
  ///
  /// In en, this message translates to:
  /// **'Default paper background'**
  String get createNotebookDefaultBackground;

  /// No description provided for @createNotebookDefaultTemplate.
  ///
  /// In en, this message translates to:
  /// **'Default paper template'**
  String get createNotebookDefaultTemplate;

  /// No description provided for @moveNotebookTitle.
  ///
  /// In en, this message translates to:
  /// **'Move notebook'**
  String get moveNotebookTitle;

  /// No description provided for @moveNotebookSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Choose destination for \"{title}\":'**
  String moveNotebookSubtitle(String title);

  /// No description provided for @moveNotebookRootTitle.
  ///
  /// In en, this message translates to:
  /// **'Main Library (No folder)'**
  String get moveNotebookRootTitle;

  /// No description provided for @moveNotebookRootLabel.
  ///
  /// In en, this message translates to:
  /// **'Main Library'**
  String get moveNotebookRootLabel;

  /// No description provided for @moveNotebookNoFoldersHint.
  ///
  /// In en, this message translates to:
  /// **'No active folders. Create a folder from the Library to organize your notebooks.'**
  String get moveNotebookNoFoldersHint;

  /// No description provided for @moveNotebookCurrentBadge.
  ///
  /// In en, this message translates to:
  /// **'Current'**
  String get moveNotebookCurrentBadge;

  /// No description provided for @exportPdfTitle.
  ///
  /// In en, this message translates to:
  /// **'Export vector PDF'**
  String get exportPdfTitle;

  /// No description provided for @exportPdfNotebookSummary.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Notebook: \"{title}\" (1 page)} other{Notebook: \"{title}\" ({count} pages)}}'**
  String exportPdfNotebookSummary(String title, int count);

  /// No description provided for @exportPdfIncludeTemplate.
  ///
  /// In en, this message translates to:
  /// **'Include paper template'**
  String get exportPdfIncludeTemplate;

  /// No description provided for @exportPdfIncludeTemplateSub.
  ///
  /// In en, this message translates to:
  /// **'Exports lines, grid, dots, or hexagonal pattern as vector graphics'**
  String get exportPdfIncludeTemplateSub;

  /// No description provided for @exportPdfIncludeBackground.
  ///
  /// In en, this message translates to:
  /// **'Include paper background color'**
  String get exportPdfIncludeBackground;

  /// No description provided for @exportPdfIncludeBackgroundSub.
  ///
  /// In en, this message translates to:
  /// **'Preserves cream or dark background (disable for white paper printing)'**
  String get exportPdfIncludeBackgroundSub;

  /// No description provided for @exportPdfChooseDestination.
  ///
  /// In en, this message translates to:
  /// **'Choose destination...'**
  String get exportPdfChooseDestination;

  /// No description provided for @trashEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Trash is empty'**
  String get trashEmptyTitle;

  /// No description provided for @trashEmptySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Deleted folders, notebooks, and pages will appear here for recovery.'**
  String get trashEmptySubtitle;

  /// No description provided for @trashItemCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{(1 item)} other{({count} items)}}'**
  String trashItemCount(int count);

  /// No description provided for @trashEmptyButton.
  ///
  /// In en, this message translates to:
  /// **'Empty Trash'**
  String get trashEmptyButton;

  /// No description provided for @trashEmptyConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Empty Trash'**
  String get trashEmptyConfirmTitle;

  /// No description provided for @trashEmptyConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'All items in Trash and their .ink/PDF files will be permanently deleted.'**
  String get trashEmptyConfirmBody;

  /// No description provided for @trashEmptyConfirmAction.
  ///
  /// In en, this message translates to:
  /// **'Empty'**
  String get trashEmptyConfirmAction;

  /// No description provided for @trashEmptiedMessage.
  ///
  /// In en, this message translates to:
  /// **'Trash emptied.'**
  String get trashEmptiedMessage;

  /// No description provided for @trashDeletedOn.
  ///
  /// In en, this message translates to:
  /// **'{subtitle} · Deleted on {date}'**
  String trashDeletedOn(String subtitle, String date);

  /// No description provided for @trashRestore.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get trashRestore;

  /// No description provided for @trashRestoredMessage.
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" restored.'**
  String trashRestoredMessage(String title);

  /// No description provided for @trashDeleteForeverTooltip.
  ///
  /// In en, this message translates to:
  /// **'Delete permanently'**
  String get trashDeleteForeverTooltip;

  /// No description provided for @trashDeletedForeverMessage.
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" permanently deleted.'**
  String trashDeletedForeverMessage(String title);

  /// No description provided for @trashLoadError.
  ///
  /// In en, this message translates to:
  /// **'Trash error: {error}'**
  String trashLoadError(String error);

  /// No description provided for @trashKindFolder.
  ///
  /// In en, this message translates to:
  /// **'Folder'**
  String get trashKindFolder;

  /// No description provided for @trashKindNotebook.
  ///
  /// In en, this message translates to:
  /// **'Notebook'**
  String get trashKindNotebook;

  /// No description provided for @trashKindPdfNotebook.
  ///
  /// In en, this message translates to:
  /// **'PDF Notebook'**
  String get trashKindPdfNotebook;

  /// No description provided for @trashPageTitle.
  ///
  /// In en, this message translates to:
  /// **'Page {pageNumber}'**
  String trashPageTitle(int pageNumber);

  /// No description provided for @trashPageFromNotebook.
  ///
  /// In en, this message translates to:
  /// **'From \"{notebookTitle}\"'**
  String trashPageFromNotebook(String notebookTitle);

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// No description provided for @settingsThemeSection.
  ///
  /// In en, this message translates to:
  /// **'App theme'**
  String get settingsThemeSection;

  /// No description provided for @settingsThemeHint.
  ///
  /// In en, this message translates to:
  /// **'Paper surface remains configurable independently for each page.'**
  String get settingsThemeHint;

  /// No description provided for @settingsThemeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark (Default)'**
  String get settingsThemeDark;

  /// No description provided for @settingsThemeDarkSub.
  ///
  /// In en, this message translates to:
  /// **'Comfortable dark interface for long sessions'**
  String get settingsThemeDarkSub;

  /// No description provided for @settingsThemeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get settingsThemeLight;

  /// No description provided for @settingsThemeLightSub.
  ///
  /// In en, this message translates to:
  /// **'High-contrast light interface'**
  String get settingsThemeLightSub;

  /// No description provided for @settingsThemeSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get settingsThemeSystem;

  /// No description provided for @settingsThemeSystemSub.
  ///
  /// In en, this message translates to:
  /// **'Automatically follows device theme'**
  String get settingsThemeSystemSub;

  /// No description provided for @settingsLanguageSection.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguageSection;

  /// No description provided for @settingsLanguageHint.
  ///
  /// In en, this message translates to:
  /// **'Choose the interface language (saved automatically).'**
  String get settingsLanguageHint;

  /// No description provided for @settingsLanguageSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get settingsLanguageSystem;

  /// No description provided for @settingsLanguageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get settingsLanguageEnglish;

  /// No description provided for @settingsLanguageItalian.
  ///
  /// In en, this message translates to:
  /// **'Italiano'**
  String get settingsLanguageItalian;

  /// No description provided for @settingsBackupsTitle.
  ///
  /// In en, this message translates to:
  /// **'Local SQLite backups'**
  String get settingsBackupsTitle;

  /// No description provided for @settingsBackupsSub.
  ///
  /// In en, this message translates to:
  /// **'View automatic snapshots or create a manual backup'**
  String get settingsBackupsSub;

  /// No description provided for @backupsDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Local SQLite backups'**
  String get backupsDialogTitle;

  /// No description provided for @backupsAutoInfo.
  ///
  /// In en, this message translates to:
  /// **'Automatic backups active every {hours}h (keeping last {maxBackups} snapshots).'**
  String backupsAutoInfo(int hours, int maxBackups);

  /// No description provided for @backupsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No backups available yet.'**
  String get backupsEmpty;

  /// No description provided for @backupsNowButton.
  ///
  /// In en, this message translates to:
  /// **'Backup now'**
  String get backupsNowButton;

  /// No description provided for @editorLoadingNotebook.
  ///
  /// In en, this message translates to:
  /// **'Loading notebook...'**
  String get editorLoadingNotebook;

  /// No description provided for @editorInsertImageDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Insert image onto page'**
  String get editorInsertImageDialogTitle;

  /// No description provided for @editorImagePathReadError.
  ///
  /// In en, this message translates to:
  /// **'Unable to read the selected image path.'**
  String get editorImagePathReadError;

  /// No description provided for @editorImageInsertedMessage.
  ///
  /// In en, this message translates to:
  /// **'Image inserted onto page.'**
  String get editorImageInsertedMessage;

  /// No description provided for @editorImageInsertError.
  ///
  /// In en, this message translates to:
  /// **'Error inserting image: {error}'**
  String editorImageInsertError(String error);

  /// No description provided for @editorEditPageTemplateTitle.
  ///
  /// In en, this message translates to:
  /// **'Paper template — Page {pageNumber}'**
  String editorEditPageTemplateTitle(int pageNumber);

  /// No description provided for @editorPageBackgroundLabel.
  ///
  /// In en, this message translates to:
  /// **'Paper background'**
  String get editorPageBackgroundLabel;

  /// No description provided for @editorPaperRulingLabel.
  ///
  /// In en, this message translates to:
  /// **'Paper ruling template'**
  String get editorPaperRulingLabel;

  /// No description provided for @editorSinglePageExportTitle.
  ///
  /// In en, this message translates to:
  /// **'{title} - Page {pageNumber}'**
  String editorSinglePageExportTitle(String title, int pageNumber);

  /// No description provided for @editorExportSinglePageDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Export page {pageNumber} as PDF'**
  String editorExportSinglePageDialogTitle(int pageNumber);

  /// No description provided for @editorPageExportedMessage.
  ///
  /// In en, this message translates to:
  /// **'Page {pageNumber} exported to: {path}'**
  String editorPageExportedMessage(int pageNumber, String path);

  /// No description provided for @editorPageExportError.
  ///
  /// In en, this message translates to:
  /// **'Error exporting PDF page: {error}'**
  String editorPageExportError(String error);

  /// No description provided for @editorImportPdfDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Import PDF into notebook'**
  String get editorImportPdfDialogTitle;

  /// No description provided for @editorPdfPagesImportedMessage.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Imported 1 PDF page into notebook.} other{Imported {count} PDF pages into notebook.}}'**
  String editorPdfPagesImportedMessage(int count);

  /// No description provided for @editorPdfNoPagesMessage.
  ///
  /// In en, this message translates to:
  /// **'The selected PDF contains no pages.'**
  String get editorPdfNoPagesMessage;

  /// No description provided for @editorPdfImportError.
  ///
  /// In en, this message translates to:
  /// **'Error importing PDF: {error}'**
  String editorPdfImportError(String error);

  /// No description provided for @editorVectorPdfExportedMessage.
  ///
  /// In en, this message translates to:
  /// **'Vector PDF exported to: {path}'**
  String editorVectorPdfExportedMessage(String path);

  /// No description provided for @editorVectorPdfExportError.
  ///
  /// In en, this message translates to:
  /// **'Error exporting PDF: {error}'**
  String editorVectorPdfExportError(String error);

  /// No description provided for @toolbarBackToLibrary.
  ///
  /// In en, this message translates to:
  /// **'Back to Library'**
  String get toolbarBackToLibrary;

  /// No description provided for @toolbarPageThumbnails.
  ///
  /// In en, this message translates to:
  /// **'Page thumbnails'**
  String get toolbarPageThumbnails;

  /// No description provided for @toolbarPreviousPage.
  ///
  /// In en, this message translates to:
  /// **'Previous page (PageUp)'**
  String get toolbarPreviousPage;

  /// No description provided for @toolbarNextPage.
  ///
  /// In en, this message translates to:
  /// **'Next page (PageDown)'**
  String get toolbarNextPage;

  /// No description provided for @toolbarNewPage.
  ///
  /// In en, this message translates to:
  /// **'New page'**
  String get toolbarNewPage;

  /// No description provided for @toolbarImportPdfBackground.
  ///
  /// In en, this message translates to:
  /// **'Import PDF as page backgrounds'**
  String get toolbarImportPdfBackground;

  /// No description provided for @toolbarExportVectorPdf.
  ///
  /// In en, this message translates to:
  /// **'Export vector PDF'**
  String get toolbarExportVectorPdf;

  /// No description provided for @toolbarUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo current page (Ctrl+Z)'**
  String get toolbarUndo;

  /// No description provided for @toolbarRedo.
  ///
  /// In en, this message translates to:
  /// **'Redo current page (Ctrl+Y)'**
  String get toolbarRedo;

  /// No description provided for @toolbarPenTooltip.
  ///
  /// In en, this message translates to:
  /// **'Pen ({penName}) — click to configure type, pressure & stabilization'**
  String toolbarPenTooltip(String penName);

  /// No description provided for @toolbarHighlighter.
  ///
  /// In en, this message translates to:
  /// **'Highlighter'**
  String get toolbarHighlighter;

  /// No description provided for @toolbarEraser.
  ///
  /// In en, this message translates to:
  /// **'Eraser'**
  String get toolbarEraser;

  /// No description provided for @toolbarEraserTooltip.
  ///
  /// In en, this message translates to:
  /// **'Eraser ({modeName}) — tap again to configure mode, size & options'**
  String toolbarEraserTooltip(String modeName);

  /// No description provided for @toolbarLasso.
  ///
  /// In en, this message translates to:
  /// **'Lasso'**
  String get toolbarLasso;

  /// No description provided for @toolbarLassoTooltip.
  ///
  /// In en, this message translates to:
  /// **'Lasso ({modeName}) — tap again to configure mode & filters'**
  String toolbarLassoTooltip(String modeName);

  /// No description provided for @toolbarShapes.
  ///
  /// In en, this message translates to:
  /// **'Shapes'**
  String get toolbarShapes;

  /// No description provided for @toolbarShapesTooltip.
  ///
  /// In en, this message translates to:
  /// **'Preset shapes ({shapeName})'**
  String toolbarShapesTooltip(String shapeName);

  /// No description provided for @toolbarLaser.
  ///
  /// In en, this message translates to:
  /// **'Laser'**
  String get toolbarLaser;

  /// No description provided for @toolbarText.
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get toolbarText;

  /// No description provided for @toolbarPhoto.
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get toolbarPhoto;

  /// No description provided for @toolbarStickyNote.
  ///
  /// In en, this message translates to:
  /// **'Sticky'**
  String get toolbarStickyNote;

  /// No description provided for @toolbarDeleteSelection.
  ///
  /// In en, this message translates to:
  /// **'Delete ({count})'**
  String toolbarDeleteSelection(int count);

  /// No description provided for @toolbarAdaptiveInkTooltip.
  ///
  /// In en, this message translates to:
  /// **'Adaptive ink (black on light paper, white on dark paper)'**
  String get toolbarAdaptiveInkTooltip;

  /// No description provided for @toolbarPalmRejectOnTooltip.
  ///
  /// In en, this message translates to:
  /// **'Palm Rejection ON: touch pans/zooms, only stylus/mouse draws'**
  String get toolbarPalmRejectOnTooltip;

  /// No description provided for @toolbarPalmRejectOffTooltip.
  ///
  /// In en, this message translates to:
  /// **'Palm Rejection OFF: touch also draws (2 fingers to pan/zoom)'**
  String get toolbarPalmRejectOffTooltip;

  /// No description provided for @toolbarPalmRejectOnLabel.
  ///
  /// In en, this message translates to:
  /// **'Palm Reject ON'**
  String get toolbarPalmRejectOnLabel;

  /// No description provided for @toolbarPalmRejectOffLabel.
  ///
  /// In en, this message translates to:
  /// **'Touch Draws'**
  String get toolbarPalmRejectOffLabel;

  /// No description provided for @toolbarTuningTooltip.
  ///
  /// In en, this message translates to:
  /// **'Page, eraser & highlighter settings'**
  String get toolbarTuningTooltip;

  /// No description provided for @toolbarFitPageTooltip.
  ///
  /// In en, this message translates to:
  /// **'Fit page to screen'**
  String get toolbarFitPageTooltip;

  /// No description provided for @toolbarDiagnosticsTooltip.
  ///
  /// In en, this message translates to:
  /// **'Show/hide input diagnostics'**
  String get toolbarDiagnosticsTooltip;

  /// No description provided for @toolbarClearPageTooltip.
  ///
  /// In en, this message translates to:
  /// **'Clear strokes on current page (Ctrl+Z)'**
  String get toolbarClearPageTooltip;

  /// No description provided for @pageMenuTooltip.
  ///
  /// In en, this message translates to:
  /// **'Current page actions'**
  String get pageMenuTooltip;

  /// No description provided for @pageMenuTileTooltip.
  ///
  /// In en, this message translates to:
  /// **'Page {pageNumber} actions'**
  String pageMenuTileTooltip(int pageNumber);

  /// No description provided for @pageMenuAddBefore.
  ///
  /// In en, this message translates to:
  /// **'Add page before'**
  String get pageMenuAddBefore;

  /// No description provided for @pageMenuAddAfter.
  ///
  /// In en, this message translates to:
  /// **'Add page after'**
  String get pageMenuAddAfter;

  /// No description provided for @pageMenuDuplicate.
  ///
  /// In en, this message translates to:
  /// **'Duplicate page'**
  String get pageMenuDuplicate;

  /// No description provided for @pageMenuRotate90.
  ///
  /// In en, this message translates to:
  /// **'Rotate page (90°)'**
  String get pageMenuRotate90;

  /// No description provided for @pageMenuAddBookmark.
  ///
  /// In en, this message translates to:
  /// **'Add bookmark'**
  String get pageMenuAddBookmark;

  /// No description provided for @pageMenuRemoveBookmark.
  ///
  /// In en, this message translates to:
  /// **'Remove bookmark'**
  String get pageMenuRemoveBookmark;

  /// No description provided for @pageMenuEditTemplate.
  ///
  /// In en, this message translates to:
  /// **'Edit paper template'**
  String get pageMenuEditTemplate;

  /// No description provided for @pageMenuExportSinglePdf.
  ///
  /// In en, this message translates to:
  /// **'Export page as PDF'**
  String get pageMenuExportSinglePdf;

  /// No description provided for @pageMenuScrollDirection.
  ///
  /// In en, this message translates to:
  /// **'Scroll: {direction}'**
  String pageMenuScrollDirection(String direction);

  /// No description provided for @pageMenuDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete page'**
  String get pageMenuDelete;

  /// No description provided for @pageTemplateQuickTooltip.
  ///
  /// In en, this message translates to:
  /// **'Current page background template'**
  String get pageTemplateQuickTooltip;

  /// No description provided for @penPopoverThickness.
  ///
  /// In en, this message translates to:
  /// **'Thickness'**
  String get penPopoverThickness;

  /// No description provided for @penPopoverPressureSensitivity.
  ///
  /// In en, this message translates to:
  /// **'Pressure sensitivity'**
  String get penPopoverPressureSensitivity;

  /// No description provided for @penPopoverStabilization.
  ///
  /// In en, this message translates to:
  /// **'Stroke stabilization'**
  String get penPopoverStabilization;

  /// No description provided for @penPopoverLineType.
  ///
  /// In en, this message translates to:
  /// **'Line:'**
  String get penPopoverLineType;

  /// No description provided for @penPopoverScribbleTitle.
  ///
  /// In en, this message translates to:
  /// **'Scribble to erase'**
  String get penPopoverScribbleTitle;

  /// No description provided for @penPopoverScribbleSub.
  ///
  /// In en, this message translates to:
  /// **'Scribble back and forth over strokes to erase them'**
  String get penPopoverScribbleSub;

  /// No description provided for @penPopoverScribbleShapesTitle.
  ///
  /// In en, this message translates to:
  /// **'Erase shapes & highlighters'**
  String get penPopoverScribbleShapesTitle;

  /// No description provided for @penPopoverScribbleShapesSub.
  ///
  /// In en, this message translates to:
  /// **'Also erases preset shapes and highlighter strokes'**
  String get penPopoverScribbleShapesSub;

  /// No description provided for @penPopoverHoldToShapeTitle.
  ///
  /// In en, this message translates to:
  /// **'Draw and hold'**
  String get penPopoverHoldToShapeTitle;

  /// No description provided for @penPopoverHoldToShapeSub.
  ///
  /// In en, this message translates to:
  /// **'Hold tip still ~450ms to snap lines, circles & polygons'**
  String get penPopoverHoldToShapeSub;

  /// No description provided for @shapePopoverHeader.
  ///
  /// In en, this message translates to:
  /// **'Preset shapes — drag on page to insert'**
  String get shapePopoverHeader;

  /// No description provided for @shapePopoverBorderColorAuto.
  ///
  /// In en, this message translates to:
  /// **'Border color (Auto):'**
  String get shapePopoverBorderColorAuto;

  /// No description provided for @shapePopoverBorderColor.
  ///
  /// In en, this message translates to:
  /// **'Border color:'**
  String get shapePopoverBorderColor;

  /// No description provided for @shapePopoverAutoTooltip.
  ///
  /// In en, this message translates to:
  /// **'Auto (black on light paper, white on dark paper)'**
  String get shapePopoverAutoTooltip;

  /// No description provided for @shapePopoverWhiteTooltip.
  ///
  /// In en, this message translates to:
  /// **'White'**
  String get shapePopoverWhiteTooltip;

  /// No description provided for @shapePopoverBorderWidth.
  ///
  /// In en, this message translates to:
  /// **'Border width'**
  String get shapePopoverBorderWidth;

  /// No description provided for @eraserModePrecision.
  ///
  /// In en, this message translates to:
  /// **'Precision'**
  String get eraserModePrecision;

  /// No description provided for @eraserModePrecisionHint.
  ///
  /// In en, this message translates to:
  /// **'Partial stroke'**
  String get eraserModePrecisionHint;

  /// No description provided for @eraserModeWholeStroke.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get eraserModeWholeStroke;

  /// No description provided for @eraserModeWholeStrokeHint.
  ///
  /// In en, this message translates to:
  /// **'Whole stroke'**
  String get eraserModeWholeStrokeHint;

  /// No description provided for @eraserPopoverSize.
  ///
  /// In en, this message translates to:
  /// **'Eraser size'**
  String get eraserPopoverSize;

  /// No description provided for @eraserSizeSmall.
  ///
  /// In en, this message translates to:
  /// **'S'**
  String get eraserSizeSmall;

  /// No description provided for @eraserSizeMedium.
  ///
  /// In en, this message translates to:
  /// **'M'**
  String get eraserSizeMedium;

  /// No description provided for @eraserSizeLarge.
  ///
  /// In en, this message translates to:
  /// **'L'**
  String get eraserSizeLarge;

  /// No description provided for @eraserPopoverHighlightersTitle.
  ///
  /// In en, this message translates to:
  /// **'Erase highlighters only'**
  String get eraserPopoverHighlightersTitle;

  /// No description provided for @eraserPopoverHighlightersSub.
  ///
  /// In en, this message translates to:
  /// **'Keep pen ink untouched while erasing highlights'**
  String get eraserPopoverHighlightersSub;

  /// No description provided for @eraserPopoverAutoDeselectTitle.
  ///
  /// In en, this message translates to:
  /// **'Auto-deselect'**
  String get eraserPopoverAutoDeselectTitle;

  /// No description provided for @eraserPopoverAutoDeselectSub.
  ///
  /// In en, this message translates to:
  /// **'Return to previous writing tool after erasing'**
  String get eraserPopoverAutoDeselectSub;

  /// No description provided for @eraserPopoverClearPage.
  ///
  /// In en, this message translates to:
  /// **'Clear page'**
  String get eraserPopoverClearPage;

  /// No description provided for @eraserPopoverClearPageHint.
  ///
  /// In en, this message translates to:
  /// **'Undoable (Ctrl+Z)'**
  String get eraserPopoverClearPageHint;

  /// No description provided for @lassoModeFreehand.
  ///
  /// In en, this message translates to:
  /// **'Freehand'**
  String get lassoModeFreehand;

  /// No description provided for @lassoModeFreehandHint.
  ///
  /// In en, this message translates to:
  /// **'Draw loop'**
  String get lassoModeFreehandHint;

  /// No description provided for @lassoModeRectangular.
  ///
  /// In en, this message translates to:
  /// **'Rectangle'**
  String get lassoModeRectangular;

  /// No description provided for @lassoModeRectangularHint.
  ///
  /// In en, this message translates to:
  /// **'Drag box'**
  String get lassoModeRectangularHint;

  /// No description provided for @lassoPopoverFiltersTitle.
  ///
  /// In en, this message translates to:
  /// **'Include in selection'**
  String get lassoPopoverFiltersTitle;

  /// No description provided for @lassoFilterInk.
  ///
  /// In en, this message translates to:
  /// **'Ink'**
  String get lassoFilterInk;

  /// No description provided for @lassoFilterShapes.
  ///
  /// In en, this message translates to:
  /// **'Shapes'**
  String get lassoFilterShapes;

  /// No description provided for @lassoFilterText.
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get lassoFilterText;

  /// No description provided for @lassoFilterImages.
  ///
  /// In en, this message translates to:
  /// **'Images'**
  String get lassoFilterImages;

  /// No description provided for @lassoFilterStickyNotes.
  ///
  /// In en, this message translates to:
  /// **'Sticky Notes'**
  String get lassoFilterStickyNotes;

  /// No description provided for @lassoFullSelectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Full selection only'**
  String get lassoFullSelectionTitle;

  /// No description provided for @lassoFullSelectionSub.
  ///
  /// In en, this message translates to:
  /// **'Select only items completely enclosed inside the lasso'**
  String get lassoFullSelectionSub;

  /// No description provided for @lassoTapHint.
  ///
  /// In en, this message translates to:
  /// **'Tip: tap directly on any stroke or object to select it.'**
  String get lassoTapHint;

  /// No description provided for @lassoActionDuplicate.
  ///
  /// In en, this message translates to:
  /// **'Duplicate'**
  String get lassoActionDuplicate;

  /// No description provided for @lassoActionRecolor.
  ///
  /// In en, this message translates to:
  /// **'Recolor'**
  String get lassoActionRecolor;

  /// No description provided for @lassoActionLock.
  ///
  /// In en, this message translates to:
  /// **'Lock'**
  String get lassoActionLock;

  /// No description provided for @lassoActionUnlock.
  ///
  /// In en, this message translates to:
  /// **'Unlock'**
  String get lassoActionUnlock;

  /// No description provided for @lassoActionScreenshot.
  ///
  /// In en, this message translates to:
  /// **'Screenshot'**
  String get lassoActionScreenshot;

  /// No description provided for @lassoActionCut.
  ///
  /// In en, this message translates to:
  /// **'Cut'**
  String get lassoActionCut;

  /// No description provided for @lassoActionCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get lassoActionCopy;

  /// No description provided for @lassoActionPaste.
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get lassoActionPaste;

  /// No description provided for @lassoActionDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get lassoActionDelete;

  /// No description provided for @lassoScreenshotDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Save Lasso screenshot (PNG)'**
  String get lassoScreenshotDialogTitle;

  /// No description provided for @lassoScreenshotSavedMessage.
  ///
  /// In en, this message translates to:
  /// **'Screenshot saved to: {path}'**
  String lassoScreenshotSavedMessage(String path);

  /// No description provided for @lassoScreenshotErrorMessage.
  ///
  /// In en, this message translates to:
  /// **'Screenshot error: {error}'**
  String lassoScreenshotErrorMessage(String error);

  /// No description provided for @lassoCopiedMessage.
  ///
  /// In en, this message translates to:
  /// **'Selection copied to clipboard.'**
  String get lassoCopiedMessage;

  /// No description provided for @lassoCutMessage.
  ///
  /// In en, this message translates to:
  /// **'Selection cut to clipboard.'**
  String get lassoCutMessage;

  /// No description provided for @lassoLockedBadgeTooltip.
  ///
  /// In en, this message translates to:
  /// **'Locked object (unlock to edit)'**
  String get lassoLockedBadgeTooltip;

  /// No description provided for @tuningEraserRadius.
  ///
  /// In en, this message translates to:
  /// **'Eraser radius'**
  String get tuningEraserRadius;

  /// No description provided for @tuningEraseHighlightersOnly.
  ///
  /// In en, this message translates to:
  /// **'Erase highlighters only'**
  String get tuningEraseHighlightersOnly;

  /// No description provided for @tuningHighlighterWidth.
  ///
  /// In en, this message translates to:
  /// **'Highlighter thickness'**
  String get tuningHighlighterWidth;

  /// No description provided for @tuningCurveSmoothing.
  ///
  /// In en, this message translates to:
  /// **'Curve smoothing (Catmull-Rom)'**
  String get tuningCurveSmoothing;

  /// No description provided for @tuningSimulatePressure.
  ///
  /// In en, this message translates to:
  /// **'Simulate pressure from speed (mouse/tablet fallback)'**
  String get tuningSimulatePressure;

  /// No description provided for @tuningPaperBackground.
  ///
  /// In en, this message translates to:
  /// **'Paper background:'**
  String get tuningPaperBackground;

  /// No description provided for @tuningTemplate.
  ///
  /// In en, this message translates to:
  /// **'Template:'**
  String get tuningTemplate;

  /// No description provided for @thumbnailsPageCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 page} other{{count} pages}}'**
  String thumbnailsPageCount(int count);

  /// No description provided for @thumbnailsCloseTooltip.
  ///
  /// In en, this message translates to:
  /// **'Close pages panel'**
  String get thumbnailsCloseTooltip;

  /// No description provided for @thumbnailsFilterAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get thumbnailsFilterAll;

  /// No description provided for @thumbnailsFilterBookmarks.
  ///
  /// In en, this message translates to:
  /// **'Bookmarks ({count})'**
  String thumbnailsFilterBookmarks(int count);

  /// No description provided for @thumbnailsAddPageBtn.
  ///
  /// In en, this message translates to:
  /// **'Page'**
  String get thumbnailsAddPageBtn;

  /// No description provided for @thumbnailsNoBookmarks.
  ///
  /// In en, this message translates to:
  /// **'No bookmarked pages.\nUse the \"...\" menu on a page to add one.'**
  String get thumbnailsNoBookmarks;

  /// No description provided for @zoomOutTooltip.
  ///
  /// In en, this message translates to:
  /// **'Zoom out'**
  String get zoomOutTooltip;

  /// No description provided for @zoomResetInPlaceTooltip.
  ///
  /// In en, this message translates to:
  /// **'Reset zoom to 100% in place'**
  String get zoomResetInPlaceTooltip;

  /// No description provided for @zoomInTooltip.
  ///
  /// In en, this message translates to:
  /// **'Zoom in'**
  String get zoomInTooltip;

  /// No description provided for @zoomFitPageTooltip.
  ///
  /// In en, this message translates to:
  /// **'Fit and center page'**
  String get zoomFitPageTooltip;

  /// No description provided for @zoomLockTooltip.
  ///
  /// In en, this message translates to:
  /// **'Lock zoom scale (2-finger drag pans without zooming)'**
  String get zoomLockTooltip;

  /// No description provided for @zoomUnlockTooltip.
  ///
  /// In en, this message translates to:
  /// **'Zoom locked — tap to unlock'**
  String get zoomUnlockTooltip;

  /// No description provided for @toolbarPenSlotTooltip.
  ///
  /// In en, this message translates to:
  /// **'Pen slot {slot}: {pen} (key {slot})'**
  String toolbarPenSlotTooltip(int slot, String pen);

  /// No description provided for @toolbarReadOnlyLabel.
  ///
  /// In en, this message translates to:
  /// **'Read-Only'**
  String get toolbarReadOnlyLabel;

  /// No description provided for @toolbarReadOnlyOnTooltip.
  ///
  /// In en, this message translates to:
  /// **'Read-Only mode active — tap to resume editing'**
  String get toolbarReadOnlyOnTooltip;

  /// No description provided for @toolbarReadOnlyOffTooltip.
  ///
  /// In en, this message translates to:
  /// **'Read-Only mode (safe scroll & zoom without accidental marks)'**
  String get toolbarReadOnlyOffTooltip;

  /// No description provided for @toolbarKeepScreenOnTitle.
  ///
  /// In en, this message translates to:
  /// **'Keep screen on'**
  String get toolbarKeepScreenOnTitle;

  /// No description provided for @toolbarKeepScreenOnTooltip.
  ///
  /// In en, this message translates to:
  /// **'Prevent screen sleep while studying'**
  String get toolbarKeepScreenOnTooltip;

  /// No description provided for @saveStatusSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get saveStatusSaving;

  /// No description provided for @saveStatusSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get saveStatusSaved;

  /// No description provided for @backToPageLabel.
  ///
  /// In en, this message translates to:
  /// **'Back to page'**
  String get backToPageLabel;

  /// No description provided for @backToPageTooltip.
  ///
  /// In en, this message translates to:
  /// **'Re-center the active page'**
  String get backToPageTooltip;

  /// No description provided for @diagPage.
  ///
  /// In en, this message translates to:
  /// **'Page {current}/{total}'**
  String diagPage(int current, int total);

  /// No description provided for @diagInput.
  ///
  /// In en, this message translates to:
  /// **'Input: {kind}'**
  String diagInput(String kind);

  /// No description provided for @diagInputStylus.
  ///
  /// In en, this message translates to:
  /// **'Stylus'**
  String get diagInputStylus;

  /// No description provided for @diagInputStylusEraser.
  ///
  /// In en, this message translates to:
  /// **'Stylus (Eraser)'**
  String get diagInputStylusEraser;

  /// No description provided for @diagInputTouch.
  ///
  /// In en, this message translates to:
  /// **'Touch'**
  String get diagInputTouch;

  /// No description provided for @diagInputMouse.
  ///
  /// In en, this message translates to:
  /// **'Mouse'**
  String get diagInputMouse;

  /// No description provided for @diagInputTrackpad.
  ///
  /// In en, this message translates to:
  /// **'Trackpad'**
  String get diagInputTrackpad;

  /// No description provided for @diagPressure.
  ///
  /// In en, this message translates to:
  /// **'Pressure ({tag}): {value}'**
  String diagPressure(String tag, String value);

  /// No description provided for @diagStrokes.
  ///
  /// In en, this message translates to:
  /// **'Strokes: {count}'**
  String diagStrokes(int count);

  /// No description provided for @diagPoints.
  ///
  /// In en, this message translates to:
  /// **'Pts: {raw}→{committed}'**
  String diagPoints(int raw, int committed);

  /// No description provided for @diagRejectedTouches.
  ///
  /// In en, this message translates to:
  /// **'Ignored touch: {count}'**
  String diagRejectedTouches(int count);

  /// No description provided for @objectTextPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'Text...'**
  String get objectTextPlaceholder;

  /// No description provided for @objectTextHint.
  ///
  /// In en, this message translates to:
  /// **'Type text...'**
  String get objectTextHint;

  /// No description provided for @objectStickyHint.
  ///
  /// In en, this message translates to:
  /// **'Quick note...'**
  String get objectStickyHint;

  /// No description provided for @objectFontDecrease.
  ///
  /// In en, this message translates to:
  /// **'Decrease font size'**
  String get objectFontDecrease;

  /// No description provided for @objectFontIncrease.
  ///
  /// In en, this message translates to:
  /// **'Increase font size'**
  String get objectFontIncrease;

  /// No description provided for @objectBold.
  ///
  /// In en, this message translates to:
  /// **'Bold'**
  String get objectBold;

  /// No description provided for @objectItalic.
  ///
  /// In en, this message translates to:
  /// **'Italic'**
  String get objectItalic;

  /// No description provided for @objectAlignLeft.
  ///
  /// In en, this message translates to:
  /// **'Align left'**
  String get objectAlignLeft;

  /// No description provided for @objectAlignCenter.
  ///
  /// In en, this message translates to:
  /// **'Align center'**
  String get objectAlignCenter;

  /// No description provided for @objectAlignRight.
  ///
  /// In en, this message translates to:
  /// **'Align right'**
  String get objectAlignRight;

  /// No description provided for @objectFontMinus.
  ///
  /// In en, this message translates to:
  /// **'Font -'**
  String get objectFontMinus;

  /// No description provided for @objectFontPlus.
  ///
  /// In en, this message translates to:
  /// **'Font +'**
  String get objectFontPlus;

  /// No description provided for @objectAutoAdaptive.
  ///
  /// In en, this message translates to:
  /// **'Auto (adaptive to paper)'**
  String get objectAutoAdaptive;

  /// No description provided for @objectBorderThinner.
  ///
  /// In en, this message translates to:
  /// **'Thinner border'**
  String get objectBorderThinner;

  /// No description provided for @objectBorderThicker.
  ///
  /// In en, this message translates to:
  /// **'Thicker border'**
  String get objectBorderThicker;

  /// No description provided for @objectLock.
  ///
  /// In en, this message translates to:
  /// **'Lock object'**
  String get objectLock;

  /// No description provided for @objectUnlock.
  ///
  /// In en, this message translates to:
  /// **'Unlock object'**
  String get objectUnlock;

  /// No description provided for @objectDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete object'**
  String get objectDelete;

  /// Tooltip for bringing a selected page object in front of overlapping objects
  ///
  /// In en, this message translates to:
  /// **'Bring to front'**
  String get objectBringToFront;

  /// Tooltip for sending a selected page object behind overlapping objects
  ///
  /// In en, this message translates to:
  /// **'Send to back'**
  String get objectSendToBack;

  /// Tooltip for opening the text color picker on a selected text box
  ///
  /// In en, this message translates to:
  /// **'Text color'**
  String get objectTextColor;

  /// No description provided for @sidebarTabThumbnails.
  ///
  /// In en, this message translates to:
  /// **'Pages'**
  String get sidebarTabThumbnails;

  /// No description provided for @sidebarTabOutline.
  ///
  /// In en, this message translates to:
  /// **'Outline'**
  String get sidebarTabOutline;

  /// No description provided for @sidebarTabBookmarks.
  ///
  /// In en, this message translates to:
  /// **'Bookmarks'**
  String get sidebarTabBookmarks;

  /// No description provided for @sidebarReorderTooltip.
  ///
  /// In en, this message translates to:
  /// **'Drag to reorder page'**
  String get sidebarReorderTooltip;

  /// No description provided for @outlineSectionManual.
  ///
  /// In en, this message translates to:
  /// **'Manual outline'**
  String get outlineSectionManual;

  /// No description provided for @outlineSectionPdf.
  ///
  /// In en, this message translates to:
  /// **'PDF table of contents'**
  String get outlineSectionPdf;

  /// No description provided for @outlineSetCurrentHeadingBtn.
  ///
  /// In en, this message translates to:
  /// **'Edit page {page} heading'**
  String outlineSetCurrentHeadingBtn(int page);

  /// No description provided for @outlineAddCurrentHeadingBtn.
  ///
  /// In en, this message translates to:
  /// **'Add heading for page {page}'**
  String outlineAddCurrentHeadingBtn(int page);

  /// No description provided for @outlineEmptyState.
  ///
  /// In en, this message translates to:
  /// **'No outline headings or PDF bookmarks yet.\nAdd a heading to any page to build a quick table of contents.'**
  String get outlineEmptyState;

  /// No description provided for @outlineDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Page {page} outline heading'**
  String outlineDialogTitle(int page);

  /// No description provided for @outlineDialogHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. Chapter 2 — Thermodynamics'**
  String get outlineDialogHint;

  /// No description provided for @outlineRemoveBtn.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get outlineRemoveBtn;

  /// No description provided for @pageMenuEditOutlineTitle.
  ///
  /// In en, this message translates to:
  /// **'Set outline heading…'**
  String get pageMenuEditOutlineTitle;

  /// No description provided for @pageMenuGoToPage.
  ///
  /// In en, this message translates to:
  /// **'Go to page… (Ctrl+G)'**
  String get pageMenuGoToPage;

  /// No description provided for @jumpToPageTitle.
  ///
  /// In en, this message translates to:
  /// **'Go to page'**
  String get jumpToPageTitle;

  /// No description provided for @jumpToPageLabel.
  ///
  /// In en, this message translates to:
  /// **'Page number (1–{total})'**
  String jumpToPageLabel(int total);

  /// No description provided for @jumpToPageInvalidError.
  ///
  /// In en, this message translates to:
  /// **'Enter a page number between 1 and {total}'**
  String jumpToPageInvalidError(int total);

  /// No description provided for @jumpToPageConfirm.
  ///
  /// In en, this message translates to:
  /// **'Go'**
  String get jumpToPageConfirm;

  /// No description provided for @toolbarGoToPageTooltip.
  ///
  /// In en, this message translates to:
  /// **'Go to page… (Ctrl+G)'**
  String get toolbarGoToPageTooltip;

  /// No description provided for @toolbarSearchTooltip.
  ///
  /// In en, this message translates to:
  /// **'Search in notebook (Ctrl+F)'**
  String get toolbarSearchTooltip;

  /// No description provided for @searchNotebookHint.
  ///
  /// In en, this message translates to:
  /// **'Search titles, text, notes, PDF…'**
  String get searchNotebookHint;

  /// No description provided for @searchResultsCount.
  ///
  /// In en, this message translates to:
  /// **'{current} / {total}'**
  String searchResultsCount(int current, int total);

  /// No description provided for @searchNoResults.
  ///
  /// In en, this message translates to:
  /// **'No matches found'**
  String get searchNoResults;

  /// No description provided for @searchPreviousTooltip.
  ///
  /// In en, this message translates to:
  /// **'Previous match'**
  String get searchPreviousTooltip;

  /// No description provided for @searchNextTooltip.
  ///
  /// In en, this message translates to:
  /// **'Next match'**
  String get searchNextTooltip;

  /// No description provided for @searchCloseTooltip.
  ///
  /// In en, this message translates to:
  /// **'Close search (Esc)'**
  String get searchCloseTooltip;

  /// No description provided for @searchMatchKindOutline.
  ///
  /// In en, this message translates to:
  /// **'Outline'**
  String get searchMatchKindOutline;

  /// No description provided for @searchMatchKindText.
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get searchMatchKindText;

  /// No description provided for @searchMatchKindSticky.
  ///
  /// In en, this message translates to:
  /// **'Note'**
  String get searchMatchKindSticky;

  /// No description provided for @searchMatchKindPdf.
  ///
  /// In en, this message translates to:
  /// **'PDF'**
  String get searchMatchKindPdf;

  /// No description provided for @searchPageBadge.
  ///
  /// In en, this message translates to:
  /// **'p. {page}'**
  String searchPageBadge(int page);

  /// No description provided for @pdfReadingFilterLabel.
  ///
  /// In en, this message translates to:
  /// **'PDF reading filter'**
  String get pdfReadingFilterLabel;

  /// No description provided for @pdfReadingFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Screen-only — PDF exports remain original'**
  String get pdfReadingFilterHint;

  /// No description provided for @pdfFilterOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original'**
  String get pdfFilterOriginal;

  /// No description provided for @pdfFilterNight.
  ///
  /// In en, this message translates to:
  /// **'Night'**
  String get pdfFilterNight;

  /// No description provided for @pdfFilterSepia.
  ///
  /// In en, this message translates to:
  /// **'Sepia'**
  String get pdfFilterSepia;

  /// No description provided for @stickyColorYellow.
  ///
  /// In en, this message translates to:
  /// **'Yellow'**
  String get stickyColorYellow;

  /// No description provided for @stickyColorBlue.
  ///
  /// In en, this message translates to:
  /// **'Sky blue'**
  String get stickyColorBlue;

  /// No description provided for @stickyColorPink.
  ///
  /// In en, this message translates to:
  /// **'Pink'**
  String get stickyColorPink;

  /// No description provided for @penSlotTitle.
  ///
  /// In en, this message translates to:
  /// **'Pen {slot}'**
  String penSlotTitle(int slot);

  /// No description provided for @penPopoverHoldStraightLine.
  ///
  /// In en, this message translates to:
  /// **'Hold for straight line'**
  String get penPopoverHoldStraightLine;

  /// No description provided for @penPopoverHoldStraightLineTooltip.
  ///
  /// In en, this message translates to:
  /// **'Hold the stylus still at the end of a stroke to snap into a straight line or geometric shape'**
  String get penPopoverHoldStraightLineTooltip;

  /// No description provided for @penPopoverStabilizationTooltip.
  ///
  /// In en, this message translates to:
  /// **'Smooths hand tremor while drawing (0% = zero-lag raw response)'**
  String get penPopoverStabilizationTooltip;

  /// No description provided for @penPopoverColorLabel.
  ///
  /// In en, this message translates to:
  /// **'Color'**
  String get penPopoverColorLabel;

  /// No description provided for @penPopoverAddCustomColorTooltip.
  ///
  /// In en, this message translates to:
  /// **'Add custom color'**
  String get penPopoverAddCustomColorTooltip;

  /// No description provided for @penPopoverColorWheelTooltip.
  ///
  /// In en, this message translates to:
  /// **'Custom color picker'**
  String get penPopoverColorWheelTooltip;

  /// No description provided for @penPopoverRemoveCustomColorHint.
  ///
  /// In en, this message translates to:
  /// **'Long-press to remove'**
  String get penPopoverRemoveCustomColorHint;

  /// No description provided for @penPopoverDecreaseTooltip.
  ///
  /// In en, this message translates to:
  /// **'Decrease'**
  String get penPopoverDecreaseTooltip;

  /// No description provided for @penPopoverIncreaseTooltip.
  ///
  /// In en, this message translates to:
  /// **'Increase'**
  String get penPopoverIncreaseTooltip;

  /// No description provided for @highlighterPopoverTitle.
  ///
  /// In en, this message translates to:
  /// **'Highlighter'**
  String get highlighterPopoverTitle;

  /// No description provided for @highlighterPreviewSample.
  ///
  /// In en, this message translates to:
  /// **'Highlight your notes'**
  String get highlighterPreviewSample;

  /// No description provided for @toolbarHighlighterTooltip.
  ///
  /// In en, this message translates to:
  /// **'Highlighter — tap again for options'**
  String get toolbarHighlighterTooltip;

  /// No description provided for @colorPickerTitle.
  ///
  /// In en, this message translates to:
  /// **'Custom Color'**
  String get colorPickerTitle;

  /// No description provided for @colorPickerHexLabel.
  ///
  /// In en, this message translates to:
  /// **'Hex'**
  String get colorPickerHexLabel;

  /// No description provided for @colorPickerSaveToPalette.
  ///
  /// In en, this message translates to:
  /// **'Save & Apply'**
  String get colorPickerSaveToPalette;

  /// No description provided for @colorPickerApply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get colorPickerApply;

  /// No description provided for @shapeLine.
  ///
  /// In en, this message translates to:
  /// **'Line'**
  String get shapeLine;

  /// No description provided for @shapeParabola.
  ///
  /// In en, this message translates to:
  /// **'Parabola'**
  String get shapeParabola;

  /// No description provided for @shapeRoundedRect.
  ///
  /// In en, this message translates to:
  /// **'Rounded Rect'**
  String get shapeRoundedRect;

  /// No description provided for @shapeRightTriangle.
  ///
  /// In en, this message translates to:
  /// **'Right Triangle'**
  String get shapeRightTriangle;

  /// No description provided for @shapePentagon.
  ///
  /// In en, this message translates to:
  /// **'Pentagon'**
  String get shapePentagon;

  /// No description provided for @shapeHexagon.
  ///
  /// In en, this message translates to:
  /// **'Hexagon'**
  String get shapeHexagon;

  /// No description provided for @shapeCartesianAxes.
  ///
  /// In en, this message translates to:
  /// **'Axes (L)'**
  String get shapeCartesianAxes;

  /// No description provided for @shapeCuboid.
  ///
  /// In en, this message translates to:
  /// **'Cuboid'**
  String get shapeCuboid;

  /// No description provided for @shapeSquarePyramid.
  ///
  /// In en, this message translates to:
  /// **'Square Pyramid'**
  String get shapeSquarePyramid;

  /// No description provided for @shapeTriangularPrism.
  ///
  /// In en, this message translates to:
  /// **'Triangular Prism'**
  String get shapeTriangularPrism;

  /// No description provided for @shapeSphere.
  ///
  /// In en, this message translates to:
  /// **'Sphere'**
  String get shapeSphere;

  /// No description provided for @shapeCone.
  ///
  /// In en, this message translates to:
  /// **'Cone'**
  String get shapeCone;

  /// No description provided for @shapeCylinder.
  ///
  /// In en, this message translates to:
  /// **'Cylinder'**
  String get shapeCylinder;

  /// No description provided for @shapeHollowCylinder.
  ///
  /// In en, this message translates to:
  /// **'Hollow Cylinder'**
  String get shapeHollowCylinder;

  /// No description provided for @shapeParaboloid.
  ///
  /// In en, this message translates to:
  /// **'Paraboloid'**
  String get shapeParaboloid;

  /// No description provided for @shapeFrustum.
  ///
  /// In en, this message translates to:
  /// **'Frustum'**
  String get shapeFrustum;

  /// No description provided for @shapePage2D.
  ///
  /// In en, this message translates to:
  /// **'2D Shapes'**
  String get shapePage2D;

  /// No description provided for @shapePage3D.
  ///
  /// In en, this message translates to:
  /// **'3D STEM'**
  String get shapePage3D;

  /// No description provided for @shapePopoverBorderStyle.
  ///
  /// In en, this message translates to:
  /// **'Border style'**
  String get shapePopoverBorderStyle;

  /// No description provided for @shapePopoverFillColor.
  ///
  /// In en, this message translates to:
  /// **'Fill color'**
  String get shapePopoverFillColor;

  /// No description provided for @shapePopoverNoFill.
  ///
  /// In en, this message translates to:
  /// **'No fill'**
  String get shapePopoverNoFill;

  /// No description provided for @shapeBarBorderColor.
  ///
  /// In en, this message translates to:
  /// **'Border color'**
  String get shapeBarBorderColor;

  /// No description provided for @shapeBarDuplicate.
  ///
  /// In en, this message translates to:
  /// **'Duplicate'**
  String get shapeBarDuplicate;

  /// No description provided for @shapeBarBorderStyle.
  ///
  /// In en, this message translates to:
  /// **'Border style: {style}'**
  String shapeBarBorderStyle(String style);

  /// No description provided for @shapeBarBorderWidth.
  ///
  /// In en, this message translates to:
  /// **'Border width'**
  String get shapeBarBorderWidth;

  /// No description provided for @shapeBarFillColor.
  ///
  /// In en, this message translates to:
  /// **'Fill color'**
  String get shapeBarFillColor;

  /// No description provided for @shapeBarRotateTooltip.
  ///
  /// In en, this message translates to:
  /// **'Drag to rotate (snaps at 15°)'**
  String get shapeBarRotateTooltip;

  /// No description provided for @templateEngineeringGrid.
  ///
  /// In en, this message translates to:
  /// **'Engineering 5×5'**
  String get templateEngineeringGrid;

  /// No description provided for @templateIsometric.
  ///
  /// In en, this message translates to:
  /// **'Isometric'**
  String get templateIsometric;

  /// No description provided for @templateCornell.
  ///
  /// In en, this message translates to:
  /// **'Cornell Notes'**
  String get templateCornell;

  /// No description provided for @createNotebookPageSize.
  ///
  /// In en, this message translates to:
  /// **'Page size'**
  String get createNotebookPageSize;

  /// No description provided for @createNotebookOrientation.
  ///
  /// In en, this message translates to:
  /// **'Orientation'**
  String get createNotebookOrientation;

  /// No description provided for @pageSizeA4.
  ///
  /// In en, this message translates to:
  /// **'A4'**
  String get pageSizeA4;

  /// No description provided for @pageSizeA5.
  ///
  /// In en, this message translates to:
  /// **'A5'**
  String get pageSizeA5;

  /// No description provided for @pageSizeUsLetter.
  ///
  /// In en, this message translates to:
  /// **'US Letter'**
  String get pageSizeUsLetter;

  /// No description provided for @pageSizeWidescreen.
  ///
  /// In en, this message translates to:
  /// **'16:9'**
  String get pageSizeWidescreen;

  /// No description provided for @pageOrientationPortrait.
  ///
  /// In en, this message translates to:
  /// **'Portrait'**
  String get pageOrientationPortrait;

  /// No description provided for @pageOrientationLandscape.
  ///
  /// In en, this message translates to:
  /// **'Landscape'**
  String get pageOrientationLandscape;

  /// No description provided for @libraryViewGridTooltip.
  ///
  /// In en, this message translates to:
  /// **'Grid view'**
  String get libraryViewGridTooltip;

  /// No description provided for @libraryViewListTooltip.
  ///
  /// In en, this message translates to:
  /// **'List view'**
  String get libraryViewListTooltip;

  /// No description provided for @libraryKeepFoldersOnTop.
  ///
  /// In en, this message translates to:
  /// **'Keep folders on top'**
  String get libraryKeepFoldersOnTop;

  /// No description provided for @librarySectionPinned.
  ///
  /// In en, this message translates to:
  /// **'Pinned'**
  String get librarySectionPinned;

  /// No description provided for @librarySectionNotebooks.
  ///
  /// In en, this message translates to:
  /// **'Notebooks'**
  String get librarySectionNotebooks;

  /// No description provided for @notebookCardPin.
  ///
  /// In en, this message translates to:
  /// **'Pin to top'**
  String get notebookCardPin;

  /// No description provided for @notebookCardUnpin.
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get notebookCardUnpin;

  /// No description provided for @notebookCardPinnedTooltip.
  ///
  /// In en, this message translates to:
  /// **'Pinned notebook'**
  String get notebookCardPinnedTooltip;

  /// No description provided for @toolbarShortcutsTooltip.
  ///
  /// In en, this message translates to:
  /// **'Keyboard shortcuts (?)'**
  String get toolbarShortcutsTooltip;

  /// No description provided for @shortcutsDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Keyboard Shortcuts'**
  String get shortcutsDialogTitle;

  /// No description provided for @shortcutsDialogSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Single-key shortcuts pause automatically while typing in text boxes or search.'**
  String get shortcutsDialogSubtitle;

  /// No description provided for @shortcutsSectionTools.
  ///
  /// In en, this message translates to:
  /// **'Tools'**
  String get shortcutsSectionTools;

  /// No description provided for @shortcutsSectionNavigationZoom.
  ///
  /// In en, this message translates to:
  /// **'Navigation & Zoom'**
  String get shortcutsSectionNavigationZoom;

  /// No description provided for @shortcutsSectionEditingView.
  ///
  /// In en, this message translates to:
  /// **'Editing & View'**
  String get shortcutsSectionEditingView;

  /// No description provided for @shortcutPenSlots.
  ///
  /// In en, this message translates to:
  /// **'Select Pen Slot 1 / 2 / 3'**
  String get shortcutPenSlots;

  /// No description provided for @shortcutHighlighter.
  ///
  /// In en, this message translates to:
  /// **'Highlighter'**
  String get shortcutHighlighter;

  /// No description provided for @shortcutEraser.
  ///
  /// In en, this message translates to:
  /// **'Eraser'**
  String get shortcutEraser;

  /// No description provided for @shortcutLasso.
  ///
  /// In en, this message translates to:
  /// **'Lasso selection'**
  String get shortcutLasso;

  /// No description provided for @shortcutShapes.
  ///
  /// In en, this message translates to:
  /// **'Shapes tool'**
  String get shortcutShapes;

  /// No description provided for @shortcutTextBox.
  ///
  /// In en, this message translates to:
  /// **'Text Box'**
  String get shortcutTextBox;

  /// No description provided for @shortcutSearch.
  ///
  /// In en, this message translates to:
  /// **'Search in notebook'**
  String get shortcutSearch;

  /// No description provided for @shortcutGoToPage.
  ///
  /// In en, this message translates to:
  /// **'Jump to page'**
  String get shortcutGoToPage;

  /// No description provided for @shortcutZoomIn.
  ///
  /// In en, this message translates to:
  /// **'Zoom in'**
  String get shortcutZoomIn;

  /// No description provided for @shortcutZoomOut.
  ///
  /// In en, this message translates to:
  /// **'Zoom out'**
  String get shortcutZoomOut;

  /// No description provided for @shortcutZoomReset.
  ///
  /// In en, this message translates to:
  /// **'Reset zoom (100% / fit)'**
  String get shortcutZoomReset;

  /// No description provided for @shortcutUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get shortcutUndo;

  /// No description provided for @shortcutRedo.
  ///
  /// In en, this message translates to:
  /// **'Redo'**
  String get shortcutRedo;

  /// No description provided for @shortcutCopyCutPaste.
  ///
  /// In en, this message translates to:
  /// **'Copy / Cut / Paste selection'**
  String get shortcutCopyCutPaste;

  /// No description provided for @shortcutDeleteSelection.
  ///
  /// In en, this message translates to:
  /// **'Delete selection'**
  String get shortcutDeleteSelection;

  /// No description provided for @shortcutFullscreenZen.
  ///
  /// In en, this message translates to:
  /// **'Toggle fullscreen / Zen toolbar'**
  String get shortcutFullscreenZen;

  /// No description provided for @shortcutHelpDialog.
  ///
  /// In en, this message translates to:
  /// **'Show keyboard shortcuts'**
  String get shortcutHelpDialog;

  /// No description provided for @editorExitZenTooltip.
  ///
  /// In en, this message translates to:
  /// **'Exit Zen mode (F11)'**
  String get editorExitZenTooltip;

  /// No description provided for @toolbarInsertSpace.
  ///
  /// In en, this message translates to:
  /// **'Space'**
  String get toolbarInsertSpace;

  /// No description provided for @toolbarInsertSpaceTooltip.
  ///
  /// In en, this message translates to:
  /// **'Insert or compact vertical space (I)'**
  String get toolbarInsertSpaceTooltip;

  /// No description provided for @shortcutInsertSpace.
  ///
  /// In en, this message translates to:
  /// **'Insert vertical space'**
  String get shortcutInsertSpace;

  /// No description provided for @spaceCutDeltaLabel.
  ///
  /// In en, this message translates to:
  /// **'{delta} pt'**
  String spaceCutDeltaLabel(String delta);

  /// No description provided for @toolbarGeometryTools.
  ///
  /// In en, this message translates to:
  /// **'Ruler'**
  String get toolbarGeometryTools;

  /// No description provided for @toolbarGeometryToolsTooltip.
  ///
  /// In en, this message translates to:
  /// **'Virtual ruler, set squares & protractor (R)'**
  String get toolbarGeometryToolsTooltip;

  /// No description provided for @geometryToolRuler.
  ///
  /// In en, this message translates to:
  /// **'Ruler'**
  String get geometryToolRuler;

  /// No description provided for @geometryToolSetSquare45.
  ///
  /// In en, this message translates to:
  /// **'45° Square'**
  String get geometryToolSetSquare45;

  /// No description provided for @geometryToolSetSquare3060.
  ///
  /// In en, this message translates to:
  /// **'30°/60° Square'**
  String get geometryToolSetSquare3060;

  /// No description provided for @geometryToolProtractor.
  ///
  /// In en, this message translates to:
  /// **'Protractor'**
  String get geometryToolProtractor;

  /// No description provided for @geometryToolRotate45.
  ///
  /// In en, this message translates to:
  /// **'+45°'**
  String get geometryToolRotate45;

  /// No description provided for @geometryToolRotate90.
  ///
  /// In en, this message translates to:
  /// **'+90°'**
  String get geometryToolRotate90;

  /// No description provided for @geometryToolRotate45Tooltip.
  ///
  /// In en, this message translates to:
  /// **'Rotate +45°'**
  String get geometryToolRotate45Tooltip;

  /// No description provided for @geometryToolRotate90Tooltip.
  ///
  /// In en, this message translates to:
  /// **'Rotate +90°'**
  String get geometryToolRotate90Tooltip;

  /// No description provided for @geometryToolRotateHandleTooltip.
  ///
  /// In en, this message translates to:
  /// **'Drag to rotate (snaps to 0°/45°/90°)'**
  String get geometryToolRotateHandleTooltip;

  /// No description provided for @geometryToolHideTooltip.
  ///
  /// In en, this message translates to:
  /// **'Hide geometry tool (R)'**
  String get geometryToolHideTooltip;

  /// No description provided for @shortcutGeometryTool.
  ///
  /// In en, this message translates to:
  /// **'Toggle virtual ruler & geometry tools'**
  String get shortcutGeometryTool;

  /// No description provided for @geometryReadoutCm.
  ///
  /// In en, this message translates to:
  /// **'{value} cm'**
  String geometryReadoutCm(String value);

  /// No description provided for @geometryReadoutDeg.
  ///
  /// In en, this message translates to:
  /// **'{value}°'**
  String geometryReadoutDeg(String value);

  /// No description provided for @createNotebookTypeLabel.
  ///
  /// In en, this message translates to:
  /// **'Document type'**
  String get createNotebookTypeLabel;

  /// No description provided for @notebookTypeStandard.
  ///
  /// In en, this message translates to:
  /// **'Notebook'**
  String get notebookTypeStandard;

  /// No description provided for @notebookTypeWhiteboard.
  ///
  /// In en, this message translates to:
  /// **'Infinite Whiteboard'**
  String get notebookTypeWhiteboard;

  /// No description provided for @whiteboardBadge.
  ///
  /// In en, this message translates to:
  /// **'Whiteboard'**
  String get whiteboardBadge;

  /// No description provided for @whiteboardCanvasHint.
  ///
  /// In en, this message translates to:
  /// **'Unbounded 2D canvas — pan & zoom freely (15%–500%)'**
  String get whiteboardCanvasHint;

  /// No description provided for @whiteboardFitToContent.
  ///
  /// In en, this message translates to:
  /// **'Fit to content'**
  String get whiteboardFitToContent;

  /// No description provided for @whiteboardFitToContentTooltip.
  ///
  /// In en, this message translates to:
  /// **'Fit all content in view (F)'**
  String get whiteboardFitToContentTooltip;

  /// No description provided for @whiteboardToggleMinimap.
  ///
  /// In en, this message translates to:
  /// **'Minimap'**
  String get whiteboardToggleMinimap;

  /// No description provided for @whiteboardToggleMinimapTooltip.
  ///
  /// In en, this message translates to:
  /// **'Show/hide minimap (M)'**
  String get whiteboardToggleMinimapTooltip;

  /// No description provided for @whiteboardMinimapTitle.
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get whiteboardMinimapTitle;

  /// No description provided for @shortcutFitToContent.
  ///
  /// In en, this message translates to:
  /// **'Fit whiteboard to content'**
  String get shortcutFitToContent;

  /// No description provided for @shortcutToggleMinimap.
  ///
  /// In en, this message translates to:
  /// **'Toggle whiteboard minimap'**
  String get shortcutToggleMinimap;

  /// No description provided for @toolbarEquation.
  ///
  /// In en, this message translates to:
  /// **'Equation'**
  String get toolbarEquation;

  /// No description provided for @toolbarEquationTooltip.
  ///
  /// In en, this message translates to:
  /// **'Insert LaTeX equation (Q)'**
  String get toolbarEquationTooltip;

  /// No description provided for @toolbarStudyTape.
  ///
  /// In en, this message translates to:
  /// **'Tape'**
  String get toolbarStudyTape;

  /// No description provided for @toolbarStudyTapeTooltip.
  ///
  /// In en, this message translates to:
  /// **'Study Tape — tap to cover and reveal notes (K)'**
  String get toolbarStudyTapeTooltip;

  /// No description provided for @equationDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'LaTeX Equation'**
  String get equationDialogTitle;

  /// No description provided for @equationDialogEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit LaTeX Equation'**
  String get equationDialogEditTitle;

  /// No description provided for @equationDialogInputLabel.
  ///
  /// In en, this message translates to:
  /// **'LaTeX expression'**
  String get equationDialogInputLabel;

  /// No description provided for @equationDialogInputHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}'**
  String get equationDialogInputHint;

  /// No description provided for @equationDialogPreviewLabel.
  ///
  /// In en, this message translates to:
  /// **'Live preview'**
  String get equationDialogPreviewLabel;

  /// No description provided for @equationDialogPreviewEmpty.
  ///
  /// In en, this message translates to:
  /// **'Type a LaTeX formula or tap a symbol chip below'**
  String get equationDialogPreviewEmpty;

  /// No description provided for @equationDialogQuickSymbols.
  ///
  /// In en, this message translates to:
  /// **'STEM symbols'**
  String get equationDialogQuickSymbols;

  /// No description provided for @equationDialogFontSize.
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get equationDialogFontSize;

  /// No description provided for @equationDialogColor.
  ///
  /// In en, this message translates to:
  /// **'Color'**
  String get equationDialogColor;

  /// No description provided for @equationDialogInsert.
  ///
  /// In en, this message translates to:
  /// **'Insert'**
  String get equationDialogInsert;

  /// No description provided for @objectEditEquation.
  ///
  /// In en, this message translates to:
  /// **'Edit LaTeX'**
  String get objectEditEquation;

  /// No description provided for @studyTapeShowAll.
  ///
  /// In en, this message translates to:
  /// **'Show all tape'**
  String get studyTapeShowAll;

  /// No description provided for @studyTapeHideAll.
  ///
  /// In en, this message translates to:
  /// **'Hide all tape'**
  String get studyTapeHideAll;

  /// No description provided for @studyTapeRevealTooltip.
  ///
  /// In en, this message translates to:
  /// **'Tap to reveal'**
  String get studyTapeRevealTooltip;

  /// No description provided for @studyTapeHideTooltip.
  ///
  /// In en, this message translates to:
  /// **'Tap to hide'**
  String get studyTapeHideTooltip;

  /// No description provided for @shortcutEquation.
  ///
  /// In en, this message translates to:
  /// **'Insert LaTeX equation'**
  String get shortcutEquation;

  /// No description provided for @shortcutStudyTape.
  ///
  /// In en, this message translates to:
  /// **'Study Tape tool'**
  String get shortcutStudyTape;

  /// No description provided for @shapeSectionStem.
  ///
  /// In en, this message translates to:
  /// **'STEM Shapes'**
  String get shapeSectionStem;

  /// No description provided for @shapeVector.
  ///
  /// In en, this message translates to:
  /// **'Vector'**
  String get shapeVector;

  /// No description provided for @shapeCurlyBracket.
  ///
  /// In en, this message translates to:
  /// **'Curly Bracket'**
  String get shapeCurlyBracket;

  /// No description provided for @shapePolyline.
  ///
  /// In en, this message translates to:
  /// **'Polyline'**
  String get shapePolyline;

  /// No description provided for @shapeAxesFourQuadrant.
  ///
  /// In en, this message translates to:
  /// **'4 Quadrants'**
  String get shapeAxesFourQuadrant;

  /// No description provided for @shapeAxesFirstQuadrant.
  ///
  /// In en, this message translates to:
  /// **'1st Quadrant'**
  String get shapeAxesFirstQuadrant;

  /// No description provided for @shapeBracketLeft.
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get shapeBracketLeft;

  /// No description provided for @shapeBracketRight.
  ///
  /// In en, this message translates to:
  /// **'Right'**
  String get shapeBracketRight;

  /// No description provided for @shapeBracketTop.
  ///
  /// In en, this message translates to:
  /// **'Top'**
  String get shapeBracketTop;

  /// No description provided for @shapeBracketBottom.
  ///
  /// In en, this message translates to:
  /// **'Bottom'**
  String get shapeBracketBottom;

  /// No description provided for @shapePolylineOpen.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get shapePolylineOpen;

  /// No description provided for @shapePolylineClosed.
  ///
  /// In en, this message translates to:
  /// **'Closed'**
  String get shapePolylineClosed;

  /// No description provided for @polylineHintStatus.
  ///
  /// In en, this message translates to:
  /// **'Tap to add vertices ({count}) • Double-tap or Enter to finish'**
  String polylineHintStatus(int count);

  /// No description provided for @polylineConfirmAction.
  ///
  /// In en, this message translates to:
  /// **'Finish'**
  String get polylineConfirmAction;

  /// No description provided for @polylineCloseLoopAction.
  ///
  /// In en, this message translates to:
  /// **'Close shape'**
  String get polylineCloseLoopAction;

  /// No description provided for @polylineUndoVertexAction.
  ///
  /// In en, this message translates to:
  /// **'Undo point'**
  String get polylineUndoVertexAction;

  /// No description provided for @exportPdfPageRangeLabel.
  ///
  /// In en, this message translates to:
  /// **'Page range'**
  String get exportPdfPageRangeLabel;

  /// No description provided for @exportPdfRangeAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get exportPdfRangeAll;

  /// No description provided for @exportPdfRangeCurrent.
  ///
  /// In en, this message translates to:
  /// **'Current ({page})'**
  String exportPdfRangeCurrent(int page);

  /// No description provided for @exportPdfRangeBookmarked.
  ///
  /// In en, this message translates to:
  /// **'Bookmarked ({count})'**
  String exportPdfRangeBookmarked(int count);

  /// No description provided for @exportPdfRangeCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get exportPdfRangeCustom;

  /// No description provided for @exportPdfRangeCustomHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. 1-3, 5, 8'**
  String get exportPdfRangeCustomHint;

  /// No description provided for @exportPdfRangeCustomInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter valid pages between 1 and {maxPage}'**
  String exportPdfRangeCustomInvalid(int maxPage);

  /// No description provided for @exportPdfStudyTapeLabel.
  ///
  /// In en, this message translates to:
  /// **'Study Tape'**
  String get exportPdfStudyTapeLabel;

  /// No description provided for @exportPdfStudyTapeCurrent.
  ///
  /// In en, this message translates to:
  /// **'Current state'**
  String get exportPdfStudyTapeCurrent;

  /// No description provided for @exportPdfStudyTapeHidden.
  ///
  /// In en, this message translates to:
  /// **'All hidden (worksheet)'**
  String get exportPdfStudyTapeHidden;

  /// No description provided for @exportPdfStudyTapeRevealed.
  ///
  /// In en, this message translates to:
  /// **'All revealed'**
  String get exportPdfStudyTapeRevealed;

  /// No description provided for @exportPdfStudyTapeExclude.
  ///
  /// In en, this message translates to:
  /// **'Exclude tape'**
  String get exportPdfStudyTapeExclude;

  /// No description provided for @exportPdfWhiteboardTiling.
  ///
  /// In en, this message translates to:
  /// **'Multi-page A4 tiling'**
  String get exportPdfWhiteboardTiling;

  /// No description provided for @exportPdfWhiteboardTilingSub.
  ///
  /// In en, this message translates to:
  /// **'Split large whiteboards across printable A4 tiles, skipping empty areas'**
  String get exportPdfWhiteboardTilingSub;

  /// No description provided for @exportPdfRasterize.
  ///
  /// In en, this message translates to:
  /// **'Rasterized PDF (compatibility)'**
  String get exportPdfRasterize;

  /// No description provided for @exportPdfRasterizeSub.
  ///
  /// In en, this message translates to:
  /// **'Render pages as high-DPI images for legacy printers and PDF viewers'**
  String get exportPdfRasterizeSub;

  /// No description provided for @librarySelectModeTooltip.
  ///
  /// In en, this message translates to:
  /// **'Select notebooks'**
  String get librarySelectModeTooltip;

  /// No description provided for @librarySelectModeLabel.
  ///
  /// In en, this message translates to:
  /// **'Select'**
  String get librarySelectModeLabel;

  /// No description provided for @librarySelectedCount.
  ///
  /// In en, this message translates to:
  /// **'{count} selected'**
  String librarySelectedCount(int count);

  /// No description provided for @librarySelectAll.
  ///
  /// In en, this message translates to:
  /// **'Select all'**
  String get librarySelectAll;

  /// No description provided for @libraryClearSelection.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get libraryClearSelection;

  /// No description provided for @libraryBulkExportPdf.
  ///
  /// In en, this message translates to:
  /// **'Bulk Export PDF'**
  String get libraryBulkExportPdf;

  /// No description provided for @libraryBulkExportSummary.
  ///
  /// In en, this message translates to:
  /// **'Export {count} selected notebooks to a folder'**
  String libraryBulkExportSummary(int count);

  /// No description provided for @libraryBulkExportPickFolder.
  ///
  /// In en, this message translates to:
  /// **'Choose folder'**
  String get libraryBulkExportPickFolder;

  /// No description provided for @libraryBulkExportProgressTitle.
  ///
  /// In en, this message translates to:
  /// **'Exporting notebooks…'**
  String get libraryBulkExportProgressTitle;

  /// No description provided for @libraryBulkExportProgressDetail.
  ///
  /// In en, this message translates to:
  /// **'{completed} of {total}: {title}'**
  String libraryBulkExportProgressDetail(
    int completed,
    int total,
    String title,
  );

  /// No description provided for @libraryBulkExportDoneMessage.
  ///
  /// In en, this message translates to:
  /// **'Exported {count} PDF files to {folder}'**
  String libraryBulkExportDoneMessage(int count, String folder);

  /// No description provided for @libraryBulkExportPartialMessage.
  ///
  /// In en, this message translates to:
  /// **'Exported {succeeded} PDFs ({failed} failed)'**
  String libraryBulkExportPartialMessage(int succeeded, int failed);

  /// No description provided for @settingsStylusGesturesSection.
  ///
  /// In en, this message translates to:
  /// **'Stylus & Touch Gestures'**
  String get settingsStylusGesturesSection;

  /// No description provided for @settingsStylusGesturesHint.
  ///
  /// In en, this message translates to:
  /// **'Optimize stylus barrel buttons, palm rejection, and quick touch gestures'**
  String get settingsStylusGesturesHint;

  /// No description provided for @settingsStylusSideButtonLabel.
  ///
  /// In en, this message translates to:
  /// **'Stylus side button'**
  String get settingsStylusSideButtonLabel;

  /// No description provided for @settingsStylusSideButtonNone.
  ///
  /// In en, this message translates to:
  /// **'Disabled'**
  String get settingsStylusSideButtonNone;

  /// No description provided for @settingsStylusSideButtonEraser.
  ///
  /// In en, this message translates to:
  /// **'Hold to Erase'**
  String get settingsStylusSideButtonEraser;

  /// No description provided for @settingsStylusSideButtonLasso.
  ///
  /// In en, this message translates to:
  /// **'Hold to Lasso'**
  String get settingsStylusSideButtonLasso;

  /// No description provided for @settingsPalmCooldownLabel.
  ///
  /// In en, this message translates to:
  /// **'Palm rejection cooldown'**
  String get settingsPalmCooldownLabel;

  /// No description provided for @settingsPalmCooldownHint.
  ///
  /// In en, this message translates to:
  /// **'Ignore accidental touch input briefly after lifting or hovering the stylus'**
  String get settingsPalmCooldownHint;

  /// No description provided for @settingsPalmCooldownOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get settingsPalmCooldownOff;

  /// No description provided for @settingsPalmCooldownMsValue.
  ///
  /// In en, this message translates to:
  /// **'{ms} ms'**
  String settingsPalmCooldownMsValue(int ms);

  /// No description provided for @settingsMultiFingerUndoRedoTitle.
  ///
  /// In en, this message translates to:
  /// **'2-finger tap Undo / 3-finger tap Redo'**
  String get settingsMultiFingerUndoRedoTitle;

  /// No description provided for @settingsMultiFingerUndoRedoSub.
  ///
  /// In en, this message translates to:
  /// **'Tap with 2 or 3 fingers to undo or redo without affecting pinch-zoom (paused in Read-Only)'**
  String get settingsMultiFingerUndoRedoSub;

  /// No description provided for @stylusLatchEraserBadge.
  ///
  /// In en, this message translates to:
  /// **'Eraser (side button)'**
  String get stylusLatchEraserBadge;

  /// No description provided for @stylusLatchLassoBadge.
  ///
  /// In en, this message translates to:
  /// **'Lasso (side button)'**
  String get stylusLatchLassoBadge;

  /// No description provided for @pdfPasswordDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Password-Protected PDF'**
  String get pdfPasswordDialogTitle;

  /// No description provided for @pdfPasswordDialogMessage.
  ///
  /// In en, this message translates to:
  /// **'Enter the password to unlock \"{title}\". Passwords are kept in memory only for this session.'**
  String pdfPasswordDialogMessage(String title);

  /// No description provided for @pdfPasswordFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get pdfPasswordFieldLabel;

  /// No description provided for @pdfPasswordFieldHint.
  ///
  /// In en, this message translates to:
  /// **'Enter PDF password'**
  String get pdfPasswordFieldHint;

  /// No description provided for @pdfPasswordShowTooltip.
  ///
  /// In en, this message translates to:
  /// **'Show password'**
  String get pdfPasswordShowTooltip;

  /// No description provided for @pdfPasswordHideTooltip.
  ///
  /// In en, this message translates to:
  /// **'Hide password'**
  String get pdfPasswordHideTooltip;

  /// No description provided for @pdfPasswordIncorrectError.
  ///
  /// In en, this message translates to:
  /// **'Incorrect password. Please try again.'**
  String get pdfPasswordIncorrectError;

  /// No description provided for @pdfPasswordUnlockAction.
  ///
  /// In en, this message translates to:
  /// **'Unlock'**
  String get pdfPasswordUnlockAction;

  /// No description provided for @pdfPasswordCancelledMessage.
  ///
  /// In en, this message translates to:
  /// **'PDF unlock cancelled.'**
  String get pdfPasswordCancelledMessage;

  /// No description provided for @intentImportedPdfMessage.
  ///
  /// In en, this message translates to:
  /// **'Imported PDF \"{title}\"'**
  String intentImportedPdfMessage(String title);

  /// No description provided for @intentImportedImagesMessage.
  ///
  /// In en, this message translates to:
  /// **'Imported {count} shared image(s) into a new notebook'**
  String intentImportedImagesMessage(int count);

  /// No description provided for @intentImportedImagesDefaultTitle.
  ///
  /// In en, this message translates to:
  /// **'Shared Images'**
  String get intentImportedImagesDefaultTitle;

  /// No description provided for @intentImportErrorMessage.
  ///
  /// In en, this message translates to:
  /// **'Could not import shared file: {error}'**
  String intentImportErrorMessage(String error);

  /// No description provided for @intentFileTooLargeMessage.
  ///
  /// In en, this message translates to:
  /// **'Shared file exceeds the {maxMb} MB import limit and could not be imported.'**
  String intentFileTooLargeMessage(int maxMb);

  /// No description provided for @saveStatusFailed.
  ///
  /// In en, this message translates to:
  /// **'Save failed'**
  String get saveStatusFailed;

  /// No description provided for @saveStatusRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get saveStatusRetry;

  /// No description provided for @pageCorruptRestoredMessage.
  ///
  /// In en, this message translates to:
  /// **'Page {page} ink file was corrupted and automatically restored from backup.'**
  String pageCorruptRestoredMessage(int page);

  /// No description provided for @pageCorruptQuarantinedMessage.
  ///
  /// In en, this message translates to:
  /// **'Page {page} ink file was corrupted and moved to quarantine.'**
  String pageCorruptQuarantinedMessage(int page);

  /// No description provided for @pagePayloadTooLargeMessage.
  ///
  /// In en, this message translates to:
  /// **'Page {page} ink file exceeds the {maxMb} MB safety limit and was left untouched on disk.'**
  String pagePayloadTooLargeMessage(int page, int maxMb);

  /// Notice shown when a page .ink file was created by a newer InkNotes version and left untouched on disk.
  ///
  /// In en, this message translates to:
  /// **'Page {page} was saved with a newer InkNotes format (v{foundVersion}, supported up to v{maxVersion}). Update InkNotes to view or edit it; the original file was left untouched.'**
  String pageUnsupportedFormatVersionMessage(
    int page,
    int foundVersion,
    int maxVersion,
  );

  /// No description provided for @settingsSyncTitle.
  ///
  /// In en, this message translates to:
  /// **'Sync & Portable Backup'**
  String get settingsSyncTitle;

  /// No description provided for @settingsSyncSub.
  ///
  /// In en, this message translates to:
  /// **'Export/import .inkpack archives, Syncthing folder, or manual WebDAV sync'**
  String get settingsSyncSub;

  /// No description provided for @syncDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Sync & Portable Backup'**
  String get syncDialogTitle;

  /// No description provided for @syncOfflineFirstNotice.
  ///
  /// In en, this message translates to:
  /// **'Offline-first: InkNotes never sends background network traffic. Sync runs only when you tap Sync Now.'**
  String get syncOfflineFirstNotice;

  /// No description provided for @syncInkpackSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Portable Archive (.inkpack)'**
  String get syncInkpackSectionTitle;

  /// No description provided for @syncInkpackSectionHint.
  ///
  /// In en, this message translates to:
  /// **'Lossless ZIP backup of notebooks, strokes, PDFs, and images with SHA-256 integrity checks.'**
  String get syncInkpackSectionHint;

  /// No description provided for @syncExportLibraryButton.
  ///
  /// In en, this message translates to:
  /// **'Export Library (.inkpack)'**
  String get syncExportLibraryButton;

  /// No description provided for @syncImportArchiveButton.
  ///
  /// In en, this message translates to:
  /// **'Import .inkpack'**
  String get syncImportArchiveButton;

  /// No description provided for @syncExportSuccess.
  ///
  /// In en, this message translates to:
  /// **'Exported {notebooks} notebook(s) and {pages} page(s) to {path}'**
  String syncExportSuccess(int notebooks, int pages, String path);

  /// No description provided for @syncImportSuccess.
  ///
  /// In en, this message translates to:
  /// **'Imported {notebooks} notebook(s) ({pages} page(s))'**
  String syncImportSuccess(int notebooks, int pages);

  /// No description provided for @syncModeSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Cross-Device Sync Provider'**
  String get syncModeSectionTitle;

  /// No description provided for @syncModeDisabled.
  ///
  /// In en, this message translates to:
  /// **'Off (Local Only)'**
  String get syncModeDisabled;

  /// No description provided for @syncModeSyncthing.
  ///
  /// In en, this message translates to:
  /// **'Syncthing Folder'**
  String get syncModeSyncthing;

  /// No description provided for @syncModeWebDav.
  ///
  /// In en, this message translates to:
  /// **'WebDAV (Manual)'**
  String get syncModeWebDav;

  /// No description provided for @syncSyncthingFolderLabel.
  ///
  /// In en, this message translates to:
  /// **'External sync folder path'**
  String get syncSyncthingFolderLabel;

  /// No description provided for @syncSyncthingPickFolder.
  ///
  /// In en, this message translates to:
  /// **'Choose folder'**
  String get syncSyncthingPickFolder;

  /// No description provided for @syncSyncthingHint.
  ///
  /// In en, this message translates to:
  /// **'Syncs notebook manifests and pages safely while keeping library.sqlite strictly local.'**
  String get syncSyncthingHint;

  /// No description provided for @syncWebDavUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'WebDAV Server URL (HTTPS)'**
  String get syncWebDavUrlLabel;

  /// No description provided for @syncWebDavUrlHint.
  ///
  /// In en, this message translates to:
  /// **'https://cloud.example.com/remote.php/dav/files/user/'**
  String get syncWebDavUrlHint;

  /// No description provided for @syncWebDavUsernameLabel.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get syncWebDavUsernameLabel;

  /// No description provided for @syncWebDavPasswordLabel.
  ///
  /// In en, this message translates to:
  /// **'Password (session memory only)'**
  String get syncWebDavPasswordLabel;

  /// No description provided for @syncWebDavPasswordHint.
  ///
  /// In en, this message translates to:
  /// **'Never saved in plaintext on disk'**
  String get syncWebDavPasswordHint;

  /// Section title for importing an optional self-hosted CA certificate (PEM/CRT) for WebDAV TLS verification.
  ///
  /// In en, this message translates to:
  /// **'Custom CA Certificate (optional)'**
  String get syncWebDavCustomCaTitle;

  /// Helper description explaining how the optional custom CA certificate works securely.
  ///
  /// In en, this message translates to:
  /// **'Trust a private root CA (.pem / .crt) for self-hosted Nextcloud, Synology, or LAN WebDAV servers without disabling TLS verification.'**
  String get syncWebDavCustomCaHint;

  /// Status text shown when no custom CA certificate is configured for WebDAV.
  ///
  /// In en, this message translates to:
  /// **'Using system root certificates only'**
  String get syncWebDavCustomCaNone;

  /// Status text showing the filename of the currently active custom CA certificate for WebDAV.
  ///
  /// In en, this message translates to:
  /// **'Active CA: {fileName}'**
  String syncWebDavCustomCaConfigured(String fileName);

  /// Button label to pick and import a custom CA certificate file for WebDAV.
  ///
  /// In en, this message translates to:
  /// **'Import CA (.pem / .crt)'**
  String get syncWebDavCustomCaImportButton;

  /// Button label to remove an imported custom CA certificate for WebDAV.
  ///
  /// In en, this message translates to:
  /// **'Remove CA'**
  String get syncWebDavCustomCaRemoveButton;

  /// Success status banner shown after importing a valid custom CA certificate for WebDAV.
  ///
  /// In en, this message translates to:
  /// **'Custom CA certificate imported ({fileName}).'**
  String syncWebDavCustomCaImportedStatus(String fileName);

  /// Info status banner shown after removing the custom CA certificate for WebDAV.
  ///
  /// In en, this message translates to:
  /// **'Custom CA certificate removed.'**
  String get syncWebDavCustomCaRemovedStatus;

  /// Error shown when the user selects a file containing a private key instead of a public CA certificate.
  ///
  /// In en, this message translates to:
  /// **'Refused: the selected file contains a PRIVATE KEY. Import only the public CA certificate (.pem / .crt).'**
  String get syncWebDavCustomCaErrorPrivateKey;

  /// Error shown when the selected CA certificate file is larger than 256 KiB.
  ///
  /// In en, this message translates to:
  /// **'The selected CA certificate file exceeds the 256 KB limit.'**
  String get syncWebDavCustomCaErrorTooLarge;

  /// Error shown when the selected CA certificate file is empty or cannot be parsed as a valid PEM X.509 certificate.
  ///
  /// In en, this message translates to:
  /// **'Invalid CA certificate file. Choose a valid PEM-encoded X.509 certificate (.pem or .crt).'**
  String get syncWebDavCustomCaErrorInvalid;

  /// No description provided for @syncTestConnectionButton.
  ///
  /// In en, this message translates to:
  /// **'Test Connection'**
  String get syncTestConnectionButton;

  /// No description provided for @syncNowButton.
  ///
  /// In en, this message translates to:
  /// **'Sync Now'**
  String get syncNowButton;

  /// No description provided for @syncConnectionOk.
  ///
  /// In en, this message translates to:
  /// **'Connection succeeded'**
  String get syncConnectionOk;

  /// No description provided for @syncConnectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Connection failed: {error}'**
  String syncConnectionFailed(String error);

  /// No description provided for @syncCompletedSummary.
  ///
  /// In en, this message translates to:
  /// **'Sync complete: {uploaded} uploaded, {downloaded} downloaded, {conflicts} conflict copy(ies)'**
  String syncCompletedSummary(int uploaded, int downloaded, int conflicts);

  /// No description provided for @syncCompletedSummaryWithDeletes.
  ///
  /// In en, this message translates to:
  /// **'Sync complete: {uploaded} uploaded, {downloaded} downloaded, {deleted} deleted, {conflicts} conflict copy(ies)'**
  String syncCompletedSummaryWithDeletes(
    int uploaded,
    int downloaded,
    int deleted,
    int conflicts,
  );

  /// No description provided for @syncErrorMessage.
  ///
  /// In en, this message translates to:
  /// **'Sync error: {error}'**
  String syncErrorMessage(String error);

  /// No description provided for @syncLastSyncedLabel.
  ///
  /// In en, this message translates to:
  /// **'Last synced: {time}'**
  String syncLastSyncedLabel(String time);

  /// No description provided for @syncNeverSyncedLabel.
  ///
  /// In en, this message translates to:
  /// **'Not synced yet'**
  String get syncNeverSyncedLabel;

  /// No description provided for @syncMissingConfigError.
  ///
  /// In en, this message translates to:
  /// **'Configure a valid folder or server URL first'**
  String get syncMissingConfigError;

  /// No description provided for @syncModeGoogleDrive.
  ///
  /// In en, this message translates to:
  /// **'Google Drive (Opt-in)'**
  String get syncModeGoogleDrive;

  /// No description provided for @syncGDriveScopeLabel.
  ///
  /// In en, this message translates to:
  /// **'Storage scope'**
  String get syncGDriveScopeLabel;

  /// No description provided for @syncGDriveScopeAppData.
  ///
  /// In en, this message translates to:
  /// **'App Data (Hidden)'**
  String get syncGDriveScopeAppData;

  /// No description provided for @syncGDriveScopeDriveFile.
  ///
  /// In en, this message translates to:
  /// **'InkNotes Folder (drive.file)'**
  String get syncGDriveScopeDriveFile;

  /// No description provided for @syncGDriveClientIdLabel.
  ///
  /// In en, this message translates to:
  /// **'OAuth Client ID (optional override)'**
  String get syncGDriveClientIdLabel;

  /// No description provided for @syncGDriveClientIdHint.
  ///
  /// In en, this message translates to:
  /// **'Leave empty to use build-time INKNOTES_GDRIVE_CLIENT_ID'**
  String get syncGDriveClientIdHint;

  /// No description provided for @syncGDriveClientSecretLabel.
  ///
  /// In en, this message translates to:
  /// **'OAuth Client Secret (optional override)'**
  String get syncGDriveClientSecretLabel;

  /// No description provided for @syncGDriveClientSecretHint.
  ///
  /// In en, this message translates to:
  /// **'Leave empty to use build-time INKNOTES_GDRIVE_CLIENT_SECRET'**
  String get syncGDriveClientSecretHint;

  /// No description provided for @syncGDriveMissingClientId.
  ///
  /// In en, this message translates to:
  /// **'Google Drive OAuth Client ID is not configured. Provide a Client ID above or build with --dart-define=INKNOTES_GDRIVE_CLIENT_ID=...'**
  String get syncGDriveMissingClientId;

  /// No description provided for @syncGDriveConnectButton.
  ///
  /// In en, this message translates to:
  /// **'Connect Google Drive'**
  String get syncGDriveConnectButton;

  /// No description provided for @syncGDriveDisconnectButton.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get syncGDriveDisconnectButton;

  /// No description provided for @syncGDriveConnectedStatus.
  ///
  /// In en, this message translates to:
  /// **'Connected to Google Drive (session token in memory)'**
  String get syncGDriveConnectedStatus;

  /// No description provided for @syncGDriveDisconnectedStatus.
  ///
  /// In en, this message translates to:
  /// **'Disconnected from Google Drive'**
  String get syncGDriveDisconnectedStatus;

  /// No description provided for @syncGDriveScopeChangedReconnect.
  ///
  /// In en, this message translates to:
  /// **'Storage scope changed: reconnect to Google Drive to authorize the new location.'**
  String get syncGDriveScopeChangedReconnect;

  /// No description provided for @syncGDriveNotConnectedError.
  ///
  /// In en, this message translates to:
  /// **'Connect to Google Drive first'**
  String get syncGDriveNotConnectedError;

  /// No description provided for @settingsAboutUpdatesSection.
  ///
  /// In en, this message translates to:
  /// **'About & Updates'**
  String get settingsAboutUpdatesSection;

  /// No description provided for @settingsCurrentVersionLabel.
  ///
  /// In en, this message translates to:
  /// **'Current version: v{version}'**
  String settingsCurrentVersionLabel(String version);

  /// No description provided for @settingsUpdatesManualHint.
  ///
  /// In en, this message translates to:
  /// **'Manual check only — InkNotes never checks for updates automatically in the background.'**
  String get settingsUpdatesManualHint;

  /// No description provided for @settingsCheckUpdatesButton.
  ///
  /// In en, this message translates to:
  /// **'Check for updates'**
  String get settingsCheckUpdatesButton;

  /// No description provided for @settingsUpdateChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking GitHub Releases…'**
  String get settingsUpdateChecking;

  /// No description provided for @settingsUpdateUpToDate.
  ///
  /// In en, this message translates to:
  /// **'You are up to date.'**
  String get settingsUpdateUpToDate;

  /// No description provided for @settingsUpdateAvailable.
  ///
  /// In en, this message translates to:
  /// **'New version available: v{version}'**
  String settingsUpdateAvailable(String version);

  /// No description provided for @settingsUpdateOpenReleaseButton.
  ///
  /// In en, this message translates to:
  /// **'Open GitHub Release'**
  String get settingsUpdateOpenReleaseButton;

  /// No description provided for @settingsUpdateError.
  ///
  /// In en, this message translates to:
  /// **'Update check failed: {error}'**
  String settingsUpdateError(String error);

  /// No description provided for @speedDialCreateTooltip.
  ///
  /// In en, this message translates to:
  /// **'Create or import'**
  String get speedDialCreateTooltip;

  /// No description provided for @speedDialCloseTooltip.
  ///
  /// In en, this message translates to:
  /// **'Close menu'**
  String get speedDialCloseTooltip;

  /// No description provided for @speedDialNewNotebook.
  ///
  /// In en, this message translates to:
  /// **'New notebook'**
  String get speedDialNewNotebook;

  /// No description provided for @speedDialNewWhiteboard.
  ///
  /// In en, this message translates to:
  /// **'New infinite whiteboard'**
  String get speedDialNewWhiteboard;

  /// No description provided for @speedDialImportPdf.
  ///
  /// In en, this message translates to:
  /// **'Import PDF'**
  String get speedDialImportPdf;

  /// No description provided for @speedDialImportInkpack.
  ///
  /// In en, this message translates to:
  /// **'Import backup (.inkpack)'**
  String get speedDialImportInkpack;

  /// No description provided for @createWhiteboardTitle.
  ///
  /// In en, this message translates to:
  /// **'New infinite whiteboard'**
  String get createWhiteboardTitle;

  /// No description provided for @createWhiteboardDefaultTitle.
  ///
  /// In en, this message translates to:
  /// **'Untitled whiteboard'**
  String get createWhiteboardDefaultTitle;

  /// No description provided for @createNotebookCustomCoverColorTooltip.
  ///
  /// In en, this message translates to:
  /// **'Custom cover color'**
  String get createNotebookCustomCoverColorTooltip;

  /// No description provided for @notebookTypeBadgeNotebook.
  ///
  /// In en, this message translates to:
  /// **'Notebook'**
  String get notebookTypeBadgeNotebook;

  /// No description provided for @toolbarZoomboxTooltip.
  ///
  /// In en, this message translates to:
  /// **'Zoombox (writing magnifier)'**
  String get toolbarZoomboxTooltip;

  /// No description provided for @zoomboxTitle.
  ///
  /// In en, this message translates to:
  /// **'Zoombox'**
  String get zoomboxTitle;

  /// No description provided for @zoomboxMoveLeftTooltip.
  ///
  /// In en, this message translates to:
  /// **'Move left'**
  String get zoomboxMoveLeftTooltip;

  /// No description provided for @zoomboxMoveRightTooltip.
  ///
  /// In en, this message translates to:
  /// **'Move right'**
  String get zoomboxMoveRightTooltip;

  /// No description provided for @zoomboxCarriageReturnTooltip.
  ///
  /// In en, this message translates to:
  /// **'New line (carriage return)'**
  String get zoomboxCarriageReturnTooltip;

  /// No description provided for @zoomboxAutoAdvanceTooltip.
  ///
  /// In en, this message translates to:
  /// **'Auto-advance when writing near right edge'**
  String get zoomboxAutoAdvanceTooltip;

  /// No description provided for @zoomboxAutoAdvanceLabel.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get zoomboxAutoAdvanceLabel;

  /// No description provided for @zoomboxZoomOutTooltip.
  ///
  /// In en, this message translates to:
  /// **'Decrease magnification'**
  String get zoomboxZoomOutTooltip;

  /// No description provided for @zoomboxZoomInTooltip.
  ///
  /// In en, this message translates to:
  /// **'Increase magnification'**
  String get zoomboxZoomInTooltip;

  /// No description provided for @zoomboxCloseTooltip.
  ///
  /// In en, this message translates to:
  /// **'Close Zoombox'**
  String get zoomboxCloseTooltip;

  /// No description provided for @toolbarTwoPageSpreadTooltip.
  ///
  /// In en, this message translates to:
  /// **'Two-page spread view'**
  String get toolbarTwoPageSpreadTooltip;

  /// No description provided for @toolbarSinglePageViewTooltip.
  ///
  /// In en, this message translates to:
  /// **'Single-page view'**
  String get toolbarSinglePageViewTooltip;

  /// No description provided for @spreadPreviousTooltip.
  ///
  /// In en, this message translates to:
  /// **'Previous spread'**
  String get spreadPreviousTooltip;

  /// No description provided for @spreadNextTooltip.
  ///
  /// In en, this message translates to:
  /// **'Next spread'**
  String get spreadNextTooltip;

  /// No description provided for @settingsDiagnosticsSection.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics'**
  String get settingsDiagnosticsSection;

  /// No description provided for @settingsDiagnosticsHint.
  ///
  /// In en, this message translates to:
  /// **'Logs stay 100% local on this device (max 2 rotated files, 1 MB each) with zero telemetry.'**
  String get settingsDiagnosticsHint;

  /// No description provided for @settingsExportLogsButton.
  ///
  /// In en, this message translates to:
  /// **'Export diagnostic logs'**
  String get settingsExportLogsButton;

  /// No description provided for @settingsExportLogsDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Export diagnostic logs'**
  String get settingsExportLogsDialogTitle;

  /// No description provided for @settingsLogsEmptyMessage.
  ///
  /// In en, this message translates to:
  /// **'No diagnostic logs recorded yet.'**
  String get settingsLogsEmptyMessage;

  /// No description provided for @settingsLogsExportedMessage.
  ///
  /// In en, this message translates to:
  /// **'Diagnostic logs exported to: {path}'**
  String settingsLogsExportedMessage(String path);

  /// No description provided for @settingsLogsExportError.
  ///
  /// In en, this message translates to:
  /// **'Could not export diagnostic logs: {error}'**
  String settingsLogsExportError(String error);

  /// No description provided for @settingsVerifyLibraryButton.
  ///
  /// In en, this message translates to:
  /// **'Verify library'**
  String get settingsVerifyLibraryButton;

  /// No description provided for @settingsRepairLibraryButton.
  ///
  /// In en, this message translates to:
  /// **'Repair library'**
  String get settingsRepairLibraryButton;

  /// No description provided for @settingsIntegrityScanning.
  ///
  /// In en, this message translates to:
  /// **'Verifying library integrity...'**
  String get settingsIntegrityScanning;

  /// No description provided for @settingsIntegrityRepairing.
  ///
  /// In en, this message translates to:
  /// **'Repairing library non-destructively...'**
  String get settingsIntegrityRepairing;

  /// No description provided for @settingsIntegrityHealthy.
  ///
  /// In en, this message translates to:
  /// **'Library healthy: checked {notebooks} notebooks and {pages} pages with 0 issues.'**
  String settingsIntegrityHealthy(int notebooks, int pages);

  /// No description provided for @settingsIntegrityIssuesFound.
  ///
  /// In en, this message translates to:
  /// **'Found {count} library integrity issue(s):'**
  String settingsIntegrityIssuesFound(int count);

  /// No description provided for @settingsIntegrityMissingFiles.
  ///
  /// In en, this message translates to:
  /// **'Missing files: {count}'**
  String settingsIntegrityMissingFiles(int count);

  /// No description provided for @settingsIntegrityOrphanFiles.
  ///
  /// In en, this message translates to:
  /// **'Orphan files: {count}'**
  String settingsIntegrityOrphanFiles(int count);

  /// No description provided for @settingsIntegrityRecoverableCorrupt.
  ///
  /// In en, this message translates to:
  /// **'Recoverable corrupt pages (valid .bak): {count}'**
  String settingsIntegrityRecoverableCorrupt(int count);

  /// No description provided for @settingsIntegrityUnrecoverableCorrupt.
  ///
  /// In en, this message translates to:
  /// **'Unrecoverable corrupt pages: {count}'**
  String settingsIntegrityUnrecoverableCorrupt(int count);

  /// No description provided for @settingsIntegrityRepairHint.
  ///
  /// In en, this message translates to:
  /// **'Repair is non-destructive: restores pages from .bak and archives orphan files to local quarantine.'**
  String get settingsIntegrityRepairHint;

  /// No description provided for @settingsIntegrityRepairSummary.
  ///
  /// In en, this message translates to:
  /// **'Repair complete: {restored} page(s) restored, {quarantined} orphan file(s) archived to quarantine.'**
  String settingsIntegrityRepairSummary(int restored, int quarantined);

  /// No description provided for @settingsIntegrityUnresolvedNotice.
  ///
  /// In en, this message translates to:
  /// **'{count} item(s) still require attention (missing or corrupt without backup).'**
  String settingsIntegrityUnresolvedNotice(int count);

  /// No description provided for @settingsIntegrityError.
  ///
  /// In en, this message translates to:
  /// **'Library integrity check failed: {error}'**
  String settingsIntegrityError(String error);

  /// No description provided for @syncCancelButton.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get syncCancelButton;

  /// No description provided for @syncCancellingLabel.
  ///
  /// In en, this message translates to:
  /// **'Cancelling sync...'**
  String get syncCancellingLabel;

  /// No description provided for @syncPhasePreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing sync...'**
  String get syncPhasePreparing;

  /// No description provided for @syncPhaseScanningLocal.
  ///
  /// In en, this message translates to:
  /// **'Scanning local notebooks...'**
  String get syncPhaseScanningLocal;

  /// No description provided for @syncPhaseFetchingRemote.
  ///
  /// In en, this message translates to:
  /// **'Fetching remote changes...'**
  String get syncPhaseFetchingRemote;

  /// No description provided for @syncPhaseSyncingNotebooks.
  ///
  /// In en, this message translates to:
  /// **'Syncing notebooks...'**
  String get syncPhaseSyncingNotebooks;

  /// No description provided for @syncPhaseFinalizing.
  ///
  /// In en, this message translates to:
  /// **'Finalizing sync...'**
  String get syncPhaseFinalizing;

  /// No description provided for @syncPhaseCancelled.
  ///
  /// In en, this message translates to:
  /// **'Sync cancelled.'**
  String get syncPhaseCancelled;

  /// No description provided for @syncPhaseCompleted.
  ///
  /// In en, this message translates to:
  /// **'Sync completed.'**
  String get syncPhaseCompleted;

  /// No description provided for @syncNotebookProgressCounter.
  ///
  /// In en, this message translates to:
  /// **'{processed} / {total} notebooks'**
  String syncNotebookProgressCounter(int processed, int total);

  /// No description provided for @syncCancelledIntact.
  ///
  /// In en, this message translates to:
  /// **'Sync cancelled. Local data is intact.'**
  String get syncCancelledIntact;

  /// No description provided for @syncCancelledPartialSummary.
  ///
  /// In en, this message translates to:
  /// **'Sync cancelled ({uploaded} uploaded, {downloaded} downloaded before stopping).'**
  String syncCancelledPartialSummary(int uploaded, int downloaded);

  /// Warning shown when one or more remote sync items carry timestamps far ahead of the local clock.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Warning: 1 remote item had a clock far in the future. Local edits were protected.} other{Warning: {count} remote items had clocks far in the future. Local edits were protected.}}'**
  String syncClockSkewWarning(int count);

  /// Warning shown when the local sync_state.json file was corrupted, quarantined, and safely reset.
  ///
  /// In en, this message translates to:
  /// **'Warning: sync_state.json was corrupted and moved to quarantine ({fileName}). Sync restarted safely with no data loss.'**
  String syncCorruptStateWarning(String fileName);

  /// Warning shown when some entries in sync_state.json were corrupted and skipped while preserving valid entries and quarantining the original file.
  ///
  /// In en, this message translates to:
  /// **'Warning: {count, plural, =1{1 corrupted entry in sync_state.json was skipped} other{{count} corrupted entries in sync_state.json were skipped}}. The original file was moved to quarantine ({fileName}) with no data loss.'**
  String syncCorruptStatePartialWarning(String fileName, int count);

  /// Warning shown when a sync run is safely skipped because another device currently holds the remote sync lock.
  ///
  /// In en, this message translates to:
  /// **'Sync skipped: another device is currently syncing. Please try again in a few minutes.'**
  String get syncRemoteLockActiveWarning;

  /// Warning shown when local pages are preserved by the anti-trash guard because remote page files still exist.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Warning: 1 local page was preserved because its remote file still exists on the server.} other{Warning: {count} local pages were preserved because their remote files still exist on the server.}}'**
  String syncPreservedLocalPagesWarning(int count);

  /// Warning shown when a conditional ETag manifest upload failed (HTTP 412) due to a concurrent update on another device.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Warning: 1 notebook changed remotely during sync and was skipped safely. Run Sync again to merge.} other{Warning: {count} notebooks changed remotely during sync and were skipped safely. Run Sync again to merge.}}'**
  String syncManifestPreconditionWarning(int count);

  /// Warning shown when one or more remote notebooks use a newer manifest reader or INK1 format version than this InkNotes build supports.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Warning: 1 notebook requires a newer version of InkNotes and was skipped safely. Update InkNotes to sync it.} other{Warning: {count} notebooks require a newer version of InkNotes and were skipped safely. Update InkNotes to sync them.}}'**
  String syncUnsupportedFormatVersionWarning(int count);

  /// Error shown when importing an .inkpack archive containing a manifest or .ink page saved by a newer InkNotes format version.
  ///
  /// In en, this message translates to:
  /// **'This archive requires a newer version of InkNotes (format v{foundVersion}, supported up to v{maxVersion}). Please update InkNotes before importing.'**
  String inkpackUnsupportedFormatVersionMessage(
    int foundVersion,
    int maxVersion,
  );

  /// No description provided for @toolbarElementsTooltip.
  ///
  /// In en, this message translates to:
  /// **'Elements Library'**
  String get toolbarElementsTooltip;

  /// No description provided for @elementsLibraryTitle.
  ///
  /// In en, this message translates to:
  /// **'Elements Library'**
  String get elementsLibraryTitle;

  /// No description provided for @elementsSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search elements or tags...'**
  String get elementsSearchHint;

  /// No description provided for @elementsCategoryAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get elementsCategoryAll;

  /// No description provided for @elementsCategoryGeneral.
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get elementsCategoryGeneral;

  /// No description provided for @elementsEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No saved elements yet'**
  String get elementsEmptyTitle;

  /// No description provided for @elementsEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Select strokes or objects with the Lasso or object menu and tap Save to Elements.'**
  String get elementsEmptyHint;

  /// No description provided for @elementsNoSearchResults.
  ///
  /// In en, this message translates to:
  /// **'No elements match your search'**
  String get elementsNoSearchResults;

  /// No description provided for @elementsSaveAction.
  ///
  /// In en, this message translates to:
  /// **'Save to Elements'**
  String get elementsSaveAction;

  /// No description provided for @elementsSaveDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Save to Elements'**
  String get elementsSaveDialogTitle;

  /// No description provided for @elementsTitleFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get elementsTitleFieldLabel;

  /// No description provided for @elementsTitleFieldHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. Op-Amp, Cartesian Axes...'**
  String get elementsTitleFieldHint;

  /// No description provided for @elementsCategoryFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get elementsCategoryFieldLabel;

  /// No description provided for @elementsCategoryFieldHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. Circuits, Math, Diagrams'**
  String get elementsCategoryFieldHint;

  /// No description provided for @elementsTagsFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'Tags (comma-separated)'**
  String get elementsTagsFieldLabel;

  /// No description provided for @elementsTagsFieldHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. stem, physics, vector'**
  String get elementsTagsFieldHint;

  /// No description provided for @elementsSavedMessage.
  ///
  /// In en, this message translates to:
  /// **'Saved \"{title}\" to Elements Library'**
  String elementsSavedMessage(String title);

  /// No description provided for @elementsInsertedMessage.
  ///
  /// In en, this message translates to:
  /// **'Inserted \"{title}\"'**
  String elementsInsertedMessage(String title);

  /// No description provided for @elementsRenameAction.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get elementsRenameAction;

  /// No description provided for @elementsRenameDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Rename element'**
  String get elementsRenameDialogTitle;

  /// No description provided for @elementsDeleteAction.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get elementsDeleteAction;

  /// No description provided for @elementsDeleteConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete element?'**
  String get elementsDeleteConfirmTitle;

  /// No description provided for @elementsDeleteConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'Remove \"{title}\" from your local Elements Library?'**
  String elementsDeleteConfirmBody(String title);

  /// No description provided for @elementsCountSummary.
  ///
  /// In en, this message translates to:
  /// **'{strokes} strokes · {objects} objects'**
  String elementsCountSummary(int strokes, int objects);

  /// No description provided for @toolbarInternalLinkTooltip.
  ///
  /// In en, this message translates to:
  /// **'Insert internal link'**
  String get toolbarInternalLinkTooltip;

  /// No description provided for @internalLinkCreateTitle.
  ///
  /// In en, this message translates to:
  /// **'Insert internal link'**
  String get internalLinkCreateTitle;

  /// No description provided for @internalLinkEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit internal link'**
  String get internalLinkEditTitle;

  /// No description provided for @internalLinkLabelField.
  ///
  /// In en, this message translates to:
  /// **'Link label'**
  String get internalLinkLabelField;

  /// No description provided for @internalLinkLabelHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. See Theorem 2'**
  String get internalLinkLabelHint;

  /// No description provided for @internalLinkTargetNotebookField.
  ///
  /// In en, this message translates to:
  /// **'Target notebook'**
  String get internalLinkTargetNotebookField;

  /// No description provided for @internalLinkCurrentNotebookOption.
  ///
  /// In en, this message translates to:
  /// **'Current notebook'**
  String get internalLinkCurrentNotebookOption;

  /// No description provided for @internalLinkTargetPageField.
  ///
  /// In en, this message translates to:
  /// **'Target page'**
  String get internalLinkTargetPageField;

  /// No description provided for @internalLinkPageOption.
  ///
  /// In en, this message translates to:
  /// **'Page {number}'**
  String internalLinkPageOption(int number);

  /// No description provided for @internalLinkPageOptionWithTitle.
  ///
  /// In en, this message translates to:
  /// **'Page {number} — {title}'**
  String internalLinkPageOptionWithTitle(int number, String title);

  /// No description provided for @internalLinkColorLabel.
  ///
  /// In en, this message translates to:
  /// **'Badge color'**
  String get internalLinkColorLabel;

  /// No description provided for @internalLinkInsertAction.
  ///
  /// In en, this message translates to:
  /// **'Insert link'**
  String get internalLinkInsertAction;

  /// No description provided for @internalLinkSaveAction.
  ///
  /// In en, this message translates to:
  /// **'Save link'**
  String get internalLinkSaveAction;

  /// No description provided for @internalLinkDefaultLabel.
  ///
  /// In en, this message translates to:
  /// **'Page {number}'**
  String internalLinkDefaultLabel(int number);

  /// No description provided for @internalLinkFollowTooltip.
  ///
  /// In en, this message translates to:
  /// **'Open link: {label}'**
  String internalLinkFollowTooltip(String label);

  /// No description provided for @internalLinkBackPillLabel.
  ///
  /// In en, this message translates to:
  /// **'Back to p. {page}'**
  String internalLinkBackPillLabel(int page);

  /// No description provided for @internalLinkBackPillTooltip.
  ///
  /// In en, this message translates to:
  /// **'Return to previous page'**
  String get internalLinkBackPillTooltip;

  /// No description provided for @internalLinkBrokenNotebookNotFound.
  ///
  /// In en, this message translates to:
  /// **'Linked notebook no longer exists.'**
  String get internalLinkBrokenNotebookNotFound;

  /// No description provided for @internalLinkBrokenNotebookInTrash.
  ///
  /// In en, this message translates to:
  /// **'Linked notebook is in the Trash.'**
  String get internalLinkBrokenNotebookInTrash;

  /// No description provided for @internalLinkBrokenPageNotFound.
  ///
  /// In en, this message translates to:
  /// **'Linked page no longer exists.'**
  String get internalLinkBrokenPageNotFound;

  /// No description provided for @internalLinkBrokenPageInTrash.
  ///
  /// In en, this message translates to:
  /// **'Linked page is in the Trash.'**
  String get internalLinkBrokenPageInTrash;

  /// No description provided for @internalLinkBrokenInvalidTarget.
  ///
  /// In en, this message translates to:
  /// **'This internal link has no valid target.'**
  String get internalLinkBrokenInvalidTarget;

  /// No description provided for @settingsLockScrollAxisTitle.
  ///
  /// In en, this message translates to:
  /// **'Cardinal scroll lock at fit zoom'**
  String get settingsLockScrollAxisTitle;

  /// No description provided for @settingsLockScrollAxisSub.
  ///
  /// In en, this message translates to:
  /// **'Lock panning to horizontal or vertical directions when fitted to screen; free 360° pan resumes when zoomed in.'**
  String get settingsLockScrollAxisSub;

  /// Badge shown on library notebooks imported as a duplicate copy from an .inkpack archive.
  ///
  /// In en, this message translates to:
  /// **'Imported'**
  String get notebookImportedBadge;

  /// Short badge shown on pages created as non-destructive 3-way sync conflict copies.
  ///
  /// In en, this message translates to:
  /// **'Conflict'**
  String get pageConflictBadge;

  /// Formatted outline or page heading for a sync conflict copy that has an original outline title.
  ///
  /// In en, this message translates to:
  /// **'Conflict — {title}'**
  String pageConflictLabelWithTitle(String title);

  /// Formatted outline or page heading for an untitled sync conflict copy referencing its 1-based page number.
  ///
  /// In en, this message translates to:
  /// **'Conflict — Page {pageNumber}'**
  String pageConflictLabelPage(int pageNumber);

  /// Title of the dialog asking how to handle colliding notebooks when importing an .inkpack archive.
  ///
  /// In en, this message translates to:
  /// **'Existing notebooks found'**
  String get inkpackCollisionDialogTitle;

  /// Subtitle describing how many notebooks in the .inkpack archive collide with local notebooks.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 notebook in this archive already exists in your library. Choose how to handle it:} other{{count} notebooks in this archive already exist in your library. Choose how to handle them:}}'**
  String inkpackCollisionDialogSubtitle(int count);

  /// Label above quick buttons that apply the same collision policy to all colliding notebooks.
  ///
  /// In en, this message translates to:
  /// **'Apply to all'**
  String get inkpackCollisionApplyAllLabel;

  /// Collision policy option to skip importing a colliding notebook and keep the local version untouched.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get inkpackCollisionActionSkip;

  /// Collision policy option to replace the local notebook with the version from the .inkpack archive.
  ///
  /// In en, this message translates to:
  /// **'Overwrite'**
  String get inkpackCollisionActionOverwrite;

  /// Collision policy option to import the archive notebook as a separate copy alongside the local notebook.
  ///
  /// In en, this message translates to:
  /// **'Import as copy'**
  String get inkpackCollisionActionCopy;

  /// Page count metadata for the incoming notebook inside an .inkpack archive.
  ///
  /// In en, this message translates to:
  /// **'Archive: {pages, plural, =1{1 page} other{{pages} pages}}'**
  String inkpackCollisionIncomingMeta(int pages);

  /// Existing local notebook title and page count shown next to an incoming colliding notebook.
  ///
  /// In en, this message translates to:
  /// **'Local: \"{title}\" ({pages, plural, =1{1 page} other{{pages} pages}})'**
  String inkpackCollisionExistingMeta(String title, int pages);

  /// Primary confirmation button in the .inkpack collision resolution dialog.
  ///
  /// In en, this message translates to:
  /// **'Continue import'**
  String get inkpackCollisionConfirmButton;

  /// Feedback shown after importing an .inkpack archive when one or more colliding notebooks were skipped.
  ///
  /// In en, this message translates to:
  /// **'Imported {notebooks} notebook(s) ({pages} page(s)), skipped {skipped}'**
  String syncImportSuccessWithSkipped(int notebooks, int pages, int skipped);

  /// Tooltip for the compact Portrait button that cycles between the three quick pen slots without opening the full pen settings popover.
  ///
  /// In en, this message translates to:
  /// **'Switch pen slot (1 / 2 / 3)'**
  String get toolbarPenQuickSwitchTooltip;

  /// Accessible label and popover title for the Insert & STEM toolbar hub.
  ///
  /// In en, this message translates to:
  /// **'Insert & STEM'**
  String get toolbarInsertHubLabel;

  /// Tooltip for the Insert & STEM hub button in the editor toolbar.
  ///
  /// In en, this message translates to:
  /// **'Insert sticky note, photo, LaTeX equation, elements, or internal link'**
  String get toolbarInsertHubTooltip;

  /// Accessible label and popover title for the sticky Sheet & Study toolbar hub.
  ///
  /// In en, this message translates to:
  /// **'Sheet & Study'**
  String get toolbarStudyHubLabel;

  /// Tooltip for the sticky Sheet & Study hub primary icon button.
  ///
  /// In en, this message translates to:
  /// **'{toolName} — tap again or use chevron to switch study tool'**
  String toolbarStudyHubTooltip(String toolName);

  /// Tooltip for the chevron trigger next to the sticky Sheet & Study hub button.
  ///
  /// In en, this message translates to:
  /// **'Switch Sheet & Study tool'**
  String get toolbarStudyHubChooserTooltip;

  /// Tooltip for the three-dot document overflow menu in the right zone of the editor toolbar.
  ///
  /// In en, this message translates to:
  /// **'Document & page options'**
  String get toolbarOverflowMenuTooltip;

  /// Section header in the editor overflow menu for document and view controls.
  ///
  /// In en, this message translates to:
  /// **'Document & View'**
  String get toolbarOverflowSectionDocument;

  /// Section header in the editor overflow menu for current page actions.
  ///
  /// In en, this message translates to:
  /// **'Current Page'**
  String get toolbarOverflowSectionPage;

  /// Section header in the editor overflow menu for tool settings, diagnostics, and shortcuts.
  ///
  /// In en, this message translates to:
  /// **'Settings & Help'**
  String get toolbarOverflowSectionPreferences;

  /// Tooltip for the settings icon next to the ruler entry inside the Sheet & Study hub popover.
  ///
  /// In en, this message translates to:
  /// **'Configure ruler & protractor'**
  String get toolbarGeometryConfigureTooltip;

  /// Tooltip for the icon-first Text tool button on the editor toolbar.
  ///
  /// In en, this message translates to:
  /// **'Text box (T)'**
  String get toolbarTextTooltip;

  /// Tooltip for the icon-first Sticky Note button on the editor toolbar.
  ///
  /// In en, this message translates to:
  /// **'Sticky note'**
  String get toolbarStickyNoteTooltip;

  /// Tooltip for the Laser pointer tool inside the Sheet & Study hub.
  ///
  /// In en, this message translates to:
  /// **'Laser pointer'**
  String get toolbarLaserTooltip;

  /// Tooltip for the font size badge on the floating text formatting bar.
  ///
  /// In en, this message translates to:
  /// **'Font size'**
  String get textBarFontSizeTooltip;

  /// Tooltip for the BI formatting sub-pill trigger on the floating text bar.
  ///
  /// In en, this message translates to:
  /// **'Text formatting'**
  String get textBarFormatTooltip;

  /// Tooltip for the Underline toggle on the floating text bar.
  ///
  /// In en, this message translates to:
  /// **'Underline'**
  String get textBarUnderline;

  /// Tooltip for the Strikethrough toggle on the floating text bar.
  ///
  /// In en, this message translates to:
  /// **'Strikethrough'**
  String get textBarStrikethrough;

  /// Tooltip for the alignment sub-pill trigger on the floating text bar.
  ///
  /// In en, this message translates to:
  /// **'Text alignment'**
  String get textBarAlignmentTooltip;

  /// Tooltip for the lists sub-pill trigger on the floating text bar.
  ///
  /// In en, this message translates to:
  /// **'Lists'**
  String get textBarListsTooltip;

  /// Tooltip for toggling a bulleted list on the floating text bar.
  ///
  /// In en, this message translates to:
  /// **'Bulleted list'**
  String get textBarListBullet;

  /// Tooltip for toggling a numbered list on the floating text bar.
  ///
  /// In en, this message translates to:
  /// **'Numbered list'**
  String get textBarListNumbered;

  /// Tooltip for toggling an interactive checklist on the floating text bar.
  ///
  /// In en, this message translates to:
  /// **'Checklist'**
  String get textBarListChecklist;

  /// Tooltip for the text highlight and box fill/border trigger on the floating text bar.
  ///
  /// In en, this message translates to:
  /// **'Text highlight & box style'**
  String get textBarHighlightAndBoxTooltip;

  /// Section label for text highlight swatches inside the floating text bar sub-popover.
  ///
  /// In en, this message translates to:
  /// **'Highlight'**
  String get textBarHighlightLabel;

  /// Section label for text box background fill swatches.
  ///
  /// In en, this message translates to:
  /// **'Box fill'**
  String get textBarBoxBackgroundLabel;

  /// Section label for text box border color swatches.
  ///
  /// In en, this message translates to:
  /// **'Box border'**
  String get textBarBoxBorderLabel;

  /// Tooltip for clearing a highlight, fill, or border color.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get textBarClearStyle;

  /// Tooltip for the three-dot overflow menu button on the floating text bar.
  ///
  /// In en, this message translates to:
  /// **'More options'**
  String get textBarMoreTooltip;

  /// Action label to paste clipboard content without rich text formatting.
  ///
  /// In en, this message translates to:
  /// **'Paste plain text'**
  String get textBarPastePlainText;

  /// Row label for the Sans / Serif / Mono font family picker.
  ///
  /// In en, this message translates to:
  /// **'Font'**
  String get textBarFontFamilyLabel;

  /// Label for the Sans-serif font family option.
  ///
  /// In en, this message translates to:
  /// **'Sans'**
  String get textBarFontSans;

  /// Label for the Serif font family option.
  ///
  /// In en, this message translates to:
  /// **'Serif'**
  String get textBarFontSerif;

  /// Label for the Monospace font family option.
  ///
  /// In en, this message translates to:
  /// **'Mono'**
  String get textBarFontMono;

  /// Row label for text indentation controls.
  ///
  /// In en, this message translates to:
  /// **'Indent'**
  String get textBarIndentLabel;

  /// Tooltip for increasing indentation on selected lines.
  ///
  /// In en, this message translates to:
  /// **'Increase indent'**
  String get textBarIndentIncrease;

  /// Tooltip for decreasing indentation on selected lines.
  ///
  /// In en, this message translates to:
  /// **'Decrease indent'**
  String get textBarIndentDecrease;

  /// Menu action opening the text box background and border style picker.
  ///
  /// In en, this message translates to:
  /// **'Box style'**
  String get textBarBoxStyleAction;

  /// Menu action to insert an internal page/notebook link from the text bar.
  ///
  /// In en, this message translates to:
  /// **'Insert internal link'**
  String get textBarInsertInternalLink;

  /// Menu action saving the current text box style as the default for new text boxes.
  ///
  /// In en, this message translates to:
  /// **'Set as default style'**
  String get textBarSetDefaultStyle;

  /// Confirmation message shown after saving the default text box style.
  ///
  /// In en, this message translates to:
  /// **'Default text box style saved.'**
  String get textBarDefaultStyleSavedMessage;

  /// Tooltip for the custom HSV color picker trigger inside text color popovers.
  ///
  /// In en, this message translates to:
  /// **'Custom color'**
  String get textBarCustomColorTooltip;

  /// Section label for selecting the highlighter nib shape in the highlighter settings popover.
  ///
  /// In en, this message translates to:
  /// **'Tip'**
  String get highlighterTipLabel;

  /// Label for the classic rounded highlighter tip.
  ///
  /// In en, this message translates to:
  /// **'Round'**
  String get highlighterTipRound;

  /// Label for the 22-degree angled calligraphic chisel highlighter tip.
  ///
  /// In en, this message translates to:
  /// **'Chisel 22°'**
  String get highlighterTipChisel;

  /// Label for the perpendicular flat rectangular highlighter tip.
  ///
  /// In en, this message translates to:
  /// **'Rectangle'**
  String get highlighterTipRectangle;

  /// Title for the Stylus Probe diagnostic and custom side-button learning entry in Settings.
  ///
  /// In en, this message translates to:
  /// **'Stylus Probe & Button Learning'**
  String get settingsStylusProbeTitle;

  /// Subtitle explaining the Stylus Probe diagnostic tool in Settings.
  ///
  /// In en, this message translates to:
  /// **'Inspect live stylus telemetry and learn your device\'s side button.'**
  String get settingsStylusProbeSubtitle;

  /// Button label that opens the Stylus Probe diagnostic dialog from Settings.
  ///
  /// In en, this message translates to:
  /// **'Open Probe'**
  String get settingsStylusProbeOpenButton;

  /// Status label indicating built-in default stylus side-button detection is active.
  ///
  /// In en, this message translates to:
  /// **'Default (S-Pen / USI / Wacom)'**
  String get settingsStylusBindingDefault;

  /// Status label showing the currently learned custom stylus side-button binding.
  ///
  /// In en, this message translates to:
  /// **'Custom: {binding}'**
  String settingsStylusBindingCustom(String binding);

  /// Title of the local Stylus Probe diagnostic dialog.
  ///
  /// In en, this message translates to:
  /// **'Stylus Probe'**
  String get stylusProbeDialogTitle;

  /// Privacy assurance subtitle shown in the Stylus Probe dialog.
  ///
  /// In en, this message translates to:
  /// **'100% local hardware inspection — zero telemetry or network access.'**
  String get stylusProbeOfflineNote;

  /// Prompt text displayed inside the Stylus Probe live test pad when idle.
  ///
  /// In en, this message translates to:
  /// **'Hover or press your stylus on this test pad'**
  String get stylusProbePadPrompt;

  /// Prompt text displayed inside the Stylus Probe pad while learning mode is active.
  ///
  /// In en, this message translates to:
  /// **'Press your stylus side button now (pointer button or Bluetooth/USI key)…'**
  String get stylusProbePadLearningPrompt;

  /// Telemetry row label for the detected PointerDeviceKind.
  ///
  /// In en, this message translates to:
  /// **'Device'**
  String get stylusProbeDeviceLabel;

  /// Telemetry row label for local pointer X/Y coordinates.
  ///
  /// In en, this message translates to:
  /// **'Coordinates'**
  String get stylusProbeCoordsLabel;

  /// Telemetry row label for live stylus pressure and hardware range.
  ///
  /// In en, this message translates to:
  /// **'Pressure'**
  String get stylusProbePressureLabel;

  /// Telemetry row label for stylus tilt angle in degrees.
  ///
  /// In en, this message translates to:
  /// **'Tilt'**
  String get stylusProbeTiltLabel;

  /// Telemetry row label for stylus orientation/azimuth angle in degrees.
  ///
  /// In en, this message translates to:
  /// **'Orientation'**
  String get stylusProbeOrientationLabel;

  /// Telemetry row label for the hex pointer buttons bitmask and decoded flags.
  ///
  /// In en, this message translates to:
  /// **'Buttons'**
  String get stylusProbeButtonsLabel;

  /// Telemetry row label for the last received hardware KeyEvent.
  ///
  /// In en, this message translates to:
  /// **'Last key'**
  String get stylusProbeLastKeyLabel;

  /// Placeholder shown in Stylus Probe telemetry fields before any input is received.
  ///
  /// In en, this message translates to:
  /// **'—'**
  String get stylusProbeNoneValue;

  /// Action button starting guided learning for the stylus side button.
  ///
  /// In en, this message translates to:
  /// **'Learn Stylus Button'**
  String get stylusProbeLearnButton;

  /// Action button cancelling active stylus button learning mode.
  ///
  /// In en, this message translates to:
  /// **'Cancel learning'**
  String get stylusProbeCancelLearnButton;

  /// Action button clearing any learned custom stylus button binding.
  ///
  /// In en, this message translates to:
  /// **'Reset to default'**
  String get stylusProbeResetButton;

  /// Label above the currently saved stylus button binding in Stylus Probe.
  ///
  /// In en, this message translates to:
  /// **'Active button binding'**
  String get stylusProbeActiveBindingLabel;

  /// Confirmation message shown after learning and saving a stylus side button.
  ///
  /// In en, this message translates to:
  /// **'Saved custom stylus button: {binding}'**
  String stylusProbeLearnedConfirmation(String binding);

  /// Confirmation message shown after resetting the custom stylus button binding to default.
  ///
  /// In en, this message translates to:
  /// **'Restored default stylus button detection.'**
  String get stylusProbeResetConfirmation;

  /// Helper hint explaining that normal stylus tip contact is filtered out during button learning.
  ///
  /// In en, this message translates to:
  /// **'Plain nib touch is ignored during learning so writing never triggers the side button.'**
  String get stylusProbeIgnorePrimaryTipHint;

  /// Screen reader landmark label for a paginated notebook page on the editor canvas.
  ///
  /// In en, this message translates to:
  /// **'Page {pageNumber} of {totalPages}'**
  String canvasSemanticsPage(int pageNumber, int totalPages);

  /// Screen reader landmark label for a paginated notebook page that also has a manual or PDF outline title.
  ///
  /// In en, this message translates to:
  /// **'Page {pageNumber} of {totalPages} — {title}'**
  String canvasSemanticsPageWithTitle(
    int pageNumber,
    int totalPages,
    String title,
  );

  /// Screen reader landmark label for an infinite whiteboard canvas.
  ///
  /// In en, this message translates to:
  /// **'Infinite whiteboard'**
  String get canvasSemanticsWhiteboard;

  /// Screen reader landmark label for an infinite whiteboard canvas with an outline title.
  ///
  /// In en, this message translates to:
  /// **'Infinite whiteboard — {title}'**
  String canvasSemanticsWhiteboardWithTitle(String title);

  /// Screen reader label for a text box page object that currently contains no text.
  ///
  /// In en, this message translates to:
  /// **'Empty text box'**
  String get canvasSemanticsTextBoxEmpty;

  /// Screen reader label for a sticky note page object including its text content.
  ///
  /// In en, this message translates to:
  /// **'Sticky note: {text}'**
  String canvasSemanticsStickyNote(String text);

  /// Screen reader label for a sticky note page object with no text.
  ///
  /// In en, this message translates to:
  /// **'Empty sticky note'**
  String get canvasSemanticsStickyNoteEmpty;

  /// Screen reader label for a LaTeX equation page object rendered as human-readable plain text.
  ///
  /// In en, this message translates to:
  /// **'Equation: {expression}'**
  String canvasSemanticsEquation(String expression);

  /// Screen reader label for an equation page object with empty LaTeX content.
  ///
  /// In en, this message translates to:
  /// **'Empty equation'**
  String get canvasSemanticsEquationEmpty;

  /// Screen reader label for an internal link object targeting a page in the same notebook.
  ///
  /// In en, this message translates to:
  /// **'Link: {label}, page {pageNumber}'**
  String canvasSemanticsInternalLink(String label, int pageNumber);

  /// Screen reader label for an unlabeled internal link targeting a page in the same notebook.
  ///
  /// In en, this message translates to:
  /// **'Link to page {pageNumber}'**
  String canvasSemanticsInternalLinkDefault(int pageNumber);

  /// Screen reader label for an internal link object targeting a page in another notebook.
  ///
  /// In en, this message translates to:
  /// **'Link: {label}, {notebookTitle}, page {pageNumber}'**
  String canvasSemanticsInternalLinkCrossNotebook(
    String label,
    String notebookTitle,
    int pageNumber,
  );

  /// Screen reader label for an unlabeled internal link targeting a page in another notebook.
  ///
  /// In en, this message translates to:
  /// **'Link to {notebookTitle}, page {pageNumber}'**
  String canvasSemanticsInternalLinkCrossNotebookDefault(
    String notebookTitle,
    int pageNumber,
  );

  /// Screen reader label for an unlabeled study tape mask currently hiding underlying notes.
  ///
  /// In en, this message translates to:
  /// **'Study tape hidden'**
  String get canvasSemanticsStudyTapeHidden;

  /// Screen reader label for a labeled study tape mask currently hiding underlying notes.
  ///
  /// In en, this message translates to:
  /// **'Study tape hidden: {label}'**
  String canvasSemanticsStudyTapeHiddenWithLabel(String label);

  /// Screen reader label for an unlabeled study tape mask currently revealed.
  ///
  /// In en, this message translates to:
  /// **'Study tape revealed'**
  String get canvasSemanticsStudyTapeRevealed;

  /// Screen reader label for a labeled study tape mask currently revealed.
  ///
  /// In en, this message translates to:
  /// **'Study tape revealed: {label}'**
  String canvasSemanticsStudyTapeRevealedWithLabel(String label);

  /// Screen reader label for a preset geometric shape page object.
  ///
  /// In en, this message translates to:
  /// **'Shape: {shapeKind}'**
  String canvasSemanticsShape(String shapeKind);

  /// Screen reader label for an imported image page object on the canvas.
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get canvasSemanticsImage;

  /// Title of the confirmation dialog shown when opening an .inkpack archive from the desktop file manager or command line.
  ///
  /// In en, this message translates to:
  /// **'Import backup archive?'**
  String get desktopOpenInkpackConfirmTitle;

  /// Body message asking the user to confirm importing an external .inkpack archive opened on desktop.
  ///
  /// In en, this message translates to:
  /// **'Do you want to import \"{fileName}\" ({notebooks, plural, =1{1 notebook} other{{notebooks} notebooks}}, {pages, plural, =1{1 page} other{{pages} pages}}) into your library?'**
  String desktopOpenInkpackConfirmBody(
    String fileName,
    int notebooks,
    int pages,
  );

  /// Primary confirmation button label for importing an .inkpack archive opened on desktop.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get desktopOpenInkpackConfirmButton;

  /// Tooltip for the edit-text action button in a selected sticky note or text object mini-toolbar.
  ///
  /// In en, this message translates to:
  /// **'Edit text'**
  String get objectEditText;

  /// Tooltip for activating the interactive internal link placement and dragging tool.
  ///
  /// In en, this message translates to:
  /// **'Link tool (tap page to place or drag links)'**
  String get internalLinkTapPlaceTooltip;

  /// Error detail shown when attempting to capture a Lasso screenshot of an empty or out-of-bounds region.
  ///
  /// In en, this message translates to:
  /// **'Selected region is empty.'**
  String get lassoScreenshotEmptyRegionError;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'it'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'it':
      return AppLocalizationsIt();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
