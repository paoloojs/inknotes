// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../core/document_model/document_model.dart';
import '../../../core/ink_engine/ink_engine.dart';
import '../../../shared/platform/app_directories.dart';
import '../../elements/domain/element_tombstone.dart';
import '../../elements/domain/reusable_element.dart';

/// Strict path-confinement, hashing, and payload-validation helpers for
/// `elements/manifest.json` and `elements/` payloads across `.inkpack` and
/// remote sync providers.
abstract final class ElementsManifestSecurity {
  static const String elementsPrefix = 'elements';
  static const String manifestRelPath = 'elements/manifest.json';
  static const int _blobHashPrefixLength = 16;
  static const List<int> _inkMagic = <int>[0x49, 0x4E, 0x4B, 0x31]; // "INK1"
  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');
  static final RegExp _blobHashSegmentPattern = RegExp(r'^[0-9a-f]{16,64}$');
  static final RegExp _windowsDrivePrefix = RegExp(r'^[a-zA-Z]:');

  static bool isValidElementId(String id) {
    if (!ElementTombstone.isValidElementTombstoneId(id)) return false;
    final lower = id.toLowerCase();
    return !id.startsWith('.') &&
        !lower.endsWith('.tmp') &&
        !lower.endsWith('.bak') &&
        !lower.contains('.corrupt.');
  }

  static void validateElementId(String id) {
    if (!isValidElementId(id)) {
      throw FormatException('Invalid reusable element id: "$id"');
    }
  }

  static String canonicalInkRelPath(String elementId) {
    validateElementId(elementId);
    return p.posix.join(elementsPrefix, '$elementId.ink');
  }

  static String canonicalObjectsRelPath(String elementId) {
    validateElementId(elementId);
    return p.posix.join(elementsPrefix, '$elementId.objects.json');
  }

  /// Immutable content-addressed remote `.ink` path for [elementId] keyed by
  /// its [inkSha256] prefix: `elements/<elementId>.<sha16>.ink`.
  static String contentAddressedInkRelPath(String elementId, String inkSha256) {
    validateElementId(elementId);
    final hash = validateSha256Hex(inkSha256, 'inkSha256');
    final prefix = hash.substring(0, _blobHashPrefixLength);
    return p.posix.join(elementsPrefix, '$elementId.$prefix.ink');
  }

  /// Immutable content-addressed remote `.objects.json` path for [elementId]
  /// keyed by its [objectsSha256] prefix:
  /// `elements/<elementId>.<sha16>.objects.json`.
  static String contentAddressedObjectsRelPath(
    String elementId,
    String objectsSha256,
  ) {
    validateElementId(elementId);
    final hash = validateSha256Hex(objectsSha256, 'objectsSha256');
    final prefix = hash.substring(0, _blobHashPrefixLength);
    return p.posix.join(elementsPrefix, '$elementId.$prefix.objects.json');
  }

