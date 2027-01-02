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

  /// Title for app (app).
  ///
  /// In en, this message translates to:
  /// **'InkNotes'**
  String get appTitle;

  /// Localized common text for cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get commonCancel;

  /// Localized common text for create.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get commonCreate;

  /// Localized common text for save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get commonSave;

  /// Localized common text for close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get commonClose;

  /// Localized common text for done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get commonDone;

  /// Localized common text for apply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get commonApply;

  /// Localized common text for delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get commonDelete;

  /// Localized common text for rename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get commonRename;

  /// Localized common text for move to trash.
  ///
  /// In en, this message translates to:
  /// **'Move to Trash'**
  String get commonMoveToTrash;

  /// Localized common text for pdf.
  ///
  /// In en, this message translates to:
  /// **'PDF'**
  String get commonPdf;

  /// Localized common text for whiteboard badge.
  ///
  /// In en, this message translates to:
  /// **'WHITEBOARD'**
  String get commonWhiteboardBadge;

  /// Localized template text for blank.
  ///
  /// In en, this message translates to:
  /// **'Blank'**
  String get templateBlank;

  /// Localized template text for lined.
  ///
  /// In en, this message translates to:
  /// **'Lined'**
  String get templateLined;

  /// Localized template text for lined wide.
  ///
  /// In en, this message translates to:
  /// **'Wide Ruled'**
  String get templateLinedWide;

  /// Localized template text for grid.
  ///
  /// In en, this message translates to:
  /// **'Grid'**
  String get templateGrid;

  /// Localized template text for grid small.
  ///
  /// In en, this message translates to:
  /// **'Fine Grid'**
  String get templateGridSmall;

  /// Localized template text for dotted.
  ///
  /// In en, this message translates to:
  /// **'Dotted'**
  String get templateDotted;

  /// Localized template text for hexagonal.
  ///
  /// In en, this message translates to:
  /// **'Hexagonal'**
  String get templateHexagonal;

  /// Localized background text for white.
  ///
  /// In en, this message translates to:
  /// **'White'**
  String get backgroundWhite;

  /// Localized background text for cream.
  ///
  /// In en, this message translates to:
  /// **'Cream'**
  String get backgroundCream;

  /// Localized background text for dark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get backgroundDark;

  /// Localized scroll text for vertical.
  ///
  /// In en, this message translates to:
  /// **'Vertical'**
  String get scrollVertical;

  /// Localized scroll text for horizontal.
  ///
  /// In en, this message translates to:
  /// **'Horizontal'**
  String get scrollHorizontal;

  /// Localized pen text for ballpoint.
  ///
  /// In en, this message translates to:
  /// **'Ballpoint'**
  String get penBallpoint;

  /// Hint text for ballpoint (pen).
  ///
  /// In en, this message translates to:
  /// **'Uniform'**
  String get penBallpointHint;

  /// Localized pen text for fountain.
  ///
  /// In en, this message translates to:
  /// **'Fountain Pen'**
  String get penFountain;

  /// Hint text for fountain (pen).
  ///
  /// In en, this message translates to:
  /// **'Elegant'**
  String get penFountainHint;

  /// Localized pen text for brush.
  ///
  /// In en, this message translates to:
  /// **'Brush Pen'**
  String get penBrush;

  /// Hint text for brush (pen).
  ///
  /// In en, this message translates to:
  /// **'Calligraphic'**
  String get penBrushHint;

  /// Localized pen text for pencil.
  ///
  /// In en, this message translates to:
  /// **'Pencil'**
  String get penPencil;

  /// Hint text for pencil (pen).
  ///
  /// In en, this message translates to:
  /// **'Graphite'**
  String get penPencilHint;

  /// Localized pen text for generic.
  ///
  /// In en, this message translates to:
  /// **'Pen'**
  String get penGeneric;

  /// Localized line text for solid.
  ///
  /// In en, this message translates to:
  /// **'Solid'**
  String get lineSolid;

  /// Localized line text for dashed.
  ///
  /// In en, this message translates to:
  /// **'Dashed'**
  String get lineDashed;

  /// Localized line text for dotted.
  ///
  /// In en, this message translates to:
  /// **'Dotted'**
  String get lineDotted;

  /// Localized shape text for square.
  ///
  /// In en, this message translates to:
  /// **'Square'**
  String get shapeSquare;

  /// Localized shape text for circle.
  ///
  /// In en, this message translates to:
  /// **'Circle'**
  String get shapeCircle;

  /// Localized shape text for triangle.
  ///
  /// In en, this message translates to:
  /// **'Triangle'**
  String get shapeTriangle;

  /// Localized shape text for diamond.
  ///
  /// In en, this message translates to:
  /// **'Diamond'**
  String get shapeDiamond;

  /// Localized shape text for arrow.
  ///
  /// In en, this message translates to:
  /// **'Arrow'**
  String get shapeArrow;

  /// Localized sort text for modified desc.
  ///
  /// In en, this message translates to:
  /// **'Date modified'**
  String get sortModifiedDesc;

  /// Localized sort text for name asc.
  ///
  /// In en, this message translates to:
  /// **'Name (A-Z)'**
  String get sortNameAsc;

  /// Localized sort text for type asc.
  ///
  /// In en, this message translates to:
  /// **'File type'**
  String get sortTypeAsc;

  /// Hint text for search (library).
  ///
  /// In en, this message translates to:
  /// **'Search notebooks...'**
  String get librarySearchHint;

  /// Tooltip for settings (library).
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get librarySettingsTooltip;

  /// Tooltip for backups (library).
  ///
  /// In en, this message translates to:
  /// **'Local SQLite database backups'**
  String get libraryBackupsTooltip;

  /// Label for label (library).
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get libraryLabel;

  /// Localized library text for trash.
  ///
  /// In en, this message translates to:
  /// **'Trash'**
  String get libraryTrash;

  /// Localized library text for trash count.
  ///
  /// In en, this message translates to:
  /// **'Trash ({count})'**
  String libraryTrashCount(int count);

  /// Localized library text for new notebook.
  ///
  /// In en, this message translates to:
  /// **'New notebook'**
  String get libraryNewNotebook;

  /// Localized library text for new folder.
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get libraryNewFolder;

  /// Localized library text for import pdf.
  ///
  /// In en, this message translates to:
  /// **'Import PDF'**
  String get libraryImportPdf;

  /// Localized library text for filter all.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get libraryFilterAll;

  /// Localized library text for filter favorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get libraryFilterFavorites;

  /// Localized library text for filter favorites count.
  ///
  /// In en, this message translates to:
  /// **'Favorites ({count})'**
  String libraryFilterFavoritesCount(int count);

  /// Tooltip for sort (library).
  ///
  /// In en, this message translates to:
  /// **'Sort notebooks'**
  String get librarySortTooltip;

  /// Localized library text for sort prefix.
  ///
  /// In en, this message translates to:
  /// **'Sort: {label}'**
  String librarySortPrefix(String label);

  /// Localized library text for favorites search results.
  ///
  /// In en, this message translates to:
  /// **'Favorites · Search results'**
  String get libraryFavoritesSearchResults;

  /// Localized library text for favorite notebooks.
  ///
  /// In en, this message translates to:
  /// **'Favorite notebooks'**
  String get libraryFavoriteNotebooks;

  /// Localized library text for search results.
  ///
  /// In en, this message translates to:
  /// **'Search results'**
  String get librarySearchResults;

  /// Localized library text for all notebooks.
  ///
  /// In en, this message translates to:
  /// **'All notebooks'**
  String get libraryAllNotebooks;

  /// Localized library text for folders section.
  ///
  /// In en, this message translates to:
  /// **'Folders'**
  String get libraryFoldersSection;

  /// Status or feedback message for folders load error (library).
  ///
  /// In en, this message translates to:
  /// **'Error loading folders: {error}'**
  String libraryFoldersLoadError(String error);

  /// Status or feedback message for notebooks load error (library).
  ///
  /// In en, this message translates to:
  /// **'Error loading notebooks: {error}'**
  String libraryNotebooksLoadError(String error);

  /// Localized library text for empty search.
  ///
  /// In en, this message translates to:
  /// **'No notebooks found for \"{query}\"'**
  String libraryEmptySearch(String query);

  /// Localized library text for empty favorites.
  ///
  /// In en, this message translates to:
  /// **'No favorite notebooks yet'**
  String get libraryEmptyFavorites;

  /// Localized library text for empty folder.
  ///
  /// In en, this message translates to:
  /// **'No notebooks in this folder'**
  String get libraryEmptyFolder;

  /// Hint text for empty favorites (library).
  ///
  /// In en, this message translates to:
  /// **'Tap the star on any notebook to add it to Favorites.'**
  String get libraryEmptyFavoritesHint;

  /// Hint text for empty folder (library).
  ///
  /// In en, this message translates to:
  /// **'Create a new freehand notebook or import a PDF to annotate.'**
  String get libraryEmptyFolderHint;

  /// Localized library text for show all notebooks.
  ///
  /// In en, this message translates to:
  /// **'Show all notebooks'**
  String get libraryShowAllNotebooks;

  /// Localized library text for create notebook btn.
  ///
  /// In en, this message translates to:
  /// **'Create notebook'**
  String get libraryCreateNotebookBtn;

  /// Title for new folder (library).
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get libraryNewFolderTitle;

  /// Label for new folder label (library).
  ///
  /// In en, this message translates to:
  /// **'Folder name'**
  String get libraryNewFolderLabel;

  /// Hint text for new folder (library).
  ///
  /// In en, this message translates to:
  /// **'e.g. University, Projects...'**
  String get libraryNewFolderHint;

  /// Title for rename folder (library).
  ///
  /// In en, this message translates to:
  /// **'Rename folder'**
  String get libraryRenameFolderTitle;

  /// Label for rename folder label (library).
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get libraryRenameFolderLabel;

  /// Title for rename notebook (library).
  ///
  /// In en, this message translates to:
  /// **'Rename notebook'**
  String get libraryRenameNotebookTitle;

  /// Label for rename notebook label (library).
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get libraryRenameNotebookLabel;

  /// Title for import pdf dialog (library).
  ///
  /// In en, this message translates to:
  /// **'Import PDF as new notebook'**
  String get libraryImportPdfDialogTitle;

  /// Status or feedback message for pdf path read error (library).
  ///
  /// In en, this message translates to:
  /// **'Unable to read the selected PDF path.'**
  String get libraryPdfPathReadError;

  /// Status or feedback message for pdf imported message (library).
  ///
  /// In en, this message translates to:
  /// **'PDF imported into notebook \"{title}\".'**
  String libraryPdfImportedMessage(String title);

  /// Status or feedback message for pdf import error (library).
  ///
  /// In en, this message translates to:
  /// **'PDF import error: {error}'**
  String libraryPdfImportError(String error);

  /// Status or feedback message for notebook moved message (library).
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" moved to {destination}.'**
  String libraryNotebookMovedMessage(String title, String destination);

  /// Status or feedback message for folder trashed message (library).
  ///
  /// In en, this message translates to:
  /// **'Folder \"{name}\" moved to Trash.'**
  String libraryFolderTrashedMessage(String name);

  /// Status or feedback message for notebook trashed message (library).
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" moved to Trash.'**
  String libraryNotebookTrashedMessage(String title);

  /// Localized library text for no pages to export.
  ///
  /// In en, this message translates to:
  /// **'This notebook has no pages to export.'**
  String get libraryNoPagesToExport;

  /// Title for export pdf dialog (library).
  ///
  /// In en, this message translates to:
  /// **'Export vector PDF'**
  String get libraryExportPdfDialogTitle;

  /// Status or feedback message for pdf exported message (library).
  ///
  /// In en, this message translates to:
  /// **'PDF exported to: {path}'**
  String libraryPdfExportedMessage(String path);

  /// Status or feedback message for pdf export error (library).
  ///
  /// In en, this message translates to:
  /// **'PDF export error: {error}'**
  String libraryPdfExportError(String error);

  /// Status or feedback message for backup created message (library).
  ///
  /// In en, this message translates to:
  /// **'Local backup created successfully.'**
  String get libraryBackupCreatedMessage;

  /// Localized notebook text for card move to.
  ///
  /// In en, this message translates to:
  /// **'Move to...'**
  String get notebookCardMoveTo;

  /// Localized notebook text for card export pdf.
  ///
  /// In en, this message translates to:
  /// **'Export PDF'**
  String get notebookCardExportPdf;

  /// Localized notebook text for card add favorite.
  ///
  /// In en, this message translates to:
  /// **'Add to Favorites'**
  String get notebookCardAddFavorite;

  /// Localized notebook text for card remove favorite.
  ///
  /// In en, this message translates to:
  /// **'Remove from Favorites'**
  String get notebookCardRemoveFavorite;

  /// Tooltip for card options (notebook).
  ///
  /// In en, this message translates to:
  /// **'Notebook options'**
  String get notebookCardOptionsTooltip;

  /// Title for notebook (create).
  ///
  /// In en, this message translates to:
  /// **'New notebook'**
  String get createNotebookTitle;

  /// Title for notebook default (create).
  ///
  /// In en, this message translates to:
  /// **'New notebook'**
  String get createNotebookDefaultTitle;

  /// Label for notebook title label (create).
  ///
  /// In en, this message translates to:
  /// **'Notebook title'**
  String get createNotebookTitleLabel;

  /// Hint text for notebook title (create).
  ///
  /// In en, this message translates to:
  /// **'e.g. Calculus, Meeting Notes...'**
  String get createNotebookTitleHint;

  /// Localized create text for notebook cover color.
  ///
  /// In en, this message translates to:
  /// **'Cover color'**
  String get createNotebookCoverColor;

  /// Localized create text for notebook default background.
  ///
  /// In en, this message translates to:
  /// **'Default paper background'**
  String get createNotebookDefaultBackground;

  /// Localized create text for notebook default template.
  ///
  /// In en, this message translates to:
  /// **'Default paper template'**
  String get createNotebookDefaultTemplate;

  /// Title for notebook (move).
  ///
  /// In en, this message translates to:
  /// **'Move notebook'**
  String get moveNotebookTitle;

  /// Title for notebook sub (move).
  ///
  /// In en, this message translates to:
  /// **'Choose destination for \"{title}\":'**
  String moveNotebookSubtitle(String title);

  /// Title for notebook root (move).
  ///
  /// In en, this message translates to:
  /// **'Main Library (No folder)'**
  String get moveNotebookRootTitle;

  /// Label for notebook root label (move).
  ///
  /// In en, this message translates to:
  /// **'Main Library'**
  String get moveNotebookRootLabel;

  /// Hint text for notebook no folders (move).
  ///
  /// In en, this message translates to:
  /// **'No active folders. Create a folder from the Library to organize your notebooks.'**
  String get moveNotebookNoFoldersHint;

  /// Localized move text for notebook current badge.
  ///
  /// In en, this message translates to:
  /// **'Current'**
  String get moveNotebookCurrentBadge;

  /// Title for pdf (export).
  ///
  /// In en, this message translates to:
  /// **'Export vector PDF'**
  String get exportPdfTitle;

  /// Localized export text for pdf notebook summary.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Notebook: \"{title}\" (1 page)} other{Notebook: \"{title}\" ({count} pages)}}'**
  String exportPdfNotebookSummary(String title, int count);

  /// Localized export text for pdf include template.
  ///
  /// In en, this message translates to:
  /// **'Include paper template'**
  String get exportPdfIncludeTemplate;

  /// Localized export text for pdf include template sub.
  ///
  /// In en, this message translates to:
  /// **'Exports lines, grid, dots, or hexagonal pattern as vector graphics'**
  String get exportPdfIncludeTemplateSub;

  /// Localized export text for pdf include background.
  ///
  /// In en, this message translates to:
  /// **'Include paper background color'**
  String get exportPdfIncludeBackground;

  /// Localized export text for pdf include background sub.
  ///
  /// In en, this message translates to:
  /// **'Preserves cream or dark background (disable for white paper printing)'**
  String get exportPdfIncludeBackgroundSub;

  /// Localized export text for pdf choose destination.
  ///
  /// In en, this message translates to:
  /// **'Choose destination...'**
  String get exportPdfChooseDestination;

  /// Title for empty (trash).
  ///
  /// In en, this message translates to:
  /// **'Trash is empty'**
  String get trashEmptyTitle;

  /// Title for empty sub (trash).
  ///
  /// In en, this message translates to:
  /// **'Deleted folders, notebooks, and pages will appear here for recovery.'**
  String get trashEmptySubtitle;

  /// Localized trash text for item count.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{(1 item)} other{({count} items)}}'**
  String trashItemCount(int count);

  /// Label for empty button (trash).
  ///
  /// In en, this message translates to:
  /// **'Empty Trash'**
  String get trashEmptyButton;

  /// Title for empty confirm (trash).
  ///
  /// In en, this message translates to:
  /// **'Empty Trash'**
  String get trashEmptyConfirmTitle;

  /// Localized trash text for empty confirm body.
  ///
  /// In en, this message translates to:
  /// **'All items in Trash and their .ink/PDF files will be permanently deleted.'**
  String get trashEmptyConfirmBody;

  /// Localized trash text for empty confirm action.
  ///
  /// In en, this message translates to:
  /// **'Empty'**
  String get trashEmptyConfirmAction;

  /// Status or feedback message for emptied message (trash).
  ///
  /// In en, this message translates to:
  /// **'Trash emptied.'**
  String get trashEmptiedMessage;

  /// Localized trash text for deleted on.
  ///
  /// In en, this message translates to:
  /// **'{subtitle} · Deleted on {date}'**
  String trashDeletedOn(String subtitle, String date);

  /// Localized trash text for restore.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get trashRestore;

  /// Status or feedback message for restored message (trash).
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" restored.'**
  String trashRestoredMessage(String title);

  /// Tooltip for delete forever (trash).
  ///
  /// In en, this message translates to:
  /// **'Delete permanently'**
  String get trashDeleteForeverTooltip;

  /// Status or feedback message for deleted forever message (trash).
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" permanently deleted.'**
  String trashDeletedForeverMessage(String title);

  /// Status or feedback message for load error (trash).
  ///
  /// In en, this message translates to:
  /// **'Trash error: {error}'**
  String trashLoadError(String error);

  /// Localized trash text for kind folder.
  ///
  /// In en, this message translates to:
  /// **'Folder'**
  String get trashKindFolder;

  /// Localized trash text for kind notebook.
  ///
  /// In en, this message translates to:
  /// **'Notebook'**
  String get trashKindNotebook;

  /// Localized trash text for kind pdf notebook.
  ///
  /// In en, this message translates to:
  /// **'PDF Notebook'**
  String get trashKindPdfNotebook;

  /// Title for page (trash).
  ///
  /// In en, this message translates to:
  /// **'Page {pageNumber}'**
  String trashPageTitle(int pageNumber);

  /// Localized trash text for page from notebook.
  ///
  /// In en, this message translates to:
  /// **'From \"{notebookTitle}\"'**
  String trashPageFromNotebook(String notebookTitle);

  /// Title for settings (settings).
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// Localized settings text for theme section.
  ///
  /// In en, this message translates to:
  /// **'App theme'**
  String get settingsThemeSection;

  /// Hint text for theme (settings).
  ///
  /// In en, this message translates to:
  /// **'Paper surface remains configurable independently for each page.'**
  String get settingsThemeHint;

  /// Localized settings text for theme dark.
  ///
  /// In en, this message translates to:
  /// **'Dark (Default)'**
  String get settingsThemeDark;

  /// Localized settings text for theme dark sub.
  ///
  /// In en, this message translates to:
  /// **'Comfortable dark interface for long sessions'**
  String get settingsThemeDarkSub;

  /// Localized settings text for theme light.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get settingsThemeLight;

  /// Localized settings text for theme light sub.
  ///
  /// In en, this message translates to:
  /// **'High-contrast light interface'**
  String get settingsThemeLightSub;

  /// Localized settings text for theme system.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get settingsThemeSystem;

  /// Localized settings text for theme system sub.
  ///
  /// In en, this message translates to:
  /// **'Automatically follows device theme'**
  String get settingsThemeSystemSub;

  /// Localized settings text for language section.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguageSection;

  /// Hint text for language (settings).
  ///
  /// In en, this message translates to:
  /// **'Choose the interface language (saved automatically).'**
  String get settingsLanguageHint;

  /// Localized settings text for language system.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get settingsLanguageSystem;

  /// Localized settings text for language english.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get settingsLanguageEnglish;

  /// Localized settings text for language italian.
  ///
  /// In en, this message translates to:
  /// **'Italiano'**
  String get settingsLanguageItalian;

  /// Title for backups (settings).
  ///
  /// In en, this message translates to:
  /// **'Local SQLite backups'**
  String get settingsBackupsTitle;

  /// Localized settings text for backups sub.
  ///
  /// In en, this message translates to:
  /// **'View automatic snapshots or create a manual backup'**
  String get settingsBackupsSub;

  /// Title for dialog (backups).
  ///
  /// In en, this message translates to:
  /// **'Local SQLite backups'**
  String get backupsDialogTitle;

  /// Localized backups text for auto info.
  ///
  /// In en, this message translates to:
  /// **'Automatic backups active every {hours}h (keeping last {maxBackups} snapshots).'**
  String backupsAutoInfo(int hours, int maxBackups);

  /// Localized backups text for empty.
  ///
  /// In en, this message translates to:
  /// **'No backups available yet.'**
  String get backupsEmpty;

  /// Label for now button (backups).
  ///
  /// In en, this message translates to:
  /// **'Backup now'**
  String get backupsNowButton;

  /// Localized editor text for loading notebook.
  ///
  /// In en, this message translates to:
  /// **'Loading notebook...'**
  String get editorLoadingNotebook;

  /// Title for insert image dialog (editor).
  ///
  /// In en, this message translates to:
  /// **'Insert image onto page'**
  String get editorInsertImageDialogTitle;

  /// Status or feedback message for image path read error (editor).
  ///
  /// In en, this message translates to:
  /// **'Unable to read the selected image path.'**
  String get editorImagePathReadError;

  /// Status or feedback message for image inserted message (editor).
  ///
  /// In en, this message translates to:
  /// **'Image inserted onto page.'**
  String get editorImageInsertedMessage;

  /// Status or feedback message for image insert error (editor).
  ///
  /// In en, this message translates to:
  /// **'Error inserting image: {error}'**
  String editorImageInsertError(String error);

  /// Title for edit page template (editor).
  ///
  /// In en, this message translates to:
  /// **'Paper template — Page {pageNumber}'**
  String editorEditPageTemplateTitle(int pageNumber);

  /// Label for page background label (editor).
  ///
  /// In en, this message translates to:
  /// **'Paper background'**
  String get editorPageBackgroundLabel;

  /// Label for paper ruling label (editor).
  ///
  /// In en, this message translates to:
  /// **'Paper ruling template'**
  String get editorPaperRulingLabel;

  /// Title for single page export (editor).
  ///
  /// In en, this message translates to:
  /// **'{title} - Page {pageNumber}'**
  String editorSinglePageExportTitle(String title, int pageNumber);

  /// Title for export single page dialog (editor).
  ///
  /// In en, this message translates to:
  /// **'Export page {pageNumber} as PDF'**
  String editorExportSinglePageDialogTitle(int pageNumber);

  /// Status or feedback message for page exported message (editor).
  ///
  /// In en, this message translates to:
  /// **'Page {pageNumber} exported to: {path}'**
  String editorPageExportedMessage(int pageNumber, String path);

  /// Status or feedback message for page export error (editor).
  ///
  /// In en, this message translates to:
  /// **'Error exporting PDF page: {error}'**
  String editorPageExportError(String error);

  /// Title for import pdf dialog (editor).
  ///
  /// In en, this message translates to:
  /// **'Import PDF into notebook'**
  String get editorImportPdfDialogTitle;

  /// Status or feedback message for pdf pages imported message (editor).
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Imported 1 PDF page into notebook.} other{Imported {count} PDF pages into notebook.}}'**
  String editorPdfPagesImportedMessage(int count);

  /// Status or feedback message for pdf no pages message (editor).
  ///
  /// In en, this message translates to:
  /// **'The selected PDF contains no pages.'**
  String get editorPdfNoPagesMessage;

  /// Status or feedback message for pdf import error (editor).
  ///
  /// In en, this message translates to:
  /// **'Error importing PDF: {error}'**
  String editorPdfImportError(String error);

  /// Status or feedback message for vector pdf exported message (editor).
  ///
  /// In en, this message translates to:
  /// **'Vector PDF exported to: {path}'**
  String editorVectorPdfExportedMessage(String path);

  /// Status or feedback message for vector pdf export error (editor).
  ///
  /// In en, this message translates to:
  /// **'Error exporting PDF: {error}'**
  String editorVectorPdfExportError(String error);

  /// Localized toolbar text for back to library.
  ///
  /// In en, this message translates to:
  /// **'Back to Library'**
  String get toolbarBackToLibrary;

  /// Localized toolbar text for page thumbnails.
  ///
  /// In en, this message translates to:
  /// **'Page thumbnails'**
  String get toolbarPageThumbnails;

  /// Localized toolbar text for previous page.
  ///
  /// In en, this message translates to:
  /// **'Previous page (PageUp)'**
  String get toolbarPreviousPage;

  /// Localized toolbar text for next page.
  ///
  /// In en, this message translates to:
  /// **'Next page (PageDown)'**
  String get toolbarNextPage;

  /// Localized toolbar text for new page.
  ///
  /// In en, this message translates to:
  /// **'New page'**
  String get toolbarNewPage;

  /// Localized toolbar text for import pdf background.
  ///
  /// In en, this message translates to:
  /// **'Import PDF as page backgrounds'**
  String get toolbarImportPdfBackground;

  /// Localized toolbar text for export vector pdf.
  ///
  /// In en, this message translates to:
  /// **'Export vector PDF'**
  String get toolbarExportVectorPdf;

  /// Localized toolbar text for undo.
  ///
  /// In en, this message translates to:
  /// **'Undo current page (Ctrl+Z)'**
  String get toolbarUndo;

  /// Localized toolbar text for redo.
  ///
  /// In en, this message translates to:
  /// **'Redo current page (Ctrl+Y)'**
  String get toolbarRedo;

  /// Tooltip for pen (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Pen ({penName}) — click to configure type, pressure & stabilization'**
  String toolbarPenTooltip(String penName);

  /// Localized toolbar text for highlighter.
  ///
  /// In en, this message translates to:
  /// **'Highlighter'**
  String get toolbarHighlighter;

  /// Localized toolbar text for eraser.
  ///
  /// In en, this message translates to:
  /// **'Eraser'**
  String get toolbarEraser;

  /// Tooltip for eraser (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Eraser ({modeName}) — tap again to configure mode, size & options'**
  String toolbarEraserTooltip(String modeName);

  /// Localized toolbar text for lasso.
  ///
  /// In en, this message translates to:
  /// **'Lasso'**
  String get toolbarLasso;

  /// Tooltip for lasso (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Lasso ({modeName}) — tap again to configure mode & filters'**
  String toolbarLassoTooltip(String modeName);

  /// Localized toolbar text for shapes.
  ///
  /// In en, this message translates to:
  /// **'Shapes'**
  String get toolbarShapes;

  /// Tooltip for shapes (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Preset shapes ({shapeName})'**
  String toolbarShapesTooltip(String shapeName);

  /// Localized toolbar text for laser.
  ///
  /// In en, this message translates to:
  /// **'Laser'**
  String get toolbarLaser;

  /// Localized toolbar text for text.
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get toolbarText;

  /// Localized toolbar text for photo.
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get toolbarPhoto;

  /// Localized toolbar text for sticky note.
  ///
  /// In en, this message translates to:
  /// **'Sticky'**
  String get toolbarStickyNote;

  /// Localized toolbar text for delete selection.
  ///
  /// In en, this message translates to:
  /// **'Delete ({count})'**
  String toolbarDeleteSelection(int count);

  /// Tooltip for adaptive ink (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Adaptive ink (black on light paper, white on dark paper)'**
  String get toolbarAdaptiveInkTooltip;

  /// Tooltip for palm reject on (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Palm Rejection ON: touch pans/zooms, only stylus/mouse draws'**
  String get toolbarPalmRejectOnTooltip;

  /// Tooltip for palm reject off (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Palm Rejection OFF: touch also draws (2 fingers to pan/zoom)'**
  String get toolbarPalmRejectOffTooltip;

  /// Label for palm reject on label (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Palm Reject ON'**
  String get toolbarPalmRejectOnLabel;

  /// Label for palm reject off label (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Touch Draws'**
  String get toolbarPalmRejectOffLabel;

  /// Tooltip for tuning (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Page, eraser & highlighter settings'**
  String get toolbarTuningTooltip;

  /// Tooltip for fit page (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Fit page to screen'**
  String get toolbarFitPageTooltip;

  /// Tooltip for diagnostics (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Show/hide input diagnostics'**
  String get toolbarDiagnosticsTooltip;

  /// Tooltip for clear page (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Clear strokes on current page (Ctrl+Z)'**
  String get toolbarClearPageTooltip;

  /// Tooltip for menu (page).
  ///
  /// In en, this message translates to:
  /// **'Current page actions'**
  String get pageMenuTooltip;

  /// Tooltip for menu tile (page).
  ///
  /// In en, this message translates to:
  /// **'Page {pageNumber} actions'**
  String pageMenuTileTooltip(int pageNumber);

  /// Localized page text for menu add before.
  ///
  /// In en, this message translates to:
  /// **'Add page before'**
  String get pageMenuAddBefore;

  /// Localized page text for menu add after.
  ///
  /// In en, this message translates to:
  /// **'Add page after'**
  String get pageMenuAddAfter;

  /// Localized page text for menu duplicate.
  ///
  /// In en, this message translates to:
  /// **'Duplicate page'**
  String get pageMenuDuplicate;

  /// Localized page text for menu rotate90.
  ///
  /// In en, this message translates to:
  /// **'Rotate page (90°)'**
  String get pageMenuRotate90;

  /// Localized page text for menu add bookmark.
  ///
  /// In en, this message translates to:
  /// **'Add bookmark'**
  String get pageMenuAddBookmark;

  /// Localized page text for menu remove bookmark.
  ///
  /// In en, this message translates to:
  /// **'Remove bookmark'**
  String get pageMenuRemoveBookmark;

  /// Localized page text for menu edit template.
  ///
  /// In en, this message translates to:
  /// **'Edit paper template'**
  String get pageMenuEditTemplate;

  /// Localized page text for menu export single pdf.
  ///
  /// In en, this message translates to:
  /// **'Export page as PDF'**
  String get pageMenuExportSinglePdf;

  /// Localized page text for menu scroll direction.
  ///
  /// In en, this message translates to:
  /// **'Scroll: {direction}'**
  String pageMenuScrollDirection(String direction);

  /// Localized page text for menu delete.
  ///
  /// In en, this message translates to:
  /// **'Delete page'**
  String get pageMenuDelete;

  /// Tooltip for template quick (page).
  ///
  /// In en, this message translates to:
  /// **'Current page background template'**
  String get pageTemplateQuickTooltip;

  /// Localized pen text for popover thickness.
  ///
  /// In en, this message translates to:
  /// **'Thickness'**
  String get penPopoverThickness;

  /// Localized pen text for popover pressure sensitivity.
  ///
  /// In en, this message translates to:
  /// **'Pressure sensitivity'**
  String get penPopoverPressureSensitivity;

  /// Localized pen text for popover stabilization.
  ///
  /// In en, this message translates to:
  /// **'Stroke stabilization'**
  String get penPopoverStabilization;

  /// Localized pen text for popover line type.
  ///
  /// In en, this message translates to:
  /// **'Line:'**
  String get penPopoverLineType;

  /// Title for popover scribble (pen).
  ///
  /// In en, this message translates to:
  /// **'Scribble to erase'**
  String get penPopoverScribbleTitle;

  /// Localized pen text for popover scribble sub.
  ///
  /// In en, this message translates to:
  /// **'Scribble back and forth over strokes to erase them'**
  String get penPopoverScribbleSub;

  /// Title for popover scribble shapes (pen).
  ///
  /// In en, this message translates to:
  /// **'Erase shapes & highlighters'**
  String get penPopoverScribbleShapesTitle;

  /// Localized pen text for popover scribble shapes sub.
  ///
  /// In en, this message translates to:
  /// **'Also erases preset shapes and highlighter strokes'**
  String get penPopoverScribbleShapesSub;

  /// Title for popover hold to shape (pen).
  ///
  /// In en, this message translates to:
  /// **'Draw and hold'**
  String get penPopoverHoldToShapeTitle;

  /// Localized pen text for popover hold to shape sub.
  ///
  /// In en, this message translates to:
  /// **'Hold tip still ~450ms to snap lines, circles & polygons'**
  String get penPopoverHoldToShapeSub;

  /// Localized shape text for popover header.
  ///
  /// In en, this message translates to:
  /// **'Preset shapes — drag on page to insert'**
  String get shapePopoverHeader;

  /// Localized shape text for popover border color auto.
  ///
  /// In en, this message translates to:
  /// **'Border color (Auto):'**
  String get shapePopoverBorderColorAuto;

  /// Localized shape text for popover border color.
  ///
  /// In en, this message translates to:
  /// **'Border color:'**
  String get shapePopoverBorderColor;

  /// Tooltip for popover auto (shape).
  ///
  /// In en, this message translates to:
  /// **'Auto (black on light paper, white on dark paper)'**
  String get shapePopoverAutoTooltip;

  /// Tooltip for popover white (shape).
  ///
  /// In en, this message translates to:
  /// **'White'**
  String get shapePopoverWhiteTooltip;

  /// Localized shape text for popover border width.
  ///
  /// In en, this message translates to:
  /// **'Border width'**
  String get shapePopoverBorderWidth;

  /// Localized eraser text for mode precision.
  ///
  /// In en, this message translates to:
  /// **'Precision'**
  String get eraserModePrecision;

  /// Hint text for mode precision (eraser).
  ///
  /// In en, this message translates to:
  /// **'Partial stroke'**
  String get eraserModePrecisionHint;

  /// Localized eraser text for mode whole stroke.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get eraserModeWholeStroke;

  /// Hint text for mode whole stroke (eraser).
  ///
  /// In en, this message translates to:
  /// **'Whole stroke'**
  String get eraserModeWholeStrokeHint;

  /// Localized eraser text for popover size.
  ///
  /// In en, this message translates to:
  /// **'Eraser size'**
  String get eraserPopoverSize;

  /// Localized eraser text for size small.
  ///
  /// In en, this message translates to:
  /// **'S'**
  String get eraserSizeSmall;

  /// Localized eraser text for size medium.
  ///
  /// In en, this message translates to:
  /// **'M'**
  String get eraserSizeMedium;

  /// Localized eraser text for size large.
  ///
  /// In en, this message translates to:
  /// **'L'**
  String get eraserSizeLarge;

  /// Title for popover highlighters (eraser).
  ///
  /// In en, this message translates to:
  /// **'Erase highlighters only'**
  String get eraserPopoverHighlightersTitle;

  /// Localized eraser text for popover highlighters sub.
  ///
  /// In en, this message translates to:
  /// **'Keep pen ink untouched while erasing highlights'**
  String get eraserPopoverHighlightersSub;

  /// Title for popover auto deselect (eraser).
  ///
  /// In en, this message translates to:
  /// **'Auto-deselect'**
  String get eraserPopoverAutoDeselectTitle;

  /// Localized eraser text for popover auto deselect sub.
  ///
  /// In en, this message translates to:
  /// **'Return to previous writing tool after erasing'**
  String get eraserPopoverAutoDeselectSub;

  /// Localized eraser text for popover clear page.
  ///
  /// In en, this message translates to:
  /// **'Clear page'**
  String get eraserPopoverClearPage;

  /// Hint text for popover clear page (eraser).
  ///
  /// In en, this message translates to:
  /// **'Undoable (Ctrl+Z)'**
  String get eraserPopoverClearPageHint;

  /// Localized lasso text for mode freehand.
  ///
  /// In en, this message translates to:
  /// **'Freehand'**
  String get lassoModeFreehand;

  /// Hint text for mode freehand (lasso).
  ///
  /// In en, this message translates to:
  /// **'Draw loop'**
  String get lassoModeFreehandHint;

  /// Localized lasso text for mode rectangular.
  ///
  /// In en, this message translates to:
  /// **'Rectangle'**
  String get lassoModeRectangular;

  /// Hint text for mode rectangular (lasso).
  ///
  /// In en, this message translates to:
  /// **'Drag box'**
  String get lassoModeRectangularHint;

  /// Title for popover filters (lasso).
  ///
  /// In en, this message translates to:
  /// **'Include in selection'**
  String get lassoPopoverFiltersTitle;

  /// Localized lasso text for filter ink.
  ///
  /// In en, this message translates to:
  /// **'Ink'**
  String get lassoFilterInk;

  /// Localized lasso text for filter shapes.
  ///
  /// In en, this message translates to:
  /// **'Shapes'**
  String get lassoFilterShapes;

  /// Localized lasso text for filter text.
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get lassoFilterText;

  /// Localized lasso text for filter images.
  ///
  /// In en, this message translates to:
  /// **'Images'**
  String get lassoFilterImages;

  /// Localized lasso text for filter sticky notes.
  ///
  /// In en, this message translates to:
  /// **'Sticky Notes'**
  String get lassoFilterStickyNotes;

  /// Title for full selection (lasso).
  ///
  /// In en, this message translates to:
  /// **'Full selection only'**
  String get lassoFullSelectionTitle;

  /// Localized lasso text for full selection sub.
  ///
  /// In en, this message translates to:
  /// **'Select only items completely enclosed inside the lasso'**
  String get lassoFullSelectionSub;

  /// Hint text for tap (lasso).
  ///
  /// In en, this message translates to:
  /// **'Tip: tap directly on any stroke or object to select it.'**
  String get lassoTapHint;

  /// Localized lasso text for action duplicate.
  ///
  /// In en, this message translates to:
  /// **'Duplicate'**
  String get lassoActionDuplicate;

  /// Localized lasso text for action recolor.
  ///
  /// In en, this message translates to:
  /// **'Recolor'**
  String get lassoActionRecolor;

  /// Localized lasso text for action lock.
  ///
  /// In en, this message translates to:
  /// **'Lock'**
  String get lassoActionLock;

  /// Localized lasso text for action unlock.
  ///
  /// In en, this message translates to:
  /// **'Unlock'**
  String get lassoActionUnlock;

  /// Localized lasso text for action screenshot.
  ///
  /// In en, this message translates to:
  /// **'Screenshot'**
  String get lassoActionScreenshot;

  /// Localized lasso text for action cut.
  ///
  /// In en, this message translates to:
  /// **'Cut'**
  String get lassoActionCut;

  /// Localized lasso text for action copy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get lassoActionCopy;

  /// Localized lasso text for action paste.
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get lassoActionPaste;

  /// Localized lasso text for action delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get lassoActionDelete;

  /// Title for screenshot dialog (lasso).
  ///
  /// In en, this message translates to:
  /// **'Save Lasso screenshot (PNG)'**
  String get lassoScreenshotDialogTitle;

  /// Status or feedback message for screenshot saved message (lasso).
  ///
  /// In en, this message translates to:
  /// **'Screenshot saved to: {path}'**
  String lassoScreenshotSavedMessage(String path);

  /// Status or feedback message for screenshot error message (lasso).
  ///
  /// In en, this message translates to:
  /// **'Screenshot error: {error}'**
  String lassoScreenshotErrorMessage(String error);

  /// Status or feedback message for copied message (lasso).
  ///
  /// In en, this message translates to:
  /// **'Selection copied to clipboard.'**
  String get lassoCopiedMessage;

  /// Status or feedback message for cut message (lasso).
  ///
  /// In en, this message translates to:
  /// **'Selection cut to clipboard.'**
  String get lassoCutMessage;

  /// Tooltip for locked badge (lasso).
  ///
  /// In en, this message translates to:
  /// **'Locked object (unlock to edit)'**
  String get lassoLockedBadgeTooltip;

  /// Localized tuning text for eraser radius.
  ///
  /// In en, this message translates to:
  /// **'Eraser radius'**
  String get tuningEraserRadius;

  /// Localized tuning text for erase highlighters only.
  ///
  /// In en, this message translates to:
  /// **'Erase highlighters only'**
  String get tuningEraseHighlightersOnly;

  /// Localized tuning text for highlighter width.
  ///
  /// In en, this message translates to:
  /// **'Highlighter thickness'**
  String get tuningHighlighterWidth;

  /// Localized tuning text for curve smoothing.
  ///
  /// In en, this message translates to:
  /// **'Curve smoothing (Catmull-Rom)'**
  String get tuningCurveSmoothing;

  /// Localized tuning text for simulate pressure.
  ///
  /// In en, this message translates to:
  /// **'Simulate pressure from speed (mouse/tablet fallback)'**
  String get tuningSimulatePressure;

  /// Localized tuning text for paper background.
  ///
  /// In en, this message translates to:
  /// **'Paper background:'**
  String get tuningPaperBackground;

  /// Localized tuning text for template.
  ///
  /// In en, this message translates to:
  /// **'Template:'**
  String get tuningTemplate;

  /// Localized thumbnails text for page count.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 page} other{{count} pages}}'**
  String thumbnailsPageCount(int count);

  /// Tooltip for close (thumbnails).
  ///
  /// In en, this message translates to:
  /// **'Close pages panel'**
  String get thumbnailsCloseTooltip;

  /// Localized thumbnails text for filter all.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get thumbnailsFilterAll;

  /// Localized thumbnails text for filter bookmarks.
  ///
  /// In en, this message translates to:
  /// **'Bookmarks ({count})'**
  String thumbnailsFilterBookmarks(int count);

  /// Localized thumbnails text for add page btn.
  ///
  /// In en, this message translates to:
  /// **'Page'**
  String get thumbnailsAddPageBtn;

  /// Localized thumbnails text for no bookmarks.
  ///
  /// In en, this message translates to:
  /// **'No bookmarked pages.\nUse the \"...\" menu on a page to add one.'**
  String get thumbnailsNoBookmarks;

  /// Tooltip for out (zoom).
  ///
  /// In en, this message translates to:
  /// **'Zoom out'**
  String get zoomOutTooltip;

  /// Tooltip for reset in place (zoom).
  ///
  /// In en, this message translates to:
  /// **'Reset zoom to 100% in place'**
  String get zoomResetInPlaceTooltip;

  /// Tooltip for in (zoom).
  ///
  /// In en, this message translates to:
  /// **'Zoom in'**
  String get zoomInTooltip;

  /// Tooltip for fit page (zoom).
  ///
  /// In en, this message translates to:
  /// **'Fit and center page'**
  String get zoomFitPageTooltip;

  /// Tooltip for lock (zoom).
  ///
  /// In en, this message translates to:
  /// **'Lock zoom scale (2-finger drag pans without zooming)'**
  String get zoomLockTooltip;

  /// Tooltip for unlock (zoom).
  ///
  /// In en, this message translates to:
  /// **'Zoom locked — tap to unlock'**
  String get zoomUnlockTooltip;

  /// Tooltip for pen slot (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Pen slot {slot}: {pen} (key {slot})'**
  String toolbarPenSlotTooltip(int slot, String pen);

  /// Label for read only label (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Read-Only'**
  String get toolbarReadOnlyLabel;

  /// Tooltip for read only on (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Read-Only mode active — tap to resume editing'**
  String get toolbarReadOnlyOnTooltip;

  /// Tooltip for read only off (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Read-Only mode (safe scroll & zoom without accidental marks)'**
  String get toolbarReadOnlyOffTooltip;

  /// Title for keep screen on (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Keep screen on'**
  String get toolbarKeepScreenOnTitle;

  /// Tooltip for keep screen on (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Prevent screen sleep while studying'**
  String get toolbarKeepScreenOnTooltip;

  /// Localized save text for status saving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get saveStatusSaving;

  /// Localized save text for status saved.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get saveStatusSaved;

  /// Label for to page label (back).
  ///
  /// In en, this message translates to:
  /// **'Back to page'**
  String get backToPageLabel;

  /// Tooltip for to page (back).
  ///
  /// In en, this message translates to:
  /// **'Re-center the active page'**
  String get backToPageTooltip;

  /// Localized diag text for page.
  ///
  /// In en, this message translates to:
  /// **'Page {current}/{total}'**
  String diagPage(int current, int total);

  /// Localized diag text for input.
  ///
  /// In en, this message translates to:
  /// **'Input: {kind}'**
  String diagInput(String kind);

  /// Localized diag text for input stylus.
  ///
  /// In en, this message translates to:
  /// **'Stylus'**
  String get diagInputStylus;

  /// Localized diag text for input stylus eraser.
  ///
  /// In en, this message translates to:
  /// **'Stylus (Eraser)'**
  String get diagInputStylusEraser;

  /// Localized diag text for input touch.
  ///
  /// In en, this message translates to:
  /// **'Touch'**
  String get diagInputTouch;

  /// Localized diag text for input mouse.
  ///
  /// In en, this message translates to:
  /// **'Mouse'**
  String get diagInputMouse;

  /// Localized diag text for input trackpad.
  ///
  /// In en, this message translates to:
  /// **'Trackpad'**
  String get diagInputTrackpad;

  /// Localized diag text for pressure.
  ///
  /// In en, this message translates to:
  /// **'Pressure ({tag}): {value}'**
  String diagPressure(String tag, String value);

  /// Localized diag text for strokes.
  ///
  /// In en, this message translates to:
  /// **'Strokes: {count}'**
  String diagStrokes(int count);

  /// Localized diag text for points.
  ///
  /// In en, this message translates to:
  /// **'Pts: {raw}→{committed}'**
  String diagPoints(int raw, int committed);

  /// Localized diag text for rejected touches.
  ///
  /// In en, this message translates to:
  /// **'Ignored touch: {count}'**
  String diagRejectedTouches(int count);

  /// Localized object text for text placeholder.
  ///
  /// In en, this message translates to:
  /// **'Text...'**
  String get objectTextPlaceholder;

  /// Hint text for text (object).
  ///
  /// In en, this message translates to:
  /// **'Type text...'**
  String get objectTextHint;

  /// Hint text for sticky (object).
  ///
  /// In en, this message translates to:
  /// **'Quick note...'**
  String get objectStickyHint;

  /// Localized object text for font decrease.
  ///
  /// In en, this message translates to:
  /// **'Decrease font size'**
  String get objectFontDecrease;

  /// Localized object text for font increase.
  ///
  /// In en, this message translates to:
  /// **'Increase font size'**
  String get objectFontIncrease;

  /// Localized object text for bold.
  ///
  /// In en, this message translates to:
  /// **'Bold'**
  String get objectBold;

  /// Localized object text for italic.
  ///
  /// In en, this message translates to:
  /// **'Italic'**
  String get objectItalic;

  /// Localized object text for align left.
  ///
  /// In en, this message translates to:
  /// **'Align left'**
  String get objectAlignLeft;

  /// Localized object text for align center.
  ///
  /// In en, this message translates to:
  /// **'Align center'**
  String get objectAlignCenter;

  /// Localized object text for align right.
  ///
  /// In en, this message translates to:
  /// **'Align right'**
  String get objectAlignRight;

  /// Localized object text for font minus.
  ///
  /// In en, this message translates to:
  /// **'Font -'**
  String get objectFontMinus;

  /// Localized object text for font plus.
  ///
  /// In en, this message translates to:
  /// **'Font +'**
  String get objectFontPlus;

  /// Localized object text for auto adaptive.
  ///
  /// In en, this message translates to:
  /// **'Auto (adaptive to paper)'**
  String get objectAutoAdaptive;

  /// Localized object text for border thinner.
  ///
  /// In en, this message translates to:
  /// **'Thinner border'**
  String get objectBorderThinner;

  /// Localized object text for border thicker.
  ///
  /// In en, this message translates to:
  /// **'Thicker border'**
  String get objectBorderThicker;

  /// Localized object text for lock.
  ///
  /// In en, this message translates to:
  /// **'Lock object'**
  String get objectLock;

  /// Localized object text for unlock.
  ///
  /// In en, this message translates to:
  /// **'Unlock object'**
  String get objectUnlock;

  /// Localized object text for delete.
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

  /// Localized sidebar text for tab thumbnails.
  ///
  /// In en, this message translates to:
  /// **'Pages'**
  String get sidebarTabThumbnails;

  /// Localized sidebar text for tab outline.
  ///
  /// In en, this message translates to:
  /// **'Outline'**
  String get sidebarTabOutline;

  /// Localized sidebar text for tab bookmarks.
  ///
  /// In en, this message translates to:
  /// **'Bookmarks'**
  String get sidebarTabBookmarks;

  /// Tooltip for reorder (sidebar).
  ///
  /// In en, this message translates to:
  /// **'Drag to reorder page'**
  String get sidebarReorderTooltip;

  /// Localized outline text for section manual.
  ///
  /// In en, this message translates to:
  /// **'Manual outline'**
  String get outlineSectionManual;

  /// Localized outline text for section pdf.
  ///
  /// In en, this message translates to:
  /// **'PDF table of contents'**
  String get outlineSectionPdf;

  /// Localized outline text for set current heading btn.
  ///
  /// In en, this message translates to:
  /// **'Edit page {page} heading'**
  String outlineSetCurrentHeadingBtn(int page);

  /// Localized outline text for add current heading btn.
  ///
  /// In en, this message translates to:
  /// **'Add heading for page {page}'**
  String outlineAddCurrentHeadingBtn(int page);

  /// Localized outline text for empty state.
  ///
  /// In en, this message translates to:
  /// **'No outline headings or PDF bookmarks yet.\nAdd a heading to any page to build a quick table of contents.'**
  String get outlineEmptyState;

  /// Title for dialog (outline).
  ///
  /// In en, this message translates to:
  /// **'Page {page} outline heading'**
  String outlineDialogTitle(int page);

  /// Hint text for dialog (outline).
  ///
  /// In en, this message translates to:
  /// **'e.g. Chapter 2 — Thermodynamics'**
  String get outlineDialogHint;

  /// Localized outline text for remove btn.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get outlineRemoveBtn;

  /// Title for menu edit outline (page).
  ///
  /// In en, this message translates to:
  /// **'Set outline heading…'**
  String get pageMenuEditOutlineTitle;

  /// Localized page text for menu go to page.
  ///
  /// In en, this message translates to:
  /// **'Go to page… (Ctrl+G)'**
  String get pageMenuGoToPage;

  /// Title for to page (jump).
  ///
  /// In en, this message translates to:
  /// **'Go to page'**
  String get jumpToPageTitle;

  /// Label for to page label (jump).
  ///
  /// In en, this message translates to:
  /// **'Page number (1–{total})'**
  String jumpToPageLabel(int total);

  /// Status or feedback message for to page invalid error (jump).
  ///
  /// In en, this message translates to:
  /// **'Enter a page number between 1 and {total}'**
  String jumpToPageInvalidError(int total);

  /// Localized jump text for to page confirm.
  ///
  /// In en, this message translates to:
  /// **'Go'**
  String get jumpToPageConfirm;

  /// Tooltip for go to page (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Go to page… (Ctrl+G)'**
  String get toolbarGoToPageTooltip;

  /// Tooltip for search (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Search in notebook (Ctrl+F)'**
  String get toolbarSearchTooltip;

  /// Hint text for notebook (search).
  ///
  /// In en, this message translates to:
  /// **'Search titles, text, notes, PDF…'**
  String get searchNotebookHint;

  /// Localized search text for results count.
  ///
  /// In en, this message translates to:
  /// **'{current} / {total}'**
  String searchResultsCount(int current, int total);

  /// Localized search text for no results.
  ///
  /// In en, this message translates to:
  /// **'No matches found'**
  String get searchNoResults;

  /// Tooltip for previous (search).
  ///
  /// In en, this message translates to:
  /// **'Previous match'**
  String get searchPreviousTooltip;

  /// Tooltip for next (search).
  ///
  /// In en, this message translates to:
  /// **'Next match'**
  String get searchNextTooltip;

  /// Tooltip for close (search).
  ///
  /// In en, this message translates to:
  /// **'Close search (Esc)'**
  String get searchCloseTooltip;

  /// Localized search text for match kind outline.
  ///
  /// In en, this message translates to:
  /// **'Outline'**
  String get searchMatchKindOutline;

  /// Localized search text for match kind text.
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get searchMatchKindText;

  /// Localized search text for match kind sticky.
  ///
  /// In en, this message translates to:
  /// **'Note'**
  String get searchMatchKindSticky;

  /// Localized search text for match kind pdf.
  ///
  /// In en, this message translates to:
  /// **'PDF'**
  String get searchMatchKindPdf;

  /// Localized search text for page badge.
  ///
  /// In en, this message translates to:
  /// **'p. {page}'**
  String searchPageBadge(int page);

  /// Label for reading filter label (pdf).
  ///
  /// In en, this message translates to:
  /// **'PDF reading filter'**
  String get pdfReadingFilterLabel;

  /// Hint text for reading filter (pdf).
  ///
  /// In en, this message translates to:
  /// **'Screen-only — PDF exports remain original'**
  String get pdfReadingFilterHint;

  /// Localized pdf text for filter original.
  ///
  /// In en, this message translates to:
  /// **'Original'**
  String get pdfFilterOriginal;

  /// Localized pdf text for filter night.
  ///
  /// In en, this message translates to:
  /// **'Night'**
  String get pdfFilterNight;

  /// Localized pdf text for filter sepia.
  ///
  /// In en, this message translates to:
  /// **'Sepia'**
  String get pdfFilterSepia;

  /// Localized sticky text for color yellow.
  ///
  /// In en, this message translates to:
  /// **'Yellow'**
  String get stickyColorYellow;

  /// Localized sticky text for color blue.
  ///
  /// In en, this message translates to:
  /// **'Sky blue'**
  String get stickyColorBlue;

  /// Localized sticky text for color pink.
  ///
  /// In en, this message translates to:
  /// **'Pink'**
  String get stickyColorPink;

  /// Title for slot (pen).
  ///
  /// In en, this message translates to:
  /// **'Pen {slot}'**
  String penSlotTitle(int slot);

  /// Localized pen text for popover hold straight line.
  ///
  /// In en, this message translates to:
  /// **'Hold for straight line'**
  String get penPopoverHoldStraightLine;

  /// Tooltip for popover hold straight line (pen).
  ///
  /// In en, this message translates to:
  /// **'Hold the stylus still at the end of a stroke to snap into a straight line or geometric shape'**
  String get penPopoverHoldStraightLineTooltip;

  /// Tooltip for popover stabilization (pen).
  ///
  /// In en, this message translates to:
  /// **'Smooths hand tremor while drawing (0% = zero-lag raw response)'**
  String get penPopoverStabilizationTooltip;

  /// Label for popover color label (pen).
  ///
  /// In en, this message translates to:
  /// **'Color'**
  String get penPopoverColorLabel;

  /// Tooltip for popover add custom color (pen).
  ///
  /// In en, this message translates to:
  /// **'Add custom color'**
  String get penPopoverAddCustomColorTooltip;

  /// Tooltip for popover color wheel (pen).
  ///
  /// In en, this message translates to:
  /// **'Custom color picker'**
  String get penPopoverColorWheelTooltip;

  /// Hint text for popover remove custom color (pen).
  ///
  /// In en, this message translates to:
  /// **'Long-press to remove'**
  String get penPopoverRemoveCustomColorHint;

  /// Tooltip for popover decrease (pen).
  ///
  /// In en, this message translates to:
  /// **'Decrease'**
  String get penPopoverDecreaseTooltip;

  /// Tooltip for popover increase (pen).
  ///
  /// In en, this message translates to:
  /// **'Increase'**
  String get penPopoverIncreaseTooltip;

  /// Title for popover (highlighter).
  ///
  /// In en, this message translates to:
  /// **'Highlighter'**
  String get highlighterPopoverTitle;

  /// Localized highlighter text for preview sample.
  ///
  /// In en, this message translates to:
  /// **'Highlight your notes'**
  String get highlighterPreviewSample;

  /// Tooltip for highlighter (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Highlighter — tap again for options'**
  String get toolbarHighlighterTooltip;

  /// Title for picker (color).
  ///
  /// In en, this message translates to:
  /// **'Custom Color'**
  String get colorPickerTitle;

  /// Label for picker hex label (color).
  ///
  /// In en, this message translates to:
  /// **'Hex'**
  String get colorPickerHexLabel;

  /// Localized color text for picker save to palette.
  ///
  /// In en, this message translates to:
  /// **'Save & Apply'**
  String get colorPickerSaveToPalette;

  /// Localized color text for picker apply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get colorPickerApply;

  /// Localized shape text for line.
  ///
  /// In en, this message translates to:
  /// **'Line'**
  String get shapeLine;

  /// Localized shape text for parabola.
  ///
  /// In en, this message translates to:
  /// **'Parabola'**
  String get shapeParabola;

  /// Localized shape text for rounded rect.
  ///
  /// In en, this message translates to:
  /// **'Rounded Rect'**
  String get shapeRoundedRect;

  /// Localized shape text for right triangle.
  ///
  /// In en, this message translates to:
  /// **'Right Triangle'**
  String get shapeRightTriangle;

  /// Localized shape text for pentagon.
  ///
  /// In en, this message translates to:
  /// **'Pentagon'**
  String get shapePentagon;

  /// Localized shape text for hexagon.
  ///
  /// In en, this message translates to:
  /// **'Hexagon'**
  String get shapeHexagon;

  /// Localized shape text for cartesian axes.
  ///
  /// In en, this message translates to:
  /// **'Axes (L)'**
  String get shapeCartesianAxes;

  /// Localized shape text for cuboid.
  ///
  /// In en, this message translates to:
  /// **'Cuboid'**
  String get shapeCuboid;

  /// Localized shape text for square pyramid.
  ///
  /// In en, this message translates to:
  /// **'Square Pyramid'**
  String get shapeSquarePyramid;

  /// Localized shape text for triangular prism.
  ///
  /// In en, this message translates to:
  /// **'Triangular Prism'**
  String get shapeTriangularPrism;

  /// Localized shape text for sphere.
  ///
  /// In en, this message translates to:
  /// **'Sphere'**
  String get shapeSphere;

  /// Localized shape text for cone.
  ///
  /// In en, this message translates to:
  /// **'Cone'**
  String get shapeCone;

  /// Localized shape text for cylinder.
  ///
  /// In en, this message translates to:
  /// **'Cylinder'**
  String get shapeCylinder;

  /// Localized shape text for hollow cylinder.
  ///
  /// In en, this message translates to:
  /// **'Hollow Cylinder'**
  String get shapeHollowCylinder;

  /// Localized shape text for paraboloid.
  ///
  /// In en, this message translates to:
  /// **'Paraboloid'**
  String get shapeParaboloid;

  /// Localized shape text for frustum.
  ///
  /// In en, this message translates to:
  /// **'Frustum'**
  String get shapeFrustum;

  /// Localized shape text for page2 d.
  ///
  /// In en, this message translates to:
  /// **'2D Shapes'**
  String get shapePage2D;

  /// Localized shape text for page3 d.
  ///
  /// In en, this message translates to:
  /// **'3D STEM'**
  String get shapePage3D;

  /// Localized shape text for popover border style.
  ///
  /// In en, this message translates to:
  /// **'Border style'**
  String get shapePopoverBorderStyle;

  /// Localized shape text for popover fill color.
  ///
  /// In en, this message translates to:
  /// **'Fill color'**
  String get shapePopoverFillColor;

  /// Localized shape text for popover no fill.
  ///
  /// In en, this message translates to:
  /// **'No fill'**
  String get shapePopoverNoFill;

  /// Localized shape text for bar border color.
  ///
  /// In en, this message translates to:
  /// **'Border color'**
  String get shapeBarBorderColor;

  /// Localized shape text for bar duplicate.
  ///
  /// In en, this message translates to:
  /// **'Duplicate'**
  String get shapeBarDuplicate;

  /// Localized shape text for bar border style.
  ///
  /// In en, this message translates to:
  /// **'Border style: {style}'**
  String shapeBarBorderStyle(String style);

  /// Localized shape text for bar border width.
  ///
  /// In en, this message translates to:
  /// **'Border width'**
  String get shapeBarBorderWidth;

  /// Localized shape text for bar fill color.
  ///
  /// In en, this message translates to:
  /// **'Fill color'**
  String get shapeBarFillColor;

  /// Tooltip for bar rotate (shape).
  ///
  /// In en, this message translates to:
  /// **'Drag to rotate (snaps at 15°)'**
  String get shapeBarRotateTooltip;

  /// Localized template text for engineering grid.
  ///
  /// In en, this message translates to:
  /// **'Engineering 5×5'**
  String get templateEngineeringGrid;

  /// Localized template text for isometric.
  ///
  /// In en, this message translates to:
  /// **'Isometric'**
  String get templateIsometric;

  /// Localized template text for cornell.
  ///
  /// In en, this message translates to:
  /// **'Cornell Notes'**
  String get templateCornell;

  /// Localized create text for notebook page size.
  ///
  /// In en, this message translates to:
  /// **'Page size'**
  String get createNotebookPageSize;

  /// Localized create text for notebook orientation.
  ///
  /// In en, this message translates to:
  /// **'Orientation'**
  String get createNotebookOrientation;

  /// Localized page text for size a4.
  ///
  /// In en, this message translates to:
  /// **'A4'**
  String get pageSizeA4;

  /// Localized page text for size a5.
  ///
  /// In en, this message translates to:
  /// **'A5'**
  String get pageSizeA5;

  /// Localized page text for size us letter.
  ///
  /// In en, this message translates to:
  /// **'US Letter'**
  String get pageSizeUsLetter;

  /// Localized page text for size widescreen.
  ///
  /// In en, this message translates to:
  /// **'16:9'**
  String get pageSizeWidescreen;

  /// Localized page text for orientation portrait.
  ///
  /// In en, this message translates to:
  /// **'Portrait'**
  String get pageOrientationPortrait;

  /// Localized page text for orientation landscape.
  ///
  /// In en, this message translates to:
  /// **'Landscape'**
  String get pageOrientationLandscape;

  /// Tooltip for view grid (library).
  ///
  /// In en, this message translates to:
  /// **'Grid view'**
  String get libraryViewGridTooltip;

  /// Tooltip for view list (library).
  ///
  /// In en, this message translates to:
  /// **'List view'**
  String get libraryViewListTooltip;

  /// Localized library text for keep folders on top.
  ///
  /// In en, this message translates to:
  /// **'Keep folders on top'**
  String get libraryKeepFoldersOnTop;

  /// Localized library text for section pinned.
  ///
  /// In en, this message translates to:
  /// **'Pinned'**
  String get librarySectionPinned;

  /// Localized library text for section notebooks.
  ///
  /// In en, this message translates to:
  /// **'Notebooks'**
  String get librarySectionNotebooks;

  /// Localized notebook text for card pin.
  ///
  /// In en, this message translates to:
  /// **'Pin to top'**
  String get notebookCardPin;

  /// Localized notebook text for card unpin.
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get notebookCardUnpin;

  /// Tooltip for card pinned (notebook).
  ///
  /// In en, this message translates to:
  /// **'Pinned notebook'**
  String get notebookCardPinnedTooltip;

  /// Tooltip for shortcuts (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Keyboard shortcuts (?)'**
  String get toolbarShortcutsTooltip;

  /// Title for dialog (shortcuts).
  ///
  /// In en, this message translates to:
  /// **'Keyboard Shortcuts'**
  String get shortcutsDialogTitle;

  /// Title for dialog sub (shortcuts).
  ///
  /// In en, this message translates to:
  /// **'Single-key shortcuts pause automatically while typing in text boxes or search.'**
  String get shortcutsDialogSubtitle;

  /// Localized shortcuts text for section tools.
  ///
  /// In en, this message translates to:
  /// **'Tools'**
  String get shortcutsSectionTools;

  /// Localized shortcuts text for section navigation zoom.
  ///
  /// In en, this message translates to:
  /// **'Navigation & Zoom'**
  String get shortcutsSectionNavigationZoom;

  /// Localized shortcuts text for section editing view.
  ///
  /// In en, this message translates to:
  /// **'Editing & View'**
  String get shortcutsSectionEditingView;

  /// Localized shortcut text for pen slots.
  ///
  /// In en, this message translates to:
  /// **'Select Pen Slot 1 / 2 / 3'**
  String get shortcutPenSlots;

  /// Localized shortcut text for highlighter.
  ///
  /// In en, this message translates to:
  /// **'Highlighter'**
  String get shortcutHighlighter;

  /// Localized shortcut text for eraser.
  ///
  /// In en, this message translates to:
  /// **'Eraser'**
  String get shortcutEraser;

  /// Localized shortcut text for lasso.
  ///
  /// In en, this message translates to:
  /// **'Lasso selection'**
  String get shortcutLasso;

  /// Localized shortcut text for shapes.
  ///
  /// In en, this message translates to:
  /// **'Shapes tool'**
  String get shortcutShapes;

  /// Localized shortcut text for text box.
  ///
  /// In en, this message translates to:
  /// **'Text Box'**
  String get shortcutTextBox;

  /// Localized shortcut text for search.
  ///
  /// In en, this message translates to:
  /// **'Search in notebook'**
  String get shortcutSearch;

  /// Localized shortcut text for go to page.
  ///
  /// In en, this message translates to:
  /// **'Jump to page'**
  String get shortcutGoToPage;

  /// Localized shortcut text for zoom in.
  ///
  /// In en, this message translates to:
  /// **'Zoom in'**
  String get shortcutZoomIn;

  /// Localized shortcut text for zoom out.
  ///
  /// In en, this message translates to:
  /// **'Zoom out'**
  String get shortcutZoomOut;

  /// Localized shortcut text for zoom reset.
  ///
  /// In en, this message translates to:
  /// **'Reset zoom (100% / fit)'**
  String get shortcutZoomReset;

  /// Localized shortcut text for undo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get shortcutUndo;

  /// Localized shortcut text for redo.
  ///
  /// In en, this message translates to:
  /// **'Redo'**
  String get shortcutRedo;

  /// Localized shortcut text for copy cut paste.
  ///
  /// In en, this message translates to:
  /// **'Copy / Cut / Paste selection'**
  String get shortcutCopyCutPaste;

  /// Localized shortcut text for delete selection.
  ///
  /// In en, this message translates to:
  /// **'Delete selection'**
  String get shortcutDeleteSelection;

  /// Localized shortcut text for fullscreen zen.
  ///
  /// In en, this message translates to:
  /// **'Toggle fullscreen / Zen toolbar'**
  String get shortcutFullscreenZen;

  /// Localized shortcut text for help dialog.
  ///
  /// In en, this message translates to:
  /// **'Show keyboard shortcuts'**
  String get shortcutHelpDialog;

  /// Tooltip for exit zen (editor).
  ///
  /// In en, this message translates to:
  /// **'Exit Zen mode (F11)'**
  String get editorExitZenTooltip;

  /// Localized toolbar text for insert space.
  ///
  /// In en, this message translates to:
  /// **'Space'**
  String get toolbarInsertSpace;

  /// Tooltip for insert space (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Insert or compact vertical space (I)'**
  String get toolbarInsertSpaceTooltip;

  /// Localized shortcut text for insert space.
  ///
  /// In en, this message translates to:
  /// **'Insert vertical space'**
  String get shortcutInsertSpace;

  /// Label for cut delta label (space).
  ///
  /// In en, this message translates to:
  /// **'{delta} pt'**
  String spaceCutDeltaLabel(String delta);

  /// Localized toolbar text for geometry tools.
  ///
  /// In en, this message translates to:
  /// **'Ruler'**
  String get toolbarGeometryTools;

  /// Tooltip for geometry tools (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Virtual ruler, set squares & protractor (R)'**
  String get toolbarGeometryToolsTooltip;

  /// Localized geometry text for tool ruler.
  ///
  /// In en, this message translates to:
  /// **'Ruler'**
  String get geometryToolRuler;

  /// Localized geometry text for tool set square45.
  ///
  /// In en, this message translates to:
  /// **'45° Square'**
  String get geometryToolSetSquare45;

  /// Localized geometry text for tool set square3060.
  ///
  /// In en, this message translates to:
  /// **'30°/60° Square'**
  String get geometryToolSetSquare3060;

  /// Localized geometry text for tool protractor.
  ///
  /// In en, this message translates to:
  /// **'Protractor'**
  String get geometryToolProtractor;

  /// Localized geometry text for tool rotate45.
  ///
  /// In en, this message translates to:
  /// **'+45°'**
  String get geometryToolRotate45;

  /// Localized geometry text for tool rotate90.
  ///
  /// In en, this message translates to:
  /// **'+90°'**
  String get geometryToolRotate90;

  /// Tooltip for tool rotate45 (geometry).
  ///
  /// In en, this message translates to:
  /// **'Rotate +45°'**
  String get geometryToolRotate45Tooltip;

  /// Tooltip for tool rotate90 (geometry).
  ///
  /// In en, this message translates to:
  /// **'Rotate +90°'**
  String get geometryToolRotate90Tooltip;

  /// Tooltip for tool rotate handle (geometry).
  ///
  /// In en, this message translates to:
  /// **'Drag to rotate (snaps to 0°/45°/90°)'**
  String get geometryToolRotateHandleTooltip;

  /// Tooltip for tool hide (geometry).
  ///
  /// In en, this message translates to:
  /// **'Hide geometry tool (R)'**
  String get geometryToolHideTooltip;

  /// Localized shortcut text for geometry tool.
  ///
  /// In en, this message translates to:
  /// **'Toggle virtual ruler & geometry tools'**
  String get shortcutGeometryTool;

  /// Localized geometry text for readout cm.
  ///
  /// In en, this message translates to:
  /// **'{value} cm'**
  String geometryReadoutCm(String value);

  /// Localized geometry text for readout deg.
  ///
  /// In en, this message translates to:
  /// **'{value}°'**
  String geometryReadoutDeg(String value);

  /// Label for notebook type label (create).
  ///
  /// In en, this message translates to:
  /// **'Document type'**
  String get createNotebookTypeLabel;

  /// Localized notebook text for type standard.
  ///
  /// In en, this message translates to:
  /// **'Notebook'**
  String get notebookTypeStandard;

  /// Localized notebook text for type whiteboard.
  ///
  /// In en, this message translates to:
  /// **'Infinite Whiteboard'**
  String get notebookTypeWhiteboard;

  /// Localized whiteboard text for badge.
  ///
  /// In en, this message translates to:
  /// **'Whiteboard'**
  String get whiteboardBadge;

  /// Hint text for canvas (whiteboard).
  ///
  /// In en, this message translates to:
  /// **'Unbounded 2D canvas — pan & zoom freely (15%–500%)'**
  String get whiteboardCanvasHint;

  /// Localized whiteboard text for fit to content.
  ///
  /// In en, this message translates to:
  /// **'Fit to content'**
  String get whiteboardFitToContent;

  /// Tooltip for fit to content (whiteboard).
  ///
  /// In en, this message translates to:
  /// **'Fit all content in view (F)'**
  String get whiteboardFitToContentTooltip;

  /// Localized whiteboard text for toggle minimap.
  ///
  /// In en, this message translates to:
  /// **'Minimap'**
  String get whiteboardToggleMinimap;

  /// Tooltip for toggle minimap (whiteboard).
  ///
  /// In en, this message translates to:
  /// **'Show/hide minimap (M)'**
  String get whiteboardToggleMinimapTooltip;

  /// Title for minimap (whiteboard).
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get whiteboardMinimapTitle;

  /// Localized shortcut text for fit to content.
  ///
  /// In en, this message translates to:
  /// **'Fit whiteboard to content'**
  String get shortcutFitToContent;

  /// Localized shortcut text for toggle minimap.
  ///
  /// In en, this message translates to:
  /// **'Toggle whiteboard minimap'**
  String get shortcutToggleMinimap;

  /// Localized toolbar text for equation.
  ///
  /// In en, this message translates to:
  /// **'Equation'**
  String get toolbarEquation;

  /// Tooltip for equation (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Insert LaTeX equation (Q)'**
  String get toolbarEquationTooltip;

  /// Localized toolbar text for study tape.
  ///
  /// In en, this message translates to:
  /// **'Tape'**
  String get toolbarStudyTape;

  /// Tooltip for study tape (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Study Tape — tap to cover and reveal notes (K)'**
  String get toolbarStudyTapeTooltip;

  /// Title for dialog (equation).
  ///
  /// In en, this message translates to:
  /// **'LaTeX Equation'**
  String get equationDialogTitle;

  /// Title for dialog edit (equation).
  ///
  /// In en, this message translates to:
  /// **'Edit LaTeX Equation'**
  String get equationDialogEditTitle;

  /// Label for dialog input label (equation).
  ///
  /// In en, this message translates to:
  /// **'LaTeX expression'**
  String get equationDialogInputLabel;

  /// Hint text for dialog input (equation).
  ///
  /// In en, this message translates to:
  /// **'e.g. \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}'**
  String get equationDialogInputHint;

  /// Label for dialog preview label (equation).
  ///
  /// In en, this message translates to:
  /// **'Live preview'**
  String get equationDialogPreviewLabel;

  /// Localized equation text for dialog preview empty.
  ///
  /// In en, this message translates to:
  /// **'Type a LaTeX formula or tap a symbol chip below'**
  String get equationDialogPreviewEmpty;

  /// Localized equation text for dialog quick symbols.
  ///
  /// In en, this message translates to:
  /// **'STEM symbols'**
  String get equationDialogQuickSymbols;

  /// Localized equation text for dialog font size.
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get equationDialogFontSize;

  /// Localized equation text for dialog color.
  ///
  /// In en, this message translates to:
  /// **'Color'**
  String get equationDialogColor;

  /// Localized equation text for dialog insert.
  ///
  /// In en, this message translates to:
  /// **'Insert'**
  String get equationDialogInsert;

  /// Localized object text for edit equation.
  ///
  /// In en, this message translates to:
  /// **'Edit LaTeX'**
  String get objectEditEquation;

  /// Localized study text for tape show all.
  ///
  /// In en, this message translates to:
  /// **'Show all tape'**
  String get studyTapeShowAll;

  /// Localized study text for tape hide all.
  ///
  /// In en, this message translates to:
  /// **'Hide all tape'**
  String get studyTapeHideAll;

  /// Tooltip for tape reveal (study).
  ///
  /// In en, this message translates to:
  /// **'Tap to reveal'**
  String get studyTapeRevealTooltip;

  /// Tooltip for tape hide (study).
  ///
  /// In en, this message translates to:
  /// **'Tap to hide'**
  String get studyTapeHideTooltip;

  /// Localized shortcut text for equation.
  ///
  /// In en, this message translates to:
  /// **'Insert LaTeX equation'**
  String get shortcutEquation;

  /// Localized shortcut text for study tape.
  ///
  /// In en, this message translates to:
  /// **'Study Tape tool'**
  String get shortcutStudyTape;

  /// Localized shape text for section stem.
  ///
  /// In en, this message translates to:
  /// **'STEM Shapes'**
  String get shapeSectionStem;

  /// Localized shape text for vector.
  ///
  /// In en, this message translates to:
  /// **'Vector'**
  String get shapeVector;

  /// Localized shape text for curly bracket.
  ///
  /// In en, this message translates to:
  /// **'Curly Bracket'**
  String get shapeCurlyBracket;

  /// Localized shape text for polyline.
  ///
  /// In en, this message translates to:
  /// **'Polyline'**
  String get shapePolyline;

  /// Localized shape text for axes four quadrant.
  ///
  /// In en, this message translates to:
  /// **'4 Quadrants'**
  String get shapeAxesFourQuadrant;

  /// Localized shape text for axes first quadrant.
  ///
  /// In en, this message translates to:
  /// **'1st Quadrant'**
  String get shapeAxesFirstQuadrant;

  /// Localized shape text for bracket left.
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get shapeBracketLeft;

  /// Localized shape text for bracket right.
  ///
  /// In en, this message translates to:
  /// **'Right'**
  String get shapeBracketRight;

  /// Localized shape text for bracket top.
  ///
  /// In en, this message translates to:
  /// **'Top'**
  String get shapeBracketTop;

  /// Localized shape text for bracket bottom.
  ///
  /// In en, this message translates to:
  /// **'Bottom'**
  String get shapeBracketBottom;

  /// Localized shape text for polyline open.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get shapePolylineOpen;

  /// Localized shape text for polyline closed.
  ///
  /// In en, this message translates to:
  /// **'Closed'**
  String get shapePolylineClosed;

  /// Localized polyline text for hint status.
  ///
  /// In en, this message translates to:
  /// **'Tap to add vertices ({count}) • Double-tap or Enter to finish'**
  String polylineHintStatus(int count);

  /// Localized polyline text for confirm action.
  ///
  /// In en, this message translates to:
  /// **'Finish'**
  String get polylineConfirmAction;

  /// Localized polyline text for close loop action.
  ///
  /// In en, this message translates to:
  /// **'Close shape'**
  String get polylineCloseLoopAction;

  /// Localized polyline text for undo vertex action.
  ///
  /// In en, this message translates to:
  /// **'Undo point'**
  String get polylineUndoVertexAction;

  /// Label for pdf page range label (export).
  ///
  /// In en, this message translates to:
  /// **'Page range'**
  String get exportPdfPageRangeLabel;

  /// Localized export text for pdf range all.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get exportPdfRangeAll;

  /// Localized export text for pdf range current.
  ///
  /// In en, this message translates to:
  /// **'Current ({page})'**
  String exportPdfRangeCurrent(int page);

  /// Localized export text for pdf range bookmarked.
  ///
  /// In en, this message translates to:
  /// **'Bookmarked ({count})'**
  String exportPdfRangeBookmarked(int count);

  /// Localized export text for pdf range custom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get exportPdfRangeCustom;

  /// Hint text for pdf range custom (export).
  ///
  /// In en, this message translates to:
  /// **'e.g. 1-3, 5, 8'**
  String get exportPdfRangeCustomHint;

  /// Localized export text for pdf range custom invalid.
  ///
  /// In en, this message translates to:
  /// **'Enter valid pages between 1 and {maxPage}'**
  String exportPdfRangeCustomInvalid(int maxPage);

  /// Label for pdf study tape label (export).
  ///
  /// In en, this message translates to:
  /// **'Study Tape'**
  String get exportPdfStudyTapeLabel;

  /// Localized export text for pdf study tape current.
  ///
  /// In en, this message translates to:
  /// **'Current state'**
  String get exportPdfStudyTapeCurrent;

  /// Localized export text for pdf study tape hidden.
  ///
  /// In en, this message translates to:
  /// **'All hidden (worksheet)'**
  String get exportPdfStudyTapeHidden;

  /// Localized export text for pdf study tape revealed.
  ///
  /// In en, this message translates to:
  /// **'All revealed'**
  String get exportPdfStudyTapeRevealed;

  /// Localized export text for pdf study tape exclude.
  ///
  /// In en, this message translates to:
  /// **'Exclude tape'**
  String get exportPdfStudyTapeExclude;

  /// Localized export text for pdf whiteboard tiling.
  ///
  /// In en, this message translates to:
  /// **'Multi-page A4 tiling'**
  String get exportPdfWhiteboardTiling;

  /// Localized export text for pdf whiteboard tiling sub.
  ///
  /// In en, this message translates to:
  /// **'Split large whiteboards across printable A4 tiles, skipping empty areas'**
  String get exportPdfWhiteboardTilingSub;

  /// Localized export text for pdf rasterize.
  ///
  /// In en, this message translates to:
  /// **'Rasterized PDF (compatibility)'**
  String get exportPdfRasterize;

  /// Localized export text for pdf rasterize sub.
  ///
  /// In en, this message translates to:
  /// **'Render pages as high-DPI images for legacy printers and PDF viewers'**
  String get exportPdfRasterizeSub;

  /// Tooltip for select mode (library).
  ///
  /// In en, this message translates to:
  /// **'Select notebooks'**
  String get librarySelectModeTooltip;

  /// Label for select mode label (library).
  ///
  /// In en, this message translates to:
  /// **'Select'**
  String get librarySelectModeLabel;

  /// Localized library text for selected count.
  ///
  /// In en, this message translates to:
  /// **'{count} selected'**
  String librarySelectedCount(int count);

  /// Localized library text for select all.
  ///
  /// In en, this message translates to:
  /// **'Select all'**
  String get librarySelectAll;

  /// Localized library text for clear selection.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get libraryClearSelection;

  /// Localized library text for bulk export pdf.
  ///
  /// In en, this message translates to:
  /// **'Bulk Export PDF'**
  String get libraryBulkExportPdf;

  /// Localized library text for bulk export summary.
  ///
  /// In en, this message translates to:
  /// **'Export {count} selected notebooks to a folder'**
  String libraryBulkExportSummary(int count);

  /// Localized library text for bulk export pick folder.
  ///
  /// In en, this message translates to:
  /// **'Choose folder'**
  String get libraryBulkExportPickFolder;

  /// Title for bulk export progress (library).
  ///
  /// In en, this message translates to:
  /// **'Exporting notebooks…'**
  String get libraryBulkExportProgressTitle;

  /// Localized library text for bulk export progress detail.
  ///
  /// In en, this message translates to:
  /// **'{completed} of {total}: {title}'**
  String libraryBulkExportProgressDetail(
    int completed,
    int total,
    String title,
  );

  /// Status or feedback message for bulk export done message (library).
  ///
  /// In en, this message translates to:
  /// **'Exported {count} PDF files to {folder}'**
  String libraryBulkExportDoneMessage(int count, String folder);

  /// Status or feedback message for bulk export partial message (library).
  ///
  /// In en, this message translates to:
  /// **'Exported {succeeded} PDFs ({failed} failed)'**
  String libraryBulkExportPartialMessage(int succeeded, int failed);

  /// Localized settings text for stylus gestures section.
  ///
  /// In en, this message translates to:
  /// **'Stylus & Touch Gestures'**
  String get settingsStylusGesturesSection;

  /// Hint text for stylus gestures (settings).
  ///
  /// In en, this message translates to:
  /// **'Optimize stylus barrel buttons, palm rejection, and quick touch gestures'**
  String get settingsStylusGesturesHint;

  /// Label for stylus side button label (settings).
  ///
  /// In en, this message translates to:
  /// **'Stylus side button'**
  String get settingsStylusSideButtonLabel;

  /// Localized settings text for stylus side button none.
  ///
  /// In en, this message translates to:
  /// **'Disabled'**
  String get settingsStylusSideButtonNone;

  /// Localized settings text for stylus side button eraser.
  ///
  /// In en, this message translates to:
  /// **'Hold to Erase'**
  String get settingsStylusSideButtonEraser;

  /// Localized settings text for stylus side button lasso.
  ///
  /// In en, this message translates to:
  /// **'Hold to Lasso'**
  String get settingsStylusSideButtonLasso;

  /// Label for palm cooldown label (settings).
  ///
  /// In en, this message translates to:
  /// **'Palm rejection cooldown'**
  String get settingsPalmCooldownLabel;

  /// Hint text for palm cooldown (settings).
  ///
  /// In en, this message translates to:
  /// **'Ignore accidental touch input briefly after lifting or hovering the stylus'**
  String get settingsPalmCooldownHint;

  /// Localized settings text for palm cooldown off.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get settingsPalmCooldownOff;

  /// Localized settings text for palm cooldown ms value.
  ///
  /// In en, this message translates to:
  /// **'{ms} ms'**
  String settingsPalmCooldownMsValue(int ms);

  /// Title for multi finger undo redo (settings).
  ///
  /// In en, this message translates to:
  /// **'2-finger tap Undo / 3-finger tap Redo'**
  String get settingsMultiFingerUndoRedoTitle;

  /// Localized settings text for multi finger undo redo sub.
  ///
  /// In en, this message translates to:
  /// **'Tap with 2 or 3 fingers to undo or redo without affecting pinch-zoom (paused in Read-Only)'**
  String get settingsMultiFingerUndoRedoSub;

  /// Localized stylus text for latch eraser badge.
  ///
  /// In en, this message translates to:
  /// **'Eraser (side button)'**
  String get stylusLatchEraserBadge;

  /// Localized stylus text for latch lasso badge.
  ///
  /// In en, this message translates to:
  /// **'Lasso (side button)'**
  String get stylusLatchLassoBadge;

  /// Title for password dialog (pdf).
  ///
  /// In en, this message translates to:
  /// **'Password-Protected PDF'**
  String get pdfPasswordDialogTitle;

  /// Status or feedback message for password dialog message (pdf).
  ///
  /// In en, this message translates to:
  /// **'Enter the password to unlock \"{title}\". Passwords are kept in memory only for this session.'**
  String pdfPasswordDialogMessage(String title);

  /// Label for password field label (pdf).
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get pdfPasswordFieldLabel;

  /// Hint text for password field (pdf).
  ///
  /// In en, this message translates to:
  /// **'Enter PDF password'**
  String get pdfPasswordFieldHint;

  /// Tooltip for password show (pdf).
  ///
  /// In en, this message translates to:
  /// **'Show password'**
  String get pdfPasswordShowTooltip;

  /// Tooltip for password hide (pdf).
  ///
  /// In en, this message translates to:
  /// **'Hide password'**
  String get pdfPasswordHideTooltip;

  /// Status or feedback message for password incorrect error (pdf).
  ///
  /// In en, this message translates to:
  /// **'Incorrect password. Please try again.'**
  String get pdfPasswordIncorrectError;

  /// Localized pdf text for password unlock action.
  ///
  /// In en, this message translates to:
  /// **'Unlock'**
  String get pdfPasswordUnlockAction;

  /// Status or feedback message for password cancelled message (pdf).
  ///
  /// In en, this message translates to:
  /// **'PDF unlock cancelled.'**
  String get pdfPasswordCancelledMessage;

  /// Status or feedback message for imported pdf message (intent).
  ///
  /// In en, this message translates to:
  /// **'Imported PDF \"{title}\"'**
  String intentImportedPdfMessage(String title);

  /// Status or feedback message for imported images message (intent).
  ///
  /// In en, this message translates to:
  /// **'Imported {count} shared image(s) into a new notebook'**
  String intentImportedImagesMessage(int count);

  /// Title for imported images default (intent).
  ///
  /// In en, this message translates to:
  /// **'Shared Images'**
  String get intentImportedImagesDefaultTitle;

  /// Status or feedback message for import error message (intent).
  ///
  /// In en, this message translates to:
  /// **'Could not import shared file: {error}'**
  String intentImportErrorMessage(String error);

  /// Status or feedback message for file too large message (intent).
  ///
  /// In en, this message translates to:
  /// **'Shared file exceeds the {maxMb} MB import limit and could not be imported.'**
  String intentFileTooLargeMessage(int maxMb);

  /// Localized save text for status failed.
  ///
  /// In en, this message translates to:
  /// **'Save failed'**
  String get saveStatusFailed;

  /// Localized save text for status retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get saveStatusRetry;

  /// Status or feedback message for corrupt restored message (page).
  ///
  /// In en, this message translates to:
  /// **'Page {page} ink file was corrupted and automatically restored from backup.'**
  String pageCorruptRestoredMessage(int page);

  /// Status or feedback message for corrupt quarantined message (page).
  ///
  /// In en, this message translates to:
  /// **'Page {page} ink file was corrupted and moved to quarantine.'**
  String pageCorruptQuarantinedMessage(int page);

  /// Status or feedback message for payload too large message (page).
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

  /// Title for sync (settings).
  ///
  /// In en, this message translates to:
  /// **'Sync & Portable Backup'**
  String get settingsSyncTitle;

  /// Localized settings text for sync sub.
  ///
  /// In en, this message translates to:
  /// **'Export/import .inkpack archives, Syncthing folder, or manual WebDAV sync'**
  String get settingsSyncSub;

  /// Title for dialog (sync).
  ///
  /// In en, this message translates to:
  /// **'Sync & Portable Backup'**
  String get syncDialogTitle;

  /// Localized sync text for offline first notice.
  ///
  /// In en, this message translates to:
  /// **'Offline-first: InkNotes never sends background network traffic. Sync runs only when you tap Sync Now.'**
  String get syncOfflineFirstNotice;

  /// Title for inkpack section (sync).
  ///
  /// In en, this message translates to:
  /// **'Portable Archive (.inkpack)'**
  String get syncInkpackSectionTitle;

  /// Hint text for inkpack section (sync).
  ///
  /// In en, this message translates to:
  /// **'Lossless ZIP backup of notebooks, strokes, PDFs, and images with SHA-256 integrity checks.'**
  String get syncInkpackSectionHint;

  /// Label for export library button (sync).
  ///
  /// In en, this message translates to:
  /// **'Export Library (.inkpack)'**
  String get syncExportLibraryButton;

  /// Label for import archive button (sync).
  ///
  /// In en, this message translates to:
  /// **'Import .inkpack'**
  String get syncImportArchiveButton;

  /// Localized sync text for export success.
  ///
  /// In en, this message translates to:
  /// **'Exported {notebooks} notebook(s) and {pages} page(s) to {path}'**
  String syncExportSuccess(int notebooks, int pages, String path);

  /// Localized sync text for import success.
  ///
  /// In en, this message translates to:
  /// **'Imported {notebooks} notebook(s) ({pages} page(s))'**
  String syncImportSuccess(int notebooks, int pages);

  /// Title for mode section (sync).
  ///
  /// In en, this message translates to:
  /// **'Cross-Device Sync Provider'**
  String get syncModeSectionTitle;

  /// Localized sync text for mode disabled.
  ///
  /// In en, this message translates to:
  /// **'Off (Local Only)'**
  String get syncModeDisabled;

  /// Localized sync text for mode syncthing.
  ///
  /// In en, this message translates to:
  /// **'Syncthing Folder'**
  String get syncModeSyncthing;

  /// Localized sync text for mode web dav.
  ///
  /// In en, this message translates to:
  /// **'WebDAV (Manual)'**
  String get syncModeWebDav;

  /// Label for syncthing folder label (sync).
  ///
  /// In en, this message translates to:
  /// **'External sync folder path'**
  String get syncSyncthingFolderLabel;

  /// Localized sync text for syncthing pick folder.
  ///
  /// In en, this message translates to:
  /// **'Choose folder'**
  String get syncSyncthingPickFolder;

  /// Hint text for syncthing (sync).
  ///
  /// In en, this message translates to:
  /// **'Syncs notebook manifests and pages safely while keeping library.sqlite strictly local.'**
  String get syncSyncthingHint;

  /// Label for web dav url label (sync).
  ///
  /// In en, this message translates to:
  /// **'WebDAV Server URL (HTTPS)'**
  String get syncWebDavUrlLabel;

  /// Hint text for web dav url (sync).
  ///
  /// In en, this message translates to:
  /// **'https://cloud.example.com/remote.php/dav/files/user/'**
  String get syncWebDavUrlHint;

  /// Label for web dav username label (sync).
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get syncWebDavUsernameLabel;

  /// Label for web dav password label (sync).
  ///
  /// In en, this message translates to:
  /// **'Password (session memory only)'**
  String get syncWebDavPasswordLabel;

  /// Hint text for web dav password (sync).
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

  /// Label for test connection button (sync).
  ///
  /// In en, this message translates to:
  /// **'Test Connection'**
  String get syncTestConnectionButton;

  /// Label for now button (sync).
  ///
  /// In en, this message translates to:
  /// **'Sync Now'**
  String get syncNowButton;

  /// Localized sync text for connection ok.
  ///
  /// In en, this message translates to:
  /// **'Connection succeeded'**
  String get syncConnectionOk;

  /// Localized sync text for connection failed.
  ///
  /// In en, this message translates to:
  /// **'Connection failed: {error}'**
  String syncConnectionFailed(String error);

  /// Localized sync text for completed summary.
  ///
  /// In en, this message translates to:
  /// **'Sync complete: {uploaded} uploaded, {downloaded} downloaded, {conflicts} conflict copy(ies)'**
  String syncCompletedSummary(int uploaded, int downloaded, int conflicts);

  /// Localized sync text for completed summary with deletes.
  ///
  /// In en, this message translates to:
  /// **'Sync complete: {uploaded} uploaded, {downloaded} downloaded, {deleted} deleted, {conflicts} conflict copy(ies)'**
  String syncCompletedSummaryWithDeletes(
    int uploaded,
    int downloaded,
    int deleted,
    int conflicts,
  );

  /// Status or feedback message for error message (sync).
  ///
  /// In en, this message translates to:
  /// **'Sync error: {error}'**
  String syncErrorMessage(String error);

  /// Label for last synced label (sync).
  ///
  /// In en, this message translates to:
  /// **'Last synced: {time}'**
  String syncLastSyncedLabel(String time);

  /// Label for never synced label (sync).
  ///
  /// In en, this message translates to:
  /// **'Not synced yet'**
  String get syncNeverSyncedLabel;

  /// Status or feedback message for missing config error (sync).
  ///
  /// In en, this message translates to:
  /// **'Configure a valid folder or server URL first'**
  String get syncMissingConfigError;

  /// Localized sync text for mode google drive.
  ///
  /// In en, this message translates to:
  /// **'Google Drive (Opt-in)'**
  String get syncModeGoogleDrive;

  /// Label for g drive scope label (sync).
  ///
  /// In en, this message translates to:
  /// **'Storage scope'**
  String get syncGDriveScopeLabel;

  /// Localized sync text for g drive scope app data.
  ///
  /// In en, this message translates to:
  /// **'App Data (Hidden)'**
  String get syncGDriveScopeAppData;

  /// Localized sync text for g drive scope drive file.
  ///
  /// In en, this message translates to:
  /// **'InkNotes Folder (drive.file)'**
  String get syncGDriveScopeDriveFile;

  /// Label for g drive client id label (sync).
  ///
  /// In en, this message translates to:
  /// **'OAuth Client ID (optional override)'**
  String get syncGDriveClientIdLabel;

  /// Hint text for g drive client id (sync).
  ///
  /// In en, this message translates to:
  /// **'Leave empty to use build-time INKNOTES_GDRIVE_CLIENT_ID'**
  String get syncGDriveClientIdHint;

  /// Label for g drive client secret label (sync).
  ///
  /// In en, this message translates to:
  /// **'OAuth Client Secret (optional override)'**
  String get syncGDriveClientSecretLabel;

  /// Hint text for g drive client secret (sync).
  ///
  /// In en, this message translates to:
  /// **'Leave empty to use build-time INKNOTES_GDRIVE_CLIENT_SECRET'**
  String get syncGDriveClientSecretHint;

  /// Localized sync text for g drive missing client id.
  ///
  /// In en, this message translates to:
  /// **'Google Drive OAuth Client ID is not configured. Provide a Client ID above or build with --dart-define=INKNOTES_GDRIVE_CLIENT_ID=...'**
  String get syncGDriveMissingClientId;

  /// Label for g drive connect button (sync).
  ///
  /// In en, this message translates to:
  /// **'Connect Google Drive'**
  String get syncGDriveConnectButton;

  /// Label for g drive disconnect button (sync).
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get syncGDriveDisconnectButton;

  /// Localized sync text for g drive connected status.
  ///
  /// In en, this message translates to:
  /// **'Connected to Google Drive (session token in memory)'**
  String get syncGDriveConnectedStatus;

  /// Localized sync text for g drive disconnected status.
  ///
  /// In en, this message translates to:
  /// **'Disconnected from Google Drive'**
  String get syncGDriveDisconnectedStatus;

  /// Localized sync text for g drive scope changed reconnect.
  ///
  /// In en, this message translates to:
  /// **'Storage scope changed: reconnect to Google Drive to authorize the new location.'**
  String get syncGDriveScopeChangedReconnect;

  /// Status or feedback message for g drive not connected error (sync).
  ///
  /// In en, this message translates to:
  /// **'Connect to Google Drive first'**
  String get syncGDriveNotConnectedError;

  /// Localized settings text for about updates section.
  ///
  /// In en, this message translates to:
  /// **'About & Updates'**
  String get settingsAboutUpdatesSection;

  /// Label for current version label (settings).
  ///
  /// In en, this message translates to:
  /// **'Current version: v{version}'**
  String settingsCurrentVersionLabel(String version);

  /// Hint text for updates manual (settings).
  ///
  /// In en, this message translates to:
  /// **'Manual check only — InkNotes never checks for updates automatically in the background.'**
  String get settingsUpdatesManualHint;

  /// Label for check updates button (settings).
  ///
  /// In en, this message translates to:
  /// **'Check for updates'**
  String get settingsCheckUpdatesButton;

  /// Localized settings text for update checking.
  ///
  /// In en, this message translates to:
  /// **'Checking GitHub Releases…'**
  String get settingsUpdateChecking;

  /// Localized settings text for update up to date.
  ///
  /// In en, this message translates to:
  /// **'You are up to date.'**
  String get settingsUpdateUpToDate;

  /// Localized settings text for update available.
  ///
  /// In en, this message translates to:
  /// **'New version available: v{version}'**
  String settingsUpdateAvailable(String version);

  /// Label for update open release button (settings).
  ///
  /// In en, this message translates to:
  /// **'Open GitHub Release'**
  String get settingsUpdateOpenReleaseButton;

  /// Status or feedback message for update error (settings).
  ///
  /// In en, this message translates to:
  /// **'Update check failed: {error}'**
  String settingsUpdateError(String error);

  /// Tooltip for dial create (speed).
  ///
  /// In en, this message translates to:
  /// **'Create or import'**
  String get speedDialCreateTooltip;

  /// Tooltip for dial close (speed).
  ///
  /// In en, this message translates to:
  /// **'Close menu'**
  String get speedDialCloseTooltip;

  /// Localized speed text for dial new notebook.
  ///
  /// In en, this message translates to:
  /// **'New notebook'**
  String get speedDialNewNotebook;

  /// Localized speed text for dial new whiteboard.
  ///
  /// In en, this message translates to:
  /// **'New infinite whiteboard'**
  String get speedDialNewWhiteboard;

  /// Localized speed text for dial import pdf.
  ///
  /// In en, this message translates to:
  /// **'Import PDF'**
  String get speedDialImportPdf;

  /// Localized speed text for dial import inkpack.
  ///
  /// In en, this message translates to:
  /// **'Import backup (.inkpack)'**
  String get speedDialImportInkpack;

  /// Title for whiteboard (create).
  ///
  /// In en, this message translates to:
  /// **'New infinite whiteboard'**
  String get createWhiteboardTitle;

  /// Title for whiteboard default (create).
  ///
  /// In en, this message translates to:
  /// **'Untitled whiteboard'**
  String get createWhiteboardDefaultTitle;

  /// Tooltip for notebook custom cover color (create).
  ///
  /// In en, this message translates to:
  /// **'Custom cover color'**
  String get createNotebookCustomCoverColorTooltip;

  /// Localized notebook text for type badge notebook.
  ///
  /// In en, this message translates to:
  /// **'Notebook'**
  String get notebookTypeBadgeNotebook;

  /// Tooltip for zoombox (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Zoombox (writing magnifier)'**
  String get toolbarZoomboxTooltip;

  /// Title for zoombox (zoombox).
  ///
  /// In en, this message translates to:
  /// **'Zoombox'**
  String get zoomboxTitle;

  /// Tooltip for move left (zoombox).
  ///
  /// In en, this message translates to:
  /// **'Move left'**
  String get zoomboxMoveLeftTooltip;

  /// Tooltip for move right (zoombox).
  ///
  /// In en, this message translates to:
  /// **'Move right'**
  String get zoomboxMoveRightTooltip;

  /// Tooltip for carriage return (zoombox).
  ///
  /// In en, this message translates to:
  /// **'New line (carriage return)'**
  String get zoomboxCarriageReturnTooltip;

  /// Tooltip for auto advance (zoombox).
  ///
  /// In en, this message translates to:
  /// **'Auto-advance when writing near right edge'**
  String get zoomboxAutoAdvanceTooltip;

  /// Label for auto advance label (zoombox).
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get zoomboxAutoAdvanceLabel;

  /// Tooltip for zoom out (zoombox).
  ///
  /// In en, this message translates to:
  /// **'Decrease magnification'**
  String get zoomboxZoomOutTooltip;

  /// Tooltip for zoom in (zoombox).
  ///
  /// In en, this message translates to:
  /// **'Increase magnification'**
  String get zoomboxZoomInTooltip;

  /// Tooltip for close (zoombox).
  ///
  /// In en, this message translates to:
  /// **'Close Zoombox'**
  String get zoomboxCloseTooltip;

  /// Tooltip for two page spread (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Two-page spread view'**
  String get toolbarTwoPageSpreadTooltip;

  /// Tooltip for single page view (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Single-page view'**
  String get toolbarSinglePageViewTooltip;

  /// Tooltip for previous (spread).
  ///
  /// In en, this message translates to:
  /// **'Previous spread'**
  String get spreadPreviousTooltip;

  /// Tooltip for next (spread).
  ///
  /// In en, this message translates to:
  /// **'Next spread'**
  String get spreadNextTooltip;

  /// Localized settings text for diagnostics section.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics'**
  String get settingsDiagnosticsSection;

  /// Hint text for diagnostics (settings).
  ///
  /// In en, this message translates to:
  /// **'Logs stay 100% local on this device (max 2 rotated files, 1 MB each) with zero telemetry.'**
  String get settingsDiagnosticsHint;

  /// Label for export logs button (settings).
  ///
  /// In en, this message translates to:
  /// **'Export diagnostic logs'**
  String get settingsExportLogsButton;

  /// Title for export logs dialog (settings).
  ///
  /// In en, this message translates to:
  /// **'Export diagnostic logs'**
  String get settingsExportLogsDialogTitle;

  /// Status or feedback message for logs empty message (settings).
  ///
  /// In en, this message translates to:
  /// **'No diagnostic logs recorded yet.'**
  String get settingsLogsEmptyMessage;

  /// Status or feedback message for logs exported message (settings).
  ///
  /// In en, this message translates to:
  /// **'Diagnostic logs exported to: {path}'**
  String settingsLogsExportedMessage(String path);

  /// Status or feedback message for logs export error (settings).
  ///
  /// In en, this message translates to:
  /// **'Could not export diagnostic logs: {error}'**
  String settingsLogsExportError(String error);

  /// Label for verify library button (settings).
  ///
  /// In en, this message translates to:
  /// **'Verify library'**
  String get settingsVerifyLibraryButton;

  /// Label for repair library button (settings).
  ///
  /// In en, this message translates to:
  /// **'Repair library'**
  String get settingsRepairLibraryButton;

  /// Localized settings text for integrity scanning.
  ///
  /// In en, this message translates to:
  /// **'Verifying library integrity...'**
  String get settingsIntegrityScanning;

  /// Localized settings text for integrity repairing.
  ///
  /// In en, this message translates to:
  /// **'Repairing library non-destructively...'**
  String get settingsIntegrityRepairing;

  /// Localized settings text for integrity healthy.
  ///
  /// In en, this message translates to:
  /// **'Library healthy: checked {notebooks} notebooks and {pages} pages with 0 issues.'**
  String settingsIntegrityHealthy(int notebooks, int pages);

  /// Localized settings text for integrity issues found.
  ///
  /// In en, this message translates to:
  /// **'Found {count} library integrity issue(s):'**
  String settingsIntegrityIssuesFound(int count);

  /// Localized settings text for integrity missing files.
  ///
  /// In en, this message translates to:
  /// **'Missing files: {count}'**
  String settingsIntegrityMissingFiles(int count);

  /// Localized settings text for integrity orphan files.
  ///
  /// In en, this message translates to:
  /// **'Orphan files: {count}'**
  String settingsIntegrityOrphanFiles(int count);

  /// Localized settings text for integrity recoverable corrupt.
  ///
  /// In en, this message translates to:
  /// **'Recoverable corrupt pages (valid .bak): {count}'**
  String settingsIntegrityRecoverableCorrupt(int count);

  /// Localized settings text for integrity unrecoverable corrupt.
  ///
  /// In en, this message translates to:
  /// **'Unrecoverable corrupt pages: {count}'**
  String settingsIntegrityUnrecoverableCorrupt(int count);

  /// Hint text for integrity repair (settings).
  ///
  /// In en, this message translates to:
  /// **'Repair is non-destructive: restores pages from .bak and archives orphan files to local quarantine.'**
  String get settingsIntegrityRepairHint;

  /// Localized settings text for integrity repair summary.
  ///
  /// In en, this message translates to:
  /// **'Repair complete: {restored} page(s) restored, {quarantined} orphan file(s) archived to quarantine.'**
  String settingsIntegrityRepairSummary(int restored, int quarantined);

  /// Localized settings text for integrity unresolved notice.
  ///
  /// In en, this message translates to:
  /// **'{count} item(s) still require attention (missing or corrupt without backup).'**
  String settingsIntegrityUnresolvedNotice(int count);

  /// Status or feedback message for integrity error (settings).
  ///
  /// In en, this message translates to:
  /// **'Library integrity check failed: {error}'**
  String settingsIntegrityError(String error);

  /// Label for cancel button (sync).
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get syncCancelButton;

  /// Label for cancelling label (sync).
  ///
  /// In en, this message translates to:
  /// **'Cancelling sync...'**
  String get syncCancellingLabel;

  /// Localized sync text for phase preparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing sync...'**
  String get syncPhasePreparing;

  /// Localized sync text for phase scanning local.
  ///
  /// In en, this message translates to:
  /// **'Scanning local notebooks...'**
  String get syncPhaseScanningLocal;

  /// Localized sync text for phase fetching remote.
  ///
  /// In en, this message translates to:
  /// **'Fetching remote changes...'**
  String get syncPhaseFetchingRemote;

  /// Localized sync text for phase syncing notebooks.
  ///
  /// In en, this message translates to:
  /// **'Syncing notebooks...'**
  String get syncPhaseSyncingNotebooks;

  /// Localized sync text for phase finalizing.
  ///
  /// In en, this message translates to:
  /// **'Finalizing sync...'**
  String get syncPhaseFinalizing;

  /// Localized sync text for phase cancelled.
  ///
  /// In en, this message translates to:
  /// **'Sync cancelled.'**
  String get syncPhaseCancelled;

  /// Localized sync text for phase completed.
  ///
  /// In en, this message translates to:
  /// **'Sync completed.'**
  String get syncPhaseCompleted;

  /// Localized sync text for notebook progress counter.
  ///
  /// In en, this message translates to:
  /// **'{processed} / {total} notebooks'**
  String syncNotebookProgressCounter(int processed, int total);

  /// Localized sync text for cancelled intact.
  ///
  /// In en, this message translates to:
  /// **'Sync cancelled. Local data is intact.'**
  String get syncCancelledIntact;

  /// Localized sync text for cancelled partial summary.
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

  /// Tooltip for elements (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Elements Library'**
  String get toolbarElementsTooltip;

  /// Title for library (elements).
  ///
  /// In en, this message translates to:
  /// **'Elements Library'**
  String get elementsLibraryTitle;

  /// Hint text for search (elements).
  ///
  /// In en, this message translates to:
  /// **'Search elements or tags...'**
  String get elementsSearchHint;

  /// Localized elements text for category all.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get elementsCategoryAll;

  /// Localized elements text for category general.
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get elementsCategoryGeneral;

  /// Title for empty (elements).
  ///
  /// In en, this message translates to:
  /// **'No saved elements yet'**
  String get elementsEmptyTitle;

  /// Hint text for empty (elements).
  ///
  /// In en, this message translates to:
  /// **'Select strokes or objects with the Lasso or object menu and tap Save to Elements.'**
  String get elementsEmptyHint;

  /// Localized elements text for no search results.
  ///
  /// In en, this message translates to:
  /// **'No elements match your search'**
  String get elementsNoSearchResults;

  /// Localized elements text for save action.
  ///
  /// In en, this message translates to:
  /// **'Save to Elements'**
  String get elementsSaveAction;

  /// Title for save dialog (elements).
  ///
  /// In en, this message translates to:
  /// **'Save to Elements'**
  String get elementsSaveDialogTitle;

  /// Label for title field label (elements).
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get elementsTitleFieldLabel;

  /// Hint text for title field (elements).
  ///
  /// In en, this message translates to:
  /// **'e.g. Op-Amp, Cartesian Axes...'**
  String get elementsTitleFieldHint;

  /// Label for category field label (elements).
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get elementsCategoryFieldLabel;

  /// Hint text for category field (elements).
  ///
  /// In en, this message translates to:
  /// **'e.g. Circuits, Math, Diagrams'**
  String get elementsCategoryFieldHint;

  /// Label for tags field label (elements).
  ///
  /// In en, this message translates to:
  /// **'Tags (comma-separated)'**
  String get elementsTagsFieldLabel;

  /// Hint text for tags field (elements).
  ///
  /// In en, this message translates to:
  /// **'e.g. stem, physics, vector'**
  String get elementsTagsFieldHint;

  /// Status or feedback message for saved message (elements).
  ///
  /// In en, this message translates to:
  /// **'Saved \"{title}\" to Elements Library'**
  String elementsSavedMessage(String title);

  /// Status or feedback message for inserted message (elements).
  ///
  /// In en, this message translates to:
  /// **'Inserted \"{title}\"'**
  String elementsInsertedMessage(String title);

  /// Localized elements text for rename action.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get elementsRenameAction;

  /// Title for rename dialog (elements).
  ///
  /// In en, this message translates to:
  /// **'Rename element'**
  String get elementsRenameDialogTitle;

  /// Localized elements text for delete action.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get elementsDeleteAction;

  /// Title for delete confirm (elements).
  ///
  /// In en, this message translates to:
  /// **'Delete element?'**
  String get elementsDeleteConfirmTitle;

  /// Localized elements text for delete confirm body.
  ///
  /// In en, this message translates to:
  /// **'Remove \"{title}\" from your local Elements Library?'**
  String elementsDeleteConfirmBody(String title);

  /// Localized elements text for count summary.
  ///
  /// In en, this message translates to:
  /// **'{strokes} strokes · {objects} objects'**
  String elementsCountSummary(int strokes, int objects);

  /// Tooltip for internal link (toolbar).
  ///
  /// In en, this message translates to:
  /// **'Insert internal link'**
  String get toolbarInternalLinkTooltip;

  /// Title for link create (internal).
  ///
  /// In en, this message translates to:
  /// **'Insert internal link'**
  String get internalLinkCreateTitle;

  /// Title for link edit (internal).
  ///
  /// In en, this message translates to:
  /// **'Edit internal link'**
  String get internalLinkEditTitle;

  /// Localized internal text for link label field.
  ///
  /// In en, this message translates to:
  /// **'Link label'**
  String get internalLinkLabelField;

  /// Hint text for link label (internal).
  ///
  /// In en, this message translates to:
  /// **'e.g. See Theorem 2'**
  String get internalLinkLabelHint;

  /// Localized internal text for link target notebook field.
  ///
  /// In en, this message translates to:
  /// **'Target notebook'**
  String get internalLinkTargetNotebookField;

  /// Localized internal text for link current notebook option.
  ///
  /// In en, this message translates to:
  /// **'Current notebook'**
  String get internalLinkCurrentNotebookOption;

  /// Localized internal text for link target page field.
  ///
  /// In en, this message translates to:
  /// **'Target page'**
  String get internalLinkTargetPageField;

  /// Localized internal text for link page option.
  ///
  /// In en, this message translates to:
  /// **'Page {number}'**
  String internalLinkPageOption(int number);

  /// Title for link page option with (internal).
  ///
  /// In en, this message translates to:
  /// **'Page {number} — {title}'**
  String internalLinkPageOptionWithTitle(int number, String title);

  /// Label for link color label (internal).
  ///
  /// In en, this message translates to:
  /// **'Badge color'**
  String get internalLinkColorLabel;

  /// Localized internal text for link insert action.
  ///
  /// In en, this message translates to:
  /// **'Insert link'**
  String get internalLinkInsertAction;

  /// Localized internal text for link save action.
  ///
  /// In en, this message translates to:
  /// **'Save link'**
  String get internalLinkSaveAction;

  /// Label for link default label (internal).
  ///
  /// In en, this message translates to:
  /// **'Page {number}'**
  String internalLinkDefaultLabel(int number);

  /// Tooltip for link follow (internal).
  ///
  /// In en, this message translates to:
  /// **'Open link: {label}'**
  String internalLinkFollowTooltip(String label);

  /// Label for link back pill label (internal).
  ///
  /// In en, this message translates to:
  /// **'Back to p. {page}'**
  String internalLinkBackPillLabel(int page);

  /// Tooltip for link back pill (internal).
  ///
  /// In en, this message translates to:
  /// **'Return to previous page'**
  String get internalLinkBackPillTooltip;

  /// Localized internal text for link broken notebook not found.
  ///
  /// In en, this message translates to:
  /// **'Linked notebook no longer exists.'**
  String get internalLinkBrokenNotebookNotFound;

  /// Localized internal text for link broken notebook in trash.
  ///
  /// In en, this message translates to:
  /// **'Linked notebook is in the Trash.'**
  String get internalLinkBrokenNotebookInTrash;

  /// Localized internal text for link broken page not found.
  ///
  /// In en, this message translates to:
  /// **'Linked page no longer exists.'**
  String get internalLinkBrokenPageNotFound;

  /// Localized internal text for link broken page in trash.
  ///
  /// In en, this message translates to:
  /// **'Linked page is in the Trash.'**
  String get internalLinkBrokenPageInTrash;

  /// Localized internal text for link broken invalid target.
  ///
  /// In en, this message translates to:
  /// **'This internal link has no valid target.'**
  String get internalLinkBrokenInvalidTarget;

  /// Title for lock scroll axis (settings).
  ///
  /// In en, this message translates to:
  /// **'Cardinal scroll lock at fit zoom'**
  String get settingsLockScrollAxisTitle;

  /// Localized settings text for lock scroll axis sub.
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

  /// Tooltip and accessibility label for the button that clears the library search query.
  ///
  /// In en, this message translates to:
  /// **'Clear search'**
  String get libraryClearSearch;

  /// Short two-letter badge on the floating text toolbar format button (e.g., BI for Bold/Italic in English, GC for Grassetto/Corsivo in Italian).
  ///
  /// In en, this message translates to:
  /// **'BI'**
  String get textBarFormatBadge;

  /// Keycap label for the Shift modifier key in the keyboard shortcuts help dialog.
  ///
  /// In en, this message translates to:
  /// **'Shift'**
  String get shortcutKeyShift;

  /// Keycap label for the Delete key in the keyboard shortcuts help dialog.
  ///
  /// In en, this message translates to:
  /// **'Del'**
  String get shortcutKeyDelete;

  /// Keycap label for the Backspace key in the keyboard shortcuts help dialog.
  ///
  /// In en, this message translates to:
  /// **'Backspace'**
  String get shortcutKeyBackspace;

  /// Short tag in the diagnostics bar indicating hardware stylus pressure input.
  ///
  /// In en, this message translates to:
  /// **'HW'**
  String get diagPressureHardware;

  /// Short tag in the diagnostics bar indicating simulated velocity-based pressure input.
  ///
  /// In en, this message translates to:
  /// **'Sim'**
  String get diagPressureSimulated;

  /// Formatted pressure telemetry readout in the editor diagnostics bar.
  ///
  /// In en, this message translates to:
  /// **'{mode} | raw {raw} [{min}..{max}] | norm {norm} | filt {filt}'**
  String diagPressureTelemetry(
    String mode,
    String raw,
    String min,
    String max,
    String norm,
    String filt,
  );

  /// Error message shown inside the backup history dialog when manual backup creation fails.
  ///
  /// In en, this message translates to:
  /// **'Backup failed: {error}'**
  String backupsCreateError(String error);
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
