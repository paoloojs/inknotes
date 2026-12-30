// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Italian (`it`).
class AppLocalizationsIt extends AppLocalizations {
  AppLocalizationsIt([String locale = 'it']) : super(locale);

  @override
  String get appTitle => 'InkNotes';

  @override
  String get commonCancel => 'Annulla';

  @override
  String get commonCreate => 'Crea';

  @override
  String get commonSave => 'Salva';

  @override
  String get commonClose => 'Chiudi';

  @override
  String get commonDone => 'Fatto';

  @override
  String get commonApply => 'Applica';

  @override
  String get commonDelete => 'Elimina';

  @override
  String get commonRename => 'Rinomina';

  @override
  String get commonMoveToTrash => 'Sposta nel Cestino';

  @override
  String get commonPdf => 'PDF';

  @override
  String get commonWhiteboardBadge => 'LAVAGNA';

  @override
  String get templateBlank => 'Bianco';

  @override
  String get templateLined => 'Righe';

  @override
  String get templateLinedWide => 'Righe larghe';

  @override
  String get templateGrid => 'Quadretti';

  @override
  String get templateGridSmall => 'Quadretti fini';

  @override
  String get templateDotted => 'Puntinato';

  @override
  String get templateHexagonal => 'Esagonale';

  @override
  String get backgroundWhite => 'Bianco';

  @override
  String get backgroundCream => 'Crema';

  @override
  String get backgroundDark => 'Scuro';

  @override
  String get scrollVertical => 'Verticale';

  @override
  String get scrollHorizontal => 'Orizzontale';

  @override
  String get penBallpoint => 'Sfera';

  @override
  String get penBallpointHint => 'Uniforme';

  @override
  String get penFountain => 'Stilografica';

  @override
  String get penFountainHint => 'Elegante';

  @override
  String get penBrush => 'Pennello';

  @override
  String get penBrushHint => 'Calligrafico';

  @override
  String get penPencil => 'Matita';

  @override
  String get penPencilHint => 'Grafite';

  @override
  String get penGeneric => 'Penna';

  @override
  String get lineSolid => 'Continua';

  @override
  String get lineDashed => 'Tratteggiata';

  @override
  String get lineDotted => 'Punteggiata';

  @override
  String get shapeSquare => 'Quadrato';

  @override
  String get shapeCircle => 'Cerchio';

  @override
  String get shapeTriangle => 'Triangolo';

  @override
  String get shapeDiamond => 'Rombo';

  @override
  String get shapeArrow => 'Freccia';

  @override
  String get sortModifiedDesc => 'Data di modifica';

  @override
  String get sortNameAsc => 'Nome (A-Z)';

  @override
  String get sortTypeAsc => 'Tipo di file';

  @override
  String get librarySearchHint => 'Cerca quaderni...';

  @override
  String get librarySettingsTooltip => 'Impostazioni';

  @override
  String get libraryBackupsTooltip => 'Backup locali del database SQLite';

  @override
  String get libraryLabel => 'Libreria';

  @override
  String get libraryTrash => 'Cestino';

  @override
  String libraryTrashCount(int count) {
    return 'Cestino ($count)';
  }

  @override
  String get libraryNewNotebook => 'Nuovo quaderno';

  @override
  String get libraryNewFolder => 'Nuova cartella';

  @override
  String get libraryImportPdf => 'Importa PDF';

  @override
  String get libraryFilterAll => 'Tutti';

  @override
  String get libraryFilterFavorites => 'Preferiti';

  @override
  String libraryFilterFavoritesCount(int count) {
    return 'Preferiti ($count)';
  }

  @override
  String get librarySortTooltip => 'Ordina quaderni';

  @override
  String librarySortPrefix(String label) {
    return 'Ordina: $label';
  }

  @override
  String get libraryFavoritesSearchResults => 'Preferiti · Risultati ricerca';

  @override
  String get libraryFavoriteNotebooks => 'Quaderni preferiti';

  @override
  String get librarySearchResults => 'Risultati ricerca';

  @override
  String get libraryAllNotebooks => 'Tutti i quaderni';

  @override
  String get libraryFoldersSection => 'Cartelle';

  @override
  String libraryFoldersLoadError(String error) {
    return 'Errore caricamento cartelle: $error';
  }

  @override
  String libraryNotebooksLoadError(String error) {
    return 'Errore caricamento quaderni: $error';
  }

  @override
  String libraryEmptySearch(String query) {
    return 'Nessun quaderno trovato per \"$query\"';
  }

  @override
  String get libraryEmptyFavorites => 'Nessun quaderno tra i Preferiti';

  @override
  String get libraryEmptyFolder => 'Nessun quaderno in questa cartella';

  @override
  String get libraryEmptyFavoritesHint =>
      'Tocca la stellina su qualsiasi quaderno per aggiungerlo ai Preferiti.';

  @override
  String get libraryEmptyFolderHint =>
      'Crea un nuovo quaderno a mano libera o importa un PDF da annotare.';

  @override
  String get libraryShowAllNotebooks => 'Mostra tutti i quaderni';

  @override
  String get libraryCreateNotebookBtn => 'Crea quaderno';

  @override
  String get libraryNewFolderTitle => 'Nuova cartella';

  @override
  String get libraryNewFolderLabel => 'Nome cartella';

  @override
  String get libraryNewFolderHint => 'Es. Università, Progetti...';

  @override
  String get libraryRenameFolderTitle => 'Rinomina cartella';

  @override
  String get libraryRenameFolderLabel => 'Nome';

  @override
  String get libraryRenameNotebookTitle => 'Rinomina quaderno';

  @override
  String get libraryRenameNotebookLabel => 'Titolo';

  @override
  String get libraryImportPdfDialogTitle => 'Importa PDF come nuovo quaderno';

  @override
  String get libraryPdfPathReadError =>
      'Impossibile leggere il percorso del PDF selezionato.';

  @override
  String libraryPdfImportedMessage(String title) {
    return 'PDF importato nel quaderno \"$title\".';
  }

  @override
  String libraryPdfImportError(String error) {
    return 'Errore importazione PDF: $error';
  }

  @override
  String libraryNotebookMovedMessage(String title, String destination) {
    return '\"$title\" spostato in $destination.';
  }

  @override
  String libraryFolderTrashedMessage(String name) {
    return 'Cartella \"$name\" spostata nel Cestino.';
  }

  @override
  String libraryNotebookTrashedMessage(String title) {
    return '\"$title\" spostato nel Cestino.';
  }

  @override
  String get libraryNoPagesToExport =>
      'Il quaderno non contiene pagine da esportare.';

  @override
  String get libraryExportPdfDialogTitle => 'Esporta PDF vettoriale';

  @override
  String libraryPdfExportedMessage(String path) {
    return 'PDF esportato in: $path';
  }

  @override
  String libraryPdfExportError(String error) {
    return 'Errore esportazione PDF: $error';
  }

  @override
  String get libraryBackupCreatedMessage =>
      'Backup locale creato con successo.';

  @override
  String get notebookCardMoveTo => 'Sposta in...';

  @override
  String get notebookCardExportPdf => 'Esporta PDF';

  @override
  String get notebookCardAddFavorite => 'Aggiungi ai Preferiti';

  @override
  String get notebookCardRemoveFavorite => 'Rimuovi dai Preferiti';

  @override
  String get notebookCardOptionsTooltip => 'Opzioni quaderno';

  @override
  String get createNotebookTitle => 'Nuovo quaderno';

  @override
  String get createNotebookDefaultTitle => 'Nuovo quaderno';

  @override
  String get createNotebookTitleLabel => 'Titolo del quaderno';

  @override
  String get createNotebookTitleHint =>
      'Es. Analisi Matematica, Appunti Riunioni...';

  @override
  String get createNotebookCoverColor => 'Colore copertina';

  @override
  String get createNotebookDefaultBackground => 'Sfondo foglio predefinito';

  @override
  String get createNotebookDefaultTemplate => 'Template carta predefinito';

  @override
  String get moveNotebookTitle => 'Sposta quaderno';

  @override
  String moveNotebookSubtitle(String title) {
    return 'Scegli la destinazione per \"$title\":';
  }

  @override
  String get moveNotebookRootTitle => 'Libreria principale (Nessuna cartella)';

  @override
  String get moveNotebookRootLabel => 'Libreria principale';

  @override
  String get moveNotebookNoFoldersHint =>
      'Nessuna cartella attiva. Crea una cartella dalla Libreria per organizzare i tuoi quaderni.';

  @override
  String get moveNotebookCurrentBadge => 'Attuale';

  @override
  String get exportPdfTitle => 'Esporta PDF vettoriale';

