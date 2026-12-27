// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors

/// Bitmask for primary pointer contact (`kPrimaryButton` / `kStylusContact` =
/// `0x01`), always stripped from learned side-button masks so plain stylus nib
/// contact or primary mouse clicks can never trigger a side-button latch.
const int kPrimaryPointerContactMask = 0x01;

/// Per-device learned hardware binding for the stylus barrel / side button.
///
/// Pure-Dart immutable value model shared between `features/editor` (M16 latch
/// routing & `preferences.json` persistence) and `features/library` /
/// `core/widgets` (Settings & `StylusProbe` diagnostic tool).
///
/// When [isCustom] is `false`, InkNotes falls back to its built-in defaults
/// (Wacom / Surface / Android `kPrimaryStylusButton | kSecondaryStylusButton`,
/// and Bluetooth/USI `F20` / `ContextMenu` / `LaunchAssistant`).
final class StylusButtonBinding {
  const StylusButtonBinding({
    this.customButtonsMask,
    this.customPhysicalKeyId,
    this.customLogicalKeyId,
    this.label,
  });

  /// Sentinel representing built-in default stylus button detection.
  static const StylusButtonBinding none = StylusButtonBinding();

  /// Maximum persisted character length for [label].
  static const int maxLabelLength = 48;

  /// Non-primary pointer button bitmask learned from `PointerEvent.buttons`
  /// (guaranteed to never include [kPrimaryPointerContactMask]).
  final int? customButtonsMask;

  /// Learned hardware physical key ID (`PhysicalKeyboardKey.usbHidUsage`).
  final int? customPhysicalKeyId;

  /// Learned hardware logical key ID (`LogicalKeyboardKey.keyId`).
  final int? customLogicalKeyId;

  /// Optional concise hardware token label (e.g. `"0x20"` or `"F21"`).
  /// Never stores localized sentences.
  final String? label;

  bool get hasPointerMask =>
      customButtonsMask != null && customButtonsMask! > 0;

  bool get hasKeyBinding =>
      (customPhysicalKeyId != null && customPhysicalKeyId! > 0) ||
      (customLogicalKeyId != null && customLogicalKeyId! > 0);

  bool get isCustom => hasPointerMask || hasKeyBinding;

  /// Strips primary contact bit (`0x01` / `kPrimaryButton` / `kStylusContact`)
  /// from [rawButtons], returning `0` for plain nib touch or unpressed hover.
  static int sanitizeNonPrimaryButtonsMask(int rawButtons) {
    if (rawButtons <= 0) return 0;
    return rawButtons & ~kPrimaryPointerContactMask;
  }

  /// Creates a pointer-bitmask binding from raw `PointerEvent.buttons`, or
  /// returns `null` if [rawButtons] contains no non-primary button bits.
  static StylusButtonBinding? tryFromPointerButtons(int rawButtons) {
    final sanitized = sanitizeNonPrimaryButtonsMask(rawButtons);
    if (sanitized == 0) return null;
    return StylusButtonBinding(
      customButtonsMask: sanitized,
      label: formatHexMask(sanitized),
    );
  }

  /// Creates a hardware-key binding from physical/logical key IDs, or returns
  /// `null` when both IDs are absent or zero.
  static StylusButtonBinding? tryFromKeyIds({
    int? physicalKeyId,
    int? logicalKeyId,
    String? label,
  }) {
    final cleanPhysical = (physicalKeyId != null && physicalKeyId > 0)
        ? physicalKeyId
        : null;
    final cleanLogical = (logicalKeyId != null && logicalKeyId > 0)
        ? logicalKeyId
        : null;
    if (cleanPhysical == null && cleanLogical == null) return null;
    final cleanLabel = _sanitizeLabel(label);
    return StylusButtonBinding(
      customPhysicalKeyId: cleanPhysical,
      customLogicalKeyId: cleanLogical,
      label: cleanLabel ?? formatHexMask(cleanLogical ?? cleanPhysical!),
    );
  }

  /// Returns `true` when [rawButtons] activates this pointer bitmask binding.
  ///
  /// Always returns `false` for plain nib contact (`0x01`) or empty masks.
  bool matchesPointerButtons(int rawButtons) {
    final mask = customButtonsMask;
    if (mask == null || mask <= 0) return false;
    final nonPrimary = sanitizeNonPrimaryButtonsMask(rawButtons);
    if (nonPrimary == 0) return false;
    return (nonPrimary & mask) == mask;
  }

