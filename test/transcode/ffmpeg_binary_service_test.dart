import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:bragimint/services/ffmpeg_binary_service.dart';
import 'package:bragimint/services/process_utils.dart';

import '../support/process_fakes.dart';

void main() {
  late Directory tempDir;
  late File fakeFfmpeg;
  late File fakeFfprobe;
  const service = FfmpegBinaryService();

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('bragimint_ffmpeg_test_');
    fakeFfmpeg = File(
      p.join(tempDir.path, FfmpegBinaryService.executableName('ffmpeg')),
    )..writeAsStringSync('');
    fakeFfprobe = File(
      p.join(tempDir.path, FfmpegBinaryService.executableName('ffprobe')),
    )..writeAsStringSync('');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('uses custom paths with custom source when both exist', () async {
    final result = await service.resolveDetailed(
      customFfmpegPath: fakeFfmpeg.path,
      customFfprobePath: fakeFfprobe.path,
    );
    expect(result.isFound, isTrue);
    expect(result.paths?.ffmpegPath, fakeFfmpeg.path);
    expect(result.paths?.ffprobePath, fakeFfprobe.path);
    expect(result.paths?.ffmpegSource, FfmpegBinarySource.custom);
    expect(result.paths?.ffprobeSource, FfmpegBinarySource.custom);
  });

  test(
    'reports explicit error instead of falling back on invalid custom ffmpeg',
    () async {
      final missing = p.join(tempDir.path, 'missing_ffmpeg.exe');
      final result = await service.resolveDetailed(
        customFfmpegPath: missing,
        customFfprobePath: fakeFfprobe.path,
      );
      expect(result.isFound, isFalse);
      expect(result.errorKind, FfmpegBinaryErrorKind.customFfmpegInvalid);
      expect(result.errorPath, missing);
      expect(result.effectiveFfmpegStatus.isInvalid, isTrue);
      expect(result.effectiveFfprobeStatus.isFound, isTrue);
      expect(result.effectiveFfprobeStatus.path, fakeFfprobe.path);
      expect(result.effectiveFfprobeStatus.source, FfmpegBinarySource.custom);
      expect(await service.resolveFfmpeg(customFfmpegPath: missing), isNull);
    },
  );

  test(
    'reports explicit error instead of falling back on invalid custom ffprobe',
    () async {
      final missing = p.join(tempDir.path, 'missing_ffprobe.exe');
      final result = await service.resolveDetailed(
        customFfmpegPath: fakeFfmpeg.path,
        customFfprobePath: missing,
      );
      expect(result.isFound, isFalse);
      expect(result.errorKind, FfmpegBinaryErrorKind.customFfprobeInvalid);
      expect(result.errorPath, missing);
      expect(result.effectiveFfmpegStatus.isFound, isTrue);
      expect(result.effectiveFfmpegStatus.path, fakeFfmpeg.path);
      expect(result.effectiveFfprobeStatus.isInvalid, isTrue);
    },
  );

  test('matches executables inside a selected directory', () async {
    final matched = await service.matchBinariesInDirectory(tempDir.path);
    expect(matched.ffmpegPath, fakeFfmpeg.path);
    expect(matched.ffprobePath, fakeFfprobe.path);
  });

  group('validateBinary', () {
    test('accepts matching tool output including malformed UTF-8', () async {
      final ok = await service.validateBinary(
        fakeFfmpeg.path,
        expectedTool: 'ffmpeg',
        startProcess: (_, _) async => FakeProcess(
          exitCode: 0,
          stdoutBytes: [0xff, 0xfe, ...utf8.encode('ffmpeg version 7.1')],
        ),
      );
      expect(ok, isTrue);
    });

    test('rejects wrong tool name and non-zero exit code', () async {
      final wrongTool = await service.validateBinary(
        fakeFfmpeg.path,
        expectedTool: 'ffmpeg',
        startProcess: (_, _) async => FakeProcess(
          exitCode: 0,
          stdoutBytes: utf8.encode('ffprobe version 7.1'),
        ),
      );
      final nonZero = await service.validateBinary(
        fakeFfmpeg.path,
        expectedTool: 'ffmpeg',
        startProcess: (_, _) async => FakeProcess(
          exitCode: 1,
          stdoutBytes: utf8.encode('ffmpeg version 7.1'),
        ),
      );
      expect(wrongTool, isFalse);
      expect(nonZero, isFalse);
    });

    test('returns false and escalates kill on timeout', () async {
      final process = FakeProcess(hang: true);
      final ok = await service.validateBinary(
        fakeFfmpeg.path,
        expectedTool: 'ffmpeg',
        timeout: const Duration(milliseconds: 20),
        startProcess: (_, _) async => process,
      );
      expect(ok, isFalse);
      expect(process.killSignals, [
        ProcessSignal.sigterm,
        ProcessSignal.sigkill,
      ]);
    });

    test('bypasses probe cache even when file size and mtime match', () async {
      FfmpegBinaryService.clearProbeCache();
      final cached = await service.probeBinary(
        fakeFfmpeg.path,
        expectedTool: 'ffmpeg',
        useCache: true,
        startProcess: (_, _) async => FakeProcess(
          exitCode: 0,
          stdoutBytes: utf8.encode('ffmpeg version 7.1.0\n'),
        ),
      );
      expect(cached.isValid, isTrue);

      var called = false;
      final ok = await service.validateBinary(
        fakeFfmpeg.path,
        expectedTool: 'ffmpeg',
        startProcess: (_, _) async {
          called = true;
          return FakeProcess(exitCode: 1);
        },
      );
      expect(called, isTrue);
      expect(ok, isFalse);
    });
  });

  group('system PATH lookup and shared timeout helper', () {
    test(
      'resolveDetailed resolves binaries from async PATH lookup and handles timeout',
      () async {
        const isolatedService = FfmpegBinaryService(candidateDirectories: []);
        final found = await isolatedService.resolveDetailed(
          startProcess: (_, args) async {
            final target = args.single.contains('ffprobe')
                ? fakeFfprobe.path
                : fakeFfmpeg.path;
            return FakeProcess(
              exitCode: 0,
              stdoutBytes: utf8.encode('$target\n'),
            );
          },
        );
        expect(found.isFound, isTrue);
        expect(found.paths?.ffmpegSource, FfmpegBinarySource.systemPath);
        expect(found.paths?.ffprobeSource, FfmpegBinarySource.systemPath);

        final hungProcesses = <FakeProcess>[];
        final timedOut = await isolatedService.resolveDetailed(
          pathLookupTimeout: const Duration(milliseconds: 20),
          startProcess: (_, _) async {
            final process = FakeProcess(hang: true);
            hungProcesses.add(process);
            return process;
          },
        );
        expect(timedOut.isFound, isFalse);
        expect(timedOut.errorKind, FfmpegBinaryErrorKind.missing);
        expect(hungProcesses, hasLength(2));
        for (final process in hungProcesses) {
          expect(process.killSignals, [
            ProcessSignal.sigterm,
            ProcessSignal.sigkill,
          ]);
        }
      },
    );

    test(
      'runProcessWithTimeout enforces a single deadline and cleans up late starters',
      () async {
        final hungProcess = FakeProcess(hang: true);
        final stopwatch = Stopwatch()..start();
        await expectLater(
          runProcessWithTimeout(
            'ffmpeg',
            const ['-version'],
            timeout: const Duration(milliseconds: 50),
            killGracePeriod: const Duration(milliseconds: 10),
            captureStdout: false,
            captureStderr: false,
            startProcess: (_, _) async {
              await Future<void>.delayed(const Duration(milliseconds: 30));
              return hungProcess;
            },
          ),
          throwsA(isA<TimeoutException>()),
        );
        stopwatch.stop();
        expect(hungProcess.killSignals, [
          ProcessSignal.sigterm,
          ProcessSignal.sigkill,
        ]);

        final lateStarter = Completer<Process>();
        final lateProcess = FakeProcess(hang: true);
        await expectLater(
          runProcessWithTimeout(
            'ffmpeg',
            const ['-version'],
            timeout: const Duration(milliseconds: 20),
            killGracePeriod: const Duration(milliseconds: 10),
            captureStdout: false,
            captureStderr: false,
            startProcess: (_, _) => lateStarter.future,
          ),
          throwsA(isA<TimeoutException>()),
        );
        lateStarter.complete(lateProcess);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(lateProcess.killSignals, [
          ProcessSignal.sigterm,
          ProcessSignal.sigkill,
        ]);
      },
    );
  });

  group('binary folder selection', () {
    test('userWritableBinaryFolderPath resolves platform data directories', () {
      expect(
        FfmpegBinaryService.userWritableBinaryFolderPath(
          isWindows: true,
          isMacOS: false,
          platformDir: 'windows',
          environment: {'LOCALAPPDATA': r'C:\Local', 'APPDATA': r'C:\Roaming'},
        ),
        p.join(r'C:\Local', 'BragiMint', 'tools', 'ffmpeg', 'windows'),
      );
      expect(
        FfmpegBinaryService.userWritableBinaryFolderPath(
          isWindows: true,
          isMacOS: false,
          platformDir: 'windows',
          environment: {'LOCALAPPDATA': '', 'APPDATA': r'C:\Roaming'},
        ),
        p.join(r'C:\Roaming', 'BragiMint', 'tools', 'ffmpeg', 'windows'),
      );
      expect(
        FfmpegBinaryService.userWritableBinaryFolderPath(
          isWindows: false,
          isMacOS: false,
          platformDir: 'linux',
          environment: {'XDG_DATA_HOME': '/xdg/data', 'HOME': '/home/u'},
        ),
        p.join('/xdg/data', 'BragiMint', 'tools', 'ffmpeg', 'linux'),
      );
      expect(
        FfmpegBinaryService.userWritableBinaryFolderPath(
          isWindows: false,
          isMacOS: false,
          platformDir: 'linux',
          environment: {'HOME': '/home/u'},
        ),
        p.join(
          '/home/u',
          '.local/share',
          'BragiMint',
          'tools',
          'ffmpeg',
          'linux',
        ),
      );
    });

    test('binaryFolderCandidates routes installed builds to user data dir', () {
      expect(
        FfmpegBinaryService.binaryFolderCandidates(
          primaryPath: r'D:\Apps\BragiMint\tools\ffmpeg\windows',
          userWritablePath: r'C:\Local\BragiMint\tools\ffmpeg\windows',
          isSystemLocation: true,
        ),
        [r'C:\Local\BragiMint\tools\ffmpeg\windows'],
      );
      expect(
        FfmpegBinaryService.binaryFolderCandidates(
          primaryPath: r'D:\Portable\BragiMint\tools\ffmpeg\windows',
          userWritablePath: r'C:\Local\BragiMint\tools\ffmpeg\windows',
          isSystemLocation: false,
        ),
        [
          r'D:\Portable\BragiMint\tools\ffmpeg\windows',
          r'C:\Local\BragiMint\tools\ffmpeg\windows',
        ],
      );
      expect(
        FfmpegBinaryService.binaryFolderCandidates(
          primaryPath: '/opt/bragimint/tools/ffmpeg/linux',
          userWritablePath: null,
          isSystemLocation: true,
        ),
        ['/opt/bragimint/tools/ffmpeg/linux'],
      );
    });

    test(
      'resolveWritableBinaryFolder returns null when all candidates fail',
      () async {
        // Place a regular file where a directory is expected so create() throws
        // FileSystemException portably across Windows and Linux.
        final blockingFile = File(p.join(tempDir.path, 'blocker'))
          ..writeAsStringSync('x');
        final unwritable = p.join(blockingFile.path, 'child');
        expect(
          await FfmpegBinaryService.resolveWritableBinaryFolder([unwritable]),
          isNull,
        );

        final fallback = p.join(tempDir.path, 'writable');
        expect(
          await FfmpegBinaryService.resolveWritableBinaryFolder([
            unwritable,
            fallback,
          ]),
          fallback,
        );
        expect(Directory(fallback).existsSync(), isTrue);
      },
    );
  });

  group('version parsing, capabilities, and probe cache', () {
    setUp(FfmpegBinaryService.clearProbeCache);

    test('parseVersionOutput extracts version for matching tool only', () {
      expect(
        FfmpegBinaryService.parseVersionOutput(
          'ffmpeg version 7.1.1-essentials_build-www.gyan.dev Copyright (c) 2000-2024',
          expectedTool: 'ffmpeg',
        ),
        '7.1.1-essentials_build-www.gyan.dev',
      );
      expect(
        FfmpegBinaryService.parseVersionOutput(
          'ffprobe version 6.1.2-0ubuntu0.24.04.1',
          expectedTool: 'ffprobe',
        ),
        '6.1.2-0ubuntu0.24.04.1',
      );
      expect(
        FfmpegBinaryService.parseVersionOutput(
          'ffprobe version 6.1.2',
          expectedTool: 'ffmpeg',
        ),
        isNull,
      );
    });

    test('parseCapabilitySupport detects exact token presence', () {
      const filters =
          'Filters:\n  ... showspectrumpic  V->V  Convert input audio to a spectrum video output.\n';
      expect(
        FfmpegBinaryService.parseCapabilitySupport(filters, 'showspectrumpic'),
        isTrue,
      );
      expect(
        FfmpegBinaryService.parseCapabilitySupport(filters, 'showspectrum'),
        isFalse,
      );
      const encoders = 'Encoders:\n A..... libmp3lame   libmp3lame MP3\n';
      expect(
        FfmpegBinaryService.parseCapabilitySupport(encoders, 'libmp3lame'),
        isTrue,
      );
      expect(
        FfmpegBinaryService.parseCapabilitySupport(encoders, 'libopus'),
        isFalse,
      );
    });

    test(
      'probeBinary returns version and capabilities and caches by file stat',
      () async {
        var calls = 0;
        Future<Process> starter(String exe, List<String> args) async {
          calls++;
          if (args.contains('-version')) {
            return FakeProcess(
              exitCode: 0,
              stdoutBytes: utf8.encode('ffmpeg version 7.1.0\n'),
            );
          }
          if (args.contains('-filters')) {
            return FakeProcess(
              exitCode: 0,
              stdoutBytes: utf8.encode(' ... showspectrumpic A->V\n'),
            );
          }
          if (args.contains('-encoders')) {
            return FakeProcess(
              exitCode: 0,
              stdoutBytes: utf8.encode(' A..... libmp3lame MP3\n'),
            );
          }
          return FakeProcess(exitCode: 1);
        }

        final first = await service.probeBinary(
          fakeFfmpeg.path,
          expectedTool: 'ffmpeg',
          includeCapabilities: true,
          useCache: true,
          startProcess: starter,
        );
        expect(first.isValid, isTrue);
        expect(first.version, '7.1.0');
        expect(first.capabilities?.hasShowSpectrumPic, isTrue);
        expect(first.capabilities?.hasLibMp3Lame, isTrue);
        expect(calls, 3);

        final cached = await service.probeBinary(
          fakeFfmpeg.path,
          expectedTool: 'ffmpeg',
          includeCapabilities: true,
          useCache: true,
          startProcess: starter,
        );
        expect(cached.isValid, isTrue);
        expect(cached.version, '7.1.0');
        expect(calls, 3);

        fakeFfmpeg.writeAsStringSync('modified');
        final invalidated = await service.probeBinary(
          fakeFfmpeg.path,
          expectedTool: 'ffmpeg',
          includeCapabilities: true,
          useCache: true,
          startProcess: starter,
        );
        expect(invalidated.isValid, isTrue);
        expect(calls, 6);

        await service.probeBinary(
          fakeFfmpeg.path,
          expectedTool: 'ffmpeg',
          includeCapabilities: true,
          useCache: true,
          bypassCache: true,
          startProcess: starter,
        );
        expect(calls, 9);
      },
    );

    test('resolveDetailed validates executables when requested', () async {
      final result = await service.resolveDetailed(
        customFfmpegPath: fakeFfmpeg.path,
        customFfprobePath: fakeFfprobe.path,
        validateExecutables: true,
        startProcess: (exe, args) async => FakeProcess(
          exitCode: exe == fakeFfmpeg.path ? 1 : 0,
          stdoutBytes: utf8.encode(
            exe == fakeFfmpeg.path ? 'not ffmpeg' : 'ffprobe version 7.1.0',
          ),
        ),
      );
      expect(result.isFound, isFalse);
      expect(result.errorKind, FfmpegBinaryErrorKind.customFfmpegInvalid);
      expect(result.errorPath, fakeFfmpeg.path);
    });
  });
}
