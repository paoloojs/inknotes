// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
/// Domain entity for a nested folder in the local library.
final class Folder {
  const Folder({
    required this.id,
    required this.name,
    this.parentId,
    this.colorArgb = 0xFF3B82F6,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  final String id;
  final String name;
  final String? parentId;
  final int colorArgb;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;
}
