// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/editor_tool_state.dart';

/// Context-aware hardware keyboard shortcut dispatcher for the multi-page editor.
///
/// Enforces a strict [EditableText] / modal-route focus guard so single-key
/// tool shortcuts (`1`, `2`, `3`, `H`, `E`, `L`, `S`, `I`, `T`, `Q`, `K`, `R`,
/// `?`, `F11`) and canvas editing shortcuts never hijack typing inside text
/// boxes, sticky notes, the floating search bar, or modal dialogs.
class EditorKeyboardShortcutsHandler {
  EditorKeyboardShortcutsHandler({
    required this.getContext,
    required this.isMounted,
    required this.isReadOnly,
    required this.onSelectPenSlot,
    required this.onSelectToolMode,
    required this.onUndo,
    required this.onRedo,
    required this.onCopy,
    required this.onCut,
    required this.onPaste,
    required this.onDelete,
    required this.onEscape,
    required this.onPreviousPage,
    required this.onNextPage,
    required this.onToggleSearch,
    required this.onGoToPage,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onZoomReset,
    required this.onToggleZenMode,
    required this.onShowShortcutsHelp,
    this.onToggleGeometryTool,
    this.onFitToContent,
    this.onToggleMinimap,
    this.onInsertEquation,
    this.onConfirmActiveDraft,
    this.onStylusSideButtonKeyEvent,
    bool Function()? isControlPressed,
    bool Function()? isMetaPressed,
    bool Function()? isShiftPressed,
    bool Function()? isAltPressed,
  }) : _isControlPressed =
           isControlPressed ??
           (() => HardwareKeyboard.instance.isControlPressed),
       _isMetaPressed =
           isMetaPressed ?? (() => HardwareKeyboard.instance.isMetaPressed),
       _isShiftPressed =
           isShiftPressed ?? (() => HardwareKeyboard.instance.isShiftPressed),
       _isAltPressed =
           isAltPressed ?? (() => HardwareKeyboard.instance.isAltPressed);

  final BuildContext Function() getContext;
  final bool Function() isMounted;
  final bool Function() isReadOnly;
  final void Function(int slotIndex) onSelectPenSlot;
  final void Function(EditorActiveMode mode) onSelectToolMode;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback onCopy;
  final VoidCallback onCut;
  final VoidCallback onPaste;
  final VoidCallback onDelete;
  final VoidCallback onEscape;
  final VoidCallback onPreviousPage;
  final VoidCallback onNextPage;
  final VoidCallback onToggleSearch;
  final VoidCallback onGoToPage;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomReset;
  final VoidCallback onToggleZenMode;
  final VoidCallback onShowShortcutsHelp;
  final VoidCallback? onToggleGeometryTool;
  final VoidCallback? onFitToContent;
  final VoidCallback? onToggleMinimap;
  final VoidCallback? onInsertEquation;
  final bool Function()? onConfirmActiveDraft;
  final bool Function(KeyEvent event)? onStylusSideButtonKeyEvent;

  final bool Function() _isControlPressed;
  final bool Function() _isMetaPressed;
  final bool Function() _isShiftPressed;
  final bool Function() _isAltPressed;

  /// Returns `true` when editor shortcuts must yield to a modal route
  /// (e.g. Help, Go to Page, Template dialog) or a focused [EditableText]
  /// (TextBox, StickyNote, Search bar, or any `TextField`).
  static bool isEditableTextFocused(BuildContext context) {
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return true;
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return false;
    if (focusContext.widget is EditableText) return true;
    return focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// Processes a raw [KeyEvent] registered on [HardwareKeyboard.instance].
  ///
  /// Returns `true` if the event was handled by an editor shortcut, or `false`
  /// to let the event propagate normally to text inputs, dialogs, or Flutter.
  bool handleKeyEvent(KeyEvent event) {
    if (!isMounted()) return false;
    final context = getContext();
    if (isEditableTextFocused(context)) {
      if (event is KeyUpEvent) {
        onStylusSideButtonKeyEvent?.call(event);
      }
      return false;
    }

    if (onStylusSideButtonKeyEvent != null &&
        onStylusSideButtonKeyEvent!(event)) {
      return true;
    }

    final isDown = event is KeyDownEvent;
    final isRepeat = event is KeyRepeatEvent;
    if (!isDown && !isRepeat) return false;

    final isCtrlOrMeta = _isControlPressed() || _isMetaPressed();
    final isShift = _isShiftPressed();
    final isAlt = _isAltPressed();
    final key = event.logicalKey;

    if (isCtrlOrMeta && !isAlt) {
      return _handleModifierShortcut(
        event: event,
        key: key,
        isDown: isDown,
        isShift: isShift,
      );
    }

    if (isAlt || isCtrlOrMeta) return false;

    // Page navigation (allow KeyRepeatEvent for smooth page flipping).
    if (!isShift && key == LogicalKeyboardKey.pageUp) {
      onPreviousPage();
      return true;
    }
    if (!isShift && key == LogicalKeyboardKey.pageDown) {
      onNextPage();
      return true;
    }

    if (!isDown) return false;

    // Help dialog shortcut `?` (works even in Read-Only mode and across
    // international keyboard layouts where `?` may require Shift or another key).
    if (key == LogicalKeyboardKey.question ||
        event.character == '?' ||
        (isShift && key == LogicalKeyboardKey.slash)) {
      onShowShortcutsHelp();
      return true;
    }

    // Fullscreen / Zen toolbar toggle `F11` (works even in Read-Only mode).
    if (!isShift && key == LogicalKeyboardKey.f11) {
      onToggleZenMode();
      return true;
    }

    if (key == LogicalKeyboardKey.escape) {
      onEscape();
      return true;
    }

    if (!isShift &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter)) {
      if (isReadOnly()) return false;
      return onConfirmActiveDraft?.call() ?? false;
    }

    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      if (isReadOnly()) return false;
      onDelete();
      return true;
    }

