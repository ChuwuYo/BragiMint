import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bragimint/services/http_download_support.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

class _FakeHttpClient extends http.BaseClient {
  _FakeHttpClient(this._handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  _handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _handler(request);
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('bragimint_http_dl_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('isTrustedHttpsUri enforces https, no userInfo, and host suffixes', () {
    const allowed = ['gyan.dev', 'github.com'];
    expect(
      HttpDownloadSupport.isTrustedHttpsUri(
        Uri.parse('https://www.gyan.dev/ffmpeg/a.zip'),
        allowed,
      ),
      isTrue,
    );
    expect(
      HttpDownloadSupport.isTrustedHttpsUri(
        Uri.parse('https://github.com/a/b'),
        allowed,
      ),
      isTrue,
    );
    expect(
      HttpDownloadSupport.isTrustedHttpsUri(
        Uri.parse('http://www.gyan.dev/ffmpeg/a.zip'),
        allowed,
      ),
      isFalse,
    );
    expect(
      HttpDownloadSupport.isTrustedHttpsUri(
        Uri.parse('https://user:pass@www.gyan.dev/ffmpeg/a.zip'),
        allowed,
      ),
      isFalse,
    );
    expect(
      HttpDownloadSupport.isTrustedHttpsUri(
        Uri.parse('https://evil-gyan.dev/ffmpeg/a.zip'),
        allowed,
      ),
      isFalse,
    );
  });

  test('parseSha256Text supports bare hex and sha256sum format', () {
    final hash = sha256.convert(utf8.encode('hello')).toString();
    expect(HttpDownloadSupport.parseSha256Text(hash), hash);
    expect(
      HttpDownloadSupport.parseSha256Text('\n  ${hash.toUpperCase()}  a.zip\n'),
      hash,
    );
    expect(HttpDownloadSupport.parseSha256Text('not-a-hash'), isNull);
  });

  test(
    'downloadToFile streams, reports progress, and verifies SHA-256',
    () async {
      final payload = utf8.encode('hello ffmpeg payload');
      final expectedSha = sha256.convert(payload).toString();
      final progressEvents = <(int, int)>[];
      var verified = false;

      final client = _FakeHttpClient((_) async {
        return http.StreamedResponse(
          Stream.fromIterable([payload.sublist(0, 6), payload.sublist(6)]),
          200,
          contentLength: payload.length,
        );
      });

      final target = p.join(tempDir.path, 'out.zip');
      await HttpDownloadSupport.downloadToFile(
        client: client,
        uri: Uri.parse('https://www.gyan.dev/out.zip'),
        targetPath: target,
        maxBytes: 1024,
        timeout: const Duration(seconds: 5),
        isTrustedUri: (u) =>
            HttpDownloadSupport.isTrustedHttpsUri(u, const ['gyan.dev']),
        expectedSha256: expectedSha,
        onProgress: (r, t) => progressEvents.add((r, t)),
        onVerifying: () => verified = true,
      );

      expect(verified, isTrue);
      expect(progressEvents.last, (payload.length, payload.length));
      expect(File(target).readAsBytesSync(), payload);
    },
  );

  test(
    'downloadToFile rejects checksum mismatch and removes part file',
    () async {
      final payload = utf8.encode('corrupt data');
      final wrongSha = sha256.convert(utf8.encode('expected')).toString();
      final client = _FakeHttpClient(
        (_) async => http.StreamedResponse(
          Stream.value(payload),
          200,
          contentLength: payload.length,
        ),
      );
      final target = p.join(tempDir.path, 'bad.zip');

      await expectLater(
        HttpDownloadSupport.downloadToFile(
          client: client,
          uri: Uri.parse('https://www.gyan.dev/bad.zip'),
          targetPath: target,
          maxBytes: 1024,
          timeout: const Duration(seconds: 5),
          isTrustedUri: (_) => true,
          expectedSha256: wrongSha,
        ),
        throwsA(
          isA<DownloadException>().having(
            (e) => e.kind,
            'kind',
            DownloadErrorKind.checksumMismatch,
          ),
        ),
      );
      expect(File(target).existsSync(), isFalse);
      expect(File('$target.part').existsSync(), isFalse);
    },
  );

  test('downloadToFile aborts on cancelToken', () async {
    final controller = StreamController<List<int>>.broadcast();
    final opened = Completer<void>();
    final token = CancelToken();
    final client = _FakeHttpClient((_) async {
      if (!opened.isCompleted) opened.complete();
      return http.StreamedResponse(controller.stream, 200);
    });
    final target = p.join(tempDir.path, 'cancel.zip');

    final future = HttpDownloadSupport.downloadToFile(
      client: client,
      uri: Uri.parse('https://www.gyan.dev/cancel.zip'),
      targetPath: target,
      maxBytes: 1024,
      timeout: const Duration(seconds: 5),
      isTrustedUri: (_) => true,
      cancelToken: token,
    );
    await opened.future;
    await Future<void>.delayed(Duration.zero);
    token.cancel();

    await expectLater(
      future,
      throwsA(
        isA<DownloadException>().having(
          (e) => e.kind,
          'kind',
          DownloadErrorKind.cancelled,
        ),
      ),
    );
    await controller.close();
    expect(File(target).existsSync(), isFalse);
  });

