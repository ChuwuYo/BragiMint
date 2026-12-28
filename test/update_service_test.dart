import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;

import 'package:bragimint/constants.dart';
import 'package:bragimint/models/app_update_info.dart';
import 'package:bragimint/services/update_service.dart';

void main() {
  group('AppVersion', () {
    test('parses valid semver strings and ignores build metadata', () {
      final v1 = AppVersion.tryParse('v0.3.3+75')!;
      final v2 = AppVersion.tryParse('0.3.3')!;
      expect(v1, v2);
      expect(v1.normalized, '0.3.3');
      expect(v1.tag, 'v0.3.3');
      expect(v1.isNewerThan(v2), isFalse);
      expect(AppVersion.tryParse('0.3.4-beta.1')!.tag, 'v0.3.4-beta.1');
      expect(AppVersion.tryParse('not-a-version'), isNull);
      expect(AppVersion.tryParse('1.2'), isNull);
      expect(AppVersion.tryParse('1.2.3-alpha..1'), isNull);
    });

    test('orders prereleases and stable versions per SemVer 2.0.0', () {
      final ordered = [
        AppVersion.tryParse('0.3.3-alpha')!,
        AppVersion.tryParse('0.3.3-alpha.1')!,
        AppVersion.tryParse('0.3.3-beta.2')!,
        AppVersion.tryParse('0.3.3-beta.10')!,
        AppVersion.tryParse('0.3.3-rc.1')!,
        AppVersion.tryParse('0.3.3')!,
        AppVersion.tryParse('0.4.0')!,
      ];
      for (var i = 0; i < ordered.length - 1; i++) {
        expect(ordered[i + 1].isNewerThan(ordered[i]), isTrue);
        expect(ordered[i].isNewerThan(ordered[i + 1]), isFalse);
      }
    });
  });

  group('UpdateService detection and parsing', () {
    test('detects all five supported install channels', () {
      final service = UpdateService();
      expect(
        service.detectInstallChannel(
          isWindows: true,
          isLinux: false,
          exeDir: r'C:\Users\demo\AppData\Local\Programs\BragiMint',
          hasUninstaller: true,
        ),
        InstallChannel.windowsInstaller,
      );
      expect(
        service.detectInstallChannel(
          isWindows: true,
          isLinux: false,
          exeDir: r'D:\Portable\BragiMint',
          hasUninstaller: false,
        ),
        InstallChannel.windowsPortable,
      );
      expect(
        service.detectInstallChannel(
          isWindows: false,
          isLinux: true,
          exeDir: '/tmp/.mount_BragiMxyz/usr/bin',
          environment: {'APPIMAGE': '/home/u/Apps/BragiMint.AppImage'},
        ),
        InstallChannel.linuxAppImage,
      );
      expect(
        service.detectInstallChannel(
          isWindows: false,
          isLinux: true,
          exeDir: '/opt/bragimint',
          environment: const {},
        ),
        InstallChannel.linuxDeb,
      );
      expect(
        service.detectInstallChannel(
          isWindows: false,
          isLinux: true,
          exeDir: '/home/u/Apps/bragimint',
          environment: const {},
        ),
        InstallChannel.linuxTarGz,
      );
      expect(
        service.detectInstallChannel(
          isWindows: false,
          isLinux: false,
          exeDir: '/Applications',
        ),
        InstallChannel.unsupported,
      );
    });

    test('validates trusted URLs and rejects traversal filenames', () {
      expect(
        UpdateService.isTrustedUpdateUri(
          Uri.parse('https://github.com/ChuwuYo/BragiMint/releases'),
        ),
        isTrue,
      );
      expect(
        UpdateService.isTrustedUpdateUri(
          Uri.parse('https://objects.githubusercontent.com/abc'),
        ),
        isTrue,
      );
      expect(
        UpdateService.isTrustedUpdateUri(
          Uri.parse('http://github.com/ChuwuYo/BragiMint'),
        ),
        isFalse,
      );
      expect(
        UpdateService.isTrustedUpdateUri(Uri.parse('https://evilgithub.com/x')),
        isFalse,
      );
      expect(
        UpdateService.isTrustedUpdateUri(
          Uri.parse('https://user:pass@github.com/x'),
        ),
        isFalse,
      );
      expect(UpdateService.sanitizeAssetFileName('../evil.exe'), isNull);
      expect(UpdateService.sanitizeAssetFileName('a/b.exe'), isNull);
      expect(UpdateService.sanitizeAssetFileName('.'), isNull);
      expect(
        UpdateService.sanitizeAssetFileName('BragiMint-windows-x64-0.4.0.zip'),
        'BragiMint-windows-x64-0.4.0.zip',
      );
    });

    test('resolves OS Downloads directory via env vars', () {
      expect(
        UpdateService.userDownloadsDirectory(
          isWindows: true,
          isLinux: false,
          environment: {'USERPROFILE': r'C:\Users\alice'},
        ),
        p.join(r'C:\Users\alice', 'Downloads'),
      );
      expect(
        UpdateService.userDownloadsDirectory(
          isWindows: false,
          isLinux: true,
          environment: {
            'HOME': '/home/alice',
            'XDG_DOWNLOAD_DIR': '/data/downloads',
          },
        ),
        '/data/downloads',
      );
      expect(
        UpdateService.userDownloadsDirectory(
          isWindows: false,
          isLinux: true,
          environment: {'HOME': '/home/alice', 'XDG_DOWNLOAD_DIR': 'relative'},
        ),
        p.join('/home/alice', 'Downloads'),
      );
      expect(
        UpdateService.userDownloadsDirectory(
          isWindows: false,
          isLinux: false,
          environment: {'HOME': '/Users/alice'},
        ),
        isNull,
      );
    });

    test('parses release JSON, filters unsafe assets, and picks channel asset', () {
      final digest = 'a' * 64;
      final payload = <String, dynamic>{
        'tag_name': 'v0.4.0',
        'draft': false,
        'html_url': 'https://evil.example/fake',
        'body': '''
## Highlights
- Added [in-app updater](https://example.com/details)

### Downloads
| Platform | File |
| --- | --- |
| Windows | setup.exe |

<details>
<summary>SHA-256</summary>
- old checksum block
</details>
''',
        'assets': [
          {
            'name': 'BragiMint-windows-x64-0.4.0-setup.exe',
            'state': 'uploaded',
            'size': 1024,
            'digest': 'sha256:${digest.toUpperCase()}',
            'browser_download_url':
                'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/BragiMint-windows-x64-0.4.0-setup.exe',
          },
          {
            'name': 'BragiMint-windows-x64-0.4.0.zip',
            'state': 'uploaded',
            'size': 2048,
            'digest': 'md5:notsha256',
            'browser_download_url':
                'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/BragiMint-windows-x64-0.4.0.zip',
          },
          {
            'name': 'BragiMint-linux-x64-0.4.0.deb',
            'state': 'uploaded',
            'size': 3072,
            'digest': 'sha256:$digest',
            'browser_download_url':
                'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/BragiMint-linux-x64-0.4.0.deb',
          },
          {
            'name': 'BragiMint-linux-x64-0.4.0.AppImage',
            'state': 'uploaded',
            'size': 4096,
            'digest': 'sha256:$digest',
            'browser_download_url':
                'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/BragiMint-linux-x64-0.4.0.AppImage',
          },
          {
            'name': 'BragiMint-linux-x64-0.4.0.tar.gz',
            'state': 'uploaded',
            'size': 5120,
            'browser_download_url':
                'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/BragiMint-linux-x64-0.4.0.tar.gz',
          },
          // Rejected: untrusted host, zero size, draft state, traversal name.
          {
            'name': '../bad.exe',
            'state': 'uploaded',
            'size': 100,
            'browser_download_url': 'https://evil.example/bad.exe',
          },
          {
            'name': 'BragiMint-windows-x64-0.4.0-zero.zip',
            'state': 'uploaded',
            'size': 0,
            'browser_download_url':
                'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/zero.zip',
          },
          {
            'name': 'BragiMint-windows-x64-0.4.0-draft.exe',
            'state': 'starter',
            'size': 100,
            'browser_download_url':
                'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/draft.exe',
          },
        ],
      };

      final release = UpdateService.parseReleaseJson(payload)!;
      expect(release.version.normalized, '0.4.0');
      expect(
        release.htmlUrl.toString(),
        AppConstants.githubReleasesLatestPageUrl,
      );
      expect(release.assets, hasLength(5));
      expect(
        UpdateService.resolveTargetAsset(
          release,
          InstallChannel.windowsInstaller,
        )?.sha256,
        digest,
      );
      expect(
        UpdateService.resolveTargetAsset(
          release,
          InstallChannel.windowsPortable,
        )?.hasSha256,
        isFalse,
      );
      expect(
        UpdateService.resolveTargetAsset(
          release,
          InstallChannel.linuxDeb,
        )?.name,
        'BragiMint-linux-x64-0.4.0.deb',
      );
      expect(
        UpdateService.resolveTargetAsset(
          release,
          InstallChannel.linuxAppImage,
        )?.name,
        'BragiMint-linux-x64-0.4.0.AppImage',
      );
      expect(
        UpdateService.resolveTargetAsset(
          release,
          InstallChannel.linuxTarGz,
        )?.name,
        'BragiMint-linux-x64-0.4.0.tar.gz',
      );
      expect(
        UpdateService.parseReleaseJson({...payload, 'draft': true}),
        isNull,
      );

      final summary = UpdateService.summarizeReleaseNotes(release.body);
      expect(summary, contains('Added in-app updater'));
      expect(summary, isNot(contains('Downloads')));
      expect(summary, isNot(contains('<details>')));
      expect(summary, isNot(contains('old checksum block')));
    });

    test('escapes single quotes in deb install command', () {
      expect(
        UpdateService.buildDebInstallCommand("/home/o'brien/Downloads/app.deb"),
        r"sudo apt install '/home/o'\''brien/Downloads/app.deb'",
      );
    });

    test(
      'preserves exact non-blank APPIMAGE path and formats timestamps',
      () async {
        await initializeDateFormatting('en');
        final service = UpdateService();
        expect(
          service.currentAppImagePath(
            environment: {'APPIMAGE': '/home/u/BragiMint.AppImage '},
          ),
          '/home/u/BragiMint.AppImage ',
        );
        expect(
          service.currentAppImagePath(environment: {'APPIMAGE': '   '}),
          isNull,
        );
        expect(UpdateService.formatLastChecked('invalid', 'en'), 'invalid');
        expect(
          UpdateService.formatLastChecked('2026-12-28T12:00:00.000Z', 'en'),
          matches(RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$')),
        );
      },
    );
  });

  group('UpdateService fetchLatestRelease', () {
    test('fetches and parses HTTP 200 release payload', () async {
      final digest = 'a' * 64;
      final client = MockClient((request) async {
        expect(request.headers['User-Agent'], AppConstants.appUserAgent);
        return http.Response(
          jsonEncode({
            'tag_name': 'v0.4.0',
            'html_url':
                'https://github.com/ChuwuYo/BragiMint/releases/tag/v0.4.0',
            'body': 'Notes',
            'assets': [
              {
                'name': 'BragiMint-windows-x64-0.4.0-setup.exe',
                'state': 'uploaded',
                'size': 1024,
                'digest': 'sha256:$digest',
                'browser_download_url':
                    'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/setup.exe',
              },
            ],
          }),
          200,
        );
      });
      final service = UpdateService(client: client);
      final release = await service.fetchLatestRelease();
      expect(release.version.normalized, '0.4.0');
      expect(release.assets, hasLength(1));
    });

    test(
      'maps rate limits, server errors, draft, and malformed JSON',
      () async {
        for (final status in [403, 429]) {
          final service = UpdateService(
            client: MockClient((_) async => http.Response('{}', status)),
          );
          await expectLater(
            service.fetchLatestRelease(),
            throwsA(
              isA<UpdateException>().having(
                (e) => e.kind,
                'kind',
                UpdateErrorKind.rateLimited,
              ),
            ),
          );
        }

        final serverError = UpdateService(
          client: MockClient((_) async => http.Response('{}', 500)),
        );
        await expectLater(
          serverError.fetchLatestRelease(),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.kind,
              'kind',
              UpdateErrorKind.network,
            ),
          ),
        );

        final malformed = UpdateService(
          client: MockClient((_) async => http.Response('[]', 200)),
        );
        await expectLater(
          malformed.fetchLatestRelease(),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.kind,
              'kind',
              UpdateErrorKind.invalidResponse,
            ),
          ),
        );

        final draft = UpdateService(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({'tag_name': 'v0.4.0', 'draft': true}),
              200,
            ),
          ),
        );
        await expectLater(
          draft.fetchLatestRelease(),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.kind,
              'kind',
              UpdateErrorKind.invalidResponse,
            ),
          ),
        );
      },
    );
  });

  group('UpdateService download and apply', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('bragimint_update_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('isDirectoryWritable probes and deletes probe file', () async {
      final service = UpdateService();
      expect(await service.isDirectoryWritable(tempDir.path), isTrue);
      expect(await tempDir.list().toList(), isEmpty);
    });

    test(
      'resolveDownloadDirectory returns direct flag for writable AppImage',
      () async {
        final appImage = File(p.join(tempDir.path, 'BragiMint.AppImage'));
        await appImage.writeAsString('app');
        final service = UpdateService();
        final destination = await service.resolveDownloadDirectory(
          channel: InstallChannel.linuxAppImage,
          appImagePath: appImage.path,
        );
        expect(destination.canDirectApplyAppImage, isTrue);
        expect(
          p.normalize(destination.directory.path),
          p.normalize(tempDir.path),
        );
      },
    );

    test('streams asset across trusted redirect and verifies SHA-256', () async {
      final bytes = utf8.encode('fake-installer-payload');
      final digest = sha256.convert(bytes).toString();
      var hops = 0;

      final client = MockClient.streaming((request, _) async {
        hops++;
        if (hops == 1) {
          return http.StreamedResponse(
            const Stream.empty(),
            302,
            headers: {
              'location': 'https://objects.githubusercontent.com/asset.bin',
            },
          );
        }
        return http.StreamedResponse(
          Stream.value(bytes),
          200,
          contentLength: bytes.length,
        );
      });

      final service = UpdateService(client: client);
      final asset = UpdateAsset(
        name: 'BragiMint-windows-x64-0.4.0-setup.exe',
        downloadUrl: Uri.parse(
          'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/BragiMint-windows-x64-0.4.0-setup.exe',
        ),
        size: bytes.length,
        sha256: digest,
      );

      final path = await service.downloadAsset(
        asset,
        targetDirectory: tempDir,
        requireSha256: true,
      );
      expect(hops, 2);
      expect(await File(path).readAsBytes(), bytes);
      expect(
        await File('$path${AppConstants.updatePartFileSuffix}').exists(),
        isFalse,
      );
    });

    test(
      'aborts pending send and stalled stream immediately on cancel',
      () async {
        final sendCompleter = Completer<http.StreamedResponse>();
        final sendClient = MockClient.streaming((_, _) => sendCompleter.future);
        final sendToken = UpdateCancelToken();
        final asset = UpdateAsset(
          name: 'BragiMint-windows-x64-0.4.0-setup.exe',
          downloadUrl: Uri.parse(
            'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/setup.exe',
          ),
          size: 100,
          sha256: 'a' * 64,
        );
        final sendFuture = UpdateService(client: sendClient).downloadAsset(
          asset,
          targetDirectory: tempDir,
          requireSha256: true,
          cancelToken: sendToken,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        sendToken.cancel();
        await expectLater(
          sendFuture,
          throwsA(
            isA<UpdateException>().having(
              (e) => e.kind,
              'kind',
              UpdateErrorKind.cancelled,
            ),
          ),
        );
        var lateCancelled = false;
        final lateController = StreamController<List<int>>(
          onCancel: () {
            lateCancelled = true;
          },
        );
        addTearDown(lateController.close);
        sendCompleter.complete(
          http.StreamedResponse(lateController.stream, 200, contentLength: 100),
        );
        await Future<void>.delayed(Duration.zero);
        expect(lateCancelled, isTrue);
        expect(await tempDir.list().toList(), isEmpty);

        final controller = StreamController<List<int>>();
        final client = MockClient.streaming((request, _) async {
          return http.StreamedResponse(
            controller.stream,
            200,
            contentLength: 100,
          );
        });
        final service = UpdateService(client: client);
        final cancelToken = UpdateCancelToken();

        final future = service.downloadAsset(
          asset,
          targetDirectory: tempDir,
          requireSha256: true,
          cancelToken: cancelToken,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        cancelToken.cancel();

        await expectLater(
          future,
          throwsA(
            isA<UpdateException>().having(
              (e) => e.kind,
              'kind',
              UpdateErrorKind.cancelled,
            ),
          ),
        );
        await controller.close();
        expect(await tempDir.list().toList(), isEmpty);
      },
    );

    test(
      'rejects incomplete response when Content-Length and SHA-256 are absent',
      () async {
        final service = UpdateService(
          client: MockClient.streaming((_, _) async {
            return http.StreamedResponse(const Stream.empty(), 200);
          }),
        );
        final asset = UpdateAsset(
          name: 'BragiMint-linux-x64-0.4.0.deb',
          downloadUrl: Uri.parse(
            'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/app.deb',
          ),
          size: 100,
        );

        await expectLater(
          service.downloadAsset(
            asset,
            targetDirectory: tempDir,
            requireSha256: false,
          ),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.kind,
              'kind',
              UpdateErrorKind.network,
            ),
          ),
        );
        expect(await tempDir.list().toList(), isEmpty);
      },
    );

    test(
      'rejects untrusted redirects, redirect loops, and oversized responses',
      () async {
        final baseUrl = Uri.parse(
          'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/setup.exe',
        );
        final asset = UpdateAsset(
          name: 'BragiMint-windows-x64-0.4.0-setup.exe',
          downloadUrl: baseUrl,
          size: 100,
          sha256: 'a' * 64,
        );

        final untrusted = UpdateService(
          client: MockClient.streaming((_, _) async {
            return http.StreamedResponse(
              const Stream.empty(),
              302,
              headers: {'location': 'https://evil.example/payload.exe'},
            );
          }),
        );
        await expectLater(
          untrusted.downloadAsset(
            asset,
            targetDirectory: tempDir,
            requireSha256: true,
          ),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.kind,
              'kind',
              UpdateErrorKind.unsafeUrl,
            ),
          ),
        );

        final loop = UpdateService(
          client: MockClient.streaming((_, _) async {
            return http.StreamedResponse(
              const Stream.empty(),
              302,
              headers: {
                'location': 'https://objects.githubusercontent.com/hop',
              },
            );
          }),
        );
        await expectLater(
          loop.downloadAsset(
            asset,
            targetDirectory: tempDir,
            requireSha256: true,
          ),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.kind,
              'kind',
              UpdateErrorKind.tooManyRedirects,
            ),
          ),
        );

        final oversized = UpdateService(
          client: MockClient.streaming((_, _) async {
            return http.StreamedResponse(
              const Stream.empty(),
              200,
              contentLength: AppConstants.updateAssetMaxBytes + 1,
            );
          }),
        );
        await expectLater(
          oversized.downloadAsset(
            asset,
            targetDirectory: tempDir,
            requireSha256: true,
          ),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.kind,
              'kind',
              UpdateErrorKind.tooLarge,
            ),
          ),
        );
      },
    );

    test(
      'deletes temp file on SHA-256 mismatch (even when optional) and rejects missing digest',
      () async {
        final bytes = utf8.encode('corrupted-bytes');
        final client = MockClient.streaming((request, _) async {
          return http.StreamedResponse(
            Stream.value(bytes),
            200,
            contentLength: bytes.length,
          );
        });
        final service = UpdateService(client: client);
        final badAsset = UpdateAsset(
          name: 'BragiMint-windows-x64-0.4.0-setup.exe',
          downloadUrl: Uri.parse(
            'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/setup.exe',
          ),
          size: bytes.length,
          sha256: '0' * 64,
        );

        await expectLater(
          service.downloadAsset(
            badAsset,
            targetDirectory: tempDir,
            requireSha256: false,
          ),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.kind,
              'kind',
              UpdateErrorKind.checksumMismatch,
            ),
          ),
        );
        expect(await tempDir.list().toList(), isEmpty);

        final missingDigestAsset = UpdateAsset(
          name: 'BragiMint-windows-x64-0.4.0-setup.exe',
          downloadUrl: badAsset.downloadUrl,
          size: bytes.length,
        );
        await expectLater(
          service.downloadAsset(
            missingDigestAsset,
            targetDirectory: tempDir,
            requireSha256: true,
          ),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.kind,
              'kind',
              UpdateErrorKind.checksumMissing,
            ),
          ),
        );
      },
    );

    test(
      'skips onVerifying without digest, overwrites existing file, and aborts cancel inside onVerifying',
      () async {
        final newBytes = utf8.encode('replacement-bytes');
        final existing = File(
          p.join(tempDir.path, 'BragiMint-linux-x64-0.4.0.deb'),
        );
        await existing.writeAsString('old-data');
        final service = UpdateService(
          client: MockClient.streaming(
            (_, _) async => http.StreamedResponse(
              Stream.value(newBytes),
              200,
              contentLength: newBytes.length,
            ),
          ),
        );
        final noDigestAsset = UpdateAsset(
          name: 'BragiMint-linux-x64-0.4.0.deb',
          downloadUrl: Uri.parse(
            'https://github.com/ChuwuYo/BragiMint/releases/download/v0.4.0/app.deb',
          ),
          size: newBytes.length,
        );
        var verifyCalls = 0;
        final path = await service.downloadAsset(
          noDigestAsset,
          targetDirectory: tempDir,
          requireSha256: false,
          onVerifying: () => verifyCalls++,
        );
        expect(verifyCalls, 0);
        expect(await File(path).readAsBytes(), newBytes);
        expect(
          (await tempDir.list().toList())
              .map((e) => p.basename(e.path))
              .toList(),
          ['BragiMint-linux-x64-0.4.0.deb'],
        );

        final digest = sha256.convert(utf8.encode('fresh-bytes')).toString();
        final digestAsset = UpdateAsset(
          name: 'BragiMint-linux-x64-0.4.0.deb',
          downloadUrl: noDigestAsset.downloadUrl,
          size: utf8.encode('fresh-bytes').length,
          sha256: digest,
        );
        final cancelToken = UpdateCancelToken();
        final verifyService = UpdateService(
          client: MockClient.streaming(
            (_, _) async => http.StreamedResponse(
              Stream.value(utf8.encode('fresh-bytes')),
              200,
              contentLength: digestAsset.size,
            ),
          ),
        );
        await expectLater(
          verifyService.downloadAsset(
            digestAsset,
            targetDirectory: tempDir,
            requireSha256: true,
            cancelToken: cancelToken,
            onVerifying: cancelToken.cancel,
          ),
          throwsA(
            isA<UpdateException>().having(
              (e) => e.kind,
              'kind',
              UpdateErrorKind.cancelled,
            ),
          ),
        );
        expect(await existing.readAsBytes(), newBytes);
      },
    );

    test('applies AppImage update atomically and cleans up on failure', () async {
      final downloadDir = await Directory.systemTemp.createTemp(
        'bragimint_appimg_dl_',
      );
      addTearDown(() async {
        if (await downloadDir.exists()) {
          await downloadDir.delete(recursive: true);
        }
      });

      final currentAppImage = File(p.join(tempDir.path, 'BragiMint.AppImage'));
      await currentAppImage.writeAsString('old');

      // Cross-directory failure during chmod leaves original intact and deletes staging file.
      final badDownload = File(p.join(downloadDir.path, 'bad.AppImage'));
      await badDownload.writeAsString('bad');
      final service = UpdateService();
      await expectLater(
        service.applyAppImageUpdate(
          downloadedPath: badDownload.path,
          appImagePath: currentAppImage.path,
          runProcess: (_, _) async => ProcessResult(0, 1, '', 'denied'),
        ),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateErrorKind.fileSystem,
          ),
        ),
      );
      expect(await currentAppImage.readAsString(), 'old');
      expect(
        await File(
          '${currentAppImage.path}${AppConstants.updatePartFileSuffix}',
        ).exists(),
        isFalse,
      );

      // Cross-directory success copies, chmods, replaces, and deletes download.
      String? chmodExe;
      List<String>? chmodArgs;
      await service.applyAppImageUpdate(
        downloadedPath: badDownload.path,
        appImagePath: currentAppImage.path,
        runProcess: (exe, args) async {
          chmodExe = exe;
          chmodArgs = args;
          return ProcessResult(0, 0, '', '');
        },
      );
      expect(chmodExe, 'chmod');
      expect(chmodArgs, [
        '+x',
        '${currentAppImage.path}${AppConstants.updatePartFileSuffix}',
      ]);
      expect(await currentAppImage.readAsString(), 'bad');
      expect(await badDownload.exists(), isFalse);

      // Same-directory chmod failure deletes the staged file instead of leaving it behind.
      final sameDirDownload = File(
        p.join(tempDir.path, 'BragiMint-0.4.0.AppImage.download'),
      );
      await sameDirDownload.writeAsString('newer');
      await expectLater(
        service.applyAppImageUpdate(
          downloadedPath: sameDirDownload.path,
          appImagePath: currentAppImage.path,
          runProcess: (_, _) async => ProcessResult(0, 1, '', 'denied'),
        ),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.kind,
            'kind',
            UpdateErrorKind.fileSystem,
          ),
        ),
      );
      expect(await sameDirDownload.exists(), isFalse);
      expect(await currentAppImage.readAsString(), 'bad');

      // Same-directory success chmods staged download and replaces target directly.
      await sameDirDownload.writeAsString('newest');
      chmodExe = null;
      chmodArgs = null;
      await service.applyAppImageUpdate(
        downloadedPath: sameDirDownload.path,
        appImagePath: currentAppImage.path,
        runProcess: (exe, args) async {
          chmodExe = exe;
          chmodArgs = args;
          return ProcessResult(0, 0, '', '');
        },
      );
      expect(chmodExe, 'chmod');
      expect(chmodArgs, ['+x', sameDirDownload.path]);
      expect(await sameDirDownload.exists(), isFalse);
      expect(await currentAppImage.readAsString(), 'newest');
    });
  });
}
