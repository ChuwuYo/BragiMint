import 'dart:async';

import 'package:bragimint/models/audio_probe_info.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:bragimint/constants.dart';
import 'package:bragimint/providers/ffmpeg_binary_provider.dart';
import 'package:bragimint/providers/transcode_provider.dart';
import 'package:bragimint/services/ffmpeg_binary_service.dart';
import 'package:bragimint/services/file_task_coordinator.dart';

import '../support/process_fakes.dart';

void main() {
  group('numeric setting input', () {
    test('accepts allowed MP3 bitrate', () {
      final provider = TranscodeProvider();
      addTearDown(provider.dispose);

      provider.setMp3BitRateKbps(192);
      expect(provider.mp3BitRateKbps, 192);
    });

    test('accepts concurrency in range and rejects out-of-range values', () {
      final provider = TranscodeProvider();
      addTearDown(provider.dispose);

      expect(provider.trySetConcurrency(' 4 '), isTrue);
      expect(provider.concurrency, 4);

      expect(provider.trySetConcurrency('0'), isFalse);
      expect(provider.trySetConcurrency('6'), isFalse);
      expect(provider.concurrency, 4);
    });
  });

  test(
    'updates queued TranscodeItem inputPath on coordinator rename',
    () async {
      final coordinator = FileTaskCoordinator();
      final provider = TranscodeProvider(
        coordinator: coordinator,
        binaryService: const FakeBinaryService.found(),
        probeRunner: (_, args) async =>
            '{"format":{"format_name":"flac","duration":"120.0"},'
            '"streams":[{"codec_type":"audio","codec_name":"flac",'
            '"sample_rate":"96000","bits_per_raw_sample":"24"}]}',
      );
      addTearDown(provider.dispose);

      await provider.addFiles(['C:/Music/queued.flac']);
      final item = provider.items.single;
      item.status = TranscodeItemStatus.queued;

      coordinator.notifyFileRenamed(
        'C:/Music/queued.flac',
        'C:/Music/renamed.flac',
      );
      expect(identical(provider.items.single, item), isTrue);
      expect(item.inputPath, 'C:/Music/renamed.flac');
      expect(item.probeInfo?.path, 'C:/Music/renamed.flac');
    },
  );

  test(
    'syncs binary state from shared FfmpegBinaryProvider and exposes invalid error',
    () async {
      final shared = FfmpegBinaryProvider(
        binaryService: FakeBinaryService(
          resolveCallback: (customFfmpeg, customFfprobe) {
            if (customFfmpeg == 'bad_ffmpeg') {
              return const FfmpegBinaryResolution.error(
                FfmpegBinaryErrorKind.customFfmpegInvalid,
                errorPath: 'bad_ffmpeg',
              );
            }
            return FfmpegBinaryResolution.found(
              FfmpegBinaryPaths(
                ffmpegPath: customFfmpeg ?? 'auto_ffmpeg',
                ffprobePath: customFfprobe ?? 'auto_ffprobe',
                ffmpegSource: customFfmpeg != null
                    ? FfmpegBinarySource.custom
                    : FfmpegBinarySource.systemPath,
                ffprobeSource: customFfprobe != null
                    ? FfmpegBinarySource.custom
                    : FfmpegBinarySource.systemPath,
              ),
            );
          },
        ),
      );
      addTearDown(shared.dispose);

      final provider = TranscodeProvider(ffmpegProvider: shared);
      addTearDown(provider.dispose);

      await shared.setCustomBinaryPaths(ffmpegPath: 'bad_ffmpeg');
      expect(provider.binaryError, AppConstants.ffmpegCustomFfmpegInvalid);
      expect(provider.binaryErrorPath, 'bad_ffmpeg');
      expect(provider.binaryPaths, isNull);

      await shared.resetCustomBinaryPaths();
      expect(provider.binaryError, isNull);
      expect(provider.binaryPaths?.ffmpegPath, 'auto_ffmpeg');
    },
  );

  test(
    'addFiles and pickAndScanDirectory reserve busy ownership before first await',
    () async {
      var probeCalls = 0;
      final provider = TranscodeProvider(
        binaryService: const FakeBinaryService.found(),
        pickDirectory: () async => null,
        probeRunner: (_, _) async {
          probeCalls++;
          return 'codec_name=flac\nsample_fmt=s16\nsample_rate=44100\nbits_per_raw_sample=16\nduration=3.0\n';
        },
      );
      addTearDown(provider.dispose);
      await Future<void>.delayed(Duration.zero);

      final firstAdd = provider.addFiles(const ['a.flac']);
      expect(provider.isBusy, isTrue);
      final concurrentAdd = provider.addFiles(const ['b.flac']);
      await Future.wait([firstAdd, concurrentAdd]);

      expect(provider.isBusy, isFalse);
      expect(probeCalls, 1);
      expect(provider.items.map((e) => e.inputPath), ['a.flac']);
    },
  );

  test(
    'pickAndScanDirectory and startTranscoding reserve busy ownership before first await',
    () async {
      final dirGate = Completer<String?>();
      var pickCalls = 0;
      final provider = TranscodeProvider(
        binaryService: const FakeBinaryService.found(),
        pickDirectory: () {
          pickCalls++;
          return dirGate.future;
        },
      );
      addTearDown(provider.dispose);
      await Future<void>.delayed(Duration.zero);

      final firstPick = provider.pickAndScanDirectory();
      expect(provider.isBusy, isTrue);
      final concurrentPick = await provider.pickAndScanDirectory();
      final concurrentStart = await provider.startTranscoding();

      expect(concurrentPick.cancelled, isTrue);
      expect(concurrentStart.succeeded, 0);
      expect(pickCalls, 1);

      dirGate.complete(null);
      await firstPick;
      expect(provider.isBusy, isFalse);
    },
  );

  test(
    'TranscodeProvider validates missing output directory, recovers on re-pick, supports removeItem, replace guard, and re-evaluates completed items',
    () async {
      var dirExists = true;
      final existingFiles = <String>{'C:/music/a.flac', 'C:/music/b.flac'};
      final provider = TranscodeProvider(
        binaryService: const FakeBinaryService.found(),
        directoryExists: (_) => dirExists,
        fileExists: existingFiles.contains,
        probeRunner: (executable, arguments) async {
          return '''
codec_type=audio
codec_name=flac
sample_fmt=s32
sample_rate=96000
bits_per_raw_sample=24
duration=120.0
''';
        },
      );
      provider.setOutputMode(TranscodeOutputMode.outputDirectory);
      provider.setOutputDirectory('C:/fake/output');

      await provider.addFiles(const ['C:/music/a.flac', 'C:/music/b.flac']);
      expect(provider.totalFilesCount, 2);
      expect(
        provider.items.every((i) => i.status == TranscodeItemStatus.ready),
        isTrue,
      );

      // Non-empty list must survive an empty replace call.
      await provider.addFiles(const [], replace: true);
      expect(provider.totalFilesCount, 2);

      // removeItem removes a single track.
      provider.removeItem('C:/music/b.flac');
      expect(provider.totalFilesCount, 1);
      expect(provider.items.single.inputPath, 'C:/music/a.flac');

      // Missing directory marks outputDirectoryMissing, skips items, and blocks startTranscoding.
      dirExists = false;
      expect(provider.isOutputDirectoryMissing, isTrue);
      expect(provider.canStart, isFalse);
      final missingSummary = await provider.startTranscoding();
      expect(missingSummary.outputDirectoryMissing, isTrue);
      expect(
        provider.items.single.message,
        AppConstants.transcodeSkipOutputDirectoryMissing,
      );

      // Recreating the same folder and re-picking it recovers items to ready.
      dirExists = true;
      provider.setOutputDirectory('C:/fake/output');
      expect(provider.isOutputDirectoryMissing, isFalse);
      expect(provider.items.single.status, TranscodeItemStatus.ready);
      expect(provider.canStart, isTrue);

      // Completed item is re-evaluated when output format changes.
      provider.items.single.status = TranscodeItemStatus.success;
      provider.items.single.actualOutputPath = 'C:/fake/output/a.flac';
      provider.setOutputFormat(TranscodeOutputFormat.mp3);
      expect(provider.items.single.status, TranscodeItemStatus.ready);
      expect(provider.items.single.actualOutputPath, isNull);

      // Same-path replaceOriginal updated probeInfo does not upsample on preset change.
      provider.setOutputFormat(TranscodeOutputFormat.flac);
      provider.setOutputMode(TranscodeOutputMode.replaceOriginal);
      provider.items.single.probeInfo = const AudioProbeInfo(
        path: 'C:/music/a.flac',
        extension: 'flac',
        codecName: 'flac',
        kind: AudioEncodingKind.flac,
        sampleRate: 44100,
        bitDepth: 16,
      );
      provider.items.single.status = TranscodeItemStatus.success;
      provider.items.single.actualOutputPath = 'C:/music/a.flac';
      provider.setLosslessPreset(TranscodeLosslessPreset.cd24);
      expect(provider.items.single.status, TranscodeItemStatus.skipped);

      // Replace mode replaces list when non-empty.
      await provider.addFiles(const ['C:/music/b.flac'], replace: true);
      expect(provider.totalFilesCount, 1);
      expect(provider.items.single.inputPath, 'C:/music/b.flac');
    },
  );
}
