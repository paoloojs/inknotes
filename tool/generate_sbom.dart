// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:convert';
import 'dart:io';

/// Canonical repository URL and SPDX license for InkNotes.
const String kInkNotesRepositoryUrl = 'https://github.com/paoloojs/inknotes';
const String kInkNotesLicenseId = 'MPL-2.0';
const String kDefaultDescription =
    'Lightweight, offline-first Flutter note-taking and PDF annotation app '
    'tailored for engineering and STEM workflows.';

final RegExp _semverRe = RegExp(
  r'^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?$',
);
final RegExp _pubspecVerRe = RegExp(
  r'^([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?)(?:\+([0-9A-Za-z.-]+))?$',
);
final RegExp _sha256Re = RegExp(r'^[0-9a-fA-F]{64}$');
final RegExp _utcIsoRe = RegExp(
  r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?Z$',
);

/// Parsed subset of `pubspec.yaml` required for SBOM generation.
class PubspecInfo {
  const PubspecInfo({
    required this.name,
    required this.version,
    this.buildNumber,
    this.description,
    this.devDependencies = const <String>{},
  });

  final String name;
  final String version;
  final String? buildNumber;
  final String? description;
  final Set<String> devDependencies;
}

/// A single locked package entry parsed from `pubspec.lock`.
class LockPackage {
  const LockPackage({
    required this.name,
    required this.dependency,
    required this.source,
    required this.version,
    this.sha256,
    this.hostedUrl,
    this.sdkName,
    this.path,
    this.gitUrl,
  });

  final String name;
  final String dependency;
  final String source;
  final String version;
  final String? sha256;
  final String? hostedUrl;
  final String? sdkName;
  final String? path;
  final String? gitUrl;
}

/// Returns the canonical CycloneDX 1.5 SBOM filename for [version].
String defaultSbomFileName(String version) =>
    'inknotes-v$version-sbom.cdx.json';

/// Validates that [raw] is a clean SemVer string without leading `v` or build.
String validateSbomVersion(String raw) {
  final trimmed = raw.trim();
  if (!_semverRe.hasMatch(trimmed)) {
    throw FormatException(
      'Invalid SemVer version "$raw" (expected X.Y.Z or X.Y.Z-prerelease).',
    );
  }
  return trimmed;
}

/// Validates that [raw] is a strict ISO-8601 UTC timestamp (`...Z`).
String validateUtcTimestamp(String raw) {
  final trimmed = raw.trim();
  if (!_utcIsoRe.hasMatch(trimmed) || DateTime.tryParse(trimmed) == null) {
    throw FormatException(
      'Invalid ISO-8601 UTC timestamp "$raw" '
      '(expected YYYY-MM-DDTHH:MM:SSZ).',
    );
  }
  return trimmed;
}

/// Parses `name`, `version`, `description`, and `dev_dependencies` keys from
/// `pubspec.yaml` content without external YAML dependencies.
PubspecInfo parsePubspecYaml(String content) {
  final scalars = <String, String>{};
  final devDeps = <String>{};
  var inDevDeps = false;

  for (final line in _lines(content)) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final indent = _leadingSpaces(line);
    if (indent == 0) {
      inDevDeps = false;
      final kv = _splitKv(trimmed);
      if (kv == null) continue;
      if (kv.$1 == 'dev_dependencies') {
        inDevDeps = true;
      } else if (kv.$1 == 'name' ||
          kv.$1 == 'version' ||
          kv.$1 == 'description') {
        scalars[kv.$1] = _unquote(kv.$2);
      }
    } else if (inDevDeps && indent == 2) {
      final kv = _splitKv(trimmed);
      if (kv != null && kv.$1.isNotEmpty) devDeps.add(kv.$1);
    }
  }

  final rawVer = scalars['version'];
  if (rawVer == null || rawVer.isEmpty) {
    throw const FormatException('pubspec.yaml: missing `version:` field.');
  }
  final match = _pubspecVerRe.firstMatch(rawVer);
  if (match == null) {
    throw FormatException('pubspec.yaml: invalid `version:` value "$rawVer".');
  }
  final desc = scalars['description'];
  return PubspecInfo(
    name: (scalars['name']?.isNotEmpty ?? false)
        ? scalars['name']!
        : 'ink_notes',
    version: match.group(1)!,
    buildNumber: match.group(2),
    description: (desc == null || desc.isEmpty) ? null : desc,
    devDependencies: Set<String>.unmodifiable(devDeps),
  );
}

