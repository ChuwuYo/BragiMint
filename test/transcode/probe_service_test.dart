import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:bragimint/constants.dart';
import 'package:bragimint/models/audio_probe_info.dart';
import 'package:bragimint/services/probe_service.dart';
import 'package:bragimint/services/transcode_task_queue.dart';

import '../support/process_fakes.dart';

String _ffprobeJson({
  required String codec,
  String? sampleRate,
  Object? bitsPerRawSample,
  Object? bitsPerSample,
  String? sampleFmt,
  String? bitRate,
  String? duration,
  String? formatDuration,
  String? filename,
}) => jsonEncode({
  'streams': [
    {
      'codec_type': 'audio',
      'codec_name': codec,
      'sample_rate': ?sampleRate,
      'bits_per_raw_sample': ?bitsPerRawSample,
      'bits_per_sample': ?bitsPerSample,
      'sample_fmt': ?sampleFmt,
      'bit_rate': ?bitRate,
      'duration': ?duration,
    },
  ],
  'format': {
    'filename': ?filename,
    'bit_rate': ?bitRate,
    'duration': ?(formatDuration ?? duration),
  },
});

void main() {
  final service = ProbeService(ffprobeExecutablePath: 'ffprobe');

  group('ProbeService.parseProbeOutput', () {
    test('parses ALAC and AAC in m4a container', () {
      final alac = service.parseProbeOutput(
        'album-track.m4a',
        _ffprobeJson(
          codec: 'alac',
          sampleRate: '44100',
          bitsPerRawSample: '24',
          sampleFmt: 's32p',
          bitRate: '921600',
          duration: '12.5',
        ),
      );
      expect(
        (alac.kind, alac.sampleRate, alac.bitDepth, alac.durationSeconds),
        (AudioEncodingKind.alac, 44100, 24, 12.5),
      );

      final aac = service.parseProbeOutput(
        'album-track.m4a',
        _ffprobeJson(
          codec: 'aac',
          sampleRate: '44100',
          sampleFmt: 'fltp',
          bitRate: '256000',
          formatDuration: '5.0',
        ),
      );
      expect(
        (aac.kind, aac.bitRate, aac.durationSeconds),
        (AudioEncodingKind.aac, 256000, 5.0),
      );
    });

    test(
      'resolves bit depth fallbacks and keeps ambiguous formats unknown',
      () {
        final wav24 = service.parseProbeOutput(
          'track.wav',
          _ffprobeJson(
            codec: 'pcm_s24le',
            sampleRate: '48000',
            bitsPerSample: 24,
            sampleFmt: 's32',
            formatDuration: '30.0',
          ),
        );
        expect(
          (wav24.kind, wav24.bitDepth, wav24.sampleRate),
          (AudioEncodingKind.wav, 24, 48000),
        );

        final s32 = service.parseProbeOutput(
          'track.flac',
          _ffprobeJson(
            codec: 'flac',
            sampleRate: '48000',
            sampleFmt: 's32',
            formatDuration: '30.0',
          ),
        );
        expect((s32.kind, s32.bitDepth), (AudioEncodingKind.flac, null));

        final unknown = service.parseProbeOutput(
          'track.flac',
          _ffprobeJson(
            codec: 'flac',
            sampleRate: '44100',
            sampleFmt: 'unknown_fmt',
            formatDuration: '12.0',
          ),
        );
        expect(
          (unknown.kind, unknown.bitDepth),
          (AudioEncodingKind.flac, null),
        );

        final wav32 = service.parseProbeOutput(
          'track.wav',
          _ffprobeJson(
            codec: 'pcm_s32le',
            sampleRate: '96000',
            bitsPerSample: 32,
            sampleFmt: 's32',
            formatDuration: '42.0',
          ),
        );
        expect((wav32.kind, wav32.bitDepth), (AudioEncodingKind.wav, 32));

        final float32 = service.parseProbeOutput(
          'track.wav',
          _ffprobeJson(
            codec: 'pcm_f32le',
            sampleRate: '96000',
            sampleFmt: 'fltp',
            formatDuration: '42.0',
          ),
        );
        expect(
          (float32.kind, float32.bitDepth, float32.sampleRate),
          (AudioEncodingKind.wav, 32, 96000),
        );
      },
    );

    test('parses JSON with non-standard backslash escapes in paths', () {
      final info = service.parseProbeOutput(
        'song.flac',
        _ffprobeJson(
          codec: 'flac',
          sampleRate: '44100',
          bitsPerRawSample: '16',
          sampleFmt: 's16',
          filename: r'E:\Music\song.flac',
          formatDuration: '3.0',
        ),
      );
      expect(
        (info.kind, info.sampleRate, info.bitDepth),
        (AudioEncodingKind.flac, 44100, 16),
      );
    });
  });

  group('ProbeService.parseProbeKeyValueOutput', () {
    test('parses bitrate, duration, and mixed stream/format lines', () {
      final a = service.parseProbeKeyValueOutput(
        'track.mp3',
        'codec_name=mp3\nsample_fmt=fltp\nsample_rate=44100\nbit_rate=320000\nduration=123.456\n',
      );
      expect(
        (a.kind, a.sampleRate, a.bitRate),
        (AudioEncodingKind.mp3, 44100, 320000),
      );
      expect(a.durationSeconds, closeTo(123.456, 0.0001));

      final b = service.parseProbeKeyValueOutput(
        'track.mp3',
        'codec_name=mp3\nsample_fmt=fltp\nsample_rate=44100\nbit_rate=319872\nduration=12.34\nbits_per_raw_sample=0\nbits_per_sample=0\n',
      );
      expect((b.kind, b.bitRate), (AudioEncodingKind.mp3, 319872));
      expect(b.durationSeconds, closeTo(12.34, 0.0001));
    });
  });

  test(
    'probeFile requests bitrate and duration and parses JSON output',
    () async {
      late List<String> capturedArgs;
      final kvProbe = ProbeService(
        ffprobeExecutablePath: 'ffprobe',
        runner: (_, args) async {
          capturedArgs = args;
          return 'codec_name=mp3\nsample_fmt=fltp\nsample_rate=44100\nbit_rate=320000\nduration=1.0\n';
        },
      );
      await kvProbe.probeFile('demo.mp3');
      final idx = capturedArgs.indexOf('-show_entries');
      expect(idx, greaterThanOrEqualTo(0));
      expect(
        capturedArgs[idx + 1],
        allOf(contains('bit_rate'), contains('duration')),
      );

      final jsonProbe = ProbeService(
        ffprobeExecutablePath: 'ffprobe',
        runner: (_, _) async => _ffprobeJson(
          codec: 'mp3',
          sampleFmt: 'fltp',
          sampleRate: '44100',
          bitRate: '320000',
          duration: '8.0',
        ),
      );
      final info = await jsonProbe.probeFile('demo.mp3');
      expect(
        (info.kind, info.sampleRate, info.bitRate, info.durationSeconds),
        (AudioEncodingKind.mp3, 44100, 320000, 8.0),
      );
    },
  );

  group('ProbeService diagnostic log helpers', () {
    test('appends ordered fields, truncates output, and resets safely', () {
      final previousCwd = Directory.current;
      final tempDir = Directory.systemTemp.createTempSync('bragimint-log-');
      Directory.current = tempDir;
      addTearDown(() {
        Directory.current = previousCwd;
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final logFile = File(
        p.join(
          tempDir.path,
          AppConstants.logsDirectoryName,
          AppConstants.probeErrorLogFileName,
        ),
      );
      expect(logFile.existsSync(), isFalse);
      // Resetting a missing file is a silent no-op.
      ProbeService.resetDiagnosticLog(
        AppConstants.probeErrorLogFileName,
        useLinuxXdg: false,
      );

      final longOutput = 'x' * 4010;
      ProbeService.appendDiagnosticLog(
        fileName: AppConstants.probeErrorLogFileName,
        stage: 'json_parse',
        fields: {'file': 'song.flac', 'message': 'bad json'},
        rawOutput: longOutput,
        maxPreviewChars: 4000,
        useLinuxXdg: false,
      );
      final first = logFile.readAsStringSync();
      expect(first, matches(RegExp(r'^\[[^\]]+\] stage=json_parse\r?\n')));
      expect(
        first,
        contains(
          'file=song.flac\nmessage=bad json\noutput=\n${'x' * 4000}\n...[truncated]\n---\n',
        ),
      );

      // Appends subsequent entries without overwriting existing ones.
      ProbeService.appendDiagnosticLog(
        fileName: AppConstants.probeErrorLogFileName,
        stage: 'second_stage',
        fields: {'file': 'song2.flac'},
        rawOutput: 'ok',
        maxPreviewChars: 4000,
        useLinuxXdg: false,
      );
      final appended = logFile.readAsStringSync();
      expect(appended, contains('stage=json_parse'));
      expect(
        appended,
        contains('stage=second_stage\nfile=song2.flac\noutput=\nok\n---\n'),
      );

      // Appends without overwriting and honors larger transcode cap.
      ProbeService.appendDiagnosticLog(
        fileName: AppConstants.transcodeErrorLogFileName,
        stage: 'ffmpeg_exit',
        fields: {
          'input': 'in.wav',
          'planned': 'out.flac',
          'temp': 'tmp.flac',
          'message': 'exit 1',
        },
        rawOutput: 'y' * 6005,
        maxPreviewChars: 6000,
        useLinuxXdg: false,
      );
      final transcodeLog = File(
        p.join(
          tempDir.path,
          AppConstants.logsDirectoryName,
          AppConstants.transcodeErrorLogFileName,
        ),
      );
      final transcodeContent = transcodeLog.readAsStringSync();
      expect(
        transcodeContent,
        contains(
          'input=in.wav\nplanned=out.flac\ntemp=tmp.flac\nmessage=exit 1\noutput=\n${'y' * 6000}\n...[truncated]\n---\n',
        ),
      );

      TranscodeTaskQueue.resetTranscodeErrorLog(useLinuxXdg: false);
      expect(transcodeLog.readAsStringSync(), isEmpty);

      ProbeService.resetDiagnosticLog(
        AppConstants.probeErrorLogFileName,
        useLinuxXdg: false,
      );
      expect(logFile.readAsStringSync(), isEmpty);
    });

    test('falls back on log write failures and resets fallback entries', () {
      final previousCwd = Directory.current;
      final tempDir = Directory.systemTemp.createTempSync('bragimint-log-fb-');
      final fallbackDir = Directory(p.join(tempDir.path, 'xdg-logs'));
      final primaryDir = Directory(
        p.join(tempDir.path, AppConstants.logsDirectoryName),
      );
      Directory.current = tempDir;
      addTearDown(() {
        Directory.current = previousCwd;
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      // Simulate existing primary logs directory where creating/appending the
      // log file fails (same failure path as a read-only dir or file on Linux).
      Directory(
        p.join(primaryDir.path, AppConstants.probeErrorLogFileName),
      ).createSync(recursive: true);

      ProbeService.appendDiagnosticLog(
        fileName: AppConstants.probeErrorLogFileName,
        stage: 'fallback_stage',
        fields: const {'file': 'track.flac'},
        rawOutput: 'detail',
        maxPreviewChars: 100,
        fallbackDirectory: fallbackDir,
        useLinuxXdg: false,
      );

      final fallbackFile = File(
        p.join(fallbackDir.path, AppConstants.probeErrorLogFileName),
      );
      expect(fallbackFile.existsSync(), isTrue);
      expect(fallbackFile.readAsStringSync(), contains('stage=fallback_stage'));

      ProbeService.resetDiagnosticLog(
        AppConstants.probeErrorLogFileName,
        fallbackDirectory: fallbackDir,
        useLinuxXdg: false,
      );
      expect(fallbackFile.readAsStringSync(), isEmpty);
    });

    test(
      'prefers XDG_STATE_HOME over cwd on Linux and falls back when unavailable',
      () {
        final previousCwd = Directory.current;
        final tempDir = Directory.systemTemp.createTempSync('bragimint-xdg-');
        final xdgDir = Directory(p.join(tempDir.path, 'state'));
        final homeDir = Directory(p.join(tempDir.path, 'home'));
        Directory.current = tempDir;
        addTearDown(() {
          Directory.current = previousCwd;
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final xdgEnv = {'XDG_STATE_HOME': xdgDir.path, 'HOME': homeDir.path};
        ProbeService.appendDiagnosticLog(
          fileName: AppConstants.probeErrorLogFileName,
          stage: 'xdg_primary',
          fields: const {'file': 'a.flac'},
          rawOutput: 'ok',
          maxPreviewChars: 100,
          environment: xdgEnv,
          useLinuxXdg: true,
        );
        final xdgLog = File(
          p.join(
            xdgDir.path,
            AppConstants.appName,
            AppConstants.logsDirectoryName,
            AppConstants.probeErrorLogFileName,
          ),
        );
        final cwdLog = File(
          p.join(
            tempDir.path,
            AppConstants.logsDirectoryName,
            AppConstants.probeErrorLogFileName,
          ),
        );
        expect(xdgLog.existsSync(), isTrue);
        expect(xdgLog.readAsStringSync(), contains('stage=xdg_primary'));
        expect(cwdLog.existsSync(), isFalse);

        // Relative XDG_STATE_HOME is ignored per spec in favor of HOME/.local/state.
        ProbeService.appendDiagnosticLog(
          fileName: AppConstants.probeErrorLogFileName,
          stage: 'home_fallback',
          fields: const {'file': 'b.flac'},
          rawOutput: 'ok',
          maxPreviewChars: 100,
          environment: {
            'XDG_STATE_HOME': 'relative/path',
            'HOME': homeDir.path,
          },
          useLinuxXdg: true,
        );
        final homeLog = File(
          p.join(
            homeDir.path,
            '.local/state',
            AppConstants.appName,
            AppConstants.logsDirectoryName,
            AppConstants.probeErrorLogFileName,
          ),
        );
        expect(homeLog.existsSync(), isTrue);
        expect(homeLog.readAsStringSync(), contains('stage=home_fallback'));

        // Without XDG_STATE_HOME or HOME, falls back to cwd/logs.
        ProbeService.appendDiagnosticLog(
          fileName: AppConstants.probeErrorLogFileName,
          stage: 'cwd_fallback',
          fields: const {'file': 'c.flac'},
          rawOutput: 'ok',
          maxPreviewChars: 100,
          environment: const {},
          useLinuxXdg: true,
        );
        expect(cwdLog.existsSync(), isTrue);
        expect(cwdLog.readAsStringSync(), contains('stage=cwd_fallback'));

        ProbeService.resetDiagnosticLog(
          AppConstants.probeErrorLogFileName,
          environment: xdgEnv,
          useLinuxXdg: true,
        );
        expect(xdgLog.readAsStringSync(), isEmpty);
        expect(cwdLog.readAsStringSync(), isEmpty);
      },
    );

    test(
      'prefers LOCALAPPDATA over cwd for installed Windows builds and falls back cleanly',
      () {
        final previousCwd = Directory.current;
        final tempDir = Directory.systemTemp.createTempSync(
          'bragimint-winlog-',
        );
        final localDir = Directory(p.join(tempDir.path, 'local'));
        final roamingDir = Directory(p.join(tempDir.path, 'roaming'));
        Directory.current = tempDir;
        addTearDown(() {
          Directory.current = previousCwd;
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final winEnv = {
          'LOCALAPPDATA': localDir.path,
          'APPDATA': roamingDir.path,
        };
        ProbeService.appendDiagnosticLog(
          fileName: AppConstants.probeErrorLogFileName,
          stage: 'win_local',
          fields: const {'file': 'a.flac'},
          rawOutput: 'ok',
          maxPreviewChars: 100,
          environment: winEnv,
          useLinuxXdg: false,
          useWindowsUserLogs: true,
        );
        final localLog = File(
          p.join(
            localDir.path,
            AppConstants.appName,
            AppConstants.logsDirectoryName,
            AppConstants.probeErrorLogFileName,
          ),
        );
        final cwdLog = File(
          p.join(
            tempDir.path,
            AppConstants.logsDirectoryName,
            AppConstants.probeErrorLogFileName,
          ),
        );
        expect(localLog.existsSync(), isTrue);
        expect(localLog.readAsStringSync(), contains('stage=win_local'));
        expect(cwdLog.existsSync(), isFalse);

        // Falls back to APPDATA when LOCALAPPDATA is empty.
        ProbeService.appendDiagnosticLog(
          fileName: AppConstants.probeErrorLogFileName,
          stage: 'win_roaming',
          fields: const {'file': 'b.flac'},
          rawOutput: 'ok',
          maxPreviewChars: 100,
          environment: {'LOCALAPPDATA': '', 'APPDATA': roamingDir.path},
          useLinuxXdg: false,
          useWindowsUserLogs: true,
        );
        final roamingLog = File(
          p.join(
            roamingDir.path,
            AppConstants.appName,
            AppConstants.logsDirectoryName,
            AppConstants.probeErrorLogFileName,
          ),
        );
        expect(roamingLog.existsSync(), isTrue);
        expect(roamingLog.readAsStringSync(), contains('stage=win_roaming'));

        // Falls back to cwd/logs when neither variable is set.
        ProbeService.appendDiagnosticLog(
          fileName: AppConstants.probeErrorLogFileName,
          stage: 'win_cwd',
          fields: const {'file': 'c.flac'},
          rawOutput: 'ok',
          maxPreviewChars: 100,
          environment: const {},
          useLinuxXdg: false,
          useWindowsUserLogs: true,
        );
        expect(cwdLog.existsSync(), isTrue);
        expect(cwdLog.readAsStringSync(), contains('stage=win_cwd'));

        ProbeService.resetDiagnosticLog(
          AppConstants.probeErrorLogFileName,
          environment: winEnv,
          useLinuxXdg: false,
          useWindowsUserLogs: true,
        );
        expect(localLog.readAsStringSync(), isEmpty);
        expect(cwdLog.readAsStringSync(), isEmpty);
      },
    );

    test('rejects invalid and traversal log filenames', () {
      final previousCwd = Directory.current;
      final tempDir = Directory.systemTemp.createTempSync('bragimint-log-sec-');
      Directory.current = tempDir;
      addTearDown(() {
        Directory.current = previousCwd;
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      for (final badName in [
        '',
        '   ',
        '.',
        '..',
        '../escape.log',
        r'a\b.log',
      ]) {
        ProbeService.appendDiagnosticLog(
          fileName: badName,
          stage: 'test',
          fields: const {},
          rawOutput: 'secret',
          maxPreviewChars: 100,
        );
        ProbeService.resetDiagnosticLog(badName);
      }

      expect(
        Directory(
          p.join(tempDir.path, AppConstants.logsDirectoryName),
        ).existsSync(),
        isFalse,
      );
    });
  });

  test(
    'probeFile escalates kill and throws TimeoutException on hang',
    () async {
      final hungProcess = FakeProcess(hang: true);
      final hangingProbe = ProbeService(
        ffprobeExecutablePath: 'ffprobe',
        timeout: const Duration(milliseconds: 20),
        killGracePeriod: const Duration(milliseconds: 20),
        processStarter: (_, _) async => hungProcess,
      );

      await expectLater(
        hangingProbe.probeFile('hung.flac'),
        throwsA(isA<TimeoutException>()),
      );
      expect(hungProcess.killSignals, [
        ProcessSignal.sigterm,
        ProcessSignal.sigkill,
      ]);
    },
  );

  test(
    'probeFile terminates a process whose starter completes after timeout',
    () async {
      final startCompleter = Completer<Process>();
      final lateProcess = FakeProcess(hang: true);
      final probe = ProbeService(
        ffprobeExecutablePath: 'ffprobe',
        timeout: const Duration(milliseconds: 20),
        killGracePeriod: const Duration(milliseconds: 20),
        processStarter: (_, _) => startCompleter.future,
      );

      await expectLater(
        probe.probeFile('late.flac'),
        throwsA(isA<TimeoutException>()),
      );

      startCompleter.complete(lateProcess);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(lateProcess.killSignals, [
        ProcessSignal.sigterm,
        ProcessSignal.sigkill,
      ]);
    },
  );

  test('parseProbeOutput extracts channels from JSON output', () {
    final stereoJson = jsonEncode({
      'streams': [
        {
          'codec_type': 'audio',
          'codec_name': 'flac',
          'sample_rate': '48000',
          'bits_per_raw_sample': '24',
          'channels': 2,
          'duration': '60.0',
        },
      ],
      'format': {'duration': '60.0'},
    });
    expect(service.parseProbeOutput('stereo.flac', stereoJson).channels, 2);

    final surroundJson = jsonEncode({
      'streams': [
        {
          'codec_type': 'audio',
          'codec_name': 'flac',
          'sample_rate': '44100',
          'channels': 6,
          'duration': '12.0',
        },
      ],
      'format': {'duration': '12.0'},
    });
    expect(service.parseProbeOutput('surround.flac', surroundJson).channels, 6);
  });

  test('parseProbeKeyValueOutput and probeFile extract channels', () async {
    const stereoKv =
        'codec_name=flac\nsample_rate=48000\nbits_per_raw_sample=24\nchannels=2\nduration=60.0\n';
    const surroundKv =
        'codec_name=flac\nsample_rate=44100\nchannels=6\nduration=12.0\n';
    const missingKv =
        'codec_name=flac\nsample_rate=44100\nchannels=N/A\nduration=12.0\n';

    expect(service.parseProbeKeyValueOutput('s.flac', stereoKv).channels, 2);
    expect(service.parseProbeKeyValueOutput('m.flac', surroundKv).channels, 6);
    expect(
      service.parseProbeKeyValueOutput('n.flac', missingKv).channels,
      isNull,
    );

    final kvProbe = ProbeService(
      ffprobeExecutablePath: 'ffprobe',
      runner: (_, _) async => surroundKv,
    );
    expect((await kvProbe.probeFile('m.flac')).channels, 6);
  });
}
