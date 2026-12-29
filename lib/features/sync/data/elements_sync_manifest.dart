// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:math' as math;

import '../../../core/ink_engine/ink_engine.dart';
import '../../elements/domain/element_tombstone.dart';
import '../../elements/domain/reusable_element.dart';
import 'elements_manifest_security.dart';

export '../../elements/domain/element_tombstone.dart' show ElementTombstone;
export 'elements_manifest_security.dart' show ElementsManifestSecurity;

/// Deterministic metadata and checksum entry for one reusable element inside
/// `elements/manifest.json`.
final class ElementsManifestEntry {
  ElementsManifestEntry({
    required this.id,
    required this.title,
    required String category,
    Iterable<String> tags = const <String>[],
    required DateTime createdAt,
    required DateTime updatedAt,
    required double width,
    required double height,
    required this.strokeCount,
    required this.objectCount,
    this.inkPath,
    this.inkSha256,
    this.objectsPath,
    this.objectsSha256,
    String? contentSha256,
  }) : category = ReusableElement.normalizeCategory(category),
       tags = List<String>.unmodifiable(ReusableElement.normalizeTags(tags)),
       createdAt = createdAt.toUtc(),
       updatedAt = updatedAt.toUtc(),
       width = width.isFinite && width >= 1.0 ? width : 1.0,
       height = height.isFinite && height >= 1.0 ? height : 1.0,
       contentSha256 =
           contentSha256 ??
           ElementsManifestSecurity.computeContentSha256(
             title: title,
             category: category,
             tags: ReusableElement.normalizeTags(tags),
             width: width,
             height: height,
             strokeCount: strokeCount,
             objectCount: objectCount,
             inkSha256: inkSha256,
             objectsSha256: objectsSha256,
           ) {
    ElementsManifestSecurity.validateElementId(id);
    _validatePayloadPair(id, inkPath, inkSha256, '.ink', 'ink');
    _validatePayloadPair(
      id,
      objectsPath,
      objectsSha256,
      '.objects.json',
      'objects',
    );
  }