  test('downloadToFile enforces maxBytes limit', () async {
    final client = _FakeHttpClient(
      (_) async => http.StreamedResponse(
        Stream.value(List<int>.filled(64, 1)),
        200,
        contentLength: 64,
      ),
    );
    final target = p.join(tempDir.path, 'big.zip');

    await expectLater(
      HttpDownloadSupport.downloadToFile(
        client: client,
        uri: Uri.parse('https://www.gyan.dev/big.zip'),
        targetPath: target,
        maxBytes: 32,
        timeout: const Duration(seconds: 5),
        isTrustedUri: (_) => true,
      ),
      throwsA(
        isA<DownloadException>().having(
          (e) => e.kind,
          'kind',
          DownloadErrorKind.tooLarge,
        ),
      ),
    );
  });

  test('parseContentRange and extractRangeValidator follow RFC 9110', () {
    expect(HttpDownloadSupport.parseContentRange('bytes 10-19/100'), (
      start: 10,
      end: 19,
      total: 100,
    ));
    expect(HttpDownloadSupport.parseContentRange('bytes 20-19/100'), isNull);
    expect(HttpDownloadSupport.parseContentRange('bytes 10-100/100'), isNull);
    expect(HttpDownloadSupport.parseContentRange('bytes */100'), isNull);

    expect(
      HttpDownloadSupport.extractRangeValidator({
        'etag': '"abc123"',
        'last-modified': 'Fri, 20 Nov 2026 05:03:03 GMT',
      }),
      '"abc123"',
    );
    expect(
      HttpDownloadSupport.extractRangeValidator({
        'etag': 'W/"weak"',
        'last-modified': 'Fri, 20 Nov 2026 05:03:03 GMT',
      }),
      'Fri, 20 Nov 2026 05:03:03 GMT',
    );
    expect(
      HttpDownloadSupport.extractRangeValidator({'etag': 'W/"w"'}),
      isNull,
    );
  });

  test(
    'downloadToFile resumes with Range/If-Range after mid-stream drop',
    () async {
      final payload = utf8.encode('0123456789abcdefghij');
      final sha = sha256.convert(payload).toString();
      var attempts = 0;
      Map<String, String>? resumeHeaders;

      final client = _FakeHttpClient((req) async {
        attempts++;
        if (attempts == 1) {
          final stream = Stream<List<int>>.multi((controller) {
            controller.add(payload.sublist(0, 8));
            controller.addError(const SocketException('reset'));
          });
          return http.StreamedResponse(
            stream,
            200,
            contentLength: payload.length,
            headers: {'etag': '"v1"', 'accept-ranges': 'bytes'},
          );
        }
        resumeHeaders = Map<String, String>.of(req.headers);
        return http.StreamedResponse(
          Stream.value(payload.sublist(8)),
          206,
          contentLength: payload.length - 8,
          headers: {
            'content-range': 'bytes 8-${payload.length - 1}/${payload.length}',
          },
        );
      });

      final target = p.join(tempDir.path, 'resumed.zip');
      await HttpDownloadSupport.downloadToFile(
        client: client,
        uri: Uri.parse('https://www.gyan.dev/resumed.zip'),
        targetPath: target,
        maxBytes: 1024,
        timeout: const Duration(seconds: 5),
        isTrustedUri: (_) => true,
        expectedSha256: sha,
        delay: (_) async {},
      );

      expect(attempts, 2);
      expect(resumeHeaders?['Range'], 'bytes=8-');
      expect(resumeHeaders?['If-Range'], '"v1"');
      expect(File(target).readAsBytesSync(), payload);
    },
  );

  test('downloadToFile recovers from idle stall timeout via resume', () async {
    final payload = utf8.encode('stalled-then-resumed');
    final stallController = StreamController<List<int>>();
    addTearDown(stallController.close);
    var attempts = 0;
    Map<String, String>? resumeHeaders;

    final client = _FakeHttpClient((req) async {
      attempts++;
      if (attempts == 1) {
        stallController.add(payload.sublist(0, 7));
        return http.StreamedResponse(
          stallController.stream,
          200,
          contentLength: payload.length,
          headers: {'etag': '"stall-v1"'},
        );
      }
      resumeHeaders = Map<String, String>.of(req.headers);
      return http.StreamedResponse(
        Stream.value(payload.sublist(7)),
        206,
        contentLength: payload.length - 7,
        headers: {
          'content-range': 'bytes 7-${payload.length - 1}/${payload.length}',
        },
      );
    });

    final target = p.join(tempDir.path, 'stall.zip');
    await HttpDownloadSupport.downloadToFile(
      client: client,
      uri: Uri.parse('https://www.gyan.dev/stall.zip'),
      targetPath: target,
      maxBytes: 1024,
      timeout: const Duration(seconds: 5),
      idleTimeout: const Duration(milliseconds: 40),
      isTrustedUri: (_) => true,
      delay: (_) async {},
    );

    expect(attempts, 2);
    expect(resumeHeaders?['Range'], 'bytes=7-');
    expect(File(target).readAsBytesSync(), payload);
  });

