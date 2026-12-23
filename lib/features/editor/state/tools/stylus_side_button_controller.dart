// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../../domain/editor_tool_state.dart';

/// Tracks transient hold-to-switch stylus barrel/side-button latches from both
/// pointer button bitmasks (`kPrimaryStylusButton` / `kSecondaryStylusButton`)
/// and Bluetooth/USI hardware key events (`F20`, `ContextMenu`,
/// `LaunchAssistant`), without mutating persisted [EditorToolState]
/// preferences or triggering widget `setState()` rebuilds.
final class StylusSideButtonController {
  /// Combined pointer button bitmask for Android/Windows/Linux stylus side
  /// buttons (`MotionEvent.BUTTON_STYLUS_PRIMARY | BUTTON_STYLUS_SECONDARY`).
  static const int stylusSideButtonMask =
      kPrimaryStylusButton | kSecondaryStylusButton;

  /// Hardware logical keys commonly emitted by Bluetooth/USI stylus barrel
  /// buttons (e.g. Samsung S Pen, Lenovo Precision Pen, USI 2.0 pens).
  static final Set<LogicalKeyboardKey> supportedHardwareKeys =
      <LogicalKeyboardKey>{
        LogicalKeyboardKey.f20,
        LogicalKeyboardKey.contextMenu,
        LogicalKeyboardKey.launchAssistant,
      };

  final ValueNotifier<StylusSideButtonAction?> _activeLatch =
      ValueNotifier<StylusSideButtonAction?>(null);

  bool _pointerSideButtonHeld = false;
  final Set<LogicalKeyboardKey> _heldHardwareKeys = <LogicalKeyboardKey>{};

  ValueListenable<StylusSideButtonAction?> get activeLatch => _activeLatch;

  StylusSideButtonAction? get currentLatch => _activeLatch.value;

  bool get isLatched => _activeLatch.value != null;

  static bool hasStylusSideButton(int buttons) =>
      (buttons & stylusSideButtonMask) != 0;

  static bool isStylusButtonKey(LogicalKeyboardKey key) =>
      supportedHardwareKeys.contains(key);

  /// Updates the pointer-button latch state from a raw stylus [PointerEvent]
  /// `buttons` bitmask.
  ///
  /// Pointer button state is tracked separately from [_heldHardwareKeys] so
  /// stylus pointer events with `buttons == 0` never prematurely clear an
  /// active Bluetooth/USI hardware-key latch.
  void updateFromPointerButtons({
    required int buttons,
    required StylusSideButtonAction configuredAction,
    bool readOnly = false,
  }) {
    if (readOnly || configuredAction == StylusSideButtonAction.none) {
      _pointerSideButtonHeld = false;
      _syncLatch(configuredAction: configuredAction, readOnly: readOnly);
      return;
    }
    _pointerSideButtonHeld = hasStylusSideButton(buttons);
    _syncLatch(configuredAction: configuredAction, readOnly: readOnly);
  }

  /// Releases the pointer-button side-button latch (e.g. on `PointerUp` or
  /// `PointerCancel`) while preserving any held Bluetooth/USI hardware key.
  void releasePointerLatch({
    required StylusSideButtonAction configuredAction,
    bool readOnly = false,
  }) {
    _pointerSideButtonHeld = false;
    _syncLatch(configuredAction: configuredAction, readOnly: readOnly);
  }

  /// Processes a raw hardware [KeyEvent] for Bluetooth/USI stylus side buttons.
  ///
  /// Returns `true` when the key event was consumed by the controller.
  bool handleKeyEvent(
    KeyEvent event, {
    required StylusSideButtonAction configuredAction,
    bool readOnly = false,
  }) {
    final key = event.logicalKey;
    if (!isStylusButtonKey(key)) return false;

    if (event is KeyUpEvent) {
      final wasHeld = _heldHardwareKeys.remove(key);
      _syncLatch(configuredAction: configuredAction, readOnly: readOnly);
      return wasHeld;
    }

    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      if (readOnly || configuredAction == StylusSideButtonAction.none) {
        _heldHardwareKeys.clear();
        _syncLatch(configuredAction: configuredAction, readOnly: readOnly);
        return false;
      }
      _heldHardwareKeys.add(key);
      _syncLatch(configuredAction: configuredAction, readOnly: readOnly);
      return true;
    }

    return false;
  }

  /// Clears both pointer and hardware-key latches immediately.
  void clear() {
    _pointerSideButtonHeld = false;
    _heldHardwareKeys.clear();
    if (_activeLatch.value != null) {
      _activeLatch.value = null;
    }
  }

  /// Returns the effective transient [EditorToolState] for a stylus gesture
  /// without mutating persisted preferences.
  EditorToolState effectiveToolState(EditorToolState baseState) {
    if (baseState.readOnlyMode) return baseState;
    final latch = _activeLatch.value;
    if (latch == null || latch == StylusSideButtonAction.none) {
      return baseState;
    }
    return switch (latch) {
      StylusSideButtonAction.none => baseState,
      StylusSideButtonAction.eraser => baseState.copyWith(
        activeMode: EditorActiveMode.strokeEraser,
      ),
      StylusSideButtonAction.lasso => baseState.copyWith(
        activeMode: EditorActiveMode.lasso,
      ),
    };
  }

  void _syncLatch({
    required StylusSideButtonAction configuredAction,
    required bool readOnly,
  }) {
    final isHeld = _pointerSideButtonHeld || _heldHardwareKeys.isNotEmpty;
    final next =
        (!readOnly && isHeld && configuredAction != StylusSideButtonAction.none)
        ? configuredAction
        : null;
    if (_activeLatch.value != next) {
      _activeLatch.value = next;
    }
  }

  void dispose() {
    _pointerSideButtonHeld = false;
    _heldHardwareKeys.clear();
    _activeLatch.dispose();
  }
}
