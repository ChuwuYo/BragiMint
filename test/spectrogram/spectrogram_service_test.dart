import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:bragimint/constants.dart';
import 'package:bragimint/models/spectrogram_models.dart';
import 'package:bragimint/services/spectrogram_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/image_fixtures.dart';
import '../support/process_fakes.dart';

void main() {
  group('SpectrogramService.buildArguments', () {
    test('builds expected showspectrumpic args for palettes and ranges', () {
      for (final palette in SpectrogramColorPalette.values) {
        final args = SpectrogramService.buildArguments(
          filePath: 'track.flac',
          options: SpectrogramViewOptions(palette: palette),
        );
        expect(args, contains('-filter_complex'));
        expect(args, isNot(contains('-lavfi')));
        expect(args, contains('-map'));
        expect(args, contains('[spec]'));
        expect(args, contains('pipe:1'));
        expect(args, contains('png'));
        final joined = args.join(' ');
        expect(joined, contains('[0:a:0]showspectrumpic='));
        expect(joined, contains('color=${palette.name}'));
        expect(joined, contains('legend=0'));
        expect(joined, isNot(contains('legend=1')));
        expect(joined, contains('stop=0'));
      }
    });

    test('clamps stop frequency to 0 when target >= Nyquist', () {
      const options24k = SpectrogramViewOptions(
        frequencyRange: SpectrogramFrequencyRange.upTo24k,
      );
      expect(options24k.stopFrequencyHz(sampleRate: 44100), 0);
      expect(options24k.stopFrequencyHz(sampleRate: 48000), 0);
      expect(options24k.stopFrequencyHz(sampleRate: 96000), 24000);

      const options16k = SpectrogramViewOptions(
        frequencyRange: SpectrogramFrequencyRange.upTo16k,
      );
      expect(options16k.stopFrequencyHz(sampleRate: 44100), 16000);
      expect(options16k.stopFrequencyHz(sampleRate: null), 16000);
    });
  });

  group('SpectrogramService.generateSpectrogram', () {
    test('returns valid PNG bytes from stdout', () async {
      final service = SpectrogramService(
        processStarter: (_, _) async =>
            FakeProcess(stdoutBytes: samplePngBytes),
      );
      final bytes = await service.generateSpectrogram(
        ffmpegExecutablePath: 'ffmpeg',
        filePath: 'song.flac',
        options: const SpectrogramViewOptions(),
      );
      expect(bytes, samplePngBytes);
    });

    test('rejects invalid PNG output', () async {
      final service = SpectrogramService(
        processStarter: (_, _) async =>
            FakeProcess(stdoutBytes: utf8.encode('not-a-png')),
      );
      await expectLater(
        service.generateSpectrogram(
          ffmpegExecutablePath: 'ffmpeg',
          filePath: 'song.flac',
          options: const SpectrogramViewOptions(),
        ),
        throwsA(
          isA<SpectrogramException>().having(
            (e) => e.kind,
            'kind',
            SpectrogramErrorKind.invalidOutput,
          ),
        ),
      );
    });

    test('rejects output exceeding maxOutputBytes and kills process', () async {
      final controller = StreamController<List<int>>();
      final exitCompleter = Completer<int>();
      final proc = FakeProcess(
        stdoutStream: controller.stream,
        exitCodeCompleter: exitCompleter,
      );
      final service = SpectrogramService(
        maxOutputBytes: 16,
        killGracePeriod: const Duration(milliseconds: 20),
        processStarter: (_, _) async => proc,
      );

      final future = service.generateSpectrogram(
        ffmpegExecutablePath: 'ffmpeg',
        filePath: 'huge.flac',
        options: const SpectrogramViewOptions(),
      );
      await Future<void>.delayed(Duration.zero);
      controller.add(List<int>.filled(32, 1));
      await expectLater(
        future,
        throwsA(
          isA<SpectrogramException>().having(
            (e) => e.kind,
            'kind',
            SpectrogramErrorKind.invalidOutput,
          ),
        ),
      );
      await controller.close();
      expect(proc.killed, isTrue);
    });

    test(
      'returns promptly on non-zero exit with stderr classification',
      () async {
        final largeStderr = '${'x' * (12 * 1024)} Permission denied';
        final noAudioService = SpectrogramService(
          processStarter: (_, _) async => FakeProcess(
            exitCode: 1,
            stderrStream: Stream.value(
              utf8.encode("Stream specifier ':a:0' matches no streams."),
            ),
          ),
        );
        await expectLater(
          noAudioService.generateSpectrogram(
            ffmpegExecutablePath: 'ffmpeg',
            filePath: 'video_only.mp4',
            options: const SpectrogramViewOptions(),
          ),
          throwsA(
            isA<SpectrogramException>().having(
              (e) => e.kind,
              'kind',
              SpectrogramErrorKind.noAudioStream,
            ),
          ),
        );

        final truncatedService = SpectrogramService(
          processStarter: (_, _) async => FakeProcess(
            exitCode: 1,
            stderrStream: Stream.value(utf8.encode(largeStderr)),
          ),
        );
        await expectLater(
          truncatedService.generateSpectrogram(
            ffmpegExecutablePath: 'ffmpeg',
            filePath: 'big_err.flac',
            options: const SpectrogramViewOptions(),
          ),
          throwsA(
            isA<SpectrogramException>()
                .having(
                  (e) => e.kind,
                  'kind',
                  SpectrogramErrorKind.processFailed,
                )
                .having(
                  (e) => e.detail?.length,
                  'detail length <= 8192',
                  lessThanOrEqualTo(8 * 1024),
                ),
          ),
        );
      },
    );

    test('maps ProcessException on start to processFailed', () async {
      final service = SpectrogramService(
        processStarter: (_, _) async =>
            throw const ProcessException('ffmpeg', [], 'spawn failed'),
      );
      await expectLater(
        service.generateSpectrogram(
          ffmpegExecutablePath: 'ffmpeg',
          filePath: 'song.flac',
          options: const SpectrogramViewOptions(),
        ),
        throwsA(
          isA<SpectrogramException>().having(
            (e) => e.kind,
            'kind',
            SpectrogramErrorKind.processFailed,
          ),
        ),
      );
    });

    test('throws immediately when cancelToken is already cancelled', () async {
      var started = false;
      final service = SpectrogramService(
        processStarter: (_, _) async {
          started = true;
          return FakeProcess(stdoutBytes: samplePngBytes);
        },
      );
      final token = SpectrogramCancelToken()..cancel();
      await expectLater(
        service.generateSpectrogram(
          ffmpegExecutablePath: 'ffmpeg',
          filePath: 'song.flac',
          options: const SpectrogramViewOptions(),
          cancelToken: token,
        ),
        throwsA(isA<SpectrogramCancelledException>()),
      );
      expect(started, isFalse);
    });

    test(
      'statFile returns fingerprint for file and null for missing path',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'bragimint_spec_stat_',
        );
        try {
          final file = File('${dir.path}${Platform.pathSeparator}sample.flac');
          await file.writeAsBytes(samplePngBytes);
          final fp = await SpectrogramService.statFile(file.path);
          expect(fp, isNotNull);
          expect(fp!.sizeBytes, samplePngBytes.length);

          final missing = await SpectrogramService.statFile(
            '${dir.path}${Platform.pathSeparator}missing.flac',
          );
          expect(missing, isNull);
        } finally {
          await dir.delete(recursive: true);
        }
      },
    );

    test('classifies stderr errors accurately', () {
      expect(
        SpectrogramService.classifyStderr(
          "Stream map '0:a:0' matches no streams.",
        ),
        SpectrogramErrorKind.noAudioStream,
      );
      expect(
        SpectrogramService.classifyStderr('No such file or directory'),
        SpectrogramErrorKind.fileNotFound,
      );
      expect(
        SpectrogramService.classifyStderr('Permission denied'),
        SpectrogramErrorKind.permissionDenied,
      );
      expect(
        SpectrogramService.classifyStderr('Conversion failed'),
        SpectrogramErrorKind.processFailed,
      );
    });

    test('cancels in-flight process cooperatively', () async {
      final proc = FakeProcess(hang: true);
      final token = SpectrogramCancelToken();
      final service = SpectrogramService(
        killGracePeriod: const Duration(milliseconds: 20),
        processStarter: (_, _) async => proc,
      );

      final future = service.generateSpectrogram(
        ffmpegExecutablePath: 'ffmpeg',
        filePath: 'song.flac',
        options: const SpectrogramViewOptions(),
        cancelToken: token,
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      token.cancel();

      await expectLater(future, throwsA(isA<SpectrogramCancelledException>()));
      expect(proc.killSignals, contains(ProcessSignal.sigterm));
    });

    test('terminates late-starting process after cancel', () async {
      final startCompleter = Completer<Process>();
      final lateProc = FakeProcess(hang: true);
      final token = SpectrogramCancelToken();
      final service = SpectrogramService(
        killGracePeriod: const Duration(milliseconds: 20),
        processStarter: (_, _) => startCompleter.future,
      );

      final future = service.generateSpectrogram(
        ffmpegExecutablePath: 'ffmpeg',
        filePath: 'song.flac',
        options: const SpectrogramViewOptions(),
        cancelToken: token,
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      token.cancel();

      await expectLater(future, throwsA(isA<SpectrogramCancelledException>()));
      startCompleter.complete(lateProc);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(lateProc.killed, isTrue);
    });

    test('escalates kill and throws timeout on hang', () async {
      final hungProc = FakeProcess(hang: true);
      final service = SpectrogramService(
        timeout: const Duration(milliseconds: 25),
        killGracePeriod: const Duration(milliseconds: 20),
        processStarter: (_, _) async => hungProc,
      );

      await expectLater(
        service.generateSpectrogram(
          ffmpegExecutablePath: 'ffmpeg',
          filePath: 'slow.flac',
          options: const SpectrogramViewOptions(),
        ),
        throwsA(
          isA<SpectrogramException>().having(
            (e) => e.kind,
            'kind',
            SpectrogramErrorKind.timeout,
          ),
        ),
      );
      expect(hungProc.killSignals, [
        ProcessSignal.sigterm,
        ProcessSignal.sigkill,
      ]);
    });

    test(
      'cancels promptly when process exits with unclosed stdout pipe',
      () async {
        final stdoutController = StreamController<List<int>>();
        addTearDown(stdoutController.close);
        final proc = FakeProcess(
          exitCode: 0,
          stdoutStream: stdoutController.stream,
        );
        final token = SpectrogramCancelToken();
        final service = SpectrogramService(
          killGracePeriod: const Duration(milliseconds: 20),
          processStarter: (_, _) async => proc,
        );

        final future = service.generateSpectrogram(
          ffmpegExecutablePath: 'ffmpeg',
          filePath: 'dangling_pipe.flac',
          options: const SpectrogramViewOptions(),
          cancelToken: token,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        token.cancel();

        await expectLater(
          future.timeout(const Duration(seconds: 2)),
          throwsA(isA<SpectrogramCancelledException>()),
        );
      },
    );
  });

  test('buildExportFileName sanitizes invalid names and traversal', () {
    expect(
      SpectrogramService.buildExportFileName(r'C:\Music\01: Track?.flac'),
      '01_ Track__spectrogram.png',
    );
    expect(
      SpectrogramService.buildExportFileName('../..'),
      'spectrogram_spectrogram.png',
    );
    expect(
      SpectrogramService.buildExportFileName('/music/song.mp3'),
      'song_spectrogram.png',
    );
  });

  final hasFfmpeg = _detectFfmpeg();
  test(
    'real ffmpeg smoke test renders valid PNG from synthesized WAV',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'bragimint_spec_smoke_',
      );
      try {
        final wavFile = File('${dir.path}${Platform.pathSeparator}tone.wav');
        await wavFile.writeAsBytes(_buildSineWaveWavBytes());

        final service = SpectrogramService();
        final pngBytes = await service.generateSpectrogram(
          ffmpegExecutablePath: 'ffmpeg',
          filePath: wavFile.path,
          options: const SpectrogramViewOptions(),
          sampleRate: 44100,
        );
        expect(SpectrogramService.isValidPng(pngBytes), isTrue);
        expect(pngBytes.length, greaterThan(100));
      } finally {
        await dir.delete(recursive: true);
      }
    },
    skip: hasFfmpeg ? false : 'ffmpeg not available in PATH',
  );
}