  /// Validates that [rawPath] is a canonical POSIX relative path strictly
  /// confined to `elements/<elementId><expectedSuffix>` (legacy v1) or
  /// `elements/<elementId>.<16..64 lowercase hex><expectedSuffix>`
  /// (content-addressed immutable blob).
  ///
  /// Rejects traversal (`..`), raw backslashes (`\`), absolute paths, drive
  /// prefixes, NUL bytes, SQLite names, and prefixes outside `elements/`.
  static String validateElementPayloadPath(
    String rawPath, {
    required String elementId,
    required String expectedSuffix,
  }) {
    validateElementId(elementId);
    if (rawPath.isEmpty ||
        rawPath.contains('\u0000') ||
        rawPath.contains(r'\') ||
        rawPath.startsWith('/') ||
        _windowsDrivePrefix.hasMatch(rawPath) ||
        rawPath.toLowerCase().contains('.sqlite')) {
      throw FormatException('Unsafe element payload path: "$rawPath"');
    }
    final segments = rawPath.split('/');
    for (final segment in segments) {
      if (segment.isEmpty || segment == '.' || segment == '..') {
        throw FormatException('Unsafe element payload path: "$rawPath"');
      }
    }
    final normalized = AppDirectories.normalizeRelativePath(rawPath);
    if (normalized != rawPath ||
        segments.length != 2 ||
        segments[0] != elementsPrefix) {
      throw FormatException(
        'Element payload path "$rawPath" escapes "$elementsPrefix/".',
      );
    }
    final fileName = segments[1];
    final legacyFileName = '$elementId$expectedSuffix';
    var validName = fileName == legacyFileName;
    if (!validName &&
        fileName.startsWith('$elementId.') &&
        fileName.endsWith(expectedSuffix)) {
      final hashSegment = fileName.substring(
        elementId.length + 1,
        fileName.length - expectedSuffix.length,
      );
      validName = _blobHashSegmentPattern.hasMatch(hashSegment);
    }
    if (!validName) {
      throw FormatException(
        'Element payload path "$rawPath" escapes or does not match "$legacyFileName".',
      );
    }
    return normalized;
  }

  /// Validates a 64-character hexadecimal SHA-256 digest and returns lowercase.
  static String validateSha256Hex(String rawHash, String label) {
    if (!_sha256Pattern.hasMatch(rawHash)) {
      throw FormatException('Invalid SHA-256 hex for $label: "$rawHash"');
    }
    return rawHash.toLowerCase();
  }

  static String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

  /// Computes a deterministic SHA-256 digest over canonical element metadata
  /// plus payload hashes (excluding `createdAt`/`updatedAt` so identical
  /// content converges cleanly without spurious churn).
  static String computeContentSha256({
    required String title,
    required String category,
    required List<String> tags,
    required double width,
    required double height,
    required int strokeCount,
    required int objectCount,
    required String? inkSha256,
    required String? objectsSha256,
  }) {
    final safeWidth = width.isFinite && width >= 1.0 ? width : 1.0;
    final safeHeight = height.isFinite && height >= 1.0 ? height : 1.0;
    final canonical = jsonEncode(<String, Object?>{
      'title': ReusableElement.normalizeTitle(title),
      'category': ReusableElement.normalizeCategory(category),
      'tags': ReusableElement.normalizeTags(tags),
      'width': safeWidth.toStringAsFixed(4),
      'height': safeHeight.toStringAsFixed(4),
      'strokeCount': math.max(0, strokeCount),
      'objectCount': math.max(0, objectCount),
      'inkSha256': inkSha256?.toLowerCase(),
      'objectsSha256': objectsSha256?.toLowerCase(),
    });
    return sha256Hex(utf8.encode(canonical));
  }

  /// Strips host-specific `fallbackAbsPath` from any [ImagePageObject] before
  /// encoding an element's objects payload for `.inkpack` or remote sync.
  static List<PageObject> sanitizeObjectsForTransport(
    List<PageObject> objects,
  ) => <PageObject>[
    for (final obj in objects)
      if (obj is ImagePageObject)
        ImagePageObject(
          id: obj.id,
          x: obj.x,
          y: obj.y,
          width: obj.width,
          height: obj.height,
          zIndex: obj.zIndex,
          isLocked: obj.isLocked,
          rotationRadians: obj.rotationRadians,
          imageRelPath: _safeNormalizeRelPath(obj.imageRelPath),
          fallbackAbsPath: null,
        )
      else
        obj,
  ];

  static Uint8List encodeSanitizedObjectsBytes(List<PageObject> objects) {
    final sanitized = sanitizeObjectsForTransport(objects);
    final encoded = jsonEncode(<String, Object?>{
      'version': ReusableElement.objectsFormatVersion,
      'objects': <Map<String, Object?>>[
        for (final obj in sanitized) obj.toJson(),
      ],
    });
    return Uint8List.fromList(utf8.encode(encoded));
  }

  /// Decodes and validates an element `.ink` payload (raw `INK1` or ZLib),
  /// enforcing [InkBinaryCodec.maxDecompressedBytes] and propagating
  /// [UnsupportedFormatVersionException].
  static List<Stroke> decodeAndValidateInkBytes(Uint8List bytes) {
    if (bytes.isEmpty) {
      throw const FormatException('Empty .ink element payload.');
    }
    if (bytes.length > InkBinaryCodec.maxDecompressedBytes) {
      throw InkPayloadTooLargeException(
        maxBytes: InkBinaryCodec.maxDecompressedBytes,
        observedBytes: bytes.length,
      );
    }
    final hasRawMagic =
        bytes.length >= 4 &&
        bytes[0] == _inkMagic[0] &&
        bytes[1] == _inkMagic[1] &&
        bytes[2] == _inkMagic[2] &&
        bytes[3] == _inkMagic[3];
    return hasRawMagic
        ? InkBinaryCodec.decode(bytes)
        : InkBinaryCodec.decodeZlib(bytes);
  }

  /// Decodes and validates an element `.objects.json` payload.
  static List<PageObject> decodeAndValidateObjectsBytes(Uint8List bytes) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Element objects root must be a JSON map.');
    }
    if (decoded['objects'] is! List<Object?>) {
      throw const FormatException(
        'Element objects JSON missing valid "objects" list.',
      );
    }
    return ReusableElement.objectsFromJson(decoded);
  }

  /// Derives a deterministic, valid single-segment conflict-copy element ID
  /// from [originalId] and the losing variant's [contentSha256].
  static String conflictCopyElementId(String originalId, String contentSha256) {
    validateElementId(originalId);
    final hash = validateSha256Hex(contentSha256, 'contentSha256');
    const maxPrefixLength = 80;
    final prefix = originalId.length > maxPrefixLength
        ? originalId.substring(0, maxPrefixLength)
        : originalId;
    final candidate = '${prefix}_conflict_${hash.substring(0, 8)}';
    validateElementId(candidate);
    return candidate;
  }

  static String _safeNormalizeRelPath(String rawPath) {
    if (rawPath.isEmpty) return '';
    try {
      return AppDirectories.normalizeRelativePath(rawPath);
    } on FormatException {
      return '';
    }
  }

  /// Computes the deterministic `contentSha256` for an in-memory
  /// [ReusableElement].
  static String computeElementContentSha256(ReusableElement element) {
    final inkSha = element.strokes.isNotEmpty
        ? sha256Hex(InkBinaryCodec.encode(element.strokes))
        : null;
    final objectsSha = element.objects.isNotEmpty
        ? sha256Hex(encodeSanitizedObjectsBytes(element.objects))
        : null;
    return computeContentSha256(
      title: element.title,
      category: element.category,
      tags: element.tags,
      width: element.width,
      height: element.height,
      strokeCount: element.strokeCount,
      objectCount: element.objectCount,
      inkSha256: inkSha,
      objectsSha256: objectsSha,
    );
  }
}