  @override
  String exportPdfNotebookSummary(String title, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Quaderno: \"$title\" ($count pagine)',
      one: 'Quaderno: \"$title\" (1 pagina)',
    );
    return '$_temp0';
  }

  @override
  String get exportPdfIncludeTemplate => 'Includi template carta';

  @override
  String get exportPdfIncludeTemplateSub =>
      'Esporta righe, quadretti, puntini o griglia esagonale in vettoriale';

  @override
  String get exportPdfIncludeBackground => 'Includi colore sfondo foglio';

  @override
  String get exportPdfIncludeBackgroundSub =>
      'Mantiene sfondo crema o scuro (disattiva per stampa su carta bianca)';

  @override
  String get exportPdfChooseDestination => 'Scegli destinazione...';

  @override
  String get trashEmptyTitle => 'Il Cestino è vuoto';

  @override
  String get trashEmptySubtitle =>
      'Cartelle, quaderni e pagine eliminate appariranno qui per il ripristino.';

  @override
  String trashItemCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '($count elementi)',
      one: '(1 elemento)',
    );
    return '$_temp0';
  }

  @override
  String get trashEmptyButton => 'Svuota Cestino';

  @override
  String get trashEmptyConfirmTitle => 'Svuota Cestino';

  @override
  String get trashEmptyConfirmBody =>
      'Tutti gli elementi nel Cestino e i relativi file .ink/PDF saranno eliminati definitivamente.';

  @override
  String get trashEmptyConfirmAction => 'Svuota';

  @override
  String get trashEmptiedMessage => 'Cestino svuotato.';

  @override
  String trashDeletedOn(String subtitle, String date) {
    return '$subtitle · Eliminato il $date';
  }

  @override
  String get trashRestore => 'Ripristina';

  @override
  String trashRestoredMessage(String title) {
    return '\"$title\" ripristinato.';
  }

  @override
  String get trashDeleteForeverTooltip => 'Elimina definitivamente';

  @override
  String trashDeletedForeverMessage(String title) {
    return '\"$title\" eliminato definitivamente.';
  }

  @override
  String trashLoadError(String error) {
    return 'Errore Cestino: $error';
  }

  @override
  String get trashKindFolder => 'Cartella';

  @override
  String get trashKindNotebook => 'Quaderno';

  @override
  String get trashKindPdfNotebook => 'Quaderno PDF';

  @override
  String trashPageTitle(int pageNumber) {
    return 'Pagina $pageNumber';
  }

  @override
  String trashPageFromNotebook(String notebookTitle) {
    return 'Da \"$notebookTitle\"';
  }

  @override
  String get settingsTitle => 'Impostazioni';

  @override
  String get settingsThemeSection => 'Tema applicazione';

  @override
  String get settingsThemeHint =>
      'Il foglio di carta resta configurabile indipendentemente per ogni pagina.';

  @override
  String get settingsThemeDark => 'Scuro (Predefinito)';

  @override
  String get settingsThemeDarkSub =>
      'Interfaccia scura riposante per lunghe sessioni';

  @override
  String get settingsThemeLight => 'Chiaro';

  @override
  String get settingsThemeLightSub => 'Interfaccia chiara ad alto contrasto';

  @override
  String get settingsThemeSystem => 'Sistema';

  @override
  String get settingsThemeSystemSub =>
      'Segue automaticamente il tema del dispositivo';

  @override
  String get settingsLanguageSection => 'Lingua';

  @override
  String get settingsLanguageHint =>
      'Scegli la lingua dell\'interfaccia (salvata automaticamente).';

  @override
  String get settingsLanguageSystem => 'Sistema';

  @override
  String get settingsLanguageEnglish => 'English';

  @override
  String get settingsLanguageItalian => 'Italiano';

  @override
  String get settingsBackupsTitle => 'Backup locali SQLite';

  @override
  String get settingsBackupsSub =>
      'Visualizza snapshot automatici o esegui un backup manuale';

  @override
  String get backupsDialogTitle => 'Backup locali SQLite';

  @override
  String backupsAutoInfo(int hours, int maxBackups) {
    return 'Backup automatici attivi ogni ${hours}h (rotazione ultimi $maxBackups snapshot).';
  }

  @override
  String get backupsEmpty => 'Nessun backup ancora presente.';

  @override
  String get backupsNowButton => 'Backup ora';

  @override
  String get editorLoadingNotebook => 'Caricamento quaderno...';

  @override
  String get editorInsertImageDialogTitle => 'Inserisci immagine sul foglio';

  @override
  String get editorImagePathReadError =>
      'Impossibile leggere il percorso dell\'immagine selezionata.';

  @override
  String get editorImageInsertedMessage => 'Immagine inserita sul foglio.';

  @override
  String editorImageInsertError(String error) {
    return 'Errore durante l\'inserimento dell\'immagine: $error';
  }

  @override
  String editorEditPageTemplateTitle(int pageNumber) {
    return 'Modello carta — Pagina $pageNumber';
  }

  @override
  String get editorPageBackgroundLabel => 'Sfondo foglio';

  @override
  String get editorPaperRulingLabel => 'Template rigatura';

  @override
  String editorSinglePageExportTitle(String title, int pageNumber) {
    return '$title - Pag. $pageNumber';
  }

  @override
  String editorExportSinglePageDialogTitle(int pageNumber) {
    return 'Esporta pagina $pageNumber come PDF';
  }

  @override
  String editorPageExportedMessage(int pageNumber, String path) {
    return 'Pagina $pageNumber esportata in: $path';
  }

  @override
  String editorPageExportError(String error) {
    return 'Errore durante l\'esportazione della pagina PDF: $error';
  }

  @override
  String get editorImportPdfDialogTitle => 'Importa PDF nel quaderno';

  @override
  String editorPdfPagesImportedMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Importate $count pagine PDF nel quaderno.',
      one: 'Importata 1 pagina PDF nel quaderno.',
    );
    return '$_temp0';
  }

  @override
  String get editorPdfNoPagesMessage =>
      'Il PDF selezionato non contiene pagine.';

  @override
  String editorPdfImportError(String error) {
    return 'Errore durante l\'importazione del PDF: $error';
  }

  @override
  String editorVectorPdfExportedMessage(String path) {
    return 'PDF vettoriale esportato in: $path';
  }

  @override
  String editorVectorPdfExportError(String error) {
    return 'Errore durante l\'esportazione PDF: $error';
  }

  @override
  String get toolbarBackToLibrary => 'Torna alla libreria';

  @override
  String get toolbarPageThumbnails => 'Miniature pagine';

  @override
  String get toolbarPreviousPage => 'Pagina precedente (PagSu)';

  @override
  String get toolbarNextPage => 'Pagina successiva (PagGiù)';

  @override
  String get toolbarNewPage => 'Nuova pagina';

  @override
  String get toolbarImportPdfBackground => 'Importa PDF come sfondo pagine';

  @override
  String get toolbarExportVectorPdf => 'Esporta PDF vettoriale';

  @override
  String get toolbarUndo => 'Annulla pagina corrente (Ctrl+Z)';

  @override
  String get toolbarRedo => 'Ripeti pagina corrente (Ctrl+Y)';

  @override
  String toolbarPenTooltip(String penName) {
    return 'Penna ($penName) — clicca per selezionare tipo, pressione e stabilizzazione';
  }

  @override
  String get toolbarHighlighter => 'Evidenz.';

  @override
  String get toolbarEraser => 'Gomma';

  @override
  String toolbarEraserTooltip(String modeName) {
    return 'Gomma ($modeName) — tocca di nuovo per modalità, dimensione e opzioni';
  }

  @override
  String get toolbarLasso => 'Lazo';

  @override
  String toolbarLassoTooltip(String modeName) {
    return 'Lazo ($modeName) — tocca di nuovo per modalità e filtri';
  }

  @override
  String get toolbarShapes => 'Forme';

  @override
  String toolbarShapesTooltip(String shapeName) {
    return 'Forme preimpostate ($shapeName)';
  }

  @override
  String get toolbarLaser => 'Laser';

  @override
  String get toolbarText => 'Testo';

  @override
  String get toolbarPhoto => 'Foto';

  @override
  String get toolbarStickyNote => 'Post-it';

  @override
  String toolbarDeleteSelection(int count) {
    return 'Elimina ($count)';
  }

  @override
  String get toolbarAdaptiveInkTooltip =>
      'Inchiostro adattivo (nero su carta chiara, bianco su carta scura)';

  @override
  String get toolbarPalmRejectOnTooltip =>
      'Palm Rejection ATTIVO: il touch sposta/zooma, solo pennino/mouse disegnano';

  @override
  String get toolbarPalmRejectOffTooltip =>
      'Palm Rejection DISATTIVO: anche il touch disegna (2 dita per zoom/pan)';

  @override
  String get toolbarPalmRejectOnLabel => 'Palm Reject ON';

  @override
  String get toolbarPalmRejectOffLabel => 'Touch Disegna';

  @override
  String get toolbarTuningTooltip =>
      'Impostazioni foglio, gomma ed evidenziatore';

  @override
  String get toolbarFitPageTooltip => 'Adatta pagina allo schermo';

  @override
  String get toolbarDiagnosticsTooltip => 'Mostra/nascondi diagnostica input';

  @override
  String get toolbarClearPageTooltip =>
      'Pulisci tratti pagina corrente (Ctrl+Z)';

  @override
  String get pageMenuTooltip => 'Azioni pagina corrente';

  @override
  String pageMenuTileTooltip(int pageNumber) {
    return 'Azioni pagina $pageNumber';
  }

  @override
  String get pageMenuAddBefore => 'Aggiungi pagina prima';

  @override
  String get pageMenuAddAfter => 'Aggiungi pagina dopo';

  @override
  String get pageMenuDuplicate => 'Duplica pagina';

  @override
  String get pageMenuRotate90 => 'Ruota pagina (90°)';

  @override
  String get pageMenuAddBookmark => 'Aggiungi segnalibro';

  @override
  String get pageMenuRemoveBookmark => 'Rimuovi segnalibro';

  @override
  String get pageMenuEditTemplate => 'Modifica modello carta';

  @override
  String get pageMenuExportSinglePdf => 'Esporta pagina come PDF';

  @override
  String pageMenuScrollDirection(String direction) {
    return 'Scorrimento: $direction';
  }

  @override
  String get pageMenuDelete => 'Elimina pagina';

  @override
  String get pageTemplateQuickTooltip => 'Template sfondo pagina corrente';

  @override
  String get penPopoverThickness => 'Spessore';

  @override
  String get penPopoverPressureSensitivity => 'Sensibilità alla pressione';

  @override
  String get penPopoverStabilization => 'Stabilizzazione del tratto';

  @override
  String get penPopoverLineType => 'Tratto:';

  @override
  String get penPopoverScribbleTitle => 'Barrare per cancellare';

  @override
  String get penPopoverScribbleSub =>
      'Scarabocchia avanti e indietro sui tratti per eliminarli';

  @override
  String get penPopoverScribbleShapesTitle => 'Cancella forme ed evidenziatori';

  @override
  String get penPopoverScribbleShapesSub =>
      'Elimina anche forme preimpostate ed evidenziatore';

  @override
  String get penPopoverHoldToShapeTitle => 'Disegna e tieni premuto';

  @override
  String get penPopoverHoldToShapeSub =>
      'Tieni ferma la punta ~450ms per linee, cerchi e poligoni';

  @override
  String get shapePopoverHeader =>
      'Forme preimpostate — trascina sul foglio per inserire';

  @override
  String get shapePopoverBorderColorAuto => 'Colore bordo (Auto):';

  @override
  String get shapePopoverBorderColor => 'Colore bordo:';

  @override
  String get shapePopoverAutoTooltip =>
      'Auto (nero su carta chiara, bianco su carta scura)';

  @override
  String get shapePopoverWhiteTooltip => 'Bianco';

  @override
  String get shapePopoverBorderWidth => 'Spessore bordo';

  @override
  String get eraserModePrecision => 'Precisione';

  @override
  String get eraserModePrecisionHint => 'Tratto parziale';

  @override
  String get eraserModeWholeStroke => 'Standard';

  @override
  String get eraserModeWholeStrokeHint => 'Tratto intero';

  @override
  String get eraserPopoverSize => 'Dimensione gomma';

  @override
  String get eraserSizeSmall => 'S';

  @override
  String get eraserSizeMedium => 'M';

  @override
  String get eraserSizeLarge => 'L';

  @override
  String get eraserPopoverHighlightersTitle => 'Cancella solo evidenziatori';

  @override
  String get eraserPopoverHighlightersSub =>
      'Preserva l\'inchiostro penna cancellando solo gli evidenziatori';

  @override
  String get eraserPopoverAutoDeselectTitle => 'Deseleziona automaticamente';

  @override
  String get eraserPopoverAutoDeselectSub =>
      'Torna allo strumento di scrittura precedente dopo aver cancellato';

  @override
  String get eraserPopoverClearPage => 'Pulisci pagina';

  @override
  String get eraserPopoverClearPageHint => 'Annullabile (Ctrl+Z)';

  @override
  String get lassoModeFreehand => 'Mano libera';

  @override
  String get lassoModeFreehandHint => 'Tracciato libero';

  @override
  String get lassoModeRectangular => 'Rettangolo';

  @override
  String get lassoModeRectangularHint => 'Riquadro';

  @override
  String get lassoPopoverFiltersTitle => 'Includi nella selezione';

  @override
  String get lassoFilterInk => 'Inchiostro';

  @override
  String get lassoFilterShapes => 'Forme';

  @override
  String get lassoFilterText => 'Testo';

  @override
  String get lassoFilterImages => 'Immagini';

  @override
  String get lassoFilterStickyNotes => 'Post-it';

  @override
  String get lassoFullSelectionTitle => 'Solo selezione completa';

  @override
  String get lassoFullSelectionSub =>
      'Seleziona solo elementi interamente inclusi nel lazo';

  @override
  String get lassoTapHint =>
      'Suggerimento: tocca direttamente un tratto o un oggetto per selezionarlo.';

  @override
  String get lassoActionDuplicate => 'Duplica';

  @override
  String get lassoActionRecolor => 'Ricolora';

  @override
  String get lassoActionLock => 'Blocca';

  @override
  String get lassoActionUnlock => 'Sblocca';

  @override
  String get lassoActionScreenshot => 'Screenshot';

  @override
  String get lassoActionCut => 'Taglia';

  @override
  String get lassoActionCopy => 'Copia';

  @override
  String get lassoActionPaste => 'Incolla';

  @override
  String get lassoActionDelete => 'Elimina';

  @override
  String get lassoScreenshotDialogTitle => 'Salva screenshot Lazo (PNG)';

  @override
  String lassoScreenshotSavedMessage(String path) {
    return 'Screenshot salvato in: $path';
  }

  @override
  String lassoScreenshotErrorMessage(String error) {
    return 'Errore screenshot: $error';
  }

  @override
  String get lassoCopiedMessage => 'Selezione copiata negli appunti.';

  @override
  String get lassoCutMessage => 'Selezione tagliata negli appunti.';

  @override
  String get lassoLockedBadgeTooltip =>
      'Oggetto bloccato (sblocca per modificare)';

  @override
  String get tuningEraserRadius => 'Raggio Gomma';

  @override
  String get tuningEraseHighlightersOnly => 'Cancella solo evidenziatore';

  @override
  String get tuningHighlighterWidth => 'Spessore Evidenziatore';

  @override
  String get tuningCurveSmoothing => 'Smoothing curva (Catmull-Rom)';

  @override
  String get tuningSimulatePressure =>
      'Simula pressione da velocità (fallback mouse/tavoletta)';

  @override
  String get tuningPaperBackground => 'Sfondo foglio:';

  @override
  String get tuningTemplate => 'Template:';

  @override
  String thumbnailsPageCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count pagine',
      one: '1 pagina',
    );
    return '$_temp0';
  }

  @override
  String get thumbnailsCloseTooltip => 'Chiudi pannello pagine';

  @override
  String get thumbnailsFilterAll => 'Tutte';

  @override
  String thumbnailsFilterBookmarks(int count) {
    return 'Segnalibri ($count)';
  }

  @override
  String get thumbnailsAddPageBtn => 'Pagina';

  @override
  String get thumbnailsNoBookmarks =>
      'Nessuna pagina nei segnalibri.\nUsa il menu \"...\" su una pagina per aggiungerne uno.';

  @override
  String get zoomOutTooltip => 'Riduci zoom';

  @override
  String get zoomResetInPlaceTooltip => 'Reimposta zoom al 100% sul posto';

  @override
  String get zoomInTooltip => 'Aumenta zoom';

  @override
  String get zoomFitPageTooltip => 'Adatta e centra pagina';

  @override
  String get zoomLockTooltip =>
      'Blocca scala zoom (il gesto a 2 dita scorre senza cambiare zoom)';

  @override
  String get zoomUnlockTooltip => 'Zoom bloccato — tocca per sbloccare';

  @override
  String toolbarPenSlotTooltip(int slot, String pen) {
    return 'Slot penna $slot: $pen (tasto $slot)';
  }

  @override
  String get toolbarReadOnlyLabel => 'Solo lettura';

  @override
  String get toolbarReadOnlyOnTooltip =>
      'Modalità solo lettura attiva — tocca per tornare a scrivere';

  @override
  String get toolbarReadOnlyOffTooltip =>
      'Modalità solo lettura (scorri e ingrandisci senza segni accidentali)';

  @override
  String get toolbarKeepScreenOnTitle => 'Mantieni schermo acceso';

  @override
  String get toolbarKeepScreenOnTooltip =>
      'Impedisci lo spegnimento dello schermo durante lo studio';

  @override
  String get saveStatusSaving => 'Salvataggio…';

  @override
  String get saveStatusSaved => 'Salvato';

  @override
  String get backToPageLabel => 'Torna alla pagina';

  @override
  String get backToPageTooltip => 'Ri-centra la pagina attiva';

  @override
  String diagPage(int current, int total) {
    return 'Pag. $current/$total';
  }

  @override
  String diagInput(String kind) {
    return 'Input: $kind';
  }

  @override
  String get diagInputStylus => 'Stylus';

  @override
  String get diagInputStylusEraser => 'Stylus (Gomma)';

  @override
  String get diagInputTouch => 'Touch';

  @override
  String get diagInputMouse => 'Mouse';

  @override
  String get diagInputTrackpad => 'Trackpad';

  @override
  String diagPressure(String tag, String value) {
    return 'Pressione ($tag): $value';
  }

  @override
  String diagStrokes(int count) {
    return 'Tratti: $count';
  }

  @override
  String diagPoints(int raw, int committed) {
    return 'RDP: $raw→$committed pt';
  }

  @override
  String diagRejectedTouches(int count) {
    return 'Touch ignorati: $count';
  }

  @override
  String get objectTextPlaceholder => 'Testo...';

  @override
  String get objectTextHint => 'Scrivi testo...';

  @override
  String get objectStickyHint => 'Nota rapida...';

  @override
  String get objectFontDecrease => 'Riduci font';

  @override
  String get objectFontIncrease => 'Ingrandisci font';

  @override
  String get objectBold => 'Grassetto';

  @override
  String get objectItalic => 'Corsivo';

  @override
  String get objectAlignLeft => 'Allinea a sinistra';

  @override
  String get objectAlignCenter => 'Allinea al centro';

  @override
  String get objectAlignRight => 'Allinea a destra';

  @override
  String get objectFontMinus => 'Font -';

  @override
  String get objectFontPlus => 'Font +';

  @override
  String get objectAutoAdaptive => 'Auto (adattivo al foglio)';

  @override
  String get objectBorderThinner => 'Bordo più sottile';

  @override
  String get objectBorderThicker => 'Bordo più spesso';

  @override
  String get objectLock => 'Blocca oggetto';

  @override
  String get objectUnlock => 'Sblocca oggetto';

  @override
  String get objectDelete => 'Elimina oggetto';

  @override
  String get objectBringToFront => 'Porta in primo piano';

  @override
  String get objectSendToBack => 'Porta in secondo piano';

  @override
  String get objectTextColor => 'Colore testo';

  @override
  String get sidebarTabThumbnails => 'Pagine';

  @override
  String get sidebarTabOutline => 'Indice';

  @override
  String get sidebarTabBookmarks => 'Segnalibri';

  @override
  String get sidebarReorderTooltip => 'Trascina per riordinare la pagina';

  @override
  String get outlineSectionManual => 'Indice manuale';

  @override
  String get outlineSectionPdf => 'Indice del PDF';

  @override
  String outlineSetCurrentHeadingBtn(int page) {
    return 'Modifica titolo pag. $page';
  }

  @override
  String outlineAddCurrentHeadingBtn(int page) {
    return 'Aggiungi titolo pag. $page';
  }

  @override
  String get outlineEmptyState =>
      'Nessun titolo o indice PDF disponibile.\nAggiungi un titolo a una pagina per creare un indice rapido.';

  @override
  String outlineDialogTitle(int page) {
    return 'Titolo indice — Pagina $page';
  }

  @override
  String get outlineDialogHint => 'es. Capitolo 2 — Termodinamica';

  @override
  String get outlineRemoveBtn => 'Rimuovi';

  @override
  String get pageMenuEditOutlineTitle => 'Imposta titolo indice…';

  @override
  String get pageMenuGoToPage => 'Vai alla pagina… (Ctrl+G)';

  @override
  String get jumpToPageTitle => 'Vai alla pagina';

  @override
  String jumpToPageLabel(int total) {
    return 'Numero pagina (1–$total)';
  }

  @override
  String jumpToPageInvalidError(int total) {
    return 'Inserisci un numero tra 1 e $total';
  }

  @override
  String get jumpToPageConfirm => 'Vai';

  @override
  String get toolbarGoToPageTooltip => 'Vai alla pagina… (Ctrl+G)';

  @override
  String get toolbarSearchTooltip => 'Cerca nel quaderno (Ctrl+F)';

  @override
  String get searchNotebookHint => 'Cerca titoli, testo, note, PDF…';

  @override
  String searchResultsCount(int current, int total) {
    return '$current / $total';
  }

  @override
  String get searchNoResults => 'Nessun risultato';

  @override
  String get searchPreviousTooltip => 'Risultato precedente';

  @override
  String get searchNextTooltip => 'Risultato successivo';

  @override
  String get searchCloseTooltip => 'Chiudi ricerca (Esc)';

  @override
  String get searchMatchKindOutline => 'Indice';

  @override
  String get searchMatchKindText => 'Testo';

  @override
  String get searchMatchKindSticky => 'Nota';

  @override
  String get searchMatchKindPdf => 'PDF';

  @override
  String searchPageBadge(int page) {
    return 'p. $page';
  }

  @override
  String get pdfReadingFilterLabel => 'Filtro lettura PDF';

  @override
  String get pdfReadingFilterHint =>
      'Solo su schermo — l\'esportazione PDF resta originale';

  @override
  String get pdfFilterOriginal => 'Originale';

  @override
  String get pdfFilterNight => 'Notte';

  @override
  String get pdfFilterSepia => 'Seppia';

  @override
  String get stickyColorYellow => 'Giallo';

  @override
  String get stickyColorBlue => 'Azzurro';

  @override
  String get stickyColorPink => 'Rosa';

  @override
  String penSlotTitle(int slot) {
    return 'Penna $slot';
  }

  @override
  String get penPopoverHoldStraightLine => 'Tieni premuto per linea dritta';

  @override
  String get penPopoverHoldStraightLineTooltip =>
      'Tieni ferma la penna alla fine di un tratto per trasformarlo in una linea dritta o forma geometrica';

  @override
  String get penPopoverStabilizationTooltip =>
      'Attenua il tremolio della mano durante la scrittura (0% = risposta istantanea senza latenza)';

  @override
  String get penPopoverColorLabel => 'Colore';

  @override
  String get penPopoverAddCustomColorTooltip =>
      'Aggiungi colore personalizzato';

  @override
  String get penPopoverColorWheelTooltip => 'Selettore colore personalizzato';

  @override
  String get penPopoverRemoveCustomColorHint => 'Tieni premuto per rimuovere';

  @override
  String get penPopoverDecreaseTooltip => 'Diminuisci';

  @override
  String get penPopoverIncreaseTooltip => 'Aumenta';

  @override
  String get highlighterPopoverTitle => 'Evidenziatore';

  @override
  String get highlighterPreviewSample => 'Evidenzia i tuoi appunti';

  @override
  String get toolbarHighlighterTooltip =>
      'Evidenziatore — tocca di nuovo per le opzioni';

  @override
  String get colorPickerTitle => 'Colore personalizzato';

  @override
  String get colorPickerHexLabel => 'Hex';

  @override
  String get colorPickerSaveToPalette => 'Salva e applica';

  @override
  String get colorPickerApply => 'Applica';

  @override
  String get shapeLine => 'Linea';

  @override
  String get shapeParabola => 'Parabola';

  @override
  String get shapeRoundedRect => 'Rett. arrotondato';

  @override
  String get shapeRightTriangle => 'Triangolo rett.';

  @override
  String get shapePentagon => 'Pentagono';

  @override
  String get shapeHexagon => 'Esagono';

  @override
  String get shapeCartesianAxes => 'Assi cartesiani';

  @override
  String get shapeCuboid => 'Parallelepipedo';

  @override
  String get shapeSquarePyramid => 'Piramide quadrata';

  @override
  String get shapeTriangularPrism => 'Prisma triangolare';

  @override
  String get shapeSphere => 'Sfera';

  @override
  String get shapeCone => 'Cono';

  @override
  String get shapeCylinder => 'Cilindro';

  @override
  String get shapeHollowCylinder => 'Cilindro cavo';

  @override
  String get shapeParaboloid => 'Paraboloide';

  @override
  String get shapeFrustum => 'Tronco di cono';

  @override
  String get shapePage2D => 'Forme 2D';

  @override
  String get shapePage3D => 'Forme 3D STEM';

  @override
  String get shapePopoverBorderStyle => 'Stile bordo';

  @override
  String get shapePopoverFillColor => 'Colore riempimento';

  @override
  String get shapePopoverNoFill => 'Nessun riempimento';

  @override
  String get shapeBarBorderColor => 'Colore bordo';

  @override
  String get shapeBarDuplicate => 'Duplica';

  @override
  String shapeBarBorderStyle(String style) {
    return 'Stile bordo: $style';
  }

  @override
  String get shapeBarBorderWidth => 'Spessore bordo';

  @override
  String get shapeBarFillColor => 'Colore riempimento';

  @override
  String get shapeBarRotateTooltip => 'Trascina per ruotare (snap ogni 15°)';

  @override
  String get templateEngineeringGrid => 'Ingegneria 5×5';

  @override
  String get templateIsometric => 'Isometrica';

  @override
  String get templateCornell => 'Cornell';

  @override
  String get createNotebookPageSize => 'Formato pagina';

  @override
  String get createNotebookOrientation => 'Orientamento';

  @override
  String get pageSizeA4 => 'A4';

  @override
  String get pageSizeA5 => 'A5';

  @override
  String get pageSizeUsLetter => 'US Letter';

  @override
  String get pageSizeWidescreen => '16:9';

  @override
  String get pageOrientationPortrait => 'Verticale';

  @override
  String get pageOrientationLandscape => 'Orizzontale';

  @override
  String get libraryViewGridTooltip => 'Vista griglia';

  @override
  String get libraryViewListTooltip => 'Vista elenco';

  @override
  String get libraryKeepFoldersOnTop => 'Cartelle sempre in cima';

  @override
  String get librarySectionPinned => 'Fissati';

  @override
  String get librarySectionNotebooks => 'Quaderni';

  @override
  String get notebookCardPin => 'Fissa in cima';

  @override
  String get notebookCardUnpin => 'Rimuovi dai fissati';

  @override
  String get notebookCardPinnedTooltip => 'Quaderno fissato';

  @override
  String get toolbarShortcutsTooltip => 'Scorciatoie da tastiera (?)';

  @override
  String get shortcutsDialogTitle => 'Scorciatoie da tastiera';

  @override
  String get shortcutsDialogSubtitle =>
      'Le scorciatoie a tasto singolo si disattivano automaticamente mentre scrivi in un campo di testo o nella ricerca.';

  @override
  String get shortcutsSectionTools => 'Strumenti';

  @override
  String get shortcutsSectionNavigationZoom => 'Navigazione e Zoom';

  @override
  String get shortcutsSectionEditingView => 'Modifica e Vista';

  @override
  String get shortcutPenSlots => 'Seleziona Slot Penna 1 / 2 / 3';

  @override
  String get shortcutHighlighter => 'Evidenziatore';

  @override
  String get shortcutEraser => 'Gomma';

  @override
  String get shortcutLasso => 'Selezione Lazo';

  @override
  String get shortcutShapes => 'Strumento Forme';

  @override
  String get shortcutTextBox => 'Casella di testo';

  @override
  String get shortcutSearch => 'Cerca nel quaderno';

  @override
  String get shortcutGoToPage => 'Vai a pagina';

  @override
  String get shortcutZoomIn => 'Ingrandisci';

  @override
  String get shortcutZoomOut => 'Rimpicciolisci';

  @override
  String get shortcutZoomReset => 'Ripristina zoom (100% / adatta)';

  @override
  String get shortcutUndo => 'Annulla';

  @override
  String get shortcutRedo => 'Ripeti';

  @override
  String get shortcutCopyCutPaste => 'Copia / Taglia / Incolla selezione';

  @override
  String get shortcutDeleteSelection => 'Elimina selezione';

  @override
  String get shortcutFullscreenZen =>
      'Attiva/disattiva schermo intero / modalità Zen';

  @override
  String get shortcutHelpDialog => 'Mostra scorciatoie da tastiera';

  @override
  String get editorExitZenTooltip => 'Esci da modalità Zen (F11)';

  @override
  String get toolbarInsertSpace => 'Spazio';

  @override
  String get toolbarInsertSpaceTooltip =>
      'Inserisci o compatta spazio verticale (I)';

  @override
  String get shortcutInsertSpace => 'Inserisci spazio verticale';

  @override
  String spaceCutDeltaLabel(String delta) {
    return '$delta pt';
  }

  @override
  String get toolbarGeometryTools => 'Righello';

  @override
  String get toolbarGeometryToolsTooltip =>
      'Righello virtuale, squadre e goniometro (R)';

  @override
  String get geometryToolRuler => 'Righello';

  @override
  String get geometryToolSetSquare45 => 'Squadra 45°';

  @override
  String get geometryToolSetSquare3060 => 'Squadra 30°/60°';

  @override
  String get geometryToolProtractor => 'Goniometro';

  @override
  String get geometryToolRotate45 => '+45°';

  @override
  String get geometryToolRotate90 => '+90°';

  @override
  String get geometryToolRotate45Tooltip => 'Ruota +45°';

  @override
  String get geometryToolRotate90Tooltip => 'Ruota +90°';

  @override
  String get geometryToolRotateHandleTooltip =>
      'Trascina per ruotare (aggancio a 0°/45°/90°)';

  @override
  String get geometryToolHideTooltip => 'Nascondi strumento geometrico (R)';

  @override
  String get shortcutGeometryTool =>
      'Mostra/nascondi righello e strumenti geometrici';

  @override
  String geometryReadoutCm(String value) {
    return '$value cm';
  }

  @override
  String geometryReadoutDeg(String value) {
    return '$value°';
  }

  @override
  String get createNotebookTypeLabel => 'Tipo di documento';

  @override
  String get notebookTypeStandard => 'Quaderno';

  @override
  String get notebookTypeWhiteboard => 'Lavagna infinita';

  @override
  String get whiteboardBadge => 'Lavagna';

  @override
  String get whiteboardCanvasHint =>
      'Canvas 2D illimitato — sposta e ingrandisci liberamente (15%–500%)';

  @override
  String get whiteboardFitToContent => 'Adatta al contenuto';

  @override
  String get whiteboardFitToContentTooltip => 'Inquadra tutto il contenuto (F)';

  @override
  String get whiteboardToggleMinimap => 'Minimappa';

  @override
  String get whiteboardToggleMinimapTooltip => 'Mostra/nascondi minimappa (M)';

  @override
  String get whiteboardMinimapTitle => 'Panoramica';

  @override
  String get shortcutFitToContent => 'Adatta lavagna al contenuto';

  @override
  String get shortcutToggleMinimap => 'Mostra/nascondi minimappa lavagna';

  @override
  String get toolbarEquation => 'Equazione';

  @override
  String get toolbarEquationTooltip => 'Inserisci equazione LaTeX (Q)';

  @override
  String get toolbarStudyTape => 'Nastro';

  @override
  String get toolbarStudyTapeTooltip =>
      'Nastro di studio — tocca per coprire e rivelare appunti (K)';

  @override
  String get equationDialogTitle => 'Equazione LaTeX';

  @override
  String get equationDialogEditTitle => 'Modifica equazione LaTeX';

  @override
  String get equationDialogInputLabel => 'Espressione LaTeX';

  @override
  String get equationDialogInputHint =>
      'es. \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}';

  @override
  String get equationDialogPreviewLabel => 'Anteprima live';

  @override
  String get equationDialogPreviewEmpty =>
      'Scrivi una formula LaTeX o tocca un simbolo qui sotto';

  @override
  String get equationDialogQuickSymbols => 'Simboli STEM';

  @override
  String get equationDialogFontSize => 'Dimensione';

  @override
  String get equationDialogColor => 'Colore';

  @override
  String get equationDialogInsert => 'Inserisci';

  @override
  String get objectEditEquation => 'Modifica LaTeX';

  @override
  String get studyTapeShowAll => 'Mostra tutti i nastri';

  @override
  String get studyTapeHideAll => 'Nascondi tutti i nastri';

  @override
  String get studyTapeRevealTooltip => 'Tocca per rivelare';

  @override
  String get studyTapeHideTooltip => 'Tocca per nascondere';

  @override
  String get shortcutEquation => 'Inserisci equazione LaTeX';

  @override
  String get shortcutStudyTape => 'Strumento Nastro di studio';

  @override
  String get shapeSectionStem => 'Forme STEM';

  @override
  String get shapeVector => 'Vettore';

  @override
  String get shapeCurlyBracket => 'Parentesi graffa';

  @override
  String get shapePolyline => 'Polilinea';

  @override
  String get shapeAxesFourQuadrant => '4 Quadranti';

  @override
  String get shapeAxesFirstQuadrant => '1° Quadrante';

  @override
  String get shapeBracketLeft => 'Sinistra';

  @override
  String get shapeBracketRight => 'Destra';

  @override
  String get shapeBracketTop => 'Alto';

  @override
  String get shapeBracketBottom => 'Basso';

  @override
  String get shapePolylineOpen => 'Aperta';

  @override
  String get shapePolylineClosed => 'Chiusa';

  @override
  String polylineHintStatus(int count) {
    return 'Tocca per aggiungere vertici ($count) • Doppio tocco o Invio per terminare';
  }

  @override
  String get polylineConfirmAction => 'Conferma';

  @override
  String get polylineCloseLoopAction => 'Chiudi';

  @override
  String get polylineUndoVertexAction => 'Annulla punto';

  @override
  String get exportPdfPageRangeLabel => 'Intervallo pagine';

  @override
  String get exportPdfRangeAll => 'Tutte';

  @override
  String exportPdfRangeCurrent(int page) {
    return 'Corrente ($page)';
  }

  @override
  String exportPdfRangeBookmarked(int count) {
    return 'Segnalibri ($count)';
  }

  @override
  String get exportPdfRangeCustom => 'Personalizzato';

  @override
  String get exportPdfRangeCustomHint => 'es. 1-3, 5, 8';

  @override
  String exportPdfRangeCustomInvalid(int maxPage) {
    return 'Inserisci pagine valide tra 1 e $maxPage';
  }

  @override
  String get exportPdfStudyTapeLabel => 'Nastro di studio';

  @override
  String get exportPdfStudyTapeCurrent => 'Stato attuale';

  @override
  String get exportPdfStudyTapeHidden => 'Tutti nascosti (verifica)';

  @override
  String get exportPdfStudyTapeRevealed => 'Tutti rivelati';

  @override
  String get exportPdfStudyTapeExclude => 'Escludi nastro';

  @override
  String get exportPdfWhiteboardTiling => 'Suddivisione multi-pagina A4';

  @override
  String get exportPdfWhiteboardTilingSub =>
      'Suddivide lavagne grandi in pagine A4 stampabili, saltando le aree vuote';

  @override
  String get exportPdfRasterize => 'PDF rasterizzato (compatibilità)';

  @override
  String get exportPdfRasterizeSub =>
      'Renderizza le pagine come immagini ad alta risoluzione per stampanti e viewer legacy';

  @override
  String get librarySelectModeTooltip => 'Seleziona quaderni';

  @override
  String get librarySelectModeLabel => 'Seleziona';

  @override
  String librarySelectedCount(int count) {
    return '$count selezionati';
  }

  @override
  String get librarySelectAll => 'Seleziona tutto';

  @override
  String get libraryClearSelection => 'Deseleziona';

  @override
  String get libraryBulkExportPdf => 'Esporta PDF multipli';

  @override
  String libraryBulkExportSummary(int count) {
    return 'Esporta $count quaderni selezionati in una cartella';
  }

  @override
  String get libraryBulkExportPickFolder => 'Scegli cartella';

  @override
  String get libraryBulkExportProgressTitle => 'Esportazione quaderni…';

  @override
  String libraryBulkExportProgressDetail(
    int completed,
    int total,
    String title,
  ) {
    return '$completed di $total: $title';
  }

  @override
  String libraryBulkExportDoneMessage(int count, String folder) {
    return 'Esportati $count file PDF in $folder';
  }

  @override
  String libraryBulkExportPartialMessage(int succeeded, int failed) {
    return 'Esportati $succeeded PDF ($failed non riusciti)';
  }

  @override
  String get settingsStylusGesturesSection => 'Stilo e gesti touch';

  @override
  String get settingsStylusGesturesHint =>
      'Ottimizza il tasto laterale dello stilo, il palm rejection e i gesti rapidi';

  @override
  String get settingsStylusSideButtonLabel => 'Tasto laterale stilo';

  @override
  String get settingsStylusSideButtonNone => 'Disattivato';

  @override
  String get settingsStylusSideButtonEraser => 'Tieni per Gomma';

  @override
  String get settingsStylusSideButtonLasso => 'Tieni per Lazo';

  @override
  String get settingsPalmCooldownLabel => 'Cooldown palm rejection';

  @override
  String get settingsPalmCooldownHint =>
      'Ignora tocchi accidentali per un breve intervallo dopo stilo o hover';

  @override
  String get settingsPalmCooldownOff => 'Off';

  @override
  String settingsPalmCooldownMsValue(int ms) {
    return '$ms ms';
  }

  @override
  String get settingsMultiFingerUndoRedoTitle =>
      'Tap 2 dita Annulla / Tap 3 dita Ripristina';

  @override
  String get settingsMultiFingerUndoRedoSub =>
      'Tocca con 2 o 3 dita per annullare o ripristinare senza interferire con pinch-zoom (disattivo in Solo lettura)';

  @override
  String get stylusLatchEraserBadge => 'Gomma (tasto laterale)';

  @override
  String get stylusLatchLassoBadge => 'Lazo (tasto laterale)';

  @override
  String get pdfPasswordDialogTitle => 'PDF protetto da password';

  @override
  String pdfPasswordDialogMessage(String title) {
    return 'Inserisci la password per sbloccare \"$title\". Le password restano solo in memoria per questa sessione.';
  }

  @override
  String get pdfPasswordFieldLabel => 'Password';

  @override
  String get pdfPasswordFieldHint => 'Inserisci password PDF';

  @override
  String get pdfPasswordShowTooltip => 'Mostra password';

  @override
  String get pdfPasswordHideTooltip => 'Nascondi password';

  @override
  String get pdfPasswordIncorrectError => 'Password errata. Riprova.';

  @override
  String get pdfPasswordUnlockAction => 'Sblocca';

  @override
  String get pdfPasswordCancelledMessage => 'Sblocco PDF annullato.';

  @override
  String intentImportedPdfMessage(String title) {
    return 'PDF \"$title\" importato';
  }

  @override
  String intentImportedImagesMessage(int count) {
    return 'Importate $count immagini condivise in un nuovo quaderno';
  }

  @override
  String get intentImportedImagesDefaultTitle => 'Immagini condivise';

  @override
  String intentImportErrorMessage(String error) {
    return 'Impossibile importare il file condiviso: $error';
  }

  @override
  String intentFileTooLargeMessage(int maxMb) {
    return 'Il file condiviso supera il limite di importazione di $maxMb MB e non può essere importato.';
  }

  @override
  String get saveStatusFailed => 'Salvataggio non riuscito';

  @override
  String get saveStatusRetry => 'Riprova';

  @override
  String pageCorruptRestoredMessage(int page) {
    return 'Il file ink della pagina $page era corrotto ed è stato ripristinato automaticamente dal backup.';
  }

  @override
  String pageCorruptQuarantinedMessage(int page) {
    return 'Il file ink della pagina $page era corrotto ed è stato spostato in quarantena.';
  }

  @override
  String pagePayloadTooLargeMessage(int page, int maxMb) {
    return 'Il file ink della pagina $page supera il limite di sicurezza di $maxMb MB ed è stato lasciato intatto su disco.';
  }

  @override
  String pageUnsupportedFormatVersionMessage(
    int page,
    int foundVersion,
    int maxVersion,
  ) {
    return 'La pagina $page è stata salvata con un formato InkNotes più recente (v$foundVersion, supportato fino a v$maxVersion). Aggiorna InkNotes per visualizzarla o modificarla; il file originale è stato lasciato intatto.';
  }

  @override
  String get settingsSyncTitle => 'Sincronizzazione e Backup Portatile';

  @override
  String get settingsSyncSub =>
      'Esporta/importa archivi .inkpack, cartella Syncthing o sync WebDAV manuale';

  @override
  String get syncDialogTitle => 'Sincronizzazione e Backup';

  @override
  String get syncOfflineFirstNotice =>
      'Offline-first: InkNotes non invia mai traffico di rete in background. La sincronizzazione avviene solo quando premi Sincronizza ora.';

  @override
  String get syncInkpackSectionTitle => 'Archivio Portatile (.inkpack)';

  @override
  String get syncInkpackSectionHint =>
      'Backup ZIP senza perdita di quaderni, tratti, PDF e immagini con verifica SHA-256.';

  @override
  String get syncExportLibraryButton => 'Esporta libreria (.inkpack)';

  @override
  String get syncImportArchiveButton => 'Importa .inkpack';

  @override
  String syncExportSuccess(int notebooks, int pages, String path) {
    return 'Esportati $notebooks quaderni e $pages pagine in $path';
  }

  @override
  String syncImportSuccess(int notebooks, int pages) {
    return 'Importati $notebooks quaderni ($pages pagine)';
  }

  @override
  String get syncModeSectionTitle => 'Provider di sincronizzazione';

  @override
  String get syncModeDisabled => 'Disattivato (Solo locale)';

  @override
  String get syncModeSyncthing => 'Cartella Syncthing';

  @override
  String get syncModeWebDav => 'WebDAV (Manuale)';

  @override
  String get syncSyncthingFolderLabel => 'Percorso cartella esterna';

  @override
  String get syncSyncthingPickFolder => 'Scegli cartella';

  @override
  String get syncSyncthingHint =>
      'Sincronizza manifest e pagine in sicurezza mantenendo library.sqlite strettamente locale.';

  @override
  String get syncWebDavUrlLabel => 'URL Server WebDAV (HTTPS)';

  @override
  String get syncWebDavUrlHint =>
      'https://cloud.example.com/remote.php/dav/files/utente/';

  @override
  String get syncWebDavUsernameLabel => 'Nome utente';

  @override
  String get syncWebDavPasswordLabel =>
      'Password (solo in memoria di sessione)';

  @override
  String get syncWebDavPasswordHint => 'Mai salvata in chiaro su disco';

  @override
  String get syncWebDavCustomCaTitle =>
      'Certificato CA personalizzato (opzionale)';

  @override
  String get syncWebDavCustomCaHint =>
      'Autorizza una CA root privata (.pem / .crt) per server WebDAV self-hosted (Nextcloud, Synology, LAN) senza disattivare la verifica TLS.';

  @override
  String get syncWebDavCustomCaNone => 'Solo certificati root di sistema';

  @override
  String syncWebDavCustomCaConfigured(String fileName) {
    return 'CA attiva: $fileName';
  }

  @override
  String get syncWebDavCustomCaImportButton => 'Importa CA (.pem / .crt)';

  @override
  String get syncWebDavCustomCaRemoveButton => 'Rimuovi CA';

  @override
  String syncWebDavCustomCaImportedStatus(String fileName) {
    return 'Certificato CA personalizzato importato ($fileName).';
  }

  @override
  String get syncWebDavCustomCaRemovedStatus =>
      'Certificato CA personalizzato rimosso.';

  @override
  String get syncWebDavCustomCaErrorPrivateKey =>
      'Rifiutato: il file selezionato contiene una CHIAVE PRIVATA. Importa solo il certificato CA pubblico (.pem / .crt).';

  @override
  String get syncWebDavCustomCaErrorTooLarge =>
      'Il file del certificato CA selezionato supera il limite di 256 KB.';

  @override
  String get syncWebDavCustomCaErrorInvalid =>
      'Certificato CA non valido. Seleziona un certificato X.509 in formato PEM valido (.pem o .crt).';

  @override
  String get syncTestConnectionButton => 'Testa connessione';

  @override
  String get syncNowButton => 'Sincronizza ora';

  @override
  String get syncConnectionOk => 'Connessione riuscita';

  @override
  String syncConnectionFailed(String error) {
    return 'Connessione fallita: $error';
  }

  @override
  String syncCompletedSummary(int uploaded, int downloaded, int conflicts) {
    return 'Sync completato: $uploaded caricati, $downloaded scaricati, $conflicts copie in conflitto';
  }

  @override
  String syncCompletedSummaryWithDeletes(
    int uploaded,
    int downloaded,
    int deleted,
    int conflicts,
  ) {
    return 'Sync completato: $uploaded caricati, $downloaded scaricati, $deleted eliminati, $conflicts copie in conflitto';
  }

  @override
  String syncErrorMessage(String error) {
    return 'Errore di sincronizzazione: $error';
  }

  @override
  String syncLastSyncedLabel(String time) {
    return 'Ultima sincronizzazione: $time';
  }

  @override
  String get syncNeverSyncedLabel => 'Mai sincronizzato';

  @override
  String get syncMissingConfigError =>
      'Configura prima una cartella o un URL server valido';

  @override
  String get syncModeGoogleDrive => 'Google Drive (Opt-in)';

  @override
  String get syncGDriveScopeLabel => 'Ambito di archiviazione';

  @override
  String get syncGDriveScopeAppData => 'Dati App (Nascosto)';

  @override
  String get syncGDriveScopeDriveFile => 'Cartella InkNotes (drive.file)';

  @override
  String get syncGDriveClientIdLabel => 'OAuth Client ID (override opzionale)';

  @override
  String get syncGDriveClientIdHint =>
      'Lascia vuoto per usare INKNOTES_GDRIVE_CLIENT_ID di build';

  @override
  String get syncGDriveClientSecretLabel =>
      'OAuth Client Secret (override opzionale)';

  @override
  String get syncGDriveClientSecretHint =>
      'Lascia vuoto per usare INKNOTES_GDRIVE_CLIENT_SECRET di build';

  @override
  String get syncGDriveMissingClientId =>
      'Google Drive OAuth Client ID non configurato. Inserisci un Client ID sopra oppure compila con --dart-define=INKNOTES_GDRIVE_CLIENT_ID=...';

  @override
  String get syncGDriveConnectButton => 'Connetti Google Drive';

  @override
  String get syncGDriveDisconnectButton => 'Disconnetti';

  @override
  String get syncGDriveConnectedStatus =>
      'Connesso a Google Drive (token solo in memoria di sessione)';

  @override
  String get syncGDriveDisconnectedStatus => 'Disconnesso da Google Drive';

  @override
  String get syncGDriveScopeChangedReconnect =>
      'Ambito cambiato: riconnettiti a Google Drive per autorizzare la nuova cartella.';

  @override
  String get syncGDriveNotConnectedError => 'Connettiti prima a Google Drive';

  @override
  String get settingsAboutUpdatesSection => 'Informazioni e Aggiornamenti';

  @override
  String settingsCurrentVersionLabel(String version) {
    return 'Versione corrente: v$version';
  }

  @override
  String get settingsUpdatesManualHint =>
      'Solo controllo manuale — InkNotes non verifica mai gli aggiornamenti automaticamente in background.';

  @override
  String get settingsCheckUpdatesButton => 'Verifica aggiornamenti';

  @override
  String get settingsUpdateChecking => 'Controllo GitHub Releases…';

  @override
  String get settingsUpdateUpToDate => 'L\'app è aggiornata.';

  @override
  String settingsUpdateAvailable(String version) {
    return 'Nuova versione disponibile: v$version';
  }

  @override
  String get settingsUpdateOpenReleaseButton => 'Apri GitHub Release';

  @override
  String settingsUpdateError(String error) {
    return 'Controllo aggiornamenti non riuscito: $error';
  }

  @override
  String get speedDialCreateTooltip => 'Crea o importa';

  @override
  String get speedDialCloseTooltip => 'Chiudi menu';

  @override
  String get speedDialNewNotebook => 'Nuovo quaderno';

  @override
  String get speedDialNewWhiteboard => 'Nuova lavagna infinita';

  @override
  String get speedDialImportPdf => 'Importa PDF';

  @override
  String get speedDialImportInkpack => 'Importa backup (.inkpack)';

  @override
  String get createWhiteboardTitle => 'Nuova lavagna infinita';

  @override
  String get createWhiteboardDefaultTitle => 'Lavagna senza titolo';

  @override
  String get createNotebookCustomCoverColorTooltip =>
      'Colore copertina personalizzato';

  @override
  String get notebookTypeBadgeNotebook => 'Quaderno';

  @override
  String get toolbarZoomboxTooltip => 'Lente di scrittura (Zoombox)';

  @override
  String get zoomboxTitle => 'Lente di scrittura';

  @override
  String get zoomboxMoveLeftTooltip => 'Sposta a sinistra';

  @override
  String get zoomboxMoveRightTooltip => 'Sposta a destra';

  @override
  String get zoomboxCarriageReturnTooltip => 'A capo';

  @override
  String get zoomboxAutoAdvanceTooltip =>
      'Avanzamento automatico a fine riquadro';

  @override
  String get zoomboxAutoAdvanceLabel => 'Auto';

  @override
  String get zoomboxZoomOutTooltip => 'Riduci ingrandimento';

  @override
  String get zoomboxZoomInTooltip => 'Aumenta ingrandimento';

  @override
  String get zoomboxCloseTooltip => 'Chiudi lente di scrittura';

  @override
  String get toolbarTwoPageSpreadTooltip => 'Vista doppia pagina';

  @override
  String get toolbarSinglePageViewTooltip => 'Vista pagina singola';

  @override
  String get spreadPreviousTooltip => 'Coppia precedente';

  @override
  String get spreadNextTooltip => 'Coppia successiva';

  @override
  String get settingsDiagnosticsSection => 'Diagnostica';

  @override
  String get settingsDiagnosticsHint =>
      'I log restano al 100% locali su questo dispositivo (max 2 file ruotati da 1 MB) senza alcuna telemetria.';

  @override
  String get settingsExportLogsButton => 'Esporta log diagnostici';

  @override
  String get settingsExportLogsDialogTitle => 'Esporta log diagnostici';

  @override
  String get settingsLogsEmptyMessage =>
      'Nessun log diagnostico registrato finora.';

  @override
  String settingsLogsExportedMessage(String path) {
    return 'Log diagnostici esportati in: $path';
  }

  @override
  String settingsLogsExportError(String error) {
    return 'Impossibile esportare i log diagnostici: $error';
  }

  @override
  String get settingsVerifyLibraryButton => 'Verifica libreria';

  @override
  String get settingsRepairLibraryButton => 'Ripara libreria';

  @override
  String get settingsIntegrityScanning =>
      'Verifica dell\'integrità della libreria in corso...';

  @override
  String get settingsIntegrityRepairing =>
      'Riparazione non distruttiva della libreria in corso...';

  @override
  String settingsIntegrityHealthy(int notebooks, int pages) {
    return 'Libreria integra: controllati $notebooks quaderni e $pages pagine, nessun problema trovato.';
  }

  @override
  String settingsIntegrityIssuesFound(int count) {
    return 'Rilevati $count problemi di integrità nella libreria:';
  }

  @override
  String settingsIntegrityMissingFiles(int count) {
    return 'File mancanti: $count';
  }

  @override
  String settingsIntegrityOrphanFiles(int count) {
    return 'File orfani: $count';
  }

  @override
  String settingsIntegrityRecoverableCorrupt(int count) {
    return 'Pagine danneggiate ripristinabili (.bak valido): $count';
  }

  @override
  String settingsIntegrityUnrecoverableCorrupt(int count) {
    return 'Pagine danneggiate non ripristinabili: $count';
  }

  @override
  String get settingsIntegrityRepairHint =>
      'La riparazione è non distruttiva: ripristina le pagine da .bak e sposta i file orfani in quarantena locale.';

  @override
  String settingsIntegrityRepairSummary(int restored, int quarantined) {
    return 'Riparazione completata: $restored pagine ripristinate, $quarantined file orfani spostati in quarantena.';
  }

  @override
  String settingsIntegrityUnresolvedNotice(int count) {
    return '$count elementi richiedono ancora attenzione (file mancanti o danneggiati senza backup).';
  }

  @override
  String settingsIntegrityError(String error) {
    return 'Verifica integrità non riuscita: $error';
  }

  @override
  String get syncCancelButton => 'Annulla';

  @override
  String get syncCancellingLabel => 'Annullamento sincronizzazione...';

  @override
  String get syncPhasePreparing => 'Preparazione sincronizzazione...';

  @override
  String get syncPhaseScanningLocal => 'Scansione quaderni locali...';

  @override
  String get syncPhaseFetchingRemote => 'Recupero modifiche remote...';

  @override
  String get syncPhaseSyncingNotebooks => 'Sincronizzazione quaderni...';

  @override
  String get syncPhaseFinalizing => 'Finalizzazione sincronizzazione...';

  @override
  String get syncPhaseCancelled => 'Sincronizzazione annullata.';

  @override
  String get syncPhaseCompleted => 'Sincronizzazione completata.';

  @override
  String syncNotebookProgressCounter(int processed, int total) {
    return '$processed / $total quaderni';
  }

  @override
  String get syncCancelledIntact =>
      'Sincronizzazione annullata. I dati locali sono intatti.';

  @override
  String syncCancelledPartialSummary(int uploaded, int downloaded) {
    return 'Sincronizzazione annullata ($uploaded caricati, $downloaded scaricati prima dell\'interruzione).';
  }

  @override
  String syncClockSkewWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Avviso: $count elementi remoti avevano orologi molto avanti nel futuro. Le modifiche locali sono state protette.',
      one: 'Avviso: 1 elemento remoto aveva un orologio molto avanti nel futuro. Le modifiche locali sono state protette.',
    );
    return '$_temp0';
  }

  @override
  String syncCorruptStateWarning(String fileName) {
    return 'Avviso: sync_state.json era danneggiato ed è stato spostato in quarantena ($fileName). La sincronizzazione è ripartita in sicurezza senza perdita di dati.';
  }

  @override
  String syncCorruptStatePartialWarning(String fileName, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count voci danneggiate in sync_state.json sono state ignorate',
      one: '1 voce danneggiata in sync_state.json è stata ignorata',
    );
    return 'Avviso: $_temp0. Il file originale è stato spostato in quarantena ($fileName) senza perdita di dati.';
  }

  @override
  String get syncRemoteLockActiveWarning =>
      'Sincronizzazione saltata: un altro dispositivo sta già sincronizzando. Riprova tra qualche minuto.';

  @override
  String syncPreservedLocalPagesWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Avviso: $count pagine locali sono state preservate perché i loro file remoti esistono ancora sul server.',
      one: 'Avviso: 1 pagina locale è stata preservata perché il suo file remoto esiste ancora sul server.',
    );
    return '$_temp0';
  }

  @override
  String syncManifestPreconditionWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Avviso: $count quaderni sono stati modificati sul server durante la sincronizzazione e sono stati saltati in sicurezza. Avvia di nuovo la sincronizzazione per unire le modifiche.',
      one: 'Avviso: 1 quaderno è stato modificato sul server durante la sincronizzazione ed è stato saltato in sicurezza. Avvia di nuovo la sincronizzazione per unire le modifiche.',
    );
    return '$_temp0';
  }

  @override
  String syncUnsupportedFormatVersionWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Avviso: $count quaderni richiedono una versione più recente di InkNotes e sono stati saltati in sicurezza. Aggiorna InkNotes per sincronizzarli.',
      one: 'Avviso: 1 quaderno richiede una versione più recente di InkNotes ed è stato saltato in sicurezza. Aggiorna InkNotes per sincronizzarlo.',
    );
    return '$_temp0';
  }

  @override
  String inkpackUnsupportedFormatVersionMessage(
    int foundVersion,
    int maxVersion,
  ) {
    return 'Questo archivio richiede una versione più recente di InkNotes (formato v$foundVersion, supportato fino a v$maxVersion). Aggiorna InkNotes prima di importarlo.';
  }

  @override
  String get toolbarElementsTooltip => 'Libreria Elementi';

  @override
  String get elementsLibraryTitle => 'Libreria Elementi';

  @override
  String get elementsSearchHint => 'Cerca elementi o tag...';

  @override
  String get elementsCategoryAll => 'Tutti';

  @override
  String get elementsCategoryGeneral => 'Generale';

  @override
  String get elementsEmptyTitle => 'Nessun elemento salvato';

  @override
  String get elementsEmptyHint =>
      'Seleziona tratti o oggetti con il Lazo o dal menu oggetto e tocca Salva negli elementi.';

  @override
  String get elementsNoSearchResults =>
      'Nessun elemento corrisponde alla ricerca';

  @override
  String get elementsSaveAction => 'Salva negli elementi';

  @override
  String get elementsSaveDialogTitle => 'Salva negli elementi';

  @override
  String get elementsTitleFieldLabel => 'Titolo';

  @override
  String get elementsTitleFieldHint => 'es. Amplificatore, Assi Cartesiani...';

  @override
  String get elementsCategoryFieldLabel => 'Categoria';

  @override
  String get elementsCategoryFieldHint => 'es. Circuiti, Matematica, Diagrammi';

  @override
  String get elementsTagsFieldLabel => 'Tag (separati da virgola)';

  @override
  String get elementsTagsFieldHint => 'es. stem, fisica, vettore';

  @override
  String elementsSavedMessage(String title) {
    return 'Salvato \"$title\" nella Libreria Elementi';
  }

  @override
  String elementsInsertedMessage(String title) {
    return 'Inserito \"$title\"';
  }

  @override
  String get elementsRenameAction => 'Rinomina';

  @override
  String get elementsRenameDialogTitle => 'Rinomina elemento';

  @override
  String get elementsDeleteAction => 'Elimina';

  @override
  String get elementsDeleteConfirmTitle => 'Eliminare elemento?';

  @override
  String elementsDeleteConfirmBody(String title) {
    return 'Rimuovere \"$title\" dalla Libreria Elementi locale?';
  }

  @override
  String elementsCountSummary(int strokes, int objects) {
    return '$strokes tratti · $objects oggetti';
  }

  @override
  String get toolbarInternalLinkTooltip => 'Inserisci collegamento interno';

  @override
  String get internalLinkCreateTitle => 'Inserisci collegamento interno';

  @override
  String get internalLinkEditTitle => 'Modifica collegamento interno';

  @override
  String get internalLinkLabelField => 'Etichetta collegamento';

  @override
  String get internalLinkLabelHint => 'es. Vedi Teorema 2';

  @override
  String get internalLinkTargetNotebookField => 'Quaderno di destinazione';

  @override
  String get internalLinkCurrentNotebookOption => 'Quaderno corrente';

  @override
  String get internalLinkTargetPageField => 'Pagina di destinazione';

  @override
  String internalLinkPageOption(int number) {
    return 'Pagina $number';
  }

  @override
  String internalLinkPageOptionWithTitle(int number, String title) {
    return 'Pagina $number — $title';
  }

  @override
  String get internalLinkColorLabel => 'Colore badge';

  @override
  String get internalLinkInsertAction => 'Inserisci collegamento';

  @override
  String get internalLinkSaveAction => 'Salva collegamento';

  @override
  String internalLinkDefaultLabel(int number) {
    return 'Pagina $number';
  }

  @override
  String internalLinkFollowTooltip(String label) {
    return 'Apri collegamento: $label';
  }

  @override
  String internalLinkBackPillLabel(int page) {
    return 'Torna a pag. $page';
  }

  @override
  String get internalLinkBackPillTooltip => 'Torna alla pagina precedente';

  @override
  String get internalLinkBrokenNotebookNotFound =>
      'Il quaderno collegato non esiste più.';

  @override
  String get internalLinkBrokenNotebookInTrash =>
      'Il quaderno collegato è nel Cestino.';

  @override
  String get internalLinkBrokenPageNotFound =>
      'La pagina collegata non esiste più.';

  @override
  String get internalLinkBrokenPageInTrash =>
      'La pagina collegata è nel Cestino.';

  @override
  String get internalLinkBrokenInvalidTarget =>
      'Questo collegamento interno non ha una destinazione valida.';

  @override
  String get settingsLockScrollAxisTitle =>
      'Scorrimento fisso a schermo intero';

  @override
  String get settingsLockScrollAxisSub =>
      'Blocca lo scorrimento sulle 4 direzioni cardinali a schermo intero; torna libero a 360° quando fai zoom.';

  @override
  String get notebookImportedBadge => 'Importato';

  @override
  String get pageConflictBadge => 'Conflitto';

  @override
  String pageConflictLabelWithTitle(String title) {
    return 'Conflitto — $title';
  }

  @override
  String pageConflictLabelPage(int pageNumber) {
    return 'Conflitto — Pagina $pageNumber';
  }

  @override
  String get inkpackCollisionDialogTitle => 'Quaderni già presenti';

  @override
  String inkpackCollisionDialogSubtitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count quaderni in questo archivio esistono già nella libreria. Scegli come gestirli:',
      one: '1 quaderno in questo archivio esiste già nella libreria. Scegli come gestirlo:',
    );
    return '$_temp0';
  }

  @override
  String get inkpackCollisionApplyAllLabel => 'Applica a tutti';

  @override
  String get inkpackCollisionActionSkip => 'Salta';

  @override
  String get inkpackCollisionActionOverwrite => 'Sovrascrivi';

  @override
  String get inkpackCollisionActionCopy => 'Importa come copia';

  @override
  String inkpackCollisionIncomingMeta(int pages) {
    String _temp0 = intl.Intl.pluralLogic(
      pages,
      locale: localeName,
      other: '$pages pagine',
      one: '1 pagina',
    );
    return 'Archivio: $_temp0';
  }

  @override
  String inkpackCollisionExistingMeta(String title, int pages) {
    String _temp0 = intl.Intl.pluralLogic(
      pages,
      locale: localeName,
      other: '$pages pagine',
      one: '1 pagina',
    );
    return 'Locale: \"$title\" ($_temp0)';
  }

  @override
  String get inkpackCollisionConfirmButton => 'Continua importazione';

  @override
  String syncImportSuccessWithSkipped(int notebooks, int pages, int skipped) {
    return 'Importati $notebooks quaderni ($pages pagine), saltati $skipped';
  }

  @override
  String get toolbarPenQuickSwitchTooltip => 'Cambia slot penna (1 / 2 / 3)';

  @override
  String get toolbarInsertHubLabel => 'Inserisci & STEM';

  @override
  String get toolbarInsertHubTooltip =>
      'Inserisci post-it, foto, equazione LaTeX, elementi o collegamento interno';

  @override
  String get toolbarStudyHubLabel => 'Foglio & Studio';

  @override
  String toolbarStudyHubTooltip(String toolName) {
    return '$toolName — tocca di nuovo o usa la freccia per cambiare strumento di studio';
  }

  @override
  String get toolbarStudyHubChooserTooltip =>
      'Scegli strumento Foglio & Studio';

  @override
  String get toolbarOverflowMenuTooltip => 'Opzioni documento e pagina';

  @override
  String get toolbarOverflowSectionDocument => 'Documento e vista';

  @override
  String get toolbarOverflowSectionPage => 'Pagina corrente';

  @override
  String get toolbarOverflowSectionPreferences => 'Impostazioni e guida';

  @override
  String get toolbarGeometryConfigureTooltip =>
      'Configura righello e goniometro';

  @override
  String get toolbarTextTooltip => 'Casella di testo (T)';

  @override
  String get toolbarStickyNoteTooltip => 'Post-it';

  @override
  String get toolbarLaserTooltip => 'Puntatore laser';

  @override
  String get textBarFontSizeTooltip => 'Dimensione font';

  @override
  String get textBarFormatTooltip => 'Formattazione testo';

  @override
  String get textBarUnderline => 'Sottolineato';

  @override
  String get textBarStrikethrough => 'Barrato';

  @override
  String get textBarAlignmentTooltip => 'Allineamento testo';

  @override
  String get textBarListsTooltip => 'Elenchi';

  @override
  String get textBarListBullet => 'Elenco puntato';

  @override
  String get textBarListNumbered => 'Elenco numerato';

  @override
  String get textBarListChecklist => 'Checklist';

  @override
  String get textBarHighlightAndBoxTooltip =>
      'Evidenziazione testo e stile casella';

  @override
  String get textBarHighlightLabel => 'Evidenzia';

  @override
  String get textBarBoxBackgroundLabel => 'Sfondo casella';

  @override
  String get textBarBoxBorderLabel => 'Bordo casella';

  @override
  String get textBarClearStyle => 'Nessuno';

  @override
  String get textBarMoreTooltip => 'Altro';

  @override
  String get textBarPastePlainText => 'Incolla solo testo';

  @override
  String get textBarFontFamilyLabel => 'Carattere';

  @override
  String get textBarFontSans => 'Sans';

  @override
  String get textBarFontSerif => 'Serif';

  @override
  String get textBarFontMono => 'Mono';

  @override
  String get textBarIndentLabel => 'Rientro';

  @override
  String get textBarIndentIncrease => 'Aumenta rientro';

  @override
  String get textBarIndentDecrease => 'Riduci rientro';

  @override
  String get textBarBoxStyleAction => 'Stile casella';

  @override
  String get textBarInsertInternalLink => 'Inserisci collegamento interno';

  @override
  String get textBarSetDefaultStyle => 'Imposta come stile predefinito';

  @override
  String get textBarDefaultStyleSavedMessage =>
      'Stile predefinito casella di testo salvato.';

  @override
  String get textBarCustomColorTooltip => 'Colore personalizzato';

  @override
  String get highlighterTipLabel => 'Punta';

  @override
  String get highlighterTipRound => 'Tonda';

  @override
  String get highlighterTipChisel => 'Scalpello 22°';

  @override
  String get highlighterTipRectangle => 'Rettangolare';

  @override
  String get settingsStylusProbeTitle => 'Stylus Probe e apprendimento tasto';

  @override
  String get settingsStylusProbeSubtitle =>
      'Ispeziona la telemetria live dello stilo e associa il pulsante laterale del dispositivo.';

  @override
  String get settingsStylusProbeOpenButton => 'Apri Probe';

  @override
  String get settingsStylusBindingDefault =>
      'Predefinito (S-Pen / USI / Wacom)';

  @override
  String settingsStylusBindingCustom(String binding) {
    return 'Personalizzato: $binding';
  }

  @override
  String get stylusProbeDialogTitle => 'Stylus Probe';

  @override
  String get stylusProbeOfflineNote =>
      'Ispezione hardware 100% locale — zero telemetria o traffico di rete.';

  @override
  String get stylusProbePadPrompt =>
      'Passa o appoggia lo stilo su questo pad di test';

  @override
  String get stylusProbePadLearningPrompt =>
      'Premi ora il pulsante laterale dello stilo (pulsante puntatore o tasto Bluetooth/USI)…';

  @override
  String get stylusProbeDeviceLabel => 'Dispositivo';

  @override
  String get stylusProbeCoordsLabel => 'Coordinate';

  @override
  String get stylusProbePressureLabel => 'Pressione';

  @override
  String get stylusProbeTiltLabel => 'Inclinazione';

  @override
  String get stylusProbeOrientationLabel => 'Orientamento';

  @override
  String get stylusProbeButtonsLabel => 'Pulsanti';

  @override
  String get stylusProbeLastKeyLabel => 'Ultimo tasto';

  @override
  String get stylusProbeNoneValue => '—';

  @override
  String get stylusProbeLearnButton => 'Impara pulsante stilo';

  @override
  String get stylusProbeCancelLearnButton => 'Annulla apprendimento';

  @override
  String get stylusProbeResetButton => 'Ripristina predefinito';

  @override
  String get stylusProbeActiveBindingLabel => 'Associazione pulsante attiva';

  @override
  String stylusProbeLearnedConfirmation(String binding) {
    return 'Pulsante stilo personalizzato salvato: $binding';
  }

  @override
  String get stylusProbeResetConfirmation =>
      'Rilevamento predefinito del pulsante stilo ripristinato.';

  @override
  String get stylusProbeIgnorePrimaryTipHint =>
      'Il semplice tocco della punta viene ignorato durante l\'apprendimento così la scrittura non attiva mai il tasto laterale.';

  @override
  String canvasSemanticsPage(int pageNumber, int totalPages) {
    return 'Pagina $pageNumber di $totalPages';
  }

  @override
  String canvasSemanticsPageWithTitle(
    int pageNumber,
    int totalPages,
    String title,
  ) {
    return 'Pagina $pageNumber di $totalPages — $title';
  }

  @override
  String get canvasSemanticsWhiteboard => 'Lavagna infinita';

  @override
  String canvasSemanticsWhiteboardWithTitle(String title) {
    return 'Lavagna infinita — $title';
  }

  @override
  String get canvasSemanticsTextBoxEmpty => 'Casella di testo vuota';

  @override
  String canvasSemanticsStickyNote(String text) {
    return 'Post-it: $text';
  }

  @override
  String get canvasSemanticsStickyNoteEmpty => 'Post-it vuoto';

  @override
  String canvasSemanticsEquation(String expression) {
    return 'Equazione: $expression';
  }

  @override
  String get canvasSemanticsEquationEmpty => 'Equazione vuota';

  @override
  String canvasSemanticsInternalLink(String label, int pageNumber) {
    return 'Collegamento: $label, pagina $pageNumber';
  }

  @override
  String canvasSemanticsInternalLinkDefault(int pageNumber) {
    return 'Collegamento a pagina $pageNumber';
  }

  @override
  String canvasSemanticsInternalLinkCrossNotebook(
    String label,
    String notebookTitle,
    int pageNumber,
  ) {
    return 'Collegamento: $label, $notebookTitle, pagina $pageNumber';
  }

  @override
  String canvasSemanticsInternalLinkCrossNotebookDefault(
    String notebookTitle,
    int pageNumber,
  ) {
    return 'Collegamento a $notebookTitle, pagina $pageNumber';
  }

  @override
  String get canvasSemanticsStudyTapeHidden => 'Nastro di studio nascosto';

  @override
  String canvasSemanticsStudyTapeHiddenWithLabel(String label) {
    return 'Nastro di studio nascosto: $label';
  }

  @override
  String get canvasSemanticsStudyTapeRevealed => 'Nastro di studio rivelato';

  @override
  String canvasSemanticsStudyTapeRevealedWithLabel(String label) {
    return 'Nastro di studio rivelato: $label';
  }

  @override
  String canvasSemanticsShape(String shapeKind) {
    return 'Forma: $shapeKind';
  }

  @override
  String get canvasSemanticsImage => 'Immagine';

  @override
  String get desktopOpenInkpackConfirmTitle =>
      'Importare l\'archivio di backup?';

  @override
  String desktopOpenInkpackConfirmBody(
    String fileName,
    int notebooks,
    int pages,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      notebooks,
      locale: localeName,
      other: '$notebooks quaderni',
      one: '1 quaderno',
    );
    String _temp1 = intl.Intl.pluralLogic(
      pages,
      locale: localeName,
      other: '$pages pagine',
      one: '1 pagina',
    );
    return 'Vuoi importare \"$fileName\" ($_temp0, $_temp1) nella tua libreria?';
  }

  @override
  String get desktopOpenInkpackConfirmButton => 'Importa';

  @override
  String get objectEditText => 'Modifica testo';

  @override
  String get internalLinkTapPlaceTooltip =>
      'Strumento Collegamento (tocca per posizionare o trascina i link)';

  @override
  String get lassoScreenshotEmptyRegionError =>
      'La regione selezionata è vuota.';

  @override
  String get libraryClearSearch => 'Pulisci ricerca';

  @override
  String get textBarFormatBadge => 'GC';

  @override
  String get shortcutKeyShift => 'Maiusc';

  @override
  String get shortcutKeyDelete => 'Canc';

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
    return '$mode | grezza $raw [$min..$max] | norm $norm | filt $filt';
  }

  @override
  String backupsCreateError(String error) {
    return 'Backup non riuscito: $error';
  }
}
