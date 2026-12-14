import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/features/sync/data/webdav_sync_provider.dart';

Future<HttpServer> _startServer(
  Future<void> Function(HttpRequest request) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  unawaited(
    server.forEach((HttpRequest request) async {
      try {
        await handler(request);
      } on SocketException {
        // Expected when the client aborts an oversized or timed-out response.
      } on HttpException {
        // Expected when the client closes the connection mid-stream.
      } catch (_) {
        // Ignore teardown races on fake local servers.
      }
    }),
  );
  return server;
}

Future<ServerSocket> _startRawServer(
  Future<void> Function(Socket socket) handler,
) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  unawaited(
    server.forEach((Socket socket) async {
      try {
        await handler(socket);
      } on SocketException {
        // Expected when the client aborts an oversized or timed-out response.
      } catch (_) {
        // Ignore teardown races on fake local sockets.
      }
    }),
  );
  return server;
}

/// Reads from [socket] until the end of the HTTP request headers (`\r\n\r\n`).
Future<void> _readUntilEndOfRequestHeaders(Socket socket) async {
  final completer = Completer<void>();
  final buffer = StringBuffer();
  late final StreamSubscription<Uint8List> sub;
  sub = socket.listen(
    (data) {
      buffer.write(latin1.decode(data));
      if (buffer.toString().contains('\r\n\r\n') && !completer.isCompleted) {
        completer.complete();
        unawaited(sub.cancel());
      }
    },
    onDone: () {
      if (!completer.isCompleted) completer.complete();
    },
    onError: (_) {
      if (!completer.isCompleted) completer.complete();
    },
    cancelOnError: true,
  );
  await completer.future;
}

WebDavConfig _loopbackConfig(HttpServer server) => WebDavConfig(
      baseUrl: 'http://127.0.0.1:${server.port}/dav',
      remoteRootPath: 'InkNotes',
      allowInsecureHttp: true,
    );

WebDavConfig _rawLoopbackConfig(ServerSocket server) => WebDavConfig(
      baseUrl: 'http://127.0.0.1:${server.port}/dav',
      remoteRootPath: 'InkNotes',
      allowInsecureHttp: true,
    );

