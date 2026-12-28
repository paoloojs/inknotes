// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

/// Official Winget package identifier for InkNotes.
const String kWingetPackageIdentifier = 'paoloojs.InkNotes';

/// Target Winget manifest schema version.
const String kWingetManifestVersion = '1.6.0';

/// Default locale for Winget package metadata.
const String kWingetDefaultLocale = 'en-US';

/// Canonical repository URL for InkNotes.
const String kWingetRepositoryUrl = 'https://github.com/paoloojs/inknotes';

/// Inno Setup uninstall ProductCode derived from `packaging/windows/inknotes.iss`
/// (`AppId={{7E8B6C41-9B1F-4C6A-8D9E-3E2A1F4B5C6D}`).
const String kInnoProductCode = '{7E8B6C41-9B1F-4C6A-8D9E-3E2A1F4B5C6D}_is1';

final RegExp _semverPattern = RegExp(
  r'^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?$',
);
final RegExp _sha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');
final RegExp _controlCharsPattern = RegExp(r'[\r\n\x00-\x1F\x7F]');

/// Validated inputs for generating the 3 Winget v1.6.0 manifest files.
class WingetManifestConfig {
  WingetManifestConfig({
    required String version,
    required String installerSha256,
    String? installerUrl,
    String? releaseNotesUrl,
  }) : version = validateWingetVersion(version),
       installerSha256 = normalizeWingetSha256(installerSha256),
       installerUrl = validateHttpsUrl(
         installerUrl ?? defaultInstallerUrl(validateWingetVersion(version)),
         fieldName: 'installerUrl',
       ),
       releaseNotesUrl = validateHttpsUrl(
         releaseNotesUrl ??
             defaultReleaseNotesUrl(validateWingetVersion(version)),
         fieldName: 'releaseNotesUrl',
       );

  final String version;
  final String installerSha256;
  final String installerUrl;
  final String releaseNotesUrl;
}

/// Generated contents and canonical filenames for the 3 Winget YAML manifests.
class WingetManifestSet {
  const WingetManifestSet({
    required this.versionYaml,
    required this.installerYaml,
    required this.localeYaml,
  });

  static const String versionFileName = '$kWingetPackageIdentifier.yaml';
  static const String installerFileName =
      '$kWingetPackageIdentifier.installer.yaml';
  static const String localeFileName =
      '$kWingetPackageIdentifier.locale.$kWingetDefaultLocale.yaml';

  final String versionYaml;
  final String installerYaml;
  final String localeYaml;

  Map<String, String> toFileMap() => <String, String>{
    versionFileName: versionYaml,
    installerFileName: installerYaml,
    localeFileName: localeYaml,
  };
}

/// Returns the default GitHub Releases Inno Setup installer URL for [version].
String defaultInstallerUrl(String version) =>
    '$kWingetRepositoryUrl/releases/download/v$version/'
    'InkNotes-$version-windows-setup.exe';

/// Returns the default GitHub Releases tag URL for [version].
String defaultReleaseNotesUrl(String version) =>
    '$kWingetRepositoryUrl/releases/tag/v$version';

/// Validates that [raw] is a clean SemVer release version without leading `v`.
String validateWingetVersion(String raw) {
  final trimmed = raw.trim();
  if (!_semverPattern.hasMatch(trimmed)) {
    throw FormatException(
      'Invalid SemVer version "$raw" '
      '(expected X.Y.Z or X.Y.Z-prerelease without leading "v").',
    );
  }
  return trimmed;
}

/// Validates that [raw] is a 64-character hex SHA-256 digest and normalizes
/// it to uppercase per Winget manifest convention.
String normalizeWingetSha256(String raw) {
  final trimmed = raw.trim();
  if (!_sha256Pattern.hasMatch(trimmed)) {
    throw FormatException(
      'Invalid InstallerSha256 "$raw" '
      '(expected exactly 64 hexadecimal characters).',
    );
  }
  return trimmed.toUpperCase();
}

/// Validates that [raw] is a well-formed `https://` URL without whitespace or
/// control characters.
String validateHttpsUrl(String raw, {required String fieldName}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      _controlCharsPattern.hasMatch(trimmed) ||
      trimmed.contains(' ')) {
    throw FormatException('Invalid $fieldName "$raw": contains whitespace.');
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      !uri.hasAuthority) {
    throw FormatException(
      'Invalid $fieldName "$raw": must be a valid https:// URL.',
    );
  }
  return trimmed;
}

