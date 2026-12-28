import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:bragimint/constants.dart';
import 'package:bragimint/models/app_update_info.dart';
import 'package:bragimint/services/update/update_service.dart';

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

    test('parses release JSON, filters unsafe assets, and picks channel asset', () {
      final digest = 'a' * 64;
      final payload = <String, dynamic>{
        'tag_name': 'v0.4.0',
        'name': 'BragiMint v0.4.0',
        'draft': false,
        'prerelease': false,
        'html_url': 'https://github.com/ChuwuYo/BragiMint/releases/tag/v0.4.0',
        'published_at': '2026-12-28T12:00:00Z',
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
          // Rejected: untrusted host & traversal filename.
          {
            'name': '../bad.exe',
            'state': 'uploaded',
            'size': 100,
            'browser_download_url': 'https://evil.example/bad.exe',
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
      'deletes temp file on SHA-256 mismatch and rejects missing digest',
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
            requireSha256: true,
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

    test('applies AppImage update atomically via chmod and rename', () async {
      final currentAppImage = File(p.join(tempDir.path, 'BragiMint.AppImage'));
      await currentAppImage.writeAsString('old');
      final downloaded = File(p.join(tempDir.path, 'BragiMint-0.4.0.AppImage'));
      await downloaded.writeAsString('new');

      final calls = <String>[];
      final service = UpdateService();
      await service.applyAppImageUpdate(
        downloadedPath: downloaded.path,
        appImagePath: currentAppImage.path,
        runProcess: (exe, args) async {
          calls.add('$exe ${args.join(' ')}');
          return ProcessResult(0, 0, '', '');
        },
      );

      expect(calls, hasLength(1));
      expect(calls.first, startsWith('chmod +x '));
      expect(await currentAppImage.readAsString(), 'new');
      expect(await downloaded.exists(), isFalse);
    });

    test('maps HTTP 429 rate limit to UpdateErrorKind.rateLimited', () async {
      final client = MockClient((_) async => http.Response('{}', 429));
      final service = UpdateService(client: client);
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
    });
  });
}