  final String id;
  final String title;
  final String category;
  final List<String> tags;
  final DateTime createdAt;
  final DateTime updatedAt;
  final double width;
  final double height;
  final int strokeCount;
  final int objectCount;
  final String? inkPath;
  final String? inkSha256;
  final String? objectsPath;
  final String? objectsSha256;
  final String contentSha256;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'title': title,
    'category': category,
    'tags': tags,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'width': width,
    'height': height,
    'strokeCount': strokeCount,
    'objectCount': objectCount,
    if (inkPath != null) 'inkPath': inkPath,
    if (inkSha256 != null) 'inkSha256': inkSha256,
    if (objectsPath != null) 'objectsPath': objectsPath,
    if (objectsSha256 != null) 'objectsSha256': objectsSha256,
    'contentSha256': contentSha256,
  };

  static ElementsManifestEntry fromJson(Map<String, Object?> json) {
    final rawId = json['id'];
    if (rawId is! String) {
      throw const FormatException('Missing string "id" in elements manifest.');
    }
    ElementsManifestSecurity.validateElementId(rawId);

    final rawTitle = json['title'];
    if (rawTitle is! String) {
      throw FormatException('Missing string "title" for element "$rawId".');
    }
    final title = ReusableElement.normalizeTitle(rawTitle);
    final rawCategory = json['category'];
    final category = ReusableElement.normalizeCategory(
      rawCategory is String ? rawCategory : null,
    );
    final tags = _parseTags(json['tags'], rawId);
    final createdAt = _parseTimestamp(json['createdAt'], 'createdAt', rawId);
    final updatedAt = _parseTimestamp(json['updatedAt'], 'updatedAt', rawId);

    final rawWidth = json['width'];
    final rawHeight = json['height'];
    final width = rawWidth == null
        ? 120.0
        : (rawWidth is num ? rawWidth.toDouble() : double.nan);
    final height = rawHeight == null
        ? 80.0
        : (rawHeight is num ? rawHeight.toDouble() : double.nan);
    if (!width.isFinite || width <= 0 || !height.isFinite || height <= 0) {
      throw FormatException(
        'Invalid dimensions ($width x $height) for element "$rawId".',
      );
    }
    final rawStrokeCount = json['strokeCount'];
    final strokeCount = (rawStrokeCount is num && rawStrokeCount.isFinite)
        ? math.max(0, rawStrokeCount.toInt())
        : 0;
    final rawObjectCount = json['objectCount'];
    final objectCount = (rawObjectCount is num && rawObjectCount.isFinite)
        ? math.max(0, rawObjectCount.toInt())
        : 0;

    final inkPair = _parsePayloadPair(
      json['inkPath'],
      json['inkSha256'],
      rawId,
      '.ink',
      'ink',
    );
    final objPair = _parsePayloadPair(
      json['objectsPath'],
      json['objectsSha256'],
      rawId,
      '.objects.json',
      'objects',
    );

    final expectedContentHash = ElementsManifestSecurity.computeContentSha256(
      title: title,
      category: category,
      tags: tags,
      width: width,
      height: height,
      strokeCount: strokeCount,
      objectCount: objectCount,
      inkSha256: inkPair.hash,
      objectsSha256: objPair.hash,
    );
    final rawContentHash = json['contentSha256'];
    if (rawContentHash != null) {
      if (rawContentHash is! String) {
        throw FormatException('Invalid "contentSha256" for element "$rawId".');
      }
      final declared = ElementsManifestSecurity.validateSha256Hex(
        rawContentHash,
        'contentSha256($rawId)',
      );
      if (declared != expectedContentHash) {
        throw FormatException(
          'contentSha256 mismatch for element "$rawId" '
          '(declared $declared, computed $expectedContentHash).',
        );
      }
    }

    return ElementsManifestEntry(
      id: rawId,
      title: title,
      category: category,
      tags: tags,
      createdAt: createdAt,
      updatedAt: updatedAt,
      width: width,
      height: height,
      strokeCount: strokeCount,
      objectCount: objectCount,
      inkPath: inkPair.path,
      inkSha256: inkPair.hash,
      objectsPath: objPair.path,
      objectsSha256: objPair.hash,
      contentSha256: expectedContentHash,
    );
  }

  static void _validatePayloadPair(
    String id,
    String? path,
    String? hash,
    String suffix,
    String label,
  ) {
    if ((path == null) != (hash == null)) {
      throw FormatException(
        'Element "$id" must specify both ${label}Path and ${label}Sha256 or neither.',
      );
    }
    if (path != null) {
      ElementsManifestSecurity.validateElementPayloadPath(
        path,
        elementId: id,
        expectedSuffix: suffix,
      );
      ElementsManifestSecurity.validateSha256Hex(hash!, '${label}Sha256');
    }
  }

  static ({String? path, String? hash}) _parsePayloadPair(
    Object? rawPath,
    Object? rawHash,
    String id,
    String suffix,
    String label,
  ) {
    if (rawPath == null && rawHash == null) return (path: null, hash: null);
    if (rawPath is! String || rawHash is! String) {
      throw FormatException(
        'Invalid ${label}Path/${label}Sha256 pair for element "$id".',
      );
    }
    return (
      path: ElementsManifestSecurity.validateElementPayloadPath(
        rawPath,
        elementId: id,
        expectedSuffix: suffix,
      ),
      hash: ElementsManifestSecurity.validateSha256Hex(
        rawHash,
        '${label}Sha256($id)',
      ),
    );
  }

  static List<String> _parseTags(Object? rawTags, String id) {
    if (rawTags == null) return const <String>[];
    if (rawTags is! List<Object?>) {
      throw FormatException('Invalid "tags" list for element "$id".');
    }
    return <String>[
      for (final item in rawTags)
        if (item is String)
          item
        else
          throw FormatException('Non-string tag in element "$id".'),
    ];
  }

  static DateTime _parseTimestamp(Object? raw, String field, String id) {
    if (raw is! String) {
      throw FormatException(
        'Missing or invalid "$field" timestamp for element "$id".',
      );
    }
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) {
      throw FormatException(
        'Malformed "$field" timestamp "$raw" for element "$id".',
      );
    }
    return parsed.toUtc();
  }
}

/// Deterministic, cross-platform `elements/manifest.json` model shared between
/// `.inkpack` archives and remote sync providers.
final class ElementsManifest {
  static const int currentSchemaVersion = 1;
  static const int currentReaderVersion = 1;

  ElementsManifest({
    this.schemaVersion = currentSchemaVersion,
    this.minReaderVersion,
    required DateTime updatedAt,
    Iterable<ElementsManifestEntry> elements = const <ElementsManifestEntry>[],
    Map<String, ElementTombstone> tombstones =
        const <String, ElementTombstone>{},
  }) : updatedAt = updatedAt.toUtc(),
       elements = List<ElementsManifestEntry>.unmodifiable(
         List<ElementsManifestEntry>.of(elements)
           ..sort((a, b) => a.id.compareTo(b.id)),
       ),
       tombstones = Map<String, ElementTombstone>.unmodifiable(
         Map<String, ElementTombstone>.fromEntries(
           tombstones.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
         ),
       );