/// Parses all entries under `packages:` in `pubspec.lock`, sorted by name.
List<LockPackage> parsePubspecLock(String content) {
  final packages = <LockPackage>[];
  var inPackages = false;
  var inDesc = false;
  String? currentName;
  final fields = <String, String>{};
  final desc = <String, String>{};

  void flush() {
    final name = currentName;
    if (name == null) return;
    final source = fields['source'];
    final version = fields['version'];
    if (source == null || version == null) {
      throw FormatException(
        'pubspec.lock: incomplete entry "$name" (missing source or version).',
      );
    }
    packages.add(
      LockPackage(
        name: name,
        dependency: fields['dependency'] ?? 'transitive',
        source: source,
        version: version,
        sha256: desc['sha256'],
        hostedUrl: source == 'hosted' ? desc['url'] : null,
        sdkName: source == 'sdk' ? fields['description'] : null,
        path: source == 'path' ? desc['path'] : null,
        gitUrl: source == 'git' ? desc['url'] : null,
      ),
    );
    currentName = null;
    fields.clear();
    desc.clear();
  }

  for (final line in _lines(content)) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final indent = _leadingSpaces(line);
    if (indent == 0) {
      if (inPackages) flush();
      inPackages = trimmed == 'packages:';
      inDesc = false;
      continue;
    }
    if (!inPackages) continue;
    if (indent == 2 && trimmed.endsWith(':')) {
      flush();
      currentName = trimmed.substring(0, trimmed.length - 1).trim();
      inDesc = false;
    } else if (currentName != null && indent == 4) {
      inDesc = false;
      final kv = _splitKv(trimmed);
      if (kv == null) continue;
      final val = _unquote(kv.$2);
      if (kv.$1 == 'description' && val.isEmpty) {
        inDesc = true;
      } else {
        fields[kv.$1] = val;
      }
    } else if (currentName != null && indent == 6 && inDesc) {
      final kv = _splitKv(trimmed);
      if (kv != null) desc[kv.$1] = _unquote(kv.$2);
    }
  }
  if (inPackages) flush();
  packages.sort((a, b) => a.name.compareTo(b.name));
  return packages;
}

/// Builds a deterministic CycloneDX 1.5 SBOM object graph.
Map<String, Object?> buildCycloneDxSbom({
  required PubspecInfo pubspec,
  required List<LockPackage> packages,
  String? versionOverride,
  String? timestamp,
  bool includeDev = true,
}) {
  final version = validateSbomVersion(versionOverride ?? pubspec.version);
  final validTs = timestamp != null ? validateUtcTimestamp(timestamp) : null;
  final rootRef = 'pkg:github/paoloojs/inknotes@$version';
  final sorted = List<LockPackage>.of(packages)
    ..sort((a, b) => a.name.compareTo(b.name));

  final components = <Map<String, Object?>>[];
  final directRefs = <String>[];

  for (final pkg in sorted) {
    final isDev =
        pkg.dependency == 'direct dev' ||
        (pubspec.devDependencies.contains(pkg.name) &&
            pkg.dependency != 'direct main');
    if (isDev && !includeDev) continue;

    final purl = _buildPurl(pkg);
    final bomRef = purl ?? 'dart:${pkg.source}/${pkg.name}@${pkg.version}';
    final props = <Map<String, String>>[
      _prop('dart:source', pkg.source),
      _prop('dart:dependency', pkg.dependency),
      if (pkg.source == 'hosted' && (pkg.hostedUrl?.isNotEmpty ?? false))
        _prop('dart:hosted-url', pkg.hostedUrl!),
      if (pkg.source == 'sdk' && (pkg.sdkName?.isNotEmpty ?? false))
        _prop('dart:sdk', pkg.sdkName!),
      if (pkg.source == 'path' && (pkg.path?.isNotEmpty ?? false))
        _prop('dart:path', pkg.path!.replaceAll('\\', '/')),
      if (pkg.source == 'git' && (pkg.gitUrl?.isNotEmpty ?? false))
        _prop('dart:git-url', pkg.gitUrl!),
    ];

    components.add(<String, Object?>{
      'type': 'library',
      'bom-ref': bomRef,
      'name': pkg.name,
      'version': pkg.version,
      'scope': isDev ? 'optional' : 'required',
      'purl': ?purl,
      if (pkg.sha256 != null && _sha256Re.hasMatch(pkg.sha256!))
        'hashes': <Map<String, String>>[
          <String, String>{
            'alg': 'SHA-256',
            'content': pkg.sha256!.toLowerCase(),
          },
        ],
      'properties': props,
    });
    if (pkg.dependency.startsWith('direct ')) directRefs.add(bomRef);
  }
  directRefs.sort();

  return <String, Object?>{
    r'$schema': 'http://cyclonedx.org/schema/bom-1.5.schema.json',
    'bomFormat': 'CycloneDX',
    'specVersion': '1.5',
    'version': 1,
    'metadata': <String, Object?>{
      'timestamp': ?validTs,
      'tools': <String, Object?>{
        'components': <Map<String, String>>[
          <String, String>{
            'type': 'application',
            'name': 'inknotes-sbom-generator',
            'version': '1.0.0',
          },
        ],
      },
      'component': <String, Object?>{
        'type': 'application',
        'bom-ref': rootRef,
        'name': 'InkNotes',
        'version': version,
        'description': pubspec.description ?? kDefaultDescription,
        'licenses': <Map<String, Object?>>[
          <String, Object?>{
            'license': <String, String>{'id': kInkNotesLicenseId},
          },
        ],
        'externalReferences': <Map<String, String>>[
          <String, String>{'type': 'vcs', 'url': kInkNotesRepositoryUrl},
          <String, String>{'type': 'website', 'url': kInkNotesRepositoryUrl},
        ],
      },
    },
    'components': components,
    'dependencies': <Map<String, Object?>>[
      <String, Object?>{'ref': rootRef, 'dependsOn': directRefs},
    ],
  };
}

