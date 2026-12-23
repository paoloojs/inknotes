// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:xml/xml.dart';

import '../../../shared/platform/app_directories.dart';
import '../domain/sync_remote_provider.dart';

/// Parsed result of a WebDAV `PROPFIND` `207 Multi-Status` XML response.
final class WebDavMultistatusResult {
  const WebDavMultistatusResult({
    required this.files,
    required this.collectionRelPaths,
  });

  final List<SyncRemoteFile> files;
  final List<String> collectionRelPaths;
}

/// Pure-Dart parser for WebDAV `207 Multi-Status` XML responses used by
/// `WebDavSyncProvider`.
final class WebDavMultistatusParser {
  const WebDavMultistatusParser._();

  static WebDavMultistatusResult parse(
    String xmlBody, {
    required Uri requestUri,
    required List<String> rootFullSegments,
    required String normalizedPrefix,
  }) {
    if (xmlBody.trim().isEmpty) {
      return const WebDavMultistatusResult(
        files: <SyncRemoteFile>[],
        collectionRelPaths: <String>[],
      );
    }

    final document = XmlDocument.parse(xmlBody);
    final files = <SyncRemoteFile>[];
    final collectionRelPaths = <String>[];
    final seenFiles = <String>{};

    for (final responseEl in document.descendantElements.where(
      (e) => e.name.local.toLowerCase() == 'response',
    )) {
      final hrefEl = _firstChildLocal(responseEl, 'href');
      if (hrefEl == null) continue;
      final rawHref = hrefEl.innerText.trim();
      if (rawHref.isEmpty) continue;

      final resolvedHref = _resolveHrefUri(requestUri, rawHref);
      if (resolvedHref == null) continue;

      final hrefSegments = resolvedHref.pathSegments
          .where((s) => s.isNotEmpty)
          .toList();
      if (hrefSegments.length < rootFullSegments.length) {
        continue;
      }
      var matchesRoot = true;
      for (var i = 0; i < rootFullSegments.length; i++) {
        if (hrefSegments[i] != rootFullSegments[i]) {
          matchesRoot = false;
          break;
        }
      }
      if (!matchesRoot) continue;

      final relSegments = hrefSegments.sublist(rootFullSegments.length);
      if (relSegments.isEmpty) continue;

      String normalizedRel;
      try {
        normalizedRel = AppDirectories.normalizeRelativePath(
          relSegments.join('/'),
        );
      } on FormatException {
        continue;
      }
      if (normalizedRel.isEmpty) continue;

      if (normalizedPrefix.isNotEmpty &&
          normalizedRel != normalizedPrefix &&
          !normalizedRel.startsWith('$normalizedPrefix/')) {
        continue;
      }

      var isCollection = rawHref.endsWith('/');
      var sizeBytes = 0;
      DateTime? modifiedAt;
      String? etag;

      for (final propstatEl in _childrenLocal(responseEl, 'propstat')) {
        final statusEl = _firstChildLocal(propstatEl, 'status');
        if (statusEl != null && !statusEl.innerText.contains('200')) {
          continue;
        }
        final propEl = _firstChildLocal(propstatEl, 'prop');
        if (propEl == null) continue;

        final resourceTypeEl = _firstChildLocal(propEl, 'resourcetype');
        if (resourceTypeEl != null &&
            _firstChildLocal(resourceTypeEl, 'collection') != null) {
          isCollection = true;
        }

        final lengthEl = _firstChildLocal(propEl, 'getcontentlength');
        if (lengthEl != null) {
          final parsedLength = int.tryParse(lengthEl.innerText.trim());
          if (parsedLength != null && parsedLength >= 0) {
            sizeBytes = parsedLength;
          }
        }

        final lastModEl = _firstChildLocal(propEl, 'getlastmodified');
        if (lastModEl != null) {
          modifiedAt ??= _parseLastModified(lastModEl.innerText);
        }

        final etagEl = _firstChildLocal(propEl, 'getetag');
        if (etagEl != null) {
          final trimmedEtag = etagEl.innerText.trim();
          if (trimmedEtag.isNotEmpty) {
            etag ??= trimmedEtag;
          }
        }
      }

      if (isCollection) {
        collectionRelPaths.add(normalizedRel);
        continue;
      }

      if (normalizedRel.toLowerCase().contains('.sqlite')) {
        continue;
      }

      if (seenFiles.add(normalizedRel)) {
        files.add(
          SyncRemoteFile(
            relativePath: normalizedRel,
            sizeBytes: sizeBytes,
            modifiedAt: modifiedAt,
            etag: etag,
          ),
        );
      }
    }

    return WebDavMultistatusResult(
      files: files,
      collectionRelPaths: collectionRelPaths,
    );
  }

  static Uri? _resolveHrefUri(Uri requestUri, String rawHref) {
    try {
      return requestUri.resolve(rawHref.replaceAll(' ', '%20'));
    } on FormatException {
      return null;
    }
  }

  static XmlElement? _firstChildLocal(XmlElement parent, String localName) {
    final target = localName.toLowerCase();
    for (final child in parent.childElements) {
      if (child.name.local.toLowerCase() == target) {
        return child;
      }
    }
    return null;
  }

  static Iterable<XmlElement> _childrenLocal(
    XmlElement parent,
    String localName,
  ) {
    final target = localName.toLowerCase();
    return parent.childElements.where(
      (child) => child.name.local.toLowerCase() == target,
    );
  }

  static DateTime? _parseLastModified(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      return HttpDate.parse(trimmed).toUtc();
    } on HttpException {
      return DateTime.tryParse(trimmed)?.toUtc();
    } on FormatException {
      return DateTime.tryParse(trimmed)?.toUtc();
    }
  }
}
