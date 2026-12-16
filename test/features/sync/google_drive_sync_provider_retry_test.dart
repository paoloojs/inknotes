import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ink_notes/features/sync/data/google_drive_oauth_client.dart';
import 'package:ink_notes/features/sync/data/google_drive_sync_provider.dart';

final class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _values = <String, List<String>>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = <String>['$value'];
  }

  @override
  String? value(String name) {
    final list = _values[name.toLowerCase()];
    if (list == null || list.isEmpty) return null;
    return list.first;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeHttpClientResponse({
    required this.statusCode,
    List<int> body = const <int>[],
    Map<String, String> headers = const <String, String>{},
    this.streamError,
  })  : _body = Uint8List.fromList(body),
        headers = _FakeHttpHeaders() {
    for (final entry in headers.entries) {
      this.headers.set(entry.key, entry.value);
    }
  }

  @override
  final int statusCode;

  @override
  final HttpHeaders headers;

  final Uint8List _body;
  final Object? streamError;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final controller = StreamController<List<int>>();
    if (streamError != null) {
      controller.addError(streamError!);
    } else if (_body.isNotEmpty) {
      controller.add(_body);
    }
    unawaited(controller.close());
    return controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this._onClose);

  final Future<HttpClientResponse> Function() _onClose;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  int contentLength = -1;

  @override
  void add(List<int> data) {}

  @override
  Future<HttpClientResponse> close() => _onClose();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

typedef _ScriptedRequestHandler = Future<HttpClientResponse> Function(
  int attempt,
  String method,
  Uri url,
);

final class _ScriptedHttpClient implements HttpClient {
  _ScriptedHttpClient(this._handler);