  test('downloadToFile restarts cleanly on 200 OK during resume', () async {
    final payload = utf8.encode('fresh-complete-body');
    var attempts = 0;

    final client = _FakeHttpClient((req) async {
      attempts++;
      if (attempts == 1) {
        final stream = Stream<List<int>>.multi((controller) {
          controller.add(utf8.encode('stale-'));
          controller.addError(const SocketException('dropped'));
        });
        return http.StreamedResponse(
          stream,
          200,
          contentLength: 100,
          headers: {'etag': '"old"'},
        );
      }
      expect(req.headers['Range'], 'bytes=6-');
      return http.StreamedResponse(
        Stream.value(payload),
        200,
        contentLength: payload.length,
        headers: {'etag': '"new"'},
      );
    });

    final target = p.join(tempDir.path, 'restart200.zip');
    await HttpDownloadSupport.downloadToFile(
      client: client,
      uri: Uri.parse('https://www.gyan.dev/restart200.zip'),
      targetPath: target,
      maxBytes: 1024,
      timeout: const Duration(seconds: 5),
      isTrustedUri: (_) => true,
      delay: (_) async {},
    );

    expect(attempts, 2);
    expect(File(target).readAsBytesSync(), payload);
  });

  test(
    'downloadToFile restarts cleanly on 416 Range Not Satisfiable',
    () async {
      final payload = utf8.encode('full-after-416');
      var attempts = 0;

      final client = _FakeHttpClient((req) async {
        attempts++;
        if (attempts == 1) {
          final stream = Stream<List<int>>.multi((controller) {
            controller.add(payload.sublist(0, 5));
            controller.addError(const SocketException('dropped'));
          });
          return http.StreamedResponse(
            stream,
            200,
            contentLength: payload.length,
            headers: {'etag': '"v416"'},
          );
        }
        if (attempts == 2) {
          return http.StreamedResponse(const Stream.empty(), 416);
        }
        expect(req.headers.containsKey('Range'), isFalse);
        return http.StreamedResponse(
          Stream.value(payload),
          200,
          contentLength: payload.length,
        );
      });

      final target = p.join(tempDir.path, 'r416.zip');
      await HttpDownloadSupport.downloadToFile(
        client: client,
        uri: Uri.parse('https://www.gyan.dev/r416.zip'),
        targetPath: target,
        maxBytes: 1024,
        timeout: const Duration(seconds: 5),
        isTrustedUri: (_) => true,
        delay: (_) async {},
      );

      expect(attempts, 3);
      expect(File(target).readAsBytesSync(), payload);
    },
  );

  test(
    'downloadToFile cancels during retry backoff without retrying',
    () async {
      final token = CancelToken();
      var attempts = 0;
      final client = _FakeHttpClient((_) async {
        attempts++;
        return http.StreamedResponse(const Stream.empty(), 503);
      });

      final target = p.join(tempDir.path, 'backoff_cancel.zip');
      await expectLater(
        HttpDownloadSupport.downloadToFile(
          client: client,
          uri: Uri.parse('https://www.gyan.dev/backoff.zip'),
          targetPath: target,
          maxBytes: 1024,
          timeout: const Duration(seconds: 5),
          isTrustedUri: (_) => true,
          cancelToken: token,
          delay: (_) async {
            token.cancel();
            await Future<void>.delayed(const Duration(seconds: 5));
          },
        ),
        throwsA(
          isA<DownloadException>().having(
            (e) => e.kind,
            'kind',
            DownloadErrorKind.cancelled,
          ),
        ),
      );
      expect(attempts, 1);
    },
  );

  test('downloadToFile does not retry non-retryable 404 or 429', () async {
    for (final status in [404, 429]) {
      var attempts = 0;
      final client = _FakeHttpClient((_) async {
        attempts++;
        return http.StreamedResponse(const Stream.empty(), status);
      });
      await expectLater(
        HttpDownloadSupport.downloadToFile(
          client: client,
          uri: Uri.parse('https://www.gyan.dev/fail-$status.zip'),
          targetPath: p.join(tempDir.path, 'fail-$status.zip'),
          maxBytes: 1024,
          timeout: const Duration(seconds: 5),
          isTrustedUri: (_) => true,
          delay: (_) async {},
        ),
        throwsA(isA<DownloadException>()),
      );
      expect(attempts, 1);
    }
  });

