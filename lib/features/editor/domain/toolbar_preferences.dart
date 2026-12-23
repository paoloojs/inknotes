// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors

/// Tools grouped inside the sticky "Sheet & Study" hub on the editor toolbar.
enum StudyHubTool {
  /// Virtual ruler, set squares, and protractor overlay.
  geometry,

  /// Insert or compact vertical space (`SpaceCut`).
  insertSpace,

  /// Study Tape (cover and reveal notes).
  studyTape,

  /// Ephemeral laser pointer.
  laser;

  static StudyHubTool fromStorageName(String? value) {
    if (value == null) return StudyHubTool.geometry;
    for (final tool in StudyHubTool.values) {
      if (tool.name == value) return tool;
    }
    return StudyHubTool.geometry;
  }
}

/// Canonical identifiers for configurable / future pinnable toolbar slots.
enum ToolbarSlotId {
  penSlots,
  highlighter,
  eraser,
  lasso,
  shapes,
  text,
  insertHub,
  studyHub,
  equation,
  stickyNote,
  photo,
  elements,
  internalLink,
  geometry,
  insertSpace,
  studyTape,
  laser;

  static ToolbarSlotId? tryFromStorageName(String? value) {
    if (value == null) return null;
    for (final slot in ToolbarSlotId.values) {
      if (slot.name == value) return slot;
    }
    return null;
  }
}

/// Additive, backwards-compatible preferences for the compact responsive
/// editor toolbar persisted inside `<root>/preferences.json`.
final class ToolbarPreferences {
  const ToolbarPreferences({
    this.lastStudyHubTool = StudyHubTool.geometry,
    this.pinnedSlots = defaultPinnedSlots,
  });

  /// Default secondary tools promoted to first-level access on wide landscape
  /// screens when horizontal space allows without scrolling.
  static const List<ToolbarSlotId> defaultPinnedSlots = <ToolbarSlotId>[
    ToolbarSlotId.equation,
    ToolbarSlotId.stickyNote,
  ];

  /// Last tool chosen inside the sticky "Sheet & Study" hub so 1-tap toggles
  /// return directly to it.
  final StudyHubTool lastStudyHubTool;

  /// Ordered list of optional favorite slots predisposed for first-level
  /// toolbar pinning (strictly additive for future customization UI).
  final List<ToolbarSlotId> pinnedSlots;

  ToolbarPreferences copyWith({
    StudyHubTool? lastStudyHubTool,
    List<ToolbarSlotId>? pinnedSlots,
  }) => ToolbarPreferences(
    lastStudyHubTool: lastStudyHubTool ?? this.lastStudyHubTool,
    pinnedSlots: pinnedSlots == null
        ? this.pinnedSlots
        : List<ToolbarSlotId>.unmodifiable(pinnedSlots),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'lastStudyHubTool': lastStudyHubTool.name,
    'pinnedSlots': <String>[for (final slot in pinnedSlots) slot.name],
  };

  /// Decodes a persisted JSON map, falling back cleanly to defaults when
  /// missing, legacy, or malformed.
  factory ToolbarPreferences.fromJson(Object? raw) {
    if (raw is! Map) return const ToolbarPreferences();

    final lastTool = StudyHubTool.fromStorageName(
      raw['lastStudyHubTool'] is String
          ? raw['lastStudyHubTool'] as String
          : null,
    );

    final rawPinned = raw['pinnedSlots'];
    final List<ToolbarSlotId> pinned;
    if (rawPinned is List) {
      final parsed = <ToolbarSlotId>[];
      for (final item in rawPinned) {
        if (item is String) {
          final slot = ToolbarSlotId.tryFromStorageName(item);
          if (slot != null && !parsed.contains(slot)) {
            parsed.add(slot);
          }
        }
      }
      pinned = List<ToolbarSlotId>.unmodifiable(parsed);
    } else {
      pinned = defaultPinnedSlots;
    }

    return ToolbarPreferences(lastStudyHubTool: lastTool, pinnedSlots: pinned);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ToolbarPreferences ||
        lastStudyHubTool != other.lastStudyHubTool ||
        pinnedSlots.length != other.pinnedSlots.length) {
      return false;
    }
    for (var i = 0; i < pinnedSlots.length; i++) {
      if (pinnedSlots[i] != other.pinnedSlots[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(lastStudyHubTool, Object.hashAll(pinnedSlots));
}
