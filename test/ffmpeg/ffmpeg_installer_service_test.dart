import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bragimint/services/ffmpeg_installer_service.dart';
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
    test(
      'downloads, verifies, extracts, validates, and installs binaries',
      () async {
        final zipBytes = utf8.encode('fake-zip-archive');
        final sha = sha256.convert(zipBytes).toString();
        final stages = <FfmpegInstallStage>[];

        final client = _FakeHttpClient((req) async {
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
          startProcess: (exe, args) async {
            if (exe == 'tar.exe' && args.first == '-tf') {
              return FakeProcess(
                exitCode: 0,
                stdoutBytes: utf8.encode(
                  'ffmpeg-7.1/bin/ffmpeg.exe\nffmpeg-7.1/bin/ffprobe.exe\n',
                ),
              );
            }
            if (exe == 'tar.exe' && args.first == '-xf') {
              final extractIdx = args.indexOf('-C');
              final extractRoot = args[extractIdx + 1];
              final binDir = Directory(p.join(extractRoot, 'ffmpeg-7.1', 'bin'))
                ..createSync(recursive: true);
              File(p.join(binDir.path, 'ffmpeg.exe')).writeAsStringSync('ff');
              File(p.join(binDir.path, 'ffprobe.exe')).writeAsStringSync('fp');
              return FakeProcess(exitCode: 0);
            }
            if (exe.endsWith('ffmpeg.exe')) {
              return FakeProcess(
                exitCode: 0,
                stdoutBytes: utf8.encode('ffmpeg version 7.1.0'),
              );
            }
            return FakeProcess(
              exitCode: 0,
              stdoutBytes: utf8.encode('ffprobe version 7.1.0'),
            );
          },
        );
        addTearDown(service.dispose);

        final installed = await service.installWindowsBuild(
          onStage: stages.add,
        );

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
          startProcess: (exe, args) async {
            if (exe == 'tar.exe' && args.first == '-tf') {
              return FakeProcess(
                exitCode: 0,
                stdoutBytes: utf8.encode(
                  'ffmpeg-7.1/bin/ffmpeg.exe\nffmpeg-7.1/bin/ffprobe.exe\n',
                ),
              );
            }
            if (exe == 'tar.exe' && args.first == '-xf') {
              final extractRoot = args[args.indexOf('-C') + 1];
              final binDir = Directory(p.join(extractRoot, 'ffmpeg-7.1', 'bin'))
                ..createSync(recursive: true);
              File(p.join(binDir.path, 'ffmpeg.exe')).writeAsStringSync('bad');
              File(p.join(binDir.path, 'ffprobe.exe')).writeAsStringSync('bad');
              return FakeProcess(exitCode: 0);
            }
            return FakeProcess(exitCode: 1);
          },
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
  });
}