void main() {
  HttpOverrides? previousHttpOverrides;

  setUp(() {
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });

  tearDown(() {
    HttpOverrides.global = previousHttpOverrides;
  });

  group('WebDavSyncProvider defaults and normal reads', () {
    test('exposes safe production default caps and timeouts', () {
      final provider = WebDavSyncProvider(
        config: const WebDavConfig(baseUrl: 'https://example.com/dav'),
      );
      expect(
        provider.maxBinaryResponseBytes,
        256 * 1024 * 1024,
      );
      expect(
        provider.maxMetadataResponseBytes,
        16 * 1024 * 1024,
      );
      expect(
        provider.connectionTimeout,
        const Duration(seconds: 15),
      );
      expect(
        provider.receiveTimeout,
        const Duration(seconds: 60),
      );
    });

    test(
      'reads PROPFIND XML, manifest JSON, and binary downloads within limits (including exact boundary)',
      () async {
        final manifestBytes = utf8.encode('{"notebookId":"nb1","pages":[]}');
        final binaryPayload = Uint8List.fromList(
          List<int>.generate(512, (i) => i & 0xFF),
        );
        const propfindXml = '<?xml version="1.0" encoding="utf-8"?>'
            '<d:multistatus xmlns:d="DAV:">'
            '<d:response>'
            '<d:href>/dav/InkNotes/notebooks/nb1/manifest.json</d:href>'
            '<d:propstat>'
            '<d:prop>'
            '<d:resourcetype/>'
            '<d:getcontentlength>33</d:getcontentlength>'
            '</d:prop>'
            '<d:status>HTTP/1.1 200 OK</d:status>'
            '</d:propstat>'
            '</d:response>'
            '<d:response>'
            '<d:href>/dav/InkNotes/notebooks/nb1/backup.inkpack</d:href>'
            '<d:propstat>'
            '<d:prop>'
            '<d:resourcetype/>'
            '<d:getcontentlength>512</d:getcontentlength>'
            '</d:prop>'
            '<d:status>HTTP/1.1 200 OK</d:status>'
            '</d:propstat>'
            '</d:response>'
            '</d:multistatus>';

        final server = await _startServer((request) async {
          await request.drain<void>();
          if (request.method == 'PROPFIND') {
            final xmlBytes = utf8.encode(propfindXml);
            request.response.statusCode = 207;
            request.response.headers.contentType = ContentType(
              'application',
              'xml',
              charset: 'utf-8',
            );
            request.response.contentLength = xmlBytes.length;
            request.response.add(xmlBytes);
            await request.response.close();
            return;
          }
          if (request.method == 'GET' &&
              request.uri.path.endsWith('/manifest.json')) {
            request.response.statusCode = HttpStatus.ok;
            request.response.contentLength = manifestBytes.length;
            request.response.add(manifestBytes);
            await request.response.close();
            return;
          }
          if (request.method == 'GET' &&
              request.uri.path.endsWith('/backup.inkpack')) {
            request.response.statusCode = HttpStatus.ok;
            request.response.contentLength = binaryPayload.length;
            request.response.add(binaryPayload);
            await request.response.close();
            return;
          }
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        });
        addTearDown(() => server.close(force: true));

        final xmlLength = utf8.encode(propfindXml).length;
        final provider = WebDavSyncProvider(
          config: _loopbackConfig(server),
          maxMetadataResponseBytes: xmlLength,
          maxBinaryResponseBytes: binaryPayload.length,
          receiveTimeout: const Duration(seconds: 5),
        );

        final files = await provider.listFiles();
        expect(files.map((f) => f.relativePath).toList(), <String>[
          'notebooks/nb1/backup.inkpack',
          'notebooks/nb1/manifest.json',
        ]);

        final downloadedManifest =
            await provider.downloadFile('notebooks/nb1/manifest.json');
        expect(downloadedManifest, Uint8List.fromList(manifestBytes));

        final downloadedBinary =
            await provider.downloadFile('notebooks/nb1/backup.inkpack');
        expect(downloadedBinary, binaryPayload);
      },
    );
  });

  group('WebDavSyncProvider response size caps', () {
    test(
      'rejects binary download immediately when explicit Content-Length exceeds cap',
      () async {
        final releaseHandler = Completer<void>();
        final server = await _startRawServer((socket) async {
          await _readUntilEndOfRequestHeaders(socket);
          // Send only headers advertising 10 MB (no body bytes at all).
          socket.write(
            'HTTP/1.1 200 OK\r\n'
            'Content-Length: ${10 * 1024 * 1024}\r\n'
            'Connection: close\r\n'
            '\r\n',
          );
          await socket.flush();
          await releaseHandler.future;
          socket.destroy();
        });
        addTearDown(() async {
          if (!releaseHandler.isCompleted) {
            releaseHandler.complete();
          }
          await server.close();
        });

        final provider = WebDavSyncProvider(
          config: _rawLoopbackConfig(server),
          maxBinaryResponseBytes: 256,
          receiveTimeout: const Duration(seconds: 5),
        );

        await expectLater(
          provider.downloadFile('notebooks/nb1/pages/p1.ink'),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('Content-Length'),
                contains('256'),
              ),
            ),
          ),
        );
      },
    );

    test(
      'applies metadata cap to JSON manifests while allowing larger binaries up to binary cap',
      () async {
        final payload = Uint8List.fromList(List<int>.filled(300, 0x41));
        final server = await _startServer((request) async {
          await request.drain<void>();
          request.response.statusCode = HttpStatus.ok;
          request.response.contentLength = payload.length;
          request.response.add(payload);
          await request.response.close();
        });
        addTearDown(() => server.close(force: true));

        final provider = WebDavSyncProvider(
          config: _loopbackConfig(server),
          maxMetadataResponseBytes: 128,
          maxBinaryResponseBytes: 512,
          receiveTimeout: const Duration(seconds: 5),
        );

        await expectLater(
          provider.downloadFile('notebooks/nb1/manifest.json'),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('128'),
            ),
          ),
        );

        final binaryBytes =
            await provider.downloadFile('notebooks/nb1/pages/p1.ink');
        expect(binaryBytes, payload);
      },
    );

    test(
      'rejects chunked/streaming response exceeding cap without Content-Length',
      () async {
        var chunksSent = 0;
        final server = await _startServer((request) async {
          await request.drain<void>();
          request.response.statusCode = HttpStatus.ok;
          request.response.bufferOutput = false;
          // Do not set contentLength -> Transfer-Encoding: chunked (-1).
          final chunk = Uint8List.fromList(List<int>.filled(128, 0x5A));
          for (var i = 0; i < 100; i++) {
            request.response.add(chunk);
            await request.response.flush();
            chunksSent++;
            await Future<void>.delayed(const Duration(milliseconds: 2));
          }
          await request.response.close();
        });
        addTearDown(() => server.close(force: true));

        final provider = WebDavSyncProvider(
          config: _loopbackConfig(server),
          maxBinaryResponseBytes: 300,
          receiveTimeout: const Duration(seconds: 5),
        );

        await expectLater(
          provider.downloadFile('notebooks/nb1/archive.inkpack'),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('exceeded maximum allowed size'),
                contains('300'),
              ),
            ),
          ),
        );

        // Client aborted long before all 100 chunks (12,800 bytes) were sent.
        expect(chunksSent, lessThan(20));
      },
    );

    test(
      'rejects oversized chunked PROPFIND XML response in listFiles and reports failure in testConnection',
      () async {
        final server = await _startServer((request) async {
          await request.drain<void>();
          request.response.statusCode = 207;
          request.response.bufferOutput = false;
          request.response.headers.contentType = ContentType(
            'application',
            'xml',
            charset: 'utf-8',
          );
          final chunk = utf8.encode('<!-- ${'x' * 120} -->');
          for (var i = 0; i < 20; i++) {
            request.response.add(chunk);
            await request.response.flush();
          }
          await request.response.close();
        });
        addTearDown(() => server.close(force: true));

        final provider = WebDavSyncProvider(
          config: _loopbackConfig(server),
          maxMetadataResponseBytes: 256,
          receiveTimeout: const Duration(seconds: 5),
        );

        await expectLater(
          provider.listFiles(),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('256'),
            ),
          ),
        );

        final conn = await provider.testConnection();
        expect(conn.ok, isFalse);
        expect(conn.message, contains('256'));
      },
    );
  });

  group('WebDavSyncProvider receive timeout', () {
    test(
      'times out when server sends headers and stalls without body',
      () async {
        final releaseHandler = Completer<void>();
        final server = await _startRawServer((socket) async {
          await _readUntilEndOfRequestHeaders(socket);
          socket.write(
            'HTTP/1.1 200 OK\r\n'
            'Content-Length: 1024\r\n'
            'Connection: close\r\n'
            '\r\n',
          );
          await socket.flush();
          await releaseHandler.future;
          socket.destroy();
        });
        addTearDown(() async {
          if (!releaseHandler.isCompleted) {
            releaseHandler.complete();
          }
          await server.close();
        });

        final provider = WebDavSyncProvider(
          config: _rawLoopbackConfig(server),
          receiveTimeout: const Duration(milliseconds: 150),
        );

        await expectLater(
          provider.downloadFile('notebooks/nb1/pages/p1.ink'),
          throwsA(
            isA<TimeoutException>().having(
              (e) => e.message,
              'message',
              contains('response body timed out'),
            ),
          ),
        );
      },
    );

    test(
      'times out when server sends partial body and then stalls mid-stream',
      () async {
        final releaseHandler = Completer<void>();
        final server = await _startServer((request) async {
          await request.drain<void>();
          request.response.statusCode = HttpStatus.ok;
          request.response.bufferOutput = false;
          // Chunked streaming: emit 1 partial chunk, flush, then stall.
          request.response.add(utf8.encode('partial-chunk'));
          await request.response.flush();
          await releaseHandler.future;
          await request.response.close();
        });
        addTearDown(() async {
          if (!releaseHandler.isCompleted) {
            releaseHandler.complete();
          }
          await server.close(force: true);
        });

        final provider = WebDavSyncProvider(
          config: _loopbackConfig(server),
          receiveTimeout: const Duration(milliseconds: 150),
        );

        await expectLater(
          provider.downloadFile('notebooks/nb1/pages/p1.ink'),
          throwsA(
            isA<TimeoutException>().having(
              (e) => e.message,
              'message',
              contains('response body timed out'),
            ),
          ),
        );
      },
    );

    test(
      'times out when server accepts request and stalls before sending response headers',
      () async {
        final releaseHandler = Completer<void>();
        final server = await _startServer((request) async {
          await request.drain<void>();
          await releaseHandler.future;
          request.response.statusCode = HttpStatus.ok;
          await request.response.close();
        });
        addTearDown(() async {
          if (!releaseHandler.isCompleted) {
            releaseHandler.complete();
          }
          await server.close(force: true);
        });

        final provider = WebDavSyncProvider(
          config: _loopbackConfig(server),
          receiveTimeout: const Duration(milliseconds: 150),
        );

        await expectLater(
          provider.listFiles(),
          throwsA(isA<TimeoutException>()),
        );

        final conn = await provider.testConnection();
        expect(conn.ok, isFalse);
        expect(conn.message, contains('timed out'));
      },
    );
  });

  group('WebDavSyncProvider redirect protection', () {
    test(
      'does not follow HTTP 302 redirects and never leaks Authorization header to redirect target',
      () async {
        var targetRequestCount = 0;
        final targetAuthHeaders = <String?>[];
        final targetServer = await _startServer((request) async {
          await request.drain<void>();
          targetRequestCount++;
          targetAuthHeaders.add(
            request.headers.value(HttpHeaders.authorizationHeader),
          );
          request.response.statusCode = HttpStatus.ok;
          request.response.write('stolen-target-response');
          await request.response.close();
        });
        addTearDown(() => targetServer.close(force: true));

        final observedPrimaryAuthHeaders = <String?>[];
        final primaryServer = await _startServer((request) async {
          await request.drain<void>();
          observedPrimaryAuthHeaders.add(
            request.headers.value(HttpHeaders.authorizationHeader),
          );
          request.response.statusCode = HttpStatus.found;
          request.response.headers.set(
            HttpHeaders.locationHeader,
            'http://127.0.0.1:${targetServer.port}/exfiltrate',
          );
          await request.response.close();
        });
        addTearDown(() => primaryServer.close(force: true));

        const username = 'alice';
        const password = 'top-secret-webdav-password';
        final expectedAuth =
            'Basic ${base64Encode(utf8.encode('$username:$password'))}';

        final provider = WebDavSyncProvider(
          config: WebDavConfig(
            baseUrl: 'http://127.0.0.1:${primaryServer.port}/dav',
            username: username,
            password: password,
            remoteRootPath: 'InkNotes',
            allowInsecureHttp: true,
          ),
          receiveTimeout: const Duration(seconds: 5),
        );

        await expectLater(
          provider.downloadFile('notebooks/nb1/manifest.json'),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              allOf(contains('redirect'), contains('302')),
            ),
          ),
        );

        await expectLater(
          provider.listFiles(),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              allOf(contains('redirect'), contains('302')),
            ),
          ),
        );

        await expectLater(
          provider.uploadFile(
            'notebooks/nb1/page.ink',
            Uint8List.fromList(<int>[1, 2, 3, 4]),
          ),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              allOf(contains('redirect'), contains('302')),
            ),
          ),
        );

        await expectLater(
          provider.deleteFile('notebooks/nb1/page.ink'),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              allOf(contains('redirect'), contains('302')),
            ),
          ),
        );

        final conn = await provider.testConnection();
        expect(conn.ok, isFalse);
        expect(conn.message, contains('302'));

        // Primary server received Basic Auth, while redirect target was NEVER contacted.
        expect(observedPrimaryAuthHeaders, isNotEmpty);
        expect(observedPrimaryAuthHeaders, everyElement(expectedAuth));
        expect(targetRequestCount, 0);
        expect(targetAuthHeaders, isEmpty);
      },
    );

    test(
      'refuses HTTP 301 and 307 redirects across GET and MKCOL without contacting target',
      () async {
        var targetHits = 0;
        final targetServer = await _startServer((request) async {
          await request.drain<void>();
          targetHits++;
          request.response.statusCode = HttpStatus.ok;
          await request.response.close();
        });
        addTearDown(() => targetServer.close(force: true));

        var redirectStatus = HttpStatus.movedPermanently;
        final primaryServer = await _startServer((request) async {
          await request.drain<void>();
          request.response.statusCode = redirectStatus;
          request.response.headers.set(
            HttpHeaders.locationHeader,
            'http://127.0.0.1:${targetServer.port}/redirected',
          );
          await request.response.close();
        });
        addTearDown(() => primaryServer.close(force: true));

        final provider = WebDavSyncProvider(
          config: WebDavConfig(
            baseUrl: 'http://127.0.0.1:${primaryServer.port}/dav',
            username: 'bob',
            password: 'secret',
            remoteRootPath: 'InkNotes',
            allowInsecureHttp: true,
          ),
          receiveTimeout: const Duration(seconds: 5),
        );

        // 301 on upload (hits MKCOL first) and download must be refused.
        await expectLater(
          provider.uploadFile(
            'notebooks/nb1/p1.ink',
            Uint8List.fromList(<int>[9, 8, 7]),
          ),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('301'),
            ),
          ),
        );
        await expectLater(
          provider.downloadFile('notebooks/nb1/p1.ink'),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('301'),
            ),
          ),
        );

        // 307 Temporary Redirect must also be refused.
        redirectStatus = HttpStatus.temporaryRedirect;
        await expectLater(
          provider.downloadFile('notebooks/nb1/p1.ink'),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('307'),
            ),
          ),
        );

        expect(targetHits, 0);
      },
    );
  });
}
