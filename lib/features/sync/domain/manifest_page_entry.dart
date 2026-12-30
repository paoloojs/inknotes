// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../../shared/platform/app_directories.dart';

/// Computes the lowercase hexadecimal SHA-256 digest of [bytes].
String computeSha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

/// Manifest snapshot of a single page inside a `NotebookManifest`.
final class ManifestPageEntry {
  const ManifestPageEntry({
    required this.id,
    required this.pageIndex,
    required this.widthPt,
    required this.heightPt,
    required this.templateType,
    required this.backgroundType,
    this.pdfPageNumber,
    this.inkSha256,
    this.sidecarSha256,
    this.inkBlobPath,
    this.sidecarBlobPath,
    required this.updatedAt,
    this.isConflictCopy = false,
  });

  final String id;
  final int pageIndex;
  final double widthPt;
  final double heightPt;
  final String templateType;
  final String backgroundType;
  final int? pdfPageNumber;
  final String? inkSha256;
  final String? sidecarSha256;

  /// Optional additive v1 field specifying the immutable content-addressed
  /// remote `.ink` blob path (`notebooks/<nb>/pages/<id>.<sha16>.ink`).
  ///
  /// When absent (`null`), readers fall back seamlessly to the legacy v1 path
  /// `notebooks/<nb>/pages/<id>.ink`.
  final String? inkBlobPath;

  /// Optional additive v1 field specifying the immutable content-addressed
  /// remote `.json` sidecar blob path (`notebooks/<nb>/pages/<id>.<sha16>.json`).
  ///
  /// When absent (`null`), readers fall back seamlessly to the legacy v1 path
  /// `notebooks/<nb>/pages/<id>.json`.
  final String? sidecarBlobPath;

  final DateTime updatedAt;
  final bool isConflictCopy;

  /// Deterministic content hash combining ink, sidecar, style, geometry, and
  /// PDF page binding (independent of [pageIndex] and remote blob locators)
  /// for per-page content change and conflict detection.
  String get contentHash => computeSha256Hex(
    utf8.encode(
      '${inkSha256 ?? ''}|${sidecarSha256 ?? ''}|$templateType|$backgroundType|$widthPt|$heightPt|${pdfPageNumber ?? ''}',
    ),
  );

  /// Deterministic entry hash combining [pageIndex] with ink, sidecar, style,
  /// geometry, and PDF page binding so page reorders are detected cleanly
  /// during manifest comparison and 3-way merge.
  String get combinedHash => computeSha256Hex(
    utf8.encode(
      '$pageIndex|${inkSha256 ?? ''}|${sidecarSha256 ?? ''}|$templateType|$backgroundType|$widthPt|$heightPt|${pdfPageNumber ?? ''}',
    ),
  );

  ManifestPageEntry copyWith({
    String? id,
    int? pageIndex,
    double? widthPt,
    double? heightPt,
    String? templateType,
    String? backgroundType,
    int? pdfPageNumber,
    bool clearPdfPageNumber = false,
    String? inkSha256,
    bool clearInkSha256 = false,
    String? sidecarSha256,
    bool clearSidecarSha256 = false,
    String? inkBlobPath,
    bool clearInkBlobPath = false,
    String? sidecarBlobPath,
    bool clearSidecarBlobPath = false,
    DateTime? updatedAt,
    bool? isConflictCopy,
  }) => ManifestPageEntry(
    id: id ?? this.id,
    pageIndex: pageIndex ?? this.pageIndex,
    widthPt: widthPt ?? this.widthPt,
    heightPt: heightPt ?? this.heightPt,
    templateType: templateType ?? this.templateType,
    backgroundType: backgroundType ?? this.backgroundType,
    pdfPageNumber: clearPdfPageNumber
        ? null
        : (pdfPageNumber ?? this.pdfPageNumber),
    inkSha256: clearInkSha256 ? null : (inkSha256 ?? this.inkSha256),
    sidecarSha256: clearSidecarSha256
        ? null
        : (sidecarSha256 ?? this.sidecarSha256),
    inkBlobPath: clearInkBlobPath ? null : (inkBlobPath ?? this.inkBlobPath),
    sidecarBlobPath: clearSidecarBlobPath
        ? null
        : (sidecarBlobPath ?? this.sidecarBlobPath),
    updatedAt: updatedAt ?? this.updatedAt,
    isConflictCopy: isConflictCopy ?? this.isConflictCopy,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'pageIndex': pageIndex,
    'widthPt': widthPt,
    'heightPt': heightPt,
    'templateType': templateType,
    'backgroundType': backgroundType,
    if (pdfPageNumber != null) 'pdfPageNumber': pdfPageNumber,
    if (inkSha256 != null) 'inkSha256': inkSha256,
    if (sidecarSha256 != null) 'sidecarSha256': sidecarSha256,
    if (inkBlobPath != null) 'inkBlobPath': inkBlobPath,
    if (sidecarBlobPath != null) 'sidecarBlobPath': sidecarBlobPath,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    if (isConflictCopy) 'isConflictCopy': true,
  };

  factory ManifestPageEntry.fromJson(Map<String, Object?> json) {
    final rawId = json['id'];
    if (rawId is! String || rawId.trim().isEmpty) {
      throw const FormatException('ManifestPageEntry missing valid "id".');
    }
    final normalizedId = AppDirectories.normalizeRelativePath(rawId.trim());
    if (normalizedId.isEmpty ||
        normalizedId.contains('/') ||
        rawId.contains('/') ||
        rawId.contains(r'\') ||
        normalizedId.toLowerCase().contains('.sqlite')) {
      throw FormatException('Invalid ManifestPageEntry id: "$rawId"');
    }

    final pageIndex = (json['pageIndex'] as num?)?.toInt() ?? 0;
    final rawWidth = (json['widthPt'] as num?)?.toDouble() ?? 595.0;
    final rawHeight = (json['heightPt'] as num?)?.toDouble() ?? 842.0;
    final widthPt = rawWidth.isFinite && rawWidth > 0 ? rawWidth : 595.0;
    final heightPt = rawHeight.isFinite && rawHeight > 0 ? rawHeight : 842.0;

    final rawInk = json['inkSha256'] as String?;
    final rawSidecar = json['sidecarSha256'] as String?;
    final rawInkBlob = json['inkBlobPath'] as String?;
    final rawSidecarBlob = json['sidecarBlobPath'] as String?;

    return ManifestPageEntry(
      id: normalizedId,
      pageIndex: pageIndex < 0 ? 0 : pageIndex,
      widthPt: widthPt,
      heightPt: heightPt,
      templateType: (json['templateType'] as String?) ?? 'dotted',
      backgroundType: (json['backgroundType'] as String?) ?? 'white',
      pdfPageNumber: (json['pdfPageNumber'] as num?)?.toInt(),
      inkSha256: (rawInk != null && rawInk.isNotEmpty) ? rawInk : null,
      sidecarSha256: (rawSidecar != null && rawSidecar.isNotEmpty)
          ? rawSidecar
          : null,
      inkBlobPath: (rawInkBlob != null && rawInkBlob.isNotEmpty)
          ? rawInkBlob
          : null,
      sidecarBlobPath: (rawSidecarBlob != null && rawSidecarBlob.isNotEmpty)
          ? rawSidecarBlob
          : null,
      updatedAt: _parseIsoDateTime(json['updatedAt']),
      isConflictCopy: (json['isConflictCopy'] as bool?) ?? false,
    );
  }
}

DateTime _parseIsoDateTime(Object? raw) {
  if (raw is String) {
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed.toUtc();
  }
  return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}
