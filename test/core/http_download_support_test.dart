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
}
