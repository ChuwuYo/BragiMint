import 'dart:convert';

import 'package:bragimint/constants.dart';
import 'package:bragimint/services/github_release_support.dart';
import 'package:bragimint/services/http_download_support.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _FakeHttpClient extends http.BaseClient {
  _FakeHttpClient(this._handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  _handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _handler(request);
}

void main() {
  bool isTrusted(Uri uri) => HttpDownloadSupport.isTrustedHttpsUri(
    uri,
    AppConstants.trustedUpdateDownloadHostSuffixes,
  );
  final fallbackHtml = Uri.parse(AppConstants.githubReleasesLatestPageUrl);

  test('sanitizeAssetFileName rejects traversal and invalid names', () {
    expect(GitHubReleaseSupport.sanitizeAssetFileName(''), isNull);
    expect(GitHubReleaseSupport.sanitizeAssetFileName('.'), isNull);
    expect(GitHubReleaseSupport.sanitizeAssetFileName('..'), isNull);
    expect(GitHubReleaseSupport.sanitizeAssetFileName('../evil.zip'), isNull);
    expect(GitHubReleaseSupport.sanitizeAssetFileName('a/b.zip'), isNull);
    expect(GitHubReleaseSupport.sanitizeAssetFileName(r'a\b.zip'), isNull);
    expect(GitHubReleaseSupport.sanitizeAssetFileName('bad:name.zip'), isNull);
    expect(
      GitHubReleaseSupport.sanitizeAssetFileName(
        'ffmpeg-9.1-essentials_build.zip',
      ),
      'ffmpeg-9.1-essentials_build.zip',
    );
  });

  test('parseReleaseJson filters unsafe assets and extracts sha256 digest', () {
    final digest = 'a' * 64;
    final parsed = GitHubReleaseSupport.parseReleaseJson(
      {
        'tag_name': '9.1',
        'html_url': 'https://evil.example/release',
        'body': 'notes',
        'assets': [
          {
            'name': 'ffmpeg-9.1-essentials_build.zip',
            'state': 'uploaded',
            'size': 1234,
            'digest': 'sha256:${digest.toUpperCase()}',
            'browser_download_url':
                'https://github.com/GyanD/codexffmpeg/releases/download/9.1/ffmpeg-9.1-essentials_build.zip',
          },
          {
            'name': '../evil.zip',
            'state': 'uploaded',
            'size': 100,
            'browser_download_url':
                'https://github.com/GyanD/codexffmpeg/releases/download/9.1/evil.zip',
          },
          {
            'name': 'untrusted.zip',
            'state': 'uploaded',
            'size': 100,
            'browser_download_url': 'https://evil.example/untrusted.zip',
          },
          {
            'name': 'starter.zip',
            'state': 'starter',
            'size': 100,
            'browser_download_url':
                'https://github.com/GyanD/codexffmpeg/releases/download/9.1/starter.zip',
          },
          {
            'name': 'empty.zip',
            'state': 'uploaded',
            'size': 0,
            'browser_download_url':
                'https://github.com/GyanD/codexffmpeg/releases/download/9.1/empty.zip',
          },
        ],
      },
      fallbackHtmlUrl: fallbackHtml,
      isTrustedUri: isTrusted,
    );

    expect(parsed, isNotNull);
    expect(parsed!.tagName, '9.1');
    expect(parsed.htmlUrl, fallbackHtml);
    expect(parsed.assets, hasLength(1));
    expect(parsed.assets.first.name, 'ffmpeg-9.1-essentials_build.zip');
    expect(parsed.assets.first.sha256, digest);
    expect(parsed.assets.first.hasSha256, isTrue);

    expect(
      GitHubReleaseSupport.parseReleaseJson(
        {'draft': true, 'tag_name': '9.1'},
        fallbackHtmlUrl: fallbackHtml,
        isTrustedUri: isTrusted,
      ),
      isNull,
    );
  });

  test('fetchLatestRelease sends GitHub headers and maps errors', () async {
    Map<String, String>? seenHeaders;
    final okClient = _FakeHttpClient((req) async {
      seenHeaders = req.headers;
      return http.StreamedResponse(
        Stream.value(utf8.encode('{"tag_name":"9.1","assets":[]}')),
        200,
      );
    });

    final release = await GitHubReleaseSupport.fetchLatestRelease(
      client: okClient,
      apiUri: Uri.parse(AppConstants.ffmpegWindowsGithubReleaseApiUrl),
      fallbackHtmlUrl: fallbackHtml,
      isTrustedUri: isTrusted,
      timeout: const Duration(seconds: 5),
    );
    expect(release?.tagName, '9.1');
    expect(seenHeaders?['Accept'], AppConstants.githubApiAcceptHeader);
    expect(
      seenHeaders?['X-GitHub-Api-Version'],
      AppConstants.githubApiVersionHeader,
    );
    expect(seenHeaders?['User-Agent'], AppConstants.appUserAgent);

    final rateLimited = _FakeHttpClient(
      (_) async => http.StreamedResponse(
        const Stream.empty(),
        403,
        headers: {'x-ratelimit-remaining': '0'},
      ),
    );
    await expectLater(
      GitHubReleaseSupport.fetchLatestRelease(
        client: rateLimited,
        apiUri: Uri.parse(AppConstants.ffmpegWindowsGithubReleaseApiUrl),
        fallbackHtmlUrl: fallbackHtml,
        isTrustedUri: isTrusted,
        timeout: const Duration(seconds: 5),
      ),
      throwsA(
        isA<DownloadException>().having(
          (e) => e.kind,
          'kind',
          DownloadErrorKind.rateLimited,
        ),
      ),
    );

    final badJson = _FakeHttpClient(
      (_) async =>
          http.StreamedResponse(Stream.value(utf8.encode('not json')), 200),
    );
    expect(
      await GitHubReleaseSupport.fetchLatestRelease(
        client: badJson,
        apiUri: Uri.parse(AppConstants.ffmpegWindowsGithubReleaseApiUrl),
        fallbackHtmlUrl: fallbackHtml,
        isTrustedUri: isTrusted,
        timeout: const Duration(seconds: 5),
      ),
      isNull,
    );

    final cancelled = CancelToken()..cancel();
    await expectLater(
      GitHubReleaseSupport.fetchLatestRelease(
        client: _FakeHttpClient((_) async => throw StateError('unexpected')),
        apiUri: Uri.parse(AppConstants.ffmpegWindowsGithubReleaseApiUrl),
        fallbackHtmlUrl: fallbackHtml,
        isTrustedUri: isTrusted,
        timeout: const Duration(seconds: 5),
        cancelToken: cancelled,
      ),
      throwsA(
        isA<DownloadException>().having(
          (e) => e.kind,
          'kind',
          DownloadErrorKind.cancelled,
        ),
      ),
    );
  });
}