  /// Returns `true` when a hardware key event's physical or logical ID matches
  /// this key binding.
  bool matchesKeyIds({required int physicalKeyId, required int logicalKeyId}) {
    if (!hasKeyBinding) return false;
    if (customPhysicalKeyId != null &&
        physicalKeyId > 0 &&
        physicalKeyId == customPhysicalKeyId) {
      return true;
    }
    if (customLogicalKeyId != null &&
        logicalKeyId > 0 &&
        logicalKeyId == customLogicalKeyId) {
      return true;
    }
    return false;
  }

  /// Concise non-localized hardware summary token for display in settings/probe.
  String get displayToken {
    final explicit = _sanitizeLabel(label);
    if (explicit != null) return explicit;
    if (hasPointerMask) return formatHexMask(customButtonsMask!);
    if (customLogicalKeyId != null && customLogicalKeyId! > 0) {
      return formatHexMask(customLogicalKeyId!);
    }
    if (customPhysicalKeyId != null && customPhysicalKeyId! > 0) {
      return formatHexMask(customPhysicalKeyId!);
    }
    return '';
  }

  /// Formats an integer bitmask or key ID as uppercase hex (e.g. `0x02`, `0x20`).
  static String formatHexMask(int value, {int minHexDigits = 2}) {
    if (value < 0) {
      return '0x${value.toUnsigned(32).toRadixString(16).toUpperCase().padLeft(minHexDigits, '0')}';
    }
    return '0x${value.toRadixString(16).toUpperCase().padLeft(minHexDigits, '0')}';
  }

  /// Decodes a `PointerEvent.buttons` bitmask into concise hardware flag tokens
  /// for the diagnostic probe.
  static List<String> decodePointerButtonFlags(int buttons) {
    if (buttons <= 0) return const <String>[];
    final flags = <String>[];
    if ((buttons & 0x01) != 0) flags.add('PRIMARY/CONTACT (0x01)');
    if ((buttons & 0x02) != 0) flags.add('SECONDARY/STYLUS_1 (0x02)');
    if ((buttons & 0x04) != 0) flags.add('TERTIARY/STYLUS_2 (0x04)');
    if ((buttons & 0x08) != 0) flags.add('BACK (0x08)');
    if ((buttons & 0x10) != 0) flags.add('FORWARD (0x10)');
    if ((buttons & 0x20) != 0) flags.add('EXT_0x20 (0x20)');
    if ((buttons & 0x40) != 0) flags.add('EXT_0x40 (0x40)');
    final remaining = buttons & ~0x7F;
    if (remaining != 0) {
      flags.add('EXTRA (${formatHexMask(remaining)})');
    }
    return List<String>.unmodifiable(flags);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    if (hasPointerMask) 'customButtonsMask': customButtonsMask,
    if (customPhysicalKeyId != null && customPhysicalKeyId! > 0)
      'customPhysicalKeyId': customPhysicalKeyId,
    if (customLogicalKeyId != null && customLogicalKeyId! > 0)
      'customLogicalKeyId': customLogicalKeyId,
    if (_sanitizeLabel(label) != null) 'label': _sanitizeLabel(label),
  };

  /// Strictly additive, crash-safe JSON parser that returns [none] on missing,
  /// null, malformed, or primary-contact-only payloads.
  static StylusButtonBinding fromJson(Object? raw) {
    if (raw is! Map) return none;
    final rawMask = _asPositiveInt(raw['customButtonsMask']);
    final cleanMask = rawMask == null
        ? null
        : sanitizeNonPrimaryButtonsMask(rawMask);
    final effectiveMask = (cleanMask != null && cleanMask > 0)
        ? cleanMask
        : null;
    final physicalId = _asPositiveInt(raw['customPhysicalKeyId']);
    final logicalId = _asPositiveInt(raw['customLogicalKeyId']);
    if (effectiveMask == null && physicalId == null && logicalId == null) {
      return none;
    }
    return StylusButtonBinding(
      customButtonsMask: effectiveMask,
      customPhysicalKeyId: physicalId,
      customLogicalKeyId: logicalId,
      label: _sanitizeLabel(raw['label']),
    );
  }

  static int? _asPositiveInt(Object? raw) {
    if (raw is int) return raw > 0 ? raw : null;
    if (raw is num && raw.isFinite) {
      final v = raw.toInt();
      return v > 0 ? v : null;
    }
    return null;
  }

  static String? _sanitizeLabel(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return trimmed.length <= maxLabelLength
        ? trimmed
        : trimmed.substring(0, maxLabelLength);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is StylusButtonBinding &&
          customButtonsMask == other.customButtonsMask &&
          customPhysicalKeyId == other.customPhysicalKeyId &&
          customLogicalKeyId == other.customLogicalKeyId &&
          label == other.label);

  @override
  int get hashCode => Object.hash(
    customButtonsMask,
    customPhysicalKeyId,
    customLogicalKeyId,
    label,
  );
}