bool _detectFfmpeg() {
  try {
    return Process.runSync('ffmpeg', const ['-version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

Uint8List _buildSineWaveWavBytes({
  int sampleRate = 44100,
  int durationMillis = 100,
}) {
  final sampleCount = (sampleRate * durationMillis) ~/ 1000;
  final dataSize = sampleCount * 2;
  final buffer = ByteData(44 + dataSize);
  void writeAscii(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      buffer.setUint8(offset + i, value.codeUnitAt(i));
    }
  }

  writeAscii(0, 'RIFF');
  buffer.setUint32(4, 36 + dataSize, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  buffer.setUint32(16, 16, Endian.little);
  buffer.setUint16(20, 1, Endian.little);
  buffer.setUint16(22, 1, Endian.little);
  buffer.setUint32(24, sampleRate, Endian.little);
  buffer.setUint32(28, sampleRate * 2, Endian.little);
  buffer.setUint16(32, 2, Endian.little);
  buffer.setUint16(34, 16, Endian.little);
  writeAscii(36, 'data');
  buffer.setUint32(40, dataSize, Endian.little);

  for (var i = 0; i < sampleCount; i++) {
    final sample = (math.sin(2 * math.pi * 1000 * i / sampleRate) * 16000)
        .round();
    buffer.setInt16(44 + i * 2, sample, Endian.little);
  }
  return buffer.buffer.asUint8List();
}
