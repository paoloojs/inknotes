// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../../domain/editor_tool_state.dart';

/// Tracks transient hold-to-switch stylus barrel/side-button latches from both
/// pointer button bitmasks (`kPrimaryStylusButton` / `kSecondaryStylusButton`
/// or a learned [StylusButtonBinding.customButtonsMask]) and Bluetooth/USI
/// hardware key events (`F20`, `ContextMenu`, `LaunchAssistant`, or a learned
/// physical/logical key ID), without mutating persisted [EditorToolState]
/// preferences or triggering widget `setState()` rebuilds.
final class StylusSideButtonController {
  /// Combined pointer button bitmask for Android/Windows/Linux stylus side
  /// buttons (`kPrimaryStylusButton | kSecondaryStylusButton`).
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
  final Set<int> _heldHardwareKeyTokens = <int>{};

  ValueListenable<StylusSideButtonAction?> get activeLatch => _activeLatch;

  StylusSideButtonAction? get currentLatch => _activeLatch.value;

  bool get isLatched => _activeLatch.value != null;

  /// Returns whether [buttons] triggers the stylus side-button latch under
  /// [binding] (or built-in defaults when [binding] is null / not custom).
  ///
  /// Primary nib contact (`0x01`) is always ignored.
  static bool hasStylusSideButton(int buttons, {StylusButtonBinding? binding}) {
    final nonPrimary = StylusButtonBinding.sanitizeNonPrimaryButtonsMask(
      buttons,
    );
    if (nonPrimary == 0) return false;
    if (binding != null && binding.isCustom) {
      return binding.matchesPointerButtons(buttons);
    }
    return (nonPrimary & stylusSideButtonMask) != 0;
  }

  static bool isStylusButtonKey(LogicalKeyboardKey key) =>
      supportedHardwareKeys.contains(key);

  /// Returns whether [event] triggers the stylus side-button latch under
  /// [binding] (or built-in defaults when [binding] is null / not custom).
  static bool isStylusButtonKeyEvent(
    KeyEvent event, {
    StylusButtonBinding? binding,
  }) {
    if (binding != null && binding.isCustom) {
      return binding.matchesKeyIds(
        physicalKeyId: event.physicalKey.usbHidUsage,
        logicalKeyId: event.logicalKey.keyId,
      );
    }
    return supportedHardwareKeys.contains(event.logicalKey);
  }

  static int _keyToken(KeyEvent event) => event.logicalKey.keyId != 0
      ? event.logicalKey.keyId
      : event.physicalKey.usbHidUsage;

  /// Updates the pointer-button latch state from a raw stylus [PointerEvent]
  /// `buttons` bitmask.
  ///
  /// Pointer button state is tracked separately from [_heldHardwareKeyTokens]
  /// so stylus pointer events with `buttons == 0` never prematurely clear an
  /// active Bluetooth/USI hardware-key latch.
  void updateFromPointerButtons({
    required int buttons,
    required StylusSideButtonAction configuredAction,
    StylusButtonBinding? binding,
    bool readOnly = false,
  }) {
    if (readOnly || configuredAction == StylusSideButtonAction.none) {
      _pointerSideButtonHeld = false;
      _syncLatch(configuredAction: configuredAction, readOnly: readOnly);
      return;
    }
    _pointerSideButtonHeld = hasStylusSideButton(buttons, binding: binding);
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
    StylusButtonBinding? binding,
    bool readOnly = false,
  }) {
    final token = _keyToken(event);
    final matchesBinding = isStylusButtonKeyEvent(event, binding: binding);

    if (event is KeyUpEvent) {
      final wasHeld = _heldHardwareKeyTokens.remove(token);
      if (wasHeld || matchesBinding) {
        _syncLatch(configuredAction: configuredAction, readOnly: readOnly);
      }
      return wasHeld;
    }

    if (!matchesBinding) return false;

    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      if (readOnly || configuredAction == StylusSideButtonAction.none) {
        _heldHardwareKeyTokens.clear();
        _syncLatch(configuredAction: configuredAction, readOnly: readOnly);
        return false;
      }
      _heldHardwareKeyTokens.add(token);
      _syncLatch(configuredAction: configuredAction, readOnly: readOnly);
      return true;
    }

    return false;
  }

  /// Clears both pointer and hardware-key latches immediately.
  void clear() {
    _pointerSideButtonHeld = false;
    _heldHardwareKeyTokens.clear();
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
    final isHeld = _pointerSideButtonHeld || _heldHardwareKeyTokens.isNotEmpty;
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
    _heldHardwareKeyTokens.clear();
    _activeLatch.dispose();
  }
}