    if (isShift) return false;

    return _handleSingleKeyToolShortcut(key);
  }

  bool _handleModifierShortcut({
    required KeyEvent event,
    required LogicalKeyboardKey key,
    required bool isDown,
    required bool isShift,
  }) {
    // Undo / Redo (allow KeyRepeatEvent for smooth multi-step undo/redo).
    if (key == LogicalKeyboardKey.keyZ) {
      if (isReadOnly()) return false;
      if (isShift) {
        onRedo();
      } else {
        onUndo();
      }
      return true;
    }
    if (key == LogicalKeyboardKey.keyY && !isShift) {
      if (isReadOnly()) return false;
      onRedo();
      return true;
    }

    // Zoom In: Ctrl + `+` / `=` (Shift may be held on US layouts for `+`).
    if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd ||
        event.character == '+') {
      onZoomIn();
      return true;
    }

    // Zoom Out: Ctrl + `-` / Numpad `-`.
    if (!isShift &&
        (key == LogicalKeyboardKey.minus ||
            key == LogicalKeyboardKey.numpadSubtract ||
            event.character == '-')) {
      onZoomOut();
      return true;
    }

    if (!isDown || isShift) return false;

    // Zoom Reset: Ctrl + `0` / Numpad `0`.
    if (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0) {
      onZoomReset();
      return true;
    }

    // Navigation & Search (work even in Read-Only mode).
    if (key == LogicalKeyboardKey.keyF) {
      onToggleSearch();
      return true;
    }
    if (key == LogicalKeyboardKey.keyG) {
      onGoToPage();
      return true;
    }

    // Clipboard shortcuts.
    if (key == LogicalKeyboardKey.keyC) {
      onCopy();
      return true;
    }
    if (key == LogicalKeyboardKey.keyX) {
      if (isReadOnly()) return false;
      onCut();
      return true;
    }
    if (key == LogicalKeyboardKey.keyV) {
      if (isReadOnly()) return false;
      onPaste();
      return true;
    }

    return false;
  }

  bool _handleSingleKeyToolShortcut(LogicalKeyboardKey key) {
    // Whiteboard navigation shortcuts (work even in Read-Only mode).
    if (key == LogicalKeyboardKey.keyF) {
      if (onFitToContent == null) return false;
      onFitToContent!();
      return true;
    }
    if (key == LogicalKeyboardKey.keyM) {
      if (onToggleMinimap == null) return false;
      onToggleMinimap!();
      return true;
    }

    // Quick Pen Slots 1 / 2 / 3 (top row & numpad).
    final int? slotIndex;
    if (key == LogicalKeyboardKey.digit1 || key == LogicalKeyboardKey.numpad1) {
      slotIndex = 0;
    } else if (key == LogicalKeyboardKey.digit2 ||
        key == LogicalKeyboardKey.numpad2) {
      slotIndex = 1;
    } else if (key == LogicalKeyboardKey.digit3 ||
        key == LogicalKeyboardKey.numpad3) {
      slotIndex = 2;
    } else {
      slotIndex = null;
    }

    if (slotIndex != null) {
      if (isReadOnly()) return false;
      onSelectPenSlot(slotIndex);
      return true;
    }

    if (key == LogicalKeyboardKey.keyR) {
      if (isReadOnly() || onToggleGeometryTool == null) return false;
      onToggleGeometryTool!();
      return true;
    }

    if (key == LogicalKeyboardKey.keyQ) {
      if (isReadOnly() || onInsertEquation == null) return false;
      onInsertEquation!();
      return true;
    }

    // Single-key tool switches (blocked in Read-Only mode).
    final EditorActiveMode? mode;
    if (key == LogicalKeyboardKey.keyH) {
      mode = EditorActiveMode.highlighter;
    } else if (key == LogicalKeyboardKey.keyE) {
      mode = EditorActiveMode.strokeEraser;
    } else if (key == LogicalKeyboardKey.keyL) {
      mode = EditorActiveMode.lasso;
    } else if (key == LogicalKeyboardKey.keyS) {
      mode = EditorActiveMode.shape;
    } else if (key == LogicalKeyboardKey.keyI) {
      mode = EditorActiveMode.insertSpace;
    } else if (key == LogicalKeyboardKey.keyT) {
      mode = EditorActiveMode.textBox;
    } else if (key == LogicalKeyboardKey.keyK) {
      mode = EditorActiveMode.studyTape;
    } else {
      mode = null;
    }

    if (mode != null) {
      if (isReadOnly()) return false;
      onSelectToolMode(mode);
      return true;
    }

    return false;
  }
}