  final int schemaVersion;
  final int? minReaderVersion;
  final DateTime updatedAt;
  final List<ElementsManifestEntry> elements;
  final Map<String, ElementTombstone> tombstones;

  Map<String, ElementsManifestEntry> get elementsById =>
      <String, ElementsManifestEntry>{for (final e in elements) e.id: e};

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': schemaVersion,
    if (minReaderVersion != null) 'minReaderVersion': minReaderVersion,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'elements': <Map<String, Object?>>[for (final e in elements) e.toJson()],
    'tombstones': <String, Object?>{
      for (final entry in tombstones.entries) entry.key: entry.value.toJson(),
    },
  };

  String encodeJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  static ElementsManifest decodeJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException(
        'elements/manifest.json root must be a JSON object.',
      );
    }
    return fromJson(decoded);
  }

  static ElementsManifest fromJson(Map<String, Object?> json) {
    final rawSchema = json['schemaVersion'];
    if (rawSchema is! num || !rawSchema.isFinite) {
      throw const FormatException(
        'elements/manifest.json missing integer "schemaVersion".',
      );
    }
    final schemaVersion = rawSchema.toInt();
    if (schemaVersion < 1) {
      throw FormatException(
        'Invalid elements/manifest.json schemaVersion: $schemaVersion',
      );
    }

    int? minReaderVersion;
    final rawMinReader = json['minReaderVersion'];
    if (rawMinReader != null) {
      if (rawMinReader is! num ||
          !rawMinReader.isFinite ||
          rawMinReader.toInt() < 1) {
        throw const FormatException(
          'Invalid "minReaderVersion" in elements/manifest.json.',
        );
      }
      minReaderVersion = rawMinReader.toInt();
      if (minReaderVersion > currentReaderVersion) {
        throw UnsupportedFormatVersionException(
          foundVersion: minReaderVersion,
          maxSupportedVersion: currentReaderVersion,
          formatName: 'ElementsManifest',
        );
      }
    } else if (schemaVersion > currentSchemaVersion) {
      throw UnsupportedFormatVersionException(
        foundVersion: schemaVersion,
        maxSupportedVersion: currentSchemaVersion,
        formatName: 'ElementsManifest',
      );
    }

    final rawUpdated = json['updatedAt'];
    final updatedAt =
        (rawUpdated is String ? DateTime.tryParse(rawUpdated) : null)?.toUtc();
    if (updatedAt == null) {
      throw const FormatException(
        'elements/manifest.json missing valid ISO-8601 "updatedAt".',
      );
    }

    final rawElements = json['elements'];
    if (rawElements is! List<Object?>) {
      throw const FormatException(
        'elements/manifest.json missing "elements" array.',
      );
    }
    final entries = <ElementsManifestEntry>[];
    final seenIds = <String>{};
    for (final item in rawElements) {
      if (item is! Map<String, Object?>) {
        throw const FormatException(
          'elements/manifest.json "elements" entries must be objects.',
        );
      }
      final entry = ElementsManifestEntry.fromJson(item);
      if (!seenIds.add(entry.id)) {
        throw FormatException(
          'Duplicate element id "${entry.id}" in elements/manifest.json.',
        );
      }
      entries.add(entry);
    }

    final tombstones = <String, ElementTombstone>{};
    final rawTombstones = json['tombstones'];
    if (rawTombstones != null) {
      if (rawTombstones is! Map<String, Object?>) {
        throw const FormatException(
          'elements/manifest.json "tombstones" must be an object map.',
        );
      }
      for (final entry in rawTombstones.entries) {
        ElementsManifestSecurity.validateElementId(entry.key);
        final value = entry.value;
        if (value is! Map<String, Object?>) {
          throw FormatException(
            'Invalid tombstone object for element "${entry.key}".',
          );
        }
        final tombstone = ElementTombstone.fromJson(value);
        if (tombstone.elementId != entry.key) {
          throw FormatException(
            'Tombstone elementId "${tombstone.elementId}" does not match key "${entry.key}".',
          );
        }
        tombstones[tombstone.elementId] = tombstone;
      }
    }

    return ElementsManifest(
      schemaVersion: schemaVersion,
      minReaderVersion: minReaderVersion,
      updatedAt: updatedAt,
      elements: entries,
      tombstones: tombstones,
    );
  }
}