  test(
    'downloadToFile fails fast on connectTimeout before overall timeout',
    () async {
      var attempts = 0;
      final sw = Stopwatch()..start();
      final client = _FakeHttpClient((_) async {
        attempts++;
        return Completer<http.StreamedResponse>().future;
      });

      await expectLater(
        HttpDownloadSupport.downloadToFile(
          client: client,
          uri: Uri.parse('https://github.com/hung.zip'),
          targetPath: p.join(tempDir.path, 'hung.zip'),
          maxBytes: 1024,
          timeout: const Duration(seconds: 5),
          connectTimeout: const Duration(milliseconds: 40),
          retryInitialConnection: false,
          isTrustedUri: (_) => true,
          delay: (_) async {},
        ),
        throwsA(
          isA<DownloadException>().having(
            (e) => e.kind,
            'kind',
            DownloadErrorKind.timeout,
          ),
        ),
      );
      sw.stop();
      expect(attempts, 1);
      expect(sw.elapsedMilliseconds, lessThan(500));
    },
  );

  test(
    'downloadToFile skips initial retries when retryInitialConnection is false but still resumes after receiving bytes',
    () async {
      var initialAttempts = 0;
      final failClient = _FakeHttpClient((_) async {
        initialAttempts++;
        return http.StreamedResponse(const Stream.empty(), 503);
      });

      await expectLater(
        HttpDownloadSupport.downloadToFile(
          client: failClient,
          uri: Uri.parse('https://github.com/fail503.zip'),
          targetPath: p.join(tempDir.path, 'fail503.zip'),
          maxBytes: 1024,
          timeout: const Duration(seconds: 5),
          retryInitialConnection: false,
          isTrustedUri: (_) => true,
          delay: (_) async {},
        ),
        throwsA(
          isA<DownloadException>().having(
            (e) => e.kind,
            'kind',
            DownloadErrorKind.network,
          ),
        ),
      );
      expect(initialAttempts, 1);

      final payload = utf8.encode('0123456789abcdef');
      var resumeAttempts = 0;
      final resumeClient = _FakeHttpClient((req) async {
        resumeAttempts++;
        if (resumeAttempts == 1) {
          final stream = Stream<List<int>>.multi((controller) {
            controller.add(payload.sublist(0, 8));
            controller.addError(const SocketException('dropped'));
          });
          return http.StreamedResponse(
            stream,
            200,
            contentLength: payload.length,
            headers: {'etag': '"v-resume"'},
          );
        }
        return http.StreamedResponse(
          Stream.value(payload.sublist(8)),
          206,
          contentLength: payload.length - 8,
          headers: {
            'content-range': 'bytes 8-${payload.length - 1}/${payload.length}',
          },
        );
      });

      final target = p.join(tempDir.path, 'resume_after_bytes.zip');
      await HttpDownloadSupport.downloadToFile(
        client: resumeClient,
        uri: Uri.parse('https://github.com/resume.zip'),
        targetPath: target,
        maxBytes: 1024,
        timeout: const Duration(seconds: 5),
        retryInitialConnection: false,
        isTrustedUri: (_) => true,
        delay: (_) async {},
      );
      expect(resumeAttempts, 2);
      expect(File(target).readAsBytesSync(), payload);
    },
  );

  test(
    'aborts timed-out AbortableRequest before retrying next attempt',
    () async {
      var attempts = 0;
      var firstAborted = false;
      final payload = utf8.encode('ok-after-timeout');
      final client = _FakeHttpClient((req) async {
        attempts++;
        if (attempts == 1) {
          expect(req, isA<http.AbortableRequest>());
          final abortable = req as http.AbortableRequest;
          unawaited(
            abortable.abortTrigger!.then((_) {
              firstAborted = true;
            }),
          );
          await abortable.abortTrigger;
          throw http.RequestAbortedException(req.url);
        }
        return http.StreamedResponse(
          Stream.value(payload),
          200,
          contentLength: payload.length,
        );
      });

      final target = p.join(tempDir.path, 'abort_retry.zip');
      await HttpDownloadSupport.downloadToFile(
        client: client,
        uri: Uri.parse('https://github.com/abort-retry.zip'),
        targetPath: target,
        maxBytes: 1024,
        timeout: const Duration(seconds: 5),
        connectTimeout: const Duration(milliseconds: 30),
        maxRetries: 2,
        isTrustedUri: (_) => true,
        delay: (_) async {},
      );
      expect(attempts, 2);
      expect(firstAborted, isTrue);
      expect(File(target).readAsBytesSync(), payload);
    },
  );
}