/// Encodes [document] as deterministic, 2-space indented JSON ending in LF.
String encodeCanonicalJson(Map<String, Object?> document) =>
    '${const JsonEncoder.withIndent('  ').convert(document)}\n';

/// CLI entrypoint helper returning a process exit code.
int runGenerateSbom(List<String> args, {StringSink? out, StringSink? err}) {
  final outSink = out ?? stdout;
  final errSink = err ?? stderr;
  final opts = <String, String>{};
  var includeDev = true;

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--help' || arg == '-h') {
      outSink.writeln(_usage);
      return 0;
    } else if (arg == '--exclude-dev') {
      includeDev = false;
    } else if (_valueOptions.contains(arg) && i + 1 < args.length) {
      opts[arg] = args[++i];
    } else {
      errSink.writeln('generate_sbom: unknown or incomplete option "$arg".');
      errSink.writeln(_usage);
      return 2;
    }
  }

  final pubspecPath = opts['--pubspec'] ?? 'pubspec.yaml';
  final lockfilePath = opts['--lockfile'] ?? 'pubspec.lock';
  try {
    final pubspecFile = File(pubspecPath);
    final lockFile = File(lockfilePath);
    if (!pubspecFile.existsSync() || !lockFile.existsSync()) {
      final missing = !pubspecFile.existsSync() ? pubspecPath : lockfilePath;
      errSink.writeln('generate_sbom: file not found at "$missing".');
      return 1;
    }

    final pubspec = parsePubspecYaml(pubspecFile.readAsStringSync());
    final packages = parsePubspecLock(lockFile.readAsStringSync());
    final sbom = buildCycloneDxSbom(
      pubspec: pubspec,
      packages: packages,
      versionOverride: opts['--version'],
      timestamp: opts['--timestamp'],
      includeDev: includeDev,
    );
    final resolvedVersion = validateSbomVersion(
      opts['--version'] ?? pubspec.version,
    );
    final targetPath = opts['--output'] ?? defaultSbomFileName(resolvedVersion);
    File(targetPath)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(encodeCanonicalJson(sbom), flush: true);
    final count = (sbom['components'] as List<Object?>).length;
    outSink.writeln(
      'generate_sbom: wrote $targetPath ($count components, CycloneDX 1.5).',
    );
    return 0;
  } on FormatException catch (e) {
    errSink.writeln('generate_sbom: ${e.message}');
    return 1;
  } on FileSystemException catch (e) {
    errSink.writeln('generate_sbom: I/O error: ${e.message}');
    return 1;
  }
}

const Set<String> _valueOptions = <String>{
  '--pubspec',
  '--lockfile',
  '--output',
  '--version',
  '--timestamp',
};

void main(List<String> args) => exitCode = runGenerateSbom(args);

Map<String, String> _prop(String name, String value) => <String, String>{
  'name': name,
  'value': value,
};

String? _buildPurl(LockPackage pkg) {
  if (pkg.source != 'hosted') return null;
  final base = 'pkg:pub/${pkg.name}@${pkg.version}';
  final url = pkg.hostedUrl;
  if (url == null ||
      url.isEmpty ||
      url == 'https://pub.dev' ||
      url == 'https://pub.dartlang.org') {
    return base;
  }
  return '$base?repository_url=${Uri.encodeQueryComponent(url)}';
}

Iterable<String> _lines(String content) => content
    .split('\n')
    .map((l) => l.endsWith('\r') ? l.substring(0, l.length - 1) : l);

int _leadingSpaces(String line) {
  var n = 0;
  while (n < line.length && line.codeUnitAt(n) == 0x20) {
    n++;
  }
  return n;
}

(String, String)? _splitKv(String trimmed) {
  final idx = trimmed.indexOf(':');
  return idx <= 0
      ? null
      : (trimmed.substring(0, idx).trim(), trimmed.substring(idx + 1).trim());
}

String _unquote(String raw) {
  final t = raw.trim();
  if (t.length >= 2 &&
      ((t.startsWith('"') && t.endsWith('"')) ||
          (t.startsWith("'") && t.endsWith("'")))) {
    return t.substring(1, t.length - 1);
  }
  final commentIdx = t.indexOf(' #');
  return (commentIdx >= 0 ? t.substring(0, commentIdx) : t).trim();
}

const String _usage = '''
Usage: dart run tool/generate_sbom.dart [options]
  --pubspec <path>      Path to pubspec.yaml (default: pubspec.yaml)
  --lockfile <path>     Path to pubspec.lock (default: pubspec.lock)
  --output <path>       Output CycloneDX 1.5 JSON path
  --version <semver>    Override application version (X.Y.Z[-pre])
  --timestamp <iso-utc> Optional ISO-8601 UTC timestamp (YYYY-MM-DDTHH:MM:SSZ)
  --exclude-dev         Omit dev dependencies instead of marking scope=optional
  -h, --help            Show this help message''';