  final _ScriptedRequestHandler _handler;
  int attempts = 0;
  final List<String> methods = <String>[];
  final List<Uri> urls = <Uri>[];

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    attempts++;
    methods.add(method);
    urls.add(url);
    final currentAttempt = attempts;
    return _FakeHttpClientRequest(() => _handler(currentAttempt, method, url));
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

GoogleDriveTokens _validTokens() => GoogleDriveTokens(
      accessToken: 'test-access-token',
      expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
      scope: GoogleDriveScope.appDataFolder,
    );

_FakeHttpClientResponse _jsonOk(Map<String, Object?> payload) =>
    _FakeHttpClientResponse(
      statusCode: HttpStatus.ok,
      body: utf8.encode(jsonEncode(payload)),
    );

void main() {
  group('GoogleDriveSyncProvider transient HttpException retry resilience', () {
    test(
      'retries HttpException("Software caused connection abort") on first GET /drive/v3/files attempt and succeeds on second',
      () async {
        final recordedDelays = <Duration>[];
        final client = _ScriptedHttpClient((attempt, method, url) async {
          if (attempt == 1) {
            throw const HttpException('Software caused connection abort');
          }
          return _jsonOk(<String, Object?>{
            'files': <Map<String, Object?>>[
              <String, Object?>{
                'id': 'file-1',
                'name': 'sync_tombstones.json',
                'size': '42',
                'modifiedTime': '2026-03-15T10:00:00Z',
                'md5Checksum': 'abc123',
                'appProperties': <String, String>{
                  'inknotesPath': 'sync_tombstones.json',
                },
              },
            ],
          });
        });

        final provider = GoogleDriveSyncProvider(
          config: const GoogleDriveConfig(),
          tokens: _validTokens(),
          httpClient: client,
          maxRetries: 3,
          initialBackoff: const Duration(milliseconds: 500),
          delayFn: (d) async => recordedDelays.add(d),
        );

        final files = await provider.listFiles();

        expect(client.attempts, equals(2));
        expect(client.methods, equals(<String>['GET', 'GET']));
        expect(recordedDelays, equals(<Duration>[const Duration(milliseconds: 500)]));
        expect(files, hasLength(1));
        expect(files.single.relativePath, equals('sync_tombstones.json'));
        expect(files.single.sizeBytes, equals(42));
      },
    );

    test(
      'throws HttpException after exhausting maxRetries with exponential backoff',
      () async {
        final recordedDelays = <Duration>[];
        final client = _ScriptedHttpClient((attempt, method, url) async {
          throw const HttpException('Software caused connection abort');
        });

        final provider = GoogleDriveSyncProvider(
          config: const GoogleDriveConfig(),
          tokens: _validTokens(),
          httpClient: client,
          maxRetries: 3,
          initialBackoff: const Duration(milliseconds: 500),
          maxBackoff: const Duration(seconds: 30),
          delayFn: (d) async => recordedDelays.add(d),
        );

        await expectLater(
          provider.listFiles(),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              contains('Software caused connection abort'),
            ),
          ),
        );

        // 1 initial attempt + 3 retries = 4 total attempts.
        expect(client.attempts, equals(4));
        expect(
          recordedDelays,
          equals(const <Duration>[
            Duration(milliseconds: 500),
            Duration(milliseconds: 1000),
            Duration(milliseconds: 2000),
          ]),
        );
      },
    );

    test(
      'retries transient connection drops mid-stream on idempotent downloadFile (tombstone/payload read)',
      () async {
        final recordedDelays = <Duration>[];
        var mediaAttempts = 0;
        final expectedBytes = utf8.encode('{"tombstones":[]}');

        final client = _ScriptedHttpClient((attempt, method, url) async {
          if (url.queryParameters['alt'] == 'media') {
            mediaAttempts++;
            if (mediaAttempts == 1) {
              return _FakeHttpClientResponse(
                statusCode: HttpStatus.ok,
                streamError: const HttpException(
                  'Software caused connection abort',
                ),
              );
            }
            return _FakeHttpClientResponse(
              statusCode: HttpStatus.ok,
              body: expectedBytes,
            );
          }

          // First metadata lookup GET /drive/v3/files
          if (attempt == 1) {
            throw const HttpException('Connection closed before full header was received');
          }
          return _jsonOk(<String, Object?>{
            'files': <Map<String, Object?>>[
              <String, Object?>{
                'id': 'tombstone-file-id',
                'name': 'sync_tombstones.json',
                'appProperties': <String, String>{
                  'inknotesPath': 'sync_tombstones.json',
                },
              },
            ],
          });
        });

        final provider = GoogleDriveSyncProvider(
          config: const GoogleDriveConfig(),
          tokens: _validTokens(),
          httpClient: client,
          maxRetries: 3,
          initialBackoff: const Duration(milliseconds: 250),
          delayFn: (d) async => recordedDelays.add(d),
        );

        final downloaded = await provider.downloadFile('sync_tombstones.json');

        expect(downloaded, equals(Uint8List.fromList(expectedBytes)));
        expect(client.attempts, equals(4));
        expect(mediaAttempts, equals(2));
        expect(
          recordedDelays,
          equals(const <Duration>[
            Duration(milliseconds: 250),
            Duration(milliseconds: 250),
          ]),
        );
      },
    );

    test(
      'retries connection reset, broken pipe, and HandshakeException on idempotent reads',
      () async {
        final transientErrors = <Exception>[
          const HttpException('Connection reset by peer'),
          const HttpException('Write failed: Broken pipe'),
          const HandshakeException('Connection terminated during handshake'),
        ];

        for (final error in transientErrors) {
          final recordedDelays = <Duration>[];
          final client = _ScriptedHttpClient((attempt, method, url) async {
            if (attempt == 1) {
              throw error;
            }
            return _jsonOk(const <String, Object?>{'files': <Object>[]});
          });

          final provider = GoogleDriveSyncProvider(
            config: const GoogleDriveConfig(),
            tokens: _validTokens(),
            httpClient: client,
            maxRetries: 2,
            initialBackoff: const Duration(milliseconds: 100),
            delayFn: (d) async => recordedDelays.add(d),
          );

          final files = await provider.listFiles();
          expect(files, isEmpty, reason: 'Failed to recover from $error');
          expect(client.attempts, equals(2), reason: 'Expected retry for $error');
          expect(recordedDelays, hasLength(1), reason: 'Expected backoff for $error');
        }
      },
    );

    test(
      'does not retry non-transient HttpException or definitive 4xx status codes (400, 401, 403, 404)',
      () async {
        // Non-transient HttpException fails immediately without retry.
        final nonTransientDelays = <Duration>[];
        final nonTransientClient =
            _ScriptedHttpClient((attempt, method, url) async {
          throw const HttpException('Invalid HTTP response header');
        });
        final nonTransientProvider = GoogleDriveSyncProvider(
          config: const GoogleDriveConfig(),
          tokens: _validTokens(),
          httpClient: nonTransientClient,
          maxRetries: 3,
          delayFn: (d) async => nonTransientDelays.add(d),
        );

        await expectLater(
          nonTransientProvider.listFiles(),
          throwsA(isA<HttpException>()),
        );
        expect(nonTransientClient.attempts, equals(1));
        expect(nonTransientDelays, isEmpty);

        // Definitive 4xx responses must not be retried.
        for (final statusCode in const <int>[
          HttpStatus.badRequest,
          HttpStatus.unauthorized,
          HttpStatus.forbidden,
          HttpStatus.notFound,
        ]) {
          final delays = <Duration>[];
          final client = _ScriptedHttpClient((attempt, method, url) async {
            return _FakeHttpClientResponse(
              statusCode: statusCode,
              body: utf8.encode('{"error":{"message":"permanent error"}}'),
            );
          });
          final provider = GoogleDriveSyncProvider(
            config: const GoogleDriveConfig(),
            tokens: _validTokens(),
            httpClient: client,
            maxRetries: 3,
            delayFn: (d) async => delays.add(d),
          );

          await expectLater(
            provider.listFiles(),
            throwsA(isA<HttpException>()),
            reason: 'HTTP $statusCode should throw without retry',
          );
          expect(
            client.attempts,
            equals(1),
            reason: 'HTTP $statusCode must not be retried',
          );
          expect(
            delays,
            isEmpty,
            reason: 'HTTP $statusCode must not incur backoff delay',
          );
        }
      },
    );
  });
}
