// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'notebook_manifest.dart';

/// Result of checking whether the current InkNotes client can safely read and
/// merge a [NotebookManifest] without losing data from future schema features.
final class ManifestCompatibilityResult {
  const ManifestCompatibilityResult.supported()
    : isSupported = true,
      foundVersion = null,
      maxSupportedVersion = null;

  const ManifestCompatibilityResult.unsupported({
    required this.foundVersion,
    required this.maxSupportedVersion,
  }) : isSupported = false;

  final bool isSupported;
  final int? foundVersion;
  final int? maxSupportedVersion;
}

/// Pure forward-compatibility gate for [NotebookManifest] payloads.
///
/// Compatibility rules:
/// - If `minReaderVersion` is present (`>= 1`), the manifest is readable iff
///   `minReaderVersion <= NotebookManifest.currentReaderVersion` (even when
///   `schemaVersion` has bumped to a newer additive version).
/// - If `minReaderVersion` is omitted (`null`), legacy fallback applies: the
///   manifest is readable iff `schemaVersion <= NotebookManifest.currentSchemaVersion`.
abstract final class ManifestCompatibility {
  static ManifestCompatibilityResult check(NotebookManifest manifest) {
    final minReader = manifest.minReaderVersion;
    if (minReader != null) {
      if (minReader > NotebookManifest.currentReaderVersion) {
        return ManifestCompatibilityResult.unsupported(
          foundVersion: minReader,
          maxSupportedVersion: NotebookManifest.currentReaderVersion,
        );
      }
      return const ManifestCompatibilityResult.supported();
    }
    if (manifest.schemaVersion > NotebookManifest.currentSchemaVersion) {
      return ManifestCompatibilityResult.unsupported(
        foundVersion: manifest.schemaVersion,
        maxSupportedVersion: NotebookManifest.currentSchemaVersion,
      );
    }
    return const ManifestCompatibilityResult.supported();
  }

  /// Checks raw decoded manifest JSON (used by `.inkpack` validation before
  /// constructing full domain models).
  static ManifestCompatibilityResult checkRawJson(Map<String, Object?> json) {
    final rawMinReader = json['minReaderVersion'];
    if (rawMinReader is num && rawMinReader.isFinite) {
      final minReader = rawMinReader.toInt();
      if (minReader > NotebookManifest.currentReaderVersion) {
        return ManifestCompatibilityResult.unsupported(
          foundVersion: minReader,
          maxSupportedVersion: NotebookManifest.currentReaderVersion,
        );
      }
      if (minReader >= 1) {
        return const ManifestCompatibilityResult.supported();
      }
    }
    final rawSchema = json['schemaVersion'];
    final schemaVersion = (rawSchema is num && rawSchema.isFinite)
        ? rawSchema.toInt()
        : NotebookManifest.currentSchemaVersion;
    if (schemaVersion > NotebookManifest.currentSchemaVersion) {
      return ManifestCompatibilityResult.unsupported(
        foundVersion: schemaVersion,
        maxSupportedVersion: NotebookManifest.currentSchemaVersion,
      );
    }
    return const ManifestCompatibilityResult.supported();
  }
}
