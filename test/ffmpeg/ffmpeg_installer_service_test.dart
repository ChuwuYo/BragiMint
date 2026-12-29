import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bragimint/services/ffmpeg_installer_service.dart';
import 'package:bragimint/services/github_release_support.dart';
import 'package:bragimint/services/http_download_support.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../support/process_fakes.dart';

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
    tempDir = await Directory.systemTemp.createTemp('bragimint_ff_inst_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('findArchiveBinaryEntries', () {
    test('picks bin entries and ignores traversal or backslash entries', () {
      final matched = FfmpegInstallerService.findArchiveBinaryEntries([
        'ffmpeg-7.1/README.txt',
        '../evil/ffmpeg.exe',
        r'ffmpeg-7.1\bin\ffprobe.exe',
        'ffmpeg-7.1/bin/ffmpeg.exe',
        'ffmpeg-7.1/bin/ffprobe.exe',
      ], isWindows: true);

      expect(matched, isNotNull);
      expect(matched!.ffmpegEntry, 'ffmpeg-7.1/bin/ffmpeg.exe');
      expect(matched.ffprobeEntry, 'ffmpeg-7.1/bin/ffprobe.exe');
    });

    test('returns null when either binary is missing', () {
      expect(
        FfmpegInstallerService.findArchiveBinaryEntries([
          'ffmpeg-7.1/bin/ffmpeg.exe',
        ], isWindows: true),
        isNull,
      );
    });
  });

  test('detectLinuxInstallCommand prefers available package managers', () {
    expect(
      FfmpegInstallerService.detectLinuxInstallCommand(
        hasExecutable: (exe) => exe == '/usr/bin/pacman',
      ),
      'sudo pacman -S ffmpeg',
    );
    expect(
      FfmpegInstallerService.detectLinuxInstallCommand(
        hasExecutable: (_) => false,
        osReleaseContent: 'NAME="Fedora Linux"',
      ),
      'sudo dnf install ffmpeg',
    );
    expect(
      FfmpegInstallerService.detectLinuxInstallCommand(
        hasExecutable: (_) => false,
        osReleaseContent: 'ID=ubuntu',
      ),
      'sudo apt install ffmpeg',
    );
  });

  group('installWindowsBuild', () {
    String releaseJsonFor(String sha, int size) => jsonEncode({
      'tag_name': '9.1',
      'html_url': 'https://github.com/GyanD/codexffmpeg/releases/tag/9.1',
      'assets': [
        {
          'name': 'ffmpeg-9.1-essentials_build.zip',
          'state': 'uploaded',
          'size': size,
          'digest': 'sha256:$sha',
          'browser_download_url':
              'https://github.com/GyanD/codexffmpeg/releases/download/9.1/ffmpeg-9.1-essentials_build.zip',
        },
      ],
    });

    Future<FakeProcess> fakeTarAndValidate(
      String exe,
      List<String> args, {
      bool validBinary = true,
      bool tarSupportsXz = true,
    }) async {
      if (exe == 'tar.exe' && args.length == 1 && args.first == '--version') {
        return FakeProcess(
          exitCode: 0,
          stdoutBytes: utf8.encode(
            tarSupportsXz
                ? 'bsdtar 3.7.2 - libarchive 3.7.2 zlib/1.2.13 liblzma/5.4.5'
                : 'bsdtar 3.5.2 - libarchive 3.5.2 zlib/1.2.11',
          ),
        );
      }
      if (exe == 'tar.exe' && args.first == '-tf') {
        return FakeProcess(
          exitCode: 0,
          stdoutBytes: utf8.encode(
            'ffmpeg-9.1/bin/ffmpeg.exe\nffmpeg-9.1/bin/ffprobe.exe\n',
          ),
        );
      }
      if (exe == 'tar.exe' && args.first == '-xf') {
        expect(args.contains('--'), isTrue);
        final extractIdx = args.indexOf('-C');
        final extractRoot = args[extractIdx + 1];
        final binDir = Directory(p.join(extractRoot, 'ffmpeg-9.1', 'bin'))
          ..createSync(recursive: true);
        File(p.join(binDir.path, 'ffmpeg.exe')).writeAsStringSync('ff');
        File(p.join(binDir.path, 'ffprobe.exe')).writeAsStringSync('fp');
        return FakeProcess(exitCode: 0);
      }
      if (!validBinary) return FakeProcess(exitCode: 1);
      if (exe.endsWith('ffmpeg.exe')) {
        return FakeProcess(
          exitCode: 0,
          stdoutBytes: utf8.encode('ffmpeg version 9.1.0'),
        );
      }
      return FakeProcess(
        exitCode: 0,
        stdoutBytes: utf8.encode('ffprobe version 9.1.0'),
      );
    }

    test(
      'prefers GitHub Releases CDN primary, verifies, extracts, validates, and installs binaries',
      () async {
        final zipBytes = utf8.encode('fake-zip-archive');
        final sha = sha256.convert(zipBytes).toString();
        final stages = <FfmpegInstallStage>[];
        final requestedHosts = <String>[];

        final client = _FakeHttpClient((req) async {
          requestedHosts.add(req.url.host);
          if (req.url.host == 'api.github.com') {
            return http.StreamedResponse(
              Stream.value(utf8.encode(releaseJsonFor(sha, zipBytes.length))),
              200,
            );
          }
          return http.StreamedResponse(
            Stream.value(zipBytes),
            200,
            contentLength: zipBytes.length,
          );
        });

        final service = FfmpegInstallerService(
          client: client,
          isWindowsOverride: true,
          targetDirectoryOverride: tempDir.path,
          tarExecutableOverride: 'tar.exe',
          startProcess: fakeTarAndValidate,
        );
        addTearDown(service.dispose);

        final installed = await service.installWindowsBuild(
          onStage: stages.add,
        );

        expect(requestedHosts, ['api.github.com', 'github.com']);
        expect(requestedHosts, isNot(contains('www.gyan.dev')));
        expect(installed.ffmpegPath, p.join(tempDir.path, 'ffmpeg.exe'));
        expect(installed.ffprobePath, p.join(tempDir.path, 'ffprobe.exe'));
        expect(File(installed.ffmpegPath).existsSync(), isTrue);
        expect(File(installed.ffprobePath).existsSync(), isTrue);
        expect(stages, [
          FfmpegInstallStage.fetchingChecksum,
          FfmpegInstallStage.downloading,
          FfmpegInstallStage.verifyingChecksum,
          FfmpegInstallStage.extracting,
          FfmpegInstallStage.validating,
        ]);
      },
    );

    test('fails with checksumMismatch on tampered download', () async {
      final zipBytes = utf8.encode('tampered');
      final expectedSha = sha256.convert(utf8.encode('original')).toString();

      final client = _FakeHttpClient((req) async {
        if (req.url.host == 'api.github.com') {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(releaseJsonFor(expectedSha, zipBytes.length)),
            ),
            200,
          );
        }
        if (req.url.path.endsWith('.sha256')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode(expectedSha)),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.value(zipBytes),
          200,
          contentLength: zipBytes.length,
        );
      });

      final service = FfmpegInstallerService(
        client: client,
        isWindowsOverride: true,
        targetDirectoryOverride: tempDir.path,
        retryDelayOverride: (_) async {},
      );
      addTearDown(service.dispose);

      await expectLater(
        service.installWindowsBuild(),
        throwsA(
          isA<FfmpegInstallException>().having(
            (e) => e.kind,
            'kind',
            FfmpegInstallErrorKind.checksumMismatch,
          ),
        ),
      );
      expect(File(p.join(tempDir.path, 'ffmpeg.exe')).existsSync(), isFalse);
    });

    test(
      'fails with validationFailed when extracted binary is invalid',
      () async {
        final zipBytes = utf8.encode('fake-zip-archive');
        final sha = sha256.convert(zipBytes).toString();
        final client = _FakeHttpClient((req) async {
          if (req.url.host == 'api.github.com') {
            return http.StreamedResponse(
              Stream.value(utf8.encode(releaseJsonFor(sha, zipBytes.length))),
              200,
            );
          }
          return http.StreamedResponse(
            Stream.value(zipBytes),
            200,
            contentLength: zipBytes.length,
          );
        });

        final service = FfmpegInstallerService(
          client: client,
          isWindowsOverride: true,
          targetDirectoryOverride: tempDir.path,
          tarExecutableOverride: 'tar.exe',
          startProcess: (exe, args) =>
              fakeTarAndValidate(exe, args, validBinary: false),
        );
        addTearDown(service.dispose);

        await expectLater(
          service.installWindowsBuild(),
          throwsA(
            isA<FfmpegInstallException>().having(
              (e) => e.kind,
              'kind',
              FfmpegInstallErrorKind.validationFailed,
            ),
          ),
        );
        expect(File(p.join(tempDir.path, 'ffmpeg.exe')).existsSync(), isFalse);
      },
    );

    test('honors pre-cancelled token', () async {
      final token = CancelToken()..cancel();
      final service = FfmpegInstallerService(
        client: _FakeHttpClient((_) async => throw StateError('unexpected')),
        isWindowsOverride: true,
        targetDirectoryOverride: tempDir.path,
      );
      addTearDown(service.dispose);

      await expectLater(
        service.installWindowsBuild(cancelToken: token),
        throwsA(
          isA<FfmpegInstallException>().having(
            (e) => e.kind,
            'kind',
            FfmpegInstallErrorKind.cancelled,
          ),
        ),
      );
    });

    test('resolveWindowsEssentialsAsset picks essentials zip with sha256', () {
      final digest = 'b' * 64;
      final release = GitHubRelease(
        tagName: '9.1',
        htmlUrl: Uri.parse('https://github.com/GyanD/codexffmpeg/releases'),
        body: '',
        assets: [
          GitHubReleaseAsset(
            name: 'ffmpeg-9.1-full_build.zip',
            downloadUrl: Uri.parse(
              'https://github.com/GyanD/codexffmpeg/releases/download/9.1/ffmpeg-9.1-full_build.zip',
            ),
            size: 200,
            sha256: digest,
          ),
          GitHubReleaseAsset(
            name: 'ffmpeg-9.1-essentials_build.7z',
            downloadUrl: Uri.parse(
              'https://github.com/GyanD/codexffmpeg/releases/download/9.1/ffmpeg-9.1-essentials_build.7z',
            ),
            size: 100,
            sha256: digest,
          ),
          GitHubReleaseAsset(
            name: 'ffmpeg-9.1-essentials_build.zip',
            downloadUrl: Uri.parse(
              'https://github.com/GyanD/codexffmpeg/releases/download/9.1/ffmpeg-9.1-essentials_build.zip',
            ),
            size: 150,
            sha256: digest,
          ),
        ],
      );

      final picked = FfmpegInstallerService.resolveWindowsEssentialsAsset(
        release,
      );
      expect(picked?.name, 'ffmpeg-9.1-essentials_build.zip');
    });

    test(
      'falls back to gyan.dev immediately when primary GitHub CDN fails',
      () async {
        final zipBytes = utf8.encode('gyan-fallback-archive');
        final sha = sha256.convert(zipBytes).toString();
        final requestedHosts = <String>[];
        var githubZipAttempts = 0;

        final client = _FakeHttpClient((req) async {
          requestedHosts.add(req.url.host);
          if (req.url.host == 'api.github.com') {
            return http.StreamedResponse(
              Stream.value(utf8.encode(releaseJsonFor(sha, zipBytes.length))),
              200,
            );
          }
          if (req.url.host == 'github.com') {
            githubZipAttempts++;
            return http.StreamedResponse(const Stream.empty(), 503);
          }
          if (req.url.path.endsWith('.sha256')) {
            return http.StreamedResponse(Stream.value(utf8.encode(sha)), 200);
          }
          return http.StreamedResponse(
            Stream.value(zipBytes),
            200,
            contentLength: zipBytes.length,
          );
        });

        final service = FfmpegInstallerService(
          client: client,
          isWindowsOverride: true,
          targetDirectoryOverride: tempDir.path,
          tarExecutableOverride: 'tar.exe',
          retryDelayOverride: (_) async {},
          startProcess: fakeTarAndValidate,
        );
        addTearDown(service.dispose);

        final installed = await service.installWindowsBuild();
        expect(githubZipAttempts, 1);
        expect(requestedHosts.first, 'api.github.com');
        expect(requestedHosts, contains('www.gyan.dev'));
        expect(File(installed.ffmpegPath).existsSync(), isTrue);
        expect(File(installed.ffprobePath).existsSync(), isTrue);
      },
    );

    test('falls back to gyan.dev fast on primary connectTimeout', () async {
      final zipBytes = utf8.encode('gyan-after-connect-timeout');
      final sha = sha256.convert(zipBytes).toString();
      var githubZipAttempts = 0;
      final sw = Stopwatch()..start();

      final client = _FakeHttpClient((req) async {
        if (req.url.host == 'api.github.com') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(releaseJsonFor(sha, zipBytes.length))),
            200,
          );
        }
        if (req.url.host == 'github.com') {
          githubZipAttempts++;
          return Completer<http.StreamedResponse>().future;
        }
        if (req.url.path.endsWith('.sha256')) {
          return http.StreamedResponse(Stream.value(utf8.encode(sha)), 200);
        }
        return http.StreamedResponse(
          Stream.value(zipBytes),
          200,
          contentLength: zipBytes.length,
        );
      });

      final service = FfmpegInstallerService(
        client: client,
        isWindowsOverride: true,
        targetDirectoryOverride: tempDir.path,
        tarExecutableOverride: 'tar.exe',
        downloadConnectTimeoutOverride: const Duration(milliseconds: 40),
        retryDelayOverride: (_) async {},
        startProcess: fakeTarAndValidate,
      );
      addTearDown(service.dispose);

      final installed = await service.installWindowsBuild();
      sw.stop();
      expect(githubZipAttempts, 1);
      expect(sw.elapsedMilliseconds, lessThan(500));
      expect(File(installed.ffmpegPath).existsSync(), isTrue);
    });

    test(
      'surfaces fallback network error when primary GitHub API is rate-limited',
      () async {
        final client = _FakeHttpClient((req) async {
          if (req.url.host == 'api.github.com') {
            return http.StreamedResponse(
              const Stream.empty(),
              403,
              headers: {'x-ratelimit-remaining': '0'},
            );
          }
          return http.StreamedResponse(const Stream.empty(), 502);
        });

        final service = FfmpegInstallerService(
          client: client,
          isWindowsOverride: true,
          targetDirectoryOverride: tempDir.path,
          retryDelayOverride: (_) async {},
        );
        addTearDown(service.dispose);

        await expectLater(
          service.installWindowsBuild(),
          throwsA(
            isA<FfmpegInstallException>().having(
              (e) => e.kind,
              'kind',
              FfmpegInstallErrorKind.network,
            ),
          ),
        );
      },
    );

    test(
      'surfaces cancelled when token cancels during primary failure without calling gyan.dev',
      () async {
        final token = CancelToken();
        final client = _FakeHttpClient((req) async {
          if (req.url.host == 'api.github.com') {
            token.cancel();
            return http.StreamedResponse(const Stream.empty(), 502);
          }
          throw StateError('fallback should not be called after cancel');
        });

        final service = FfmpegInstallerService(
          client: client,
          isWindowsOverride: true,
          targetDirectoryOverride: tempDir.path,
          retryDelayOverride: (_) async {},
        );
        addTearDown(service.dispose);

        await expectLater(
          service.installWindowsBuild(cancelToken: token),
          throwsA(
            isA<FfmpegInstallException>().having(
              (e) => e.kind,
              'kind',
              FfmpegInstallErrorKind.cancelled,
            ),
          ),
        );
      },
    );

    test(
      'resolveLatestNpmMirrorVersionDir picks highest 3-part SemVer trusted dir',
      () {
        final base = Uri.parse(
          'https://registry.npmmirror.com/-/binary/ffmpeg-builds/',
        );
        final indexJson = jsonEncode([
          {'name': 'v8.1/'},
          {
            'name': 'v9.0.3/',
            'url':
                'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.0.3/',
          },
          {
            'name': 'v9.2.0/',
            'url': 'https://evil.example.com/ffmpeg-builds/v9.2.0/',
          },
          {
            'name': 'v9.1.0/',
            'url':
                'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/',
          },
        ]);

        expect(
          FfmpegInstallerService.resolveLatestNpmMirrorVersionDir(
            indexJson,
            base,
          ).toString(),
          'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/',
        );
      },
    );

    test(
      'resolveNpmMirrorWindowsAsset and parseSha256ForFile match exact win32-x64-gpl archive',
      () {
        final versionDir = Uri.parse(
          'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/',
        );
        final versionJson = jsonEncode([
          {
            'name': 'ffmpeg-9.1.0-linux-x64-gpl.tar.xz',
            'size': 100,
            'url':
                'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/ffmpeg-9.1.0-linux-x64-gpl.tar.xz',
          },
          {
            'name': 'ffmpeg-9.1.0-win32-x64-gpl-shared.tar.xz',
            'size': 200,
            'url':
                'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/ffmpeg-9.1.0-win32-x64-gpl-shared.tar.xz',
          },
          {
            'name': 'ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
            'size': 300,
            'url':
                'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
          },
          {
            'name': 'ffmpeg-9.1.0.sha256.txt',
            'size': 50,
            'url':
                'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/ffmpeg-9.1.0.sha256.txt',
          },
        ]);

        final asset = FfmpegInstallerService.resolveNpmMirrorWindowsAsset(
          versionJson,
          versionDir,
        );
        expect(asset, isNotNull);
        expect(asset!.fileName, 'ffmpeg-9.1.0-win32-x64-gpl.tar.xz');
        expect(asset.size, 300);

        final expectedDigest = 'a' * 64;
        final otherDigest = 'b' * 64;
        final shaText =
            '$otherDigest  ffmpeg-9.1.0-linux-x64-gpl.tar.xz\n'
            '$expectedDigest  *ffmpeg-9.1.0-win32-x64-gpl.tar.xz\n';
        expect(
          FfmpegInstallerService.parseSha256ForFile(shaText, asset.fileName),
          expectedDigest,
        );
      },
    );

    test(
      'preferChinaMirror installs from npmmirror first without touching GitHub or gyan.dev',
      () async {
        final archiveBytes = utf8.encode('fake-tar-xz-archive');
        final sha = sha256.convert(archiveBytes).toString();
        final requestedUrls = <String>[];

        final client = _FakeHttpClient((req) async {
          requestedUrls.add(req.url.toString());
          if (req.url.path == '/-/binary/ffmpeg-builds/') {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode(
                  jsonEncode([
                    {
                      'name': 'v9.1.0/',
                      'url':
                          'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/',
                    },
                  ]),
                ),
              ),
              200,
            );
          }
          if (req.url.path == '/-/binary/ffmpeg-builds/v9.1.0/') {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode(
                  jsonEncode([
                    {
                      'name': 'ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
                      'size': archiveBytes.length,
                      'url':
                          'https://cdn.npmmirror.com/binaries/ffmpeg-builds/v9.1.0/ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
                    },
                    {
                      'name': 'ffmpeg-9.1.0.sha256.txt',
                      'size': 100,
                      'url':
                          'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/ffmpeg-9.1.0.sha256.txt',
                    },
                  ]),
                ),
              ),
              200,
            );
          }
          if (req.url.path.endsWith('.sha256.txt')) {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode('$sha  ffmpeg-9.1.0-win32-x64-gpl.tar.xz\n'),
              ),
              200,
            );
          }
          if (req.url.host == 'cdn.npmmirror.com') {
            return http.StreamedResponse(
              Stream.value(archiveBytes),
              200,
              contentLength: archiveBytes.length,
            );
          }
          throw StateError('Unexpected request: ${req.url}');
        });

        final service = FfmpegInstallerService(
          client: client,
          isWindowsOverride: true,
          targetDirectoryOverride: tempDir.path,
          tarExecutableOverride: 'tar.exe',
          startProcess: fakeTarAndValidate,
        );
        addTearDown(service.dispose);

        final installed = await service.installWindowsBuild(
          preferChinaMirror: true,
        );
        expect(requestedUrls.every((u) => u.contains('npmmirror.com')), isTrue);
        expect(File(installed.ffmpegPath).existsSync(), isTrue);
        expect(File(installed.ffprobePath).existsSync(), isTrue);
      },
    );

    test('falls back across npmmirror and GitHub in locale order', () async {
      final archiveBytes = utf8.encode('fallback-archive');
      final sha = sha256.convert(archiveBytes).toString();

      // preferChinaMirror: true -> npmmirror fails -> falls back to GitHub.
      final chinaHosts = <String>[];
      final chinaClient = _FakeHttpClient((req) async {
        chinaHosts.add(req.url.host);
        if (req.url.host.contains('npmmirror.com')) {
          return http.StreamedResponse(const Stream.empty(), 503);
        }
        if (req.url.host == 'api.github.com') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(releaseJsonFor(sha, archiveBytes.length))),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.value(archiveBytes),
          200,
          contentLength: archiveBytes.length,
        );
      });
      final chinaService = FfmpegInstallerService(
        client: chinaClient,
        isWindowsOverride: true,
        targetDirectoryOverride: tempDir.path,
        tarExecutableOverride: 'tar.exe',
        retryDelayOverride: (_) async {},
        startProcess: fakeTarAndValidate,
      );
      addTearDown(chinaService.dispose);

      await chinaService.installWindowsBuild(preferChinaMirror: true);
      expect(chinaHosts, [
        'registry.npmmirror.com',
        'api.github.com',
        'github.com',
      ]);

      // preferChinaMirror: false -> GitHub & gyan.dev fail -> falls back to npmmirror.
      final globalHosts = <String>[];
      final globalClient = _FakeHttpClient((req) async {
        globalHosts.add(req.url.host);
        if (req.url.host == 'api.github.com' ||
            req.url.host == 'www.gyan.dev') {
          return http.StreamedResponse(const Stream.empty(), 503);
        }
        if (req.url.path == '/-/binary/ffmpeg-builds/') {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode([
                  {
                    'name': 'v9.1.0/',
                    'url':
                        'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/',
                  },
                ]),
              ),
            ),
            200,
          );
        }
        if (req.url.path == '/-/binary/ffmpeg-builds/v9.1.0/') {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode([
                  {
                    'name': 'ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
                    'size': archiveBytes.length,
                    'url':
                        'https://cdn.npmmirror.com/binaries/ffmpeg-builds/v9.1.0/ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
                  },
                  {
                    'name': 'ffmpeg-9.1.0.sha256.txt',
                    'size': 100,
                    'url':
                        'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/ffmpeg-9.1.0.sha256.txt',
                  },
                ]),
              ),
            ),
            200,
          );
        }
        if (req.url.path.endsWith('.sha256.txt')) {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode('$sha  ffmpeg-9.1.0-win32-x64-gpl.tar.xz\n'),
            ),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.value(archiveBytes),
          200,
          contentLength: archiveBytes.length,
        );
      });
      final globalService = FfmpegInstallerService(
        client: globalClient,
        isWindowsOverride: true,
        targetDirectoryOverride: tempDir.path,
        tarExecutableOverride: 'tar.exe',
        retryDelayOverride: (_) async {},
        startProcess: fakeTarAndValidate,
      );
      addTearDown(globalService.dispose);

      await globalService.installWindowsBuild(preferChinaMirror: false);
      expect(globalHosts.sublist(0, 3), [
        'api.github.com',
        'www.gyan.dev',
        'registry.npmmirror.com',
      ]);
      expect(globalHosts.last, 'cdn.npmmirror.com');
    });

    test(
      'skips npmmirror when tar.exe lacks liblzma and falls back to GitHub zip',
      () async {
        final zipBytes = utf8.encode('github-zip');
        final sha = sha256.convert(zipBytes).toString();
        final requestedHosts = <String>[];

        final client = _FakeHttpClient((req) async {
          requestedHosts.add(req.url.host);
          if (req.url.host == 'api.github.com') {
            return http.StreamedResponse(
              Stream.value(utf8.encode(releaseJsonFor(sha, zipBytes.length))),
              200,
            );
          }
          return http.StreamedResponse(
            Stream.value(zipBytes),
            200,
            contentLength: zipBytes.length,
          );
        });
        final service = FfmpegInstallerService(
          client: client,
          isWindowsOverride: true,
          targetDirectoryOverride: tempDir.path,
          tarExecutableOverride: 'tar.exe',
          retryDelayOverride: (_) async {},
          startProcess: (exe, args) =>
              fakeTarAndValidate(exe, args, tarSupportsXz: false),
        );
        addTearDown(service.dispose);

        await service.installWindowsBuild(preferChinaMirror: true);
        expect(requestedHosts, isNot(contains('registry.npmmirror.com')));
        expect(requestedHosts.first, 'api.github.com');
      },
    );

    test(
      'falls back from npmmirror on extractFailed, checksumMismatch, and reaches gyan.dev as 3rd hop',
      () async {
        final zipBytes = utf8.encode('gyan-zip');
        final zipSha = sha256.convert(zipBytes).toString();
        final tarBytes = utf8.encode('npmmirror-tar-xz');
        final tarSha = sha256.convert(tarBytes).toString();

        // Extract failure on npmmirror falls back to GitHub zip.
        final extractHosts = <String>[];
        final extractClient = _FakeHttpClient((req) async {
          extractHosts.add(req.url.host);
          if (req.url.host == 'registry.npmmirror.com' &&
              req.url.path == '/-/binary/ffmpeg-builds/') {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode(
                  jsonEncode([
                    {
                      'name': 'v9.1.0/',
                      'url':
                          'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/',
                    },
                  ]),
                ),
              ),
              200,
            );
          }
          if (req.url.host == 'registry.npmmirror.com' &&
              req.url.path == '/-/binary/ffmpeg-builds/v9.1.0/') {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode(
                  jsonEncode([
                    {
                      'name': 'ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
                      'size': tarBytes.length,
                      'url':
                          'https://cdn.npmmirror.com/binaries/ffmpeg-builds/v9.1.0/ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
                    },
                    {
                      'name': 'ffmpeg-9.1.0.sha256.txt',
                      'size': 100,
                      'url':
                          'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/ffmpeg-9.1.0.sha256.txt',
                    },
                  ]),
                ),
              ),
              200,
            );
          }
          if (req.url.path.endsWith('.sha256.txt')) {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode('$tarSha  ffmpeg-9.1.0-win32-x64-gpl.tar.xz\n'),
              ),
              200,
            );
          }
          if (req.url.host == 'cdn.npmmirror.com') {
            return http.StreamedResponse(
              Stream.value(tarBytes),
              200,
              contentLength: tarBytes.length,
            );
          }
          if (req.url.host == 'api.github.com') {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode(releaseJsonFor(zipSha, zipBytes.length)),
              ),
              200,
            );
          }
          return http.StreamedResponse(
            Stream.value(zipBytes),
            200,
            contentLength: zipBytes.length,
          );
        });
        final extractService = FfmpegInstallerService(
          client: extractClient,
          isWindowsOverride: true,
          targetDirectoryOverride: tempDir.path,
          tarExecutableOverride: 'tar.exe',
          retryDelayOverride: (_) async {},
          startProcess: (exe, args) async {
            if (exe == 'tar.exe' &&
                args.first == '-tf' &&
                args[1].endsWith('.tar.xz')) {
              return FakeProcess(exitCode: 1);
            }
            return fakeTarAndValidate(exe, args);
          },
        );
        addTearDown(extractService.dispose);
        await extractService.installWindowsBuild(preferChinaMirror: true);
        expect(extractHosts, contains('cdn.npmmirror.com'));
        expect(extractHosts, contains('api.github.com'));

        // SHA-256 mismatch on npmmirror + GitHub 503 reaches gyan.dev as 3rd hop.
        var gyanShouldFail = false;
        final hopHosts = <String>[];
        final hopClient = _FakeHttpClient((req) async {
          hopHosts.add(req.url.host);
          if (req.url.host == 'registry.npmmirror.com' &&
              req.url.path == '/-/binary/ffmpeg-builds/') {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode(
                  jsonEncode([
                    {
                      'name': 'v9.1.0/',
                      'url':
                          'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/',
                    },
                  ]),
                ),
              ),
              200,
            );
          }
          if (req.url.host == 'registry.npmmirror.com' &&
              req.url.path == '/-/binary/ffmpeg-builds/v9.1.0/') {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode(
                  jsonEncode([
                    {
                      'name': 'ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
                      'size': tarBytes.length,
                      'url':
                          'https://cdn.npmmirror.com/binaries/ffmpeg-builds/v9.1.0/ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
                    },
                    {
                      'name': 'ffmpeg-9.1.0.sha256.txt',
                      'size': 100,
                      'url':
                          'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v9.1.0/ffmpeg-9.1.0.sha256.txt',
                    },
                  ]),
                ),
              ),
              200,
            );
          }
          if (req.url.path.endsWith('.sha256.txt')) {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode('${'0' * 64}  ffmpeg-9.1.0-win32-x64-gpl.tar.xz\n'),
              ),
              200,
            );
          }
          if (req.url.host == 'cdn.npmmirror.com') {
            return http.StreamedResponse(
              Stream.value(tarBytes),
              200,
              contentLength: tarBytes.length,
            );
          }
          if (req.url.host == 'api.github.com') {
            return http.StreamedResponse(const Stream.empty(), 503);
          }
          if (gyanShouldFail) {
            return http.StreamedResponse(const Stream.empty(), 503);
          }
          if (req.url.path.endsWith('.sha256')) {
            return http.StreamedResponse(
              Stream.value(utf8.encode(zipSha)),
              200,
            );
          }
          return http.StreamedResponse(
            Stream.value(zipBytes),
            200,
            contentLength: zipBytes.length,
          );
        });
        final hopService = FfmpegInstallerService(
          client: hopClient,
          isWindowsOverride: true,
          targetDirectoryOverride: tempDir.path,
          tarExecutableOverride: 'tar.exe',
          retryDelayOverride: (_) async {},
          startProcess: fakeTarAndValidate,
        );
        addTearDown(hopService.dispose);
        await hopService.installWindowsBuild(preferChinaMirror: true);
        expect(hopHosts, contains('cdn.npmmirror.com'));
        expect(hopHosts, contains('api.github.com'));
        expect(hopHosts, contains('www.gyan.dev'));

        // When all remaining sources also fail, checksumMismatch is preserved.
        gyanShouldFail = true;
        await expectLater(
          hopService.installWindowsBuild(preferChinaMirror: true),
          throwsA(
            isA<FfmpegInstallException>().having(
              (e) => e.kind,
              'kind',
              FfmpegInstallErrorKind.checksumMismatch,
            ),
          ),
        );
      },
    );

    test(
      'npmmirror parser accepts 2-part versions, rejects untrusted URLs/missing sha, and rejects dangerous archive entries',
      () {
        final base = Uri.parse(
          'https://registry.npmmirror.com/-/binary/ffmpeg-builds/',
        );
        expect(
          FfmpegInstallerService.resolveLatestNpmMirrorVersionDir(
            jsonEncode([
              {'name': 'v8.1/'},
              {'name': 'v8.0/'},
            ]),
            base,
          )?.toString(),
          'https://registry.npmmirror.com/-/binary/ffmpeg-builds/v8.1/',
        );
        expect(
          FfmpegInstallerService.resolveNpmMirrorWindowsAsset(
            jsonEncode([
              {
                'name': 'ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
                'url': 'http://cdn.npmmirror.com/insecure.tar.xz',
              },
              {
                'name': 'ffmpeg-9.1.0.sha256.txt',
                'url': 'https://registry.npmmirror.com/sha.txt',
              },
            ]),
            base,
          ),
          isNull,
        );
        expect(
          FfmpegInstallerService.resolveNpmMirrorWindowsAsset(
            jsonEncode([
              {
                'name': 'ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
                'url': 'https://evil.example.com/ffmpeg.tar.xz',
              },
              {
                'name': 'ffmpeg-9.1.0.sha256.txt',
                'url': 'https://registry.npmmirror.com/sha.txt',
              },
            ]),
            base,
          ),
          isNull,
        );
        expect(
          FfmpegInstallerService.resolveNpmMirrorWindowsAsset(
            jsonEncode([
              {
                'name': 'ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
                'url': 'https://cdn.npmmirror.com/ffmpeg.tar.xz',
              },
            ]),
            base,
          ),
          isNull,
        );
        expect(
          FfmpegInstallerService.resolveNpmMirrorWindowsAsset('not-json', base),
          isNull,
        );
        final upperDigest = 'A' * 64;
        expect(
          FfmpegInstallerService.parseSha256ForFile(
            '$upperDigest *bin\\ffmpeg-9.1.0-win32-x64-gpl.tar.xz\n',
            'ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
          ),
          'a' * 64,
        );
        expect(
          FfmpegInstallerService.parseSha256ForFile(
            '$upperDigest  other.tar.xz\n',
            'ffmpeg-9.1.0-win32-x64-gpl.tar.xz',
          ),
          isNull,
        );
        expect(
          FfmpegInstallerService.findArchiveBinaryEntries([
            '-flag/bin/ffmpeg.exe',
            'dir/*/ffmpeg.exe',
            'dir/ff?robe.exe',
            'dir/[a]ffmpeg.exe',
          ], isWindows: true),
          isNull,
        );
      },
    );

    test(
      'cancel during validating throws cancelled without overwriting target binaries',
      () async {
        final zipBytes = utf8.encode('valid-zip');
        final sha = sha256.convert(zipBytes).toString();
        final cancelToken = CancelToken();

        final client = _FakeHttpClient((req) async {
          if (req.url.host == 'api.github.com') {
            return http.StreamedResponse(
              Stream.value(utf8.encode(releaseJsonFor(sha, zipBytes.length))),
              200,
            );
          }
          return http.StreamedResponse(
            Stream.value(zipBytes),
            200,
            contentLength: zipBytes.length,
          );
        });
        final service = FfmpegInstallerService(
          client: client,
          isWindowsOverride: true,
          targetDirectoryOverride: tempDir.path,
          tarExecutableOverride: 'tar.exe',
          retryDelayOverride: (_) async {},
          startProcess: (exe, args) async {
            final proc = await fakeTarAndValidate(exe, args);
            if (exe.endsWith('ffmpeg.exe')) {
              cancelToken.cancel();
            }
            return proc;
          },
        );
        addTearDown(service.dispose);

        await expectLater(
          service.installWindowsBuild(cancelToken: cancelToken),
          throwsA(
            isA<FfmpegInstallException>().having(
              (e) => e.kind,
              'kind',
              FfmpegInstallErrorKind.cancelled,
            ),
          ),
        );
        expect(File(p.join(tempDir.path, 'ffmpeg.exe')).existsSync(), isFalse);
        expect(File(p.join(tempDir.path, 'ffprobe.exe')).existsSync(), isFalse);
      },
    );

    test('tar timeout falls back to the next download source', () async {
      final payload = utf8.encode('ok-archive');
      final sha = sha256.convert(payload).toString();
      var listAttempts = 0;

      final client = _FakeHttpClient((req) async {
        if (req.url.host == 'api.github.com') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(releaseJsonFor(sha, payload.length))),
            200,
          );
        }
        if (req.url.path.endsWith('.sha256')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode('$sha  ffmpeg.zip\n')),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.value(payload),
          200,
          contentLength: payload.length,
        );
      });

      final service = FfmpegInstallerService(
        client: client,
        isWindowsOverride: true,
        targetDirectoryOverride: tempDir.path,
        tarExecutableOverride: 'tar.exe',
        enableFallbackOverride: true,
        retryDelayOverride: (_) async {},
        startProcess: (exe, args) async {
          if (args.contains('-tf')) {
            listAttempts++;
            if (listAttempts == 1) {
              throw TimeoutException('tar -tf hung');
            }
          }
          return fakeTarAndValidate(exe, args);
        },
      );
      addTearDown(service.dispose);

      final installed = await service.installWindowsBuild(
        preferChinaMirror: false,
      );
      expect(listAttempts, 2);
      expect(File(installed.ffmpegPath).existsSync(), isTrue);
      expect(File(installed.ffprobePath).existsSync(), isTrue);
    });
  });
}