/// Builds the 3 deterministic Winget v1.6.0 manifests for [config].
WingetManifestSet buildWingetManifests(WingetManifestConfig config) {
  final versionYaml =
      '''
# Created with InkNotes tool/generate_winget_manifests.dart
# yaml-language-server: \$schema=https://aka.ms/winget-manifest.version.$kWingetManifestVersion.schema.json

PackageIdentifier: $kWingetPackageIdentifier
PackageVersion: ${config.version}
DefaultLocale: $kWingetDefaultLocale
ManifestType: version
ManifestVersion: $kWingetManifestVersion
''';

  final installerYaml =
      '''
# Created with InkNotes tool/generate_winget_manifests.dart
# yaml-language-server: \$schema=https://aka.ms/winget-manifest.installer.$kWingetManifestVersion.schema.json

PackageIdentifier: $kWingetPackageIdentifier
PackageVersion: ${config.version}
InstallerLocale: $kWingetDefaultLocale
InstallerType: inno
Scope: user
UpgradeBehavior: install
FileExtensions:
- inkpack
- pdf
AppsAndFeaturesEntries:
- DisplayName: InkNotes
  Publisher: InkNotes Contributors
  DisplayVersion: ${config.version}
  ProductCode: '$kInnoProductCode'
Installers:
- Architecture: x64
  InstallerUrl: ${config.installerUrl}
  InstallerSha256: ${config.installerSha256}
ManifestType: installer
ManifestVersion: $kWingetManifestVersion
''';

  final localeYaml =
      '''
# Created with InkNotes tool/generate_winget_manifests.dart
# yaml-language-server: \$schema=https://aka.ms/winget-manifest.defaultLocale.$kWingetManifestVersion.schema.json

PackageIdentifier: $kWingetPackageIdentifier
PackageVersion: ${config.version}
PackageLocale: $kWingetDefaultLocale
Publisher: InkNotes Contributors
PublisherUrl: $kWingetRepositoryUrl
PublisherSupportUrl: $kWingetRepositoryUrl/issues
Author: InkNotes Contributors
PackageName: InkNotes
PackageUrl: $kWingetRepositoryUrl
License: MPL-2.0
LicenseUrl: $kWingetRepositoryUrl/blob/main/LICENSE
Copyright: Copyright (c) 2026 InkNotes Contributors
ShortDescription: Lightweight, offline-first handwritten note-taking and PDF annotation app for engineering and STEM workflows.
Description: InkNotes is an offline-first handwritten note-taking and PDF annotation application built for engineering and STEM workflows, featuring a low-latency vector ink engine, offline LaTeX equations, virtual ruler and protractor tools, infinite whiteboards, and user-owned sync.
Moniker: inknotes
Tags:
- handwriting
- latex
- notes
- offline
- pdf
- pdf-annotation
- stem
- stylus
- whiteboard
ReleaseNotesUrl: ${config.releaseNotesUrl}
ManifestType: defaultLocale
ManifestVersion: $kWingetManifestVersion
''';

  return WingetManifestSet(
    versionYaml: versionYaml,
    installerYaml: installerYaml,
    localeYaml: localeYaml,
  );
}

/// Writes the 3 Winget manifest YAML files into [outputDir].
List<File> writeWingetManifests(
  WingetManifestConfig config,
  Directory outputDir,
) {
  outputDir.createSync(recursive: true);
  final manifests = buildWingetManifests(config);
  final written = <File>[];
  for (final entry in manifests.toFileMap().entries) {
    final file = File('${outputDir.path}${Platform.pathSeparator}${entry.key}');
    file.writeAsStringSync(entry.value, flush: true);
    written.add(file);
  }
  return written;
}

/// CLI entrypoint helper returning a process exit code.
int runGenerateWingetManifests(
  List<String> args, {
  StringSink? out,
  StringSink? err,
}) {
  final stdoutSink = out ?? stdout;
  final stderrSink = err ?? stderr;

  String? version;
  String? sha256;
  String? outputDir;
  String? installerUrl;
  String? releaseNotesUrl;

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--help' || arg == '-h') {
      stdoutSink.writeln(_usage);
      return 0;
    } else if (arg == '--version' && i + 1 < args.length) {
      version = args[++i];
    } else if (arg == '--sha256' && i + 1 < args.length) {
      sha256 = args[++i];
    } else if (arg == '--output-dir' && i + 1 < args.length) {
      outputDir = args[++i];
    } else if (arg == '--installer-url' && i + 1 < args.length) {
      installerUrl = args[++i];
    } else if (arg == '--release-notes-url' && i + 1 < args.length) {
      releaseNotesUrl = args[++i];
    } else {
      stderrSink.writeln(
        'generate_winget_manifests: unknown or incomplete option "$arg".',
      );
      stderrSink.writeln(_usage);
      return 2;
    }
  }

  if (version == null || sha256 == null || outputDir == null) {
    stderrSink.writeln(
      'generate_winget_manifests: --version, --sha256, and --output-dir are required.',
    );
    stderrSink.writeln(_usage);
    return 2;
  }

  try {
    final config = WingetManifestConfig(
      version: version,
      installerSha256: sha256,
      installerUrl: installerUrl,
      releaseNotesUrl: releaseNotesUrl,
    );
    final files = writeWingetManifests(config, Directory(outputDir));
    stdoutSink.writeln(
      'generate_winget_manifests: wrote ${files.length} Winget '
      'v$kWingetManifestVersion manifests to $outputDir '
      '($kWingetPackageIdentifier ${config.version}).',
    );
    return 0;
  } on FormatException catch (e) {
    stderrSink.writeln('generate_winget_manifests: ${e.message}');
    return 1;
  } on FileSystemException catch (e) {
    stderrSink.writeln('generate_winget_manifests: I/O error: ${e.message}');
    return 1;
  }
}

void main(List<String> args) {
  exitCode = runGenerateWingetManifests(args);
}

const String _usage = '''
Usage: dart run tool/generate_winget_manifests.dart [options]
  --version <semver>        Release version without leading "v" (required)
  --sha256 <64-hex>         SHA-256 checksum of Windows setup.exe (required)
  --output-dir <dir>        Directory where the 3 YAML files are written (required)
  --installer-url <https>   Optional override for InstallerUrl
  --release-notes-url <url> Optional override for ReleaseNotesUrl
  -h, --help                Show this help message''';
