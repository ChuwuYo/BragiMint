import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bragimint/constants.dart';
import 'package:bragimint/models/spectrogram_models.dart';
import 'package:bragimint/providers/spectrogram_provider.dart';
import 'package:bragimint/services/ffmpeg_binary_service.dart';
import 'package:bragimint/services/file_task_coordinator.dart';
import 'package:bragimint/services/spectrogram_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/image_fixtures.dart';
import '../support/process_fakes.dart';

class _MutableBinaryService extends FfmpegBinaryService {
  _MutableBinaryService(this.isFound);

  final bool Function() isFound;

  @override
  Future<FfmpegBinaryResolution> resolveDetailed({
    String? customFfmpegPath,
    String? customFfprobePath,
    FfmpegSourceMode sourceMode = AppConstants.defaultFfmpegSourceMode,
    Future<Process> Function(String executable, List<String> arguments)?
    startProcess,
    Duration pathLookupTimeout = AppConstants.ffmpegPathLookupTimeout,
    bool validateExecutables = false,
    bool probeCapabilities = false,
    bool bypassValidationCache = false,
  }) async {
    if (isFound()) {
      return const FakeBinaryService.found().resolveDetailed();
    }
    return const FakeBinaryService.missing().resolveDetailed();
  }
}

class _FakeSpectrogramService extends SpectrogramService {
  _FakeSpectrogramService({this.onGenerate});

  final Future<Uint8List> Function(
    String filePath,
    SpectrogramViewOptions options,
    SpectrogramCancelToken? cancelToken,
  )?
  onGenerate;

  int callCount = 0;
  final List<String> requestedPaths = [];

  @override
  Future<Uint8List> generateSpectrogram({
    required String ffmpegExecutablePath,
    required String filePath,
    required SpectrogramViewOptions options,
    int? sampleRate,
    SpectrogramCancelToken? cancelToken,
  }) async {
    callCount++;
    requestedPaths.add(filePath);
    if (onGenerate != null) {
      return onGenerate!(filePath, options, cancelToken);
    }
    return samplePngBytes;
  }
}

void main() {
  test('bulk import adds 200 items immediately without triggering render', () {
    final service = _FakeSpectrogramService();
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: service,
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
    );
    addTearDown(provider.dispose);

    final paths = List.generate(200, (i) => '/music/track_$i.flac');
    final added = provider.addFiles(paths);
    expect(added, 200);
    expect(provider.totalFilesCount, 200);
    expect(service.callCount, 0);
    expect(provider.isDetailMode, isFalse);
  });

  test(
    'openTrack caches result and invalidates when file fingerprint changes',
    () async {
      var fingerprint = const SpectrogramFileFingerprint(
        sizeBytes: 1024,
        modifiedMicros: 1000,
      );
      final service = _FakeSpectrogramService();
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: service,
        fileStatResolver: (_) async => fingerprint,
        probeRunner: (_, _) async =>
            'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=180.0\n',
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/a.flac', '/music/b.flac']);
      await provider.openTrack('/music/a.flac');
      expect(service.callCount, 1);
      expect(provider.hasCachedSpectrogram('/music/a.flac'), isTrue);
      expect(provider.activeResult?.pngBytes, samplePngBytes);

      // Switch back to list and reopen same track -> cache hit (no extra render).
      provider.backToList();
      await provider.openTrack('/music/a.flac');
      expect(service.callCount, 1);

      // Modify file fingerprint -> cache invalidated -> re-renders.
      fingerprint = const SpectrogramFileFingerprint(
        sizeBytes: 2048,
        modifiedMicros: 2000,
      );
      await provider.openTrack('/music/a.flac');
      expect(service.callCount, 2);
    },
  );

  test(
    'rapid track switch cancels previous render and avoids stale overwrite',
    () async {
      final firstStarted = Completer<void>();
      final firstGate = Completer<Uint8List>();
      SpectrogramCancelToken? firstToken;
      final secondBytes = Uint8List.fromList([...samplePngBytes, 0]);
      final service = _FakeSpectrogramService(
        onGenerate: (path, options, cancelToken) async {
          if (path.endsWith('a.flac')) {
            firstToken = cancelToken;
            firstStarted.complete();
            return firstGate.future;
          }
          return secondBytes;
        },
      );
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: service,
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        probeRunner: (_, _) async =>
            'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=180.0\n',
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/a.flac', '/music/b.flac']);
      final openA = provider.openTrack('/music/a.flac');
      await firstStarted.future;

      final openB = provider.openTrack('/music/b.flac');
      await openB;
      expect(firstToken?.isCancelled, isTrue);
      expect(provider.selectedTrack?.filePath, '/music/b.flac');
      expect(provider.activeResult?.pngBytes, secondBytes);

      // Completing the superseded request must not overwrite track B.
      firstGate.complete(samplePngBytes);
      await openA;
      expect(provider.selectedTrack?.filePath, '/music/b.flac');
      expect(provider.activeResult?.pngBytes, secondBytes);
    },
  );

  test(
    'LRU cache evicts oldest entry past spectrogramCacheMaxEntries',
    () async {
      final service = _FakeSpectrogramService();
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: service,
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      final count = AppConstants.spectrogramCacheMaxEntries + 2;
      final paths = List.generate(count, (i) => '/music/t_$i.flac');
      provider.addFiles(paths);
      for (final path in paths) {
        await provider.openTrack(path);
      }

      expect(provider.cachedCount, AppConstants.spectrogramCacheMaxEntries);
      expect(provider.hasCachedSpectrogram(paths.first), isFalse);
      expect(provider.hasCachedSpectrogram(paths.last), isTrue);
    },
  );

  test('missing binary and missing file produce clear error kinds', () async {
    final missingBinProvider = SpectrogramProvider(
      binaryService: const FakeBinaryService.missing(),
      spectrogramService: _FakeSpectrogramService(),
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
    );
    addTearDown(missingBinProvider.dispose);
    missingBinProvider.addFiles(['/music/a.flac']);
    await missingBinProvider.openTrack('/music/a.flac');
    expect(
      missingBinProvider.renderErrorKind,
      SpectrogramErrorKind.binaryMissing,
    );

    final missingFileProvider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: _FakeSpectrogramService(),
      fileStatResolver: (_) async => null,
    );
    addTearDown(missingFileProvider.dispose);
    await missingFileProvider.refreshBinaryStatus();
    missingFileProvider.addFiles(['/music/gone.flac']);
    await missingFileProvider.openTrack('/music/gone.flac');
    expect(
      missingFileProvider.renderErrorKind,
      SpectrogramErrorKind.fileNotFound,
    );
  });

  test(
    'coordinator rename and replace update item, activeResult, and cache state',
    () async {
      final coordinator = FileTaskCoordinator();
      String? savedFileName;
      Uint8List? savedBytes;
      final service = _FakeSpectrogramService();
      final provider = SpectrogramProvider(
        coordinator: coordinator,
        binaryService: const FakeBinaryService.found(),
        spectrogramService: service,
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        probeRunner: (_, _) async =>
            'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=180.0\n',
        saveBinaryFile:
            ({
              required String fileName,
              required Uint8List bytes,
              String mimeType = 'application/octet-stream',
              String? dialogTitle,
              String? initialDirectory,
              List<String>? allowedExtensions,
            }) async {
              savedFileName = fileName;
              savedBytes = bytes;
              return '/exports/$fileName';
            },
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/old.wav']);
      await provider.openTrack('/music/old.wav');
      expect(provider.hasCachedSpectrogram('/music/old.wav'), isTrue);

      coordinator.notifyFileRenamed('/music/old.wav', '/music/new.wav');
      expect(provider.items.single.filePath, '/music/new.wav');
      expect(provider.activeResult?.filePath, '/music/new.wav');
      expect(provider.hasCachedSpectrogram('/music/new.wav'), isTrue);

      final exported = await provider.exportCurrentPng();
      expect(exported, '/exports/new_spectrogram.png');
      expect(savedFileName, 'new_spectrogram.png');
      expect(savedBytes, samplePngBytes);

      // Replacing with a new extension migrates the active item and re-renders.
      final callsBeforeReplace = service.callCount;
      coordinator.notifyFileReplaced('/music/new.wav', '/music/new.flac');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.items.single.filePath, '/music/new.flac');
      expect(provider.selectedTrack?.filePath, '/music/new.flac');
      expect(service.callCount, greaterThan(callsBeforeReplace));
    },
  );

  test('coordinator rename collision switches active track cleanly', () async {
    final coordinator = FileTaskCoordinator();
    final service = _FakeSpectrogramService();
    final provider = SpectrogramProvider(
      coordinator: coordinator,
      binaryService: const FakeBinaryService.found(),
      spectrogramService: service,
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      probeRunner: (_, _) async =>
          'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=180.0\n',
    );
    addTearDown(provider.dispose);
    await provider.refreshBinaryStatus();

    provider.addFiles(['/music/a.flac', '/music/b.flac']);
    await provider.openTrack('/music/a.flac');
    coordinator.notifyFileRenamed('/music/a.flac', '/music/b.flac');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(provider.items.single.filePath, '/music/b.flac');
    expect(provider.selectedTrack?.filePath, '/music/b.flac');
    expect(provider.activeResult?.filePath, '/music/b.flac');
  });

  test('LRU touch promotion keeps recently reopened track cached', () async {
    final service = _FakeSpectrogramService();
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: service,
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
    );
    addTearDown(provider.dispose);
    await provider.refreshBinaryStatus();

    final count = AppConstants.spectrogramCacheMaxEntries;
    final paths = List.generate(count + 1, (i) => '/music/lru_$i.flac');
    provider.addFiles(paths);
    for (var i = 0; i < count; i++) {
      await provider.openTrack(paths[i]);
    }
    // Touch the oldest entry so paths[1] becomes the least-recently-used item.
    await provider.openTrack(paths[0]);
    await provider.openTrack(paths[count]);
    expect(provider.hasCachedSpectrogram(paths[0]), isTrue);
    expect(provider.hasCachedSpectrogram(paths[1]), isFalse);
  });

  test(
    'cancelActiveAnalysis clears blank detail state and recovers binaryMissing',
    () async {
      var binFound = false;
      final service = _FakeSpectrogramService();
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.missing(),
        spectrogramService: service,
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      );
      addTearDown(provider.dispose);
      provider.addFiles(['/music/a.flac']);
      await provider.openTrack('/music/a.flac');
      expect(provider.renderErrorKind, SpectrogramErrorKind.binaryMissing);

      // Re-create with found binary to verify refreshBinaryStatus recovers.
      final foundProvider = SpectrogramProvider(
        binaryService: _MutableBinaryService(() => binFound),
        spectrogramService: service,
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        probeRunner: (_, _) async =>
            'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=180.0\n',
      );
      addTearDown(foundProvider.dispose);
      foundProvider.addFiles(['/music/a.flac']);
      await foundProvider.openTrack('/music/a.flac');
      expect(foundProvider.renderErrorKind, SpectrogramErrorKind.binaryMissing);

      binFound = true;
      await foundProvider.refreshBinaryStatus();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(foundProvider.renderErrorKind, isNull);
      expect(foundProvider.activeResult, isNotNull);

      // Cancelling while rendering with no active result exits blank detail mode.
      final gate = Completer<Uint8List>();
      final slowProvider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(
          onGenerate: (_, _, _) => gate.future,
        ),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      );
      addTearDown(slowProvider.dispose);
      await slowProvider.refreshBinaryStatus();
      slowProvider.addFiles(['/music/slow.flac']);
      final openFuture = slowProvider.openTrack('/music/slow.flac');
      await Future<void>.delayed(Duration.zero);
      slowProvider.cancelActiveAnalysis();
      expect(slowProvider.isRendering, isFalse);
      expect(slowProvider.isDetailMode, isFalse);
      gate.complete(samplePngBytes);
      await openFuture;
    },
  );

  test(
    'concurrent addDroppedPaths keeps isImporting true until all complete',
    () async {
      final gate1 = Completer<List<String>>();
      final gate2 = Completer<List<String>>();
      var call = 0;
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(),
        expandDroppedPaths: (_, {allowedExtensions}) =>
            call++ == 0 ? gate1.future : gate2.future,
      );
      addTearDown(provider.dispose);

      final f1 = provider.addDroppedPaths(['/music/dir1']);
      final f2 = provider.addDroppedPaths(['/music/dir2']);
      expect(provider.isImporting, isTrue);

      gate2.complete(['/music/b.flac']);
      await f2;
      expect(provider.isImporting, isTrue);

      gate1.complete(['/music/a.flac']);
      await f1;
      expect(provider.isImporting, isFalse);
      expect(provider.totalFilesCount, 2);
    },
  );

  test('addFiles(replace: true) resets isRendering cleanly', () async {
    final started = Completer<void>();
    final gate = Completer<Uint8List>();
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: _FakeSpectrogramService(
        onGenerate: (_, _, _) {
          if (!started.isCompleted) started.complete();
          return gate.future;
        },
      ),
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      probeRunner: (_, _) async =>
          'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=180.0\n',
    );
    addTearDown(provider.dispose);
    await provider.refreshBinaryStatus();

    provider.addFiles(['/music/a.flac']);
    final openFuture = provider.openTrack('/music/a.flac');
    await started.future;
    expect(provider.isRendering, isTrue);

    provider.addFiles(['/music/b.flac'], replace: true);
    expect(provider.isRendering, isFalse);
    expect(provider.isDetailMode, isFalse);
    gate.completeError(const SpectrogramCancelledException());
    await openFuture;
  });

  test(
    'rapid track switch handles SpectrogramCancelledException cleanly',
    () async {
      final firstStarted = Completer<void>();
      final service = _FakeSpectrogramService(
        onGenerate: (path, options, cancelToken) async {
          if (path.endsWith('first.flac')) {
            firstStarted.complete();
            await cancelToken!.cancelled;
            throw const SpectrogramCancelledException();
          }
          return samplePngBytes;
        },
      );
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: service,
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/first.flac', '/music/second.flac']);
      final openFirst = provider.openTrack('/music/first.flac');
      await firstStarted.future;
      await provider.openTrack('/music/second.flac');
      await openFirst;
      expect(provider.isRendering, isFalse);
      expect(provider.selectedTrack?.filePath, '/music/second.flac');
      expect(provider.activeResult, isNotNull);
    },
  );

  test(
    'exportCurrentPng aborts when expectedResult no longer matches activeResult',
    () async {
      var saveCalls = 0;
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        saveBinaryFile:
            ({
              required String fileName,
              required Uint8List bytes,
              String mimeType = 'application/octet-stream',
              String? dialogTitle,
              String? initialDirectory,
              List<String>? allowedExtensions,
            }) async {
              saveCalls++;
              return '/exports/$fileName';
            },
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/a.flac', '/music/b.flac']);
      await provider.openTrack('/music/a.flac');
      final resultA = provider.activeResult!;

      await provider.openTrack('/music/b.flac');
      expect(provider.selectedTrack?.filePath, '/music/b.flac');

      final saved = await provider.exportCurrentPng(
        pngBytesOverride: resultA.pngBytes,
        expectedResult: resultA,
      );
      expect(saved, isNull);
      expect(saveCalls, 0);
    },
  );

  test(
    'LRU cache enforces byte budget and tracks cacheTotalBytes accurately',
    () async {
      final bytes10 = Uint8List.fromList([...samplePngBytes, 1]);
      final payloadSize = bytes10.length;
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(
          onGenerate: (_, _, _) async => bytes10,
        ),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        cacheMaxTotalBytes: payloadSize * 2,
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/1.flac', '/music/2.flac', '/music/3.flac']);
      await provider.openTrack('/music/1.flac');
      await provider.openTrack('/music/2.flac');
      expect(provider.cachedCount, 2);
      expect(provider.cacheTotalBytes, payloadSize * 2);

      await provider.openTrack('/music/3.flac');
      expect(provider.cachedCount, 2);
      expect(provider.cacheTotalBytes, payloadSize * 2);
      expect(provider.hasCachedSpectrogram('/music/1.flac'), isFalse);
      expect(provider.hasCachedSpectrogram('/music/2.flac'), isTrue);
      expect(provider.hasCachedSpectrogram('/music/3.flac'), isTrue);

      final singleOversized = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(
          onGenerate: (_, _, _) async => bytes10,
        ),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        cacheMaxTotalBytes: 1,
      );
      addTearDown(singleOversized.dispose);
      await singleOversized.refreshBinaryStatus();

      singleOversized.addFiles(['/music/only1.flac', '/music/only2.flac']);
      await singleOversized.openTrack('/music/only1.flac');
      expect(singleOversized.cachedCount, 1);
      expect(singleOversized.cacheTotalBytes, payloadSize);

      await singleOversized.openTrack('/music/only2.flac');
      expect(singleOversized.cachedCount, 1);
      expect(singleOversized.cacheTotalBytes, payloadSize);
    },
  );

  test(
    'cacheTotalBytes stays accurate across rename overwrite and invalidation',
    () async {
      final coordinator = FileTaskCoordinator();
      final bytesA = Uint8List.fromList([...samplePngBytes, 1, 2]);
      final bytesB = Uint8List.fromList([...samplePngBytes, 3, 4, 5, 6]);
      final bytesUpdated = Uint8List.fromList([...samplePngBytes, 9]);
      var useUpdated = false;
      var fingerprint = const SpectrogramFileFingerprint(
        sizeBytes: 100,
        modifiedMicros: 1,
      );

      final provider = SpectrogramProvider(
        coordinator: coordinator,
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(
          onGenerate: (path, _, _) async {
            if (useUpdated) return bytesUpdated;
            return path.endsWith('a.flac') ? bytesA : bytesB;
          },
        ),
        fileStatResolver: (_) async => fingerprint,
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/a.flac', '/music/b.flac']);
      await provider.openTrack('/music/a.flac');
      await provider.openTrack('/music/b.flac');
      expect(provider.cacheTotalBytes, bytesA.length + bytesB.length);

      // Replace list with only A while B remains in cache, then rename A -> B.
      provider.addFiles(['/music/a.flac'], replace: true);
      coordinator.notifyFileRenamed('/music/a.flac', '/music/b.flac');
      expect(provider.cacheTotalBytes, bytesA.length);
      expect(provider.hasCachedSpectrogram('/music/b.flac'), isTrue);

      // Change fingerprint and reopen B -> old entry evicted, new size tracked.
      useUpdated = true;
      fingerprint = const SpectrogramFileFingerprint(
        sizeBytes: 200,
        modifiedMicros: 2,
      );
      await provider.openTrack('/music/b.flac');
      expect(provider.cacheTotalBytes, bytesUpdated.length);
    },
  );

  test(
    'mid-render palette and range switches cancel stale render and isolate cache',
    () async {
      final firstStarted = Completer<void>();
      final firstGate = Completer<Uint8List>();
      SpectrogramCancelToken? firstToken;
      final magmaBytes = Uint8List.fromList([...samplePngBytes, 1]);
      final viridisBytes = Uint8List.fromList([...samplePngBytes, 2]);
      final rangeBytes = Uint8List.fromList([...samplePngBytes, 3]);

      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(
          onGenerate: (_, options, cancelToken) async {
            if (options.palette == SpectrogramColorPalette.magma &&
                options.frequencyRange == SpectrogramFrequencyRange.full) {
              firstToken = cancelToken;
              if (!firstStarted.isCompleted) firstStarted.complete();
              return firstGate.future;
            }
            if (options.palette == SpectrogramColorPalette.viridis &&
                options.frequencyRange == SpectrogramFrequencyRange.full) {
              return viridisBytes;
            }
            return rangeBytes;
          },
        ),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        probeRunner: (_, _) async =>
            'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=180.0\n',
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/track.flac']);
      final openInitial = provider.openTrack('/music/track.flac');
      await firstStarted.future;

      provider.setColorPalette(SpectrogramColorPalette.viridis);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(firstToken?.isCancelled, isTrue);
      expect(provider.activeResult?.pngBytes, viridisBytes);

      firstGate.complete(magmaBytes);
      await openInitial;
      expect(provider.activeResult?.pngBytes, viridisBytes);

      provider.setFrequencyRange(SpectrogramFrequencyRange.upTo20k);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.activeResult?.pngBytes, rangeBytes);
      expect(provider.cacheTotalBytes, viridisBytes.length + rangeBytes.length);
    },
  );

  test(
    'removeItem and clearItems cancel active render and clear cacheTotalBytes',
    () async {
      final started = Completer<void>();
      final gate = Completer<Uint8List>();
      SpectrogramCancelToken? activeToken;
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(
          onGenerate: (_, _, token) {
            activeToken = token;
            if (!started.isCompleted) started.complete();
            return gate.future;
          },
        ),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        probeRunner: (_, _) async =>
            'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=60.0\n',
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/a.flac', '/music/b.flac']);
      final openA = provider.openTrack('/music/a.flac');
      await started.future;

      provider.removeItem('/music/a.flac');
      expect(activeToken?.isCancelled, isTrue);
      expect(provider.isRendering, isFalse);
      expect(provider.isDetailMode, isFalse);
      expect(provider.cacheTotalBytes, 0);
      gate.completeError(const SpectrogramCancelledException());
      await openA;

      final startedB = Completer<void>();
      final gateB = Completer<Uint8List>();
      SpectrogramCancelToken? tokenB;
      final clearProvider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(
          onGenerate: (_, _, token) {
            tokenB = token;
            if (!startedB.isCompleted) startedB.complete();
            return gateB.future;
          },
        ),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      );
      addTearDown(clearProvider.dispose);
      await clearProvider.refreshBinaryStatus();

      clearProvider.addFiles(['/music/b.flac']);
      final openB = clearProvider.openTrack('/music/b.flac');
      await startedB.future;

      clearProvider.clearItems();
      expect(tokenB?.isCancelled, isTrue);
      expect(clearProvider.isRendering, isFalse);
      expect(clearProvider.isDetailMode, isFalse);
      expect(clearProvider.totalFilesCount, 0);
      expect(clearProvider.cacheTotalBytes, 0);
      gateB.completeError(const SpectrogramCancelledException());
      await openB;
    },
  );

  test('stale _runProbe results are discarded after replace', () async {
    final coordinator = FileTaskCoordinator();
    final staleGate = Completer<String>();
    var calls = 0;

    final provider = SpectrogramProvider(
      coordinator: coordinator,
      binaryService: const FakeBinaryService.found(),
      spectrogramService: _FakeSpectrogramService(),
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      probeRunner: (_, _) {
        calls++;
        if (calls == 1) return staleGate.future;
        return Future.value(
          'codec_name=flac\nsample_rate=96000\nbits_per_raw_sample=24\nchannels=2\nduration=60.0\n',
        );
      },
    );
    addTearDown(provider.dispose);
    await provider.refreshBinaryStatus();

    provider.addFiles(['/music/a.flac']);
    provider.ensureTrackProbed('/music/a.flac');
    await Future<void>.delayed(Duration.zero);
    expect(provider.items.single.isProbing, isTrue);

    coordinator.notifyFileReplaced('/music/a.flac', '/music/a.flac');
    expect(provider.items.single.isProbing, isFalse);

    staleGate.complete(
      'codec_name=mp3\nsample_rate=44100\nchannels=2\nduration=10.0\n',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(provider.items.single.probeInfo, isNull);
    expect(provider.items.single.probeFingerprint, isNull);
    expect(provider.items.single.isProbing, isFalse);
  });

  test(
    'removing track discards its probe without stalling sibling probe',
    () async {
      final gateA = Completer<String>();
      final gateB = Completer<String>();
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        probeRunner: (_, args) {
          if (args.last.endsWith('a.flac')) return gateA.future;
          return gateB.future;
        },
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/a.flac', '/music/b.flac']);
      provider.ensureTrackProbed('/music/a.flac');
      provider.ensureTrackProbed('/music/b.flac');
      await Future<void>.delayed(Duration.zero);

      provider.removeItem('/music/a.flac');
      provider.addFiles(['/music/a.flac']);

      gateA.complete(
        'codec_name=mp3\nsample_rate=44100\nchannels=2\nduration=10.0\n',
      );
      gateB.complete(
        'codec_name=flac\nsample_rate=96000\nbits_per_raw_sample=24\nchannels=2\nduration=90.0\n',
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final itemA = provider.items.firstWhere((e) => e.fileName == 'a.flac');
      final itemB = provider.items.firstWhere((e) => e.fileName == 'b.flac');
      expect(itemA.probeInfo, isNull);
      expect(itemA.isProbing, isFalse);
      expect(itemB.probeInfo?.sampleRate, 96000);
      expect(itemB.isProbing, isFalse);
    },
  );

  test(
    'cacheTotalBytes stays accurate for multi-variant remove, dual replace, and overwrite',
    () async {
      final coordinator = FileTaskCoordinator();
      final bytes1 = Uint8List.fromList([...samplePngBytes, 1]);
      final bytes2 = Uint8List.fromList([...samplePngBytes, 2, 3]);
      final bytes3 = Uint8List.fromList([...samplePngBytes, 4, 5, 6]);
      final bytesOverwrite = Uint8List.fromList([
        ...samplePngBytes,
        7,
        8,
        9,
        10,
      ]);
      var overwriteMode = false;

      final provider = SpectrogramProvider(
        coordinator: coordinator,
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(
          onGenerate: (path, options, _) async {
            if (overwriteMode) return bytesOverwrite;
            if (path.endsWith('a.flac')) {
              if (options.palette == SpectrogramColorPalette.magma &&
                  options.frequencyRange == SpectrogramFrequencyRange.full) {
                return bytes1;
              }
              if (options.palette == SpectrogramColorPalette.viridis &&
                  options.frequencyRange == SpectrogramFrequencyRange.full) {
                return bytes2;
              }
              return bytes3;
            }
            return bytes2;
          },
        ),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        probeRunner: (_, _) async =>
            'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=180.0\n',
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/a.flac', '/music/b.flac', '/music/c.flac']);
      await provider.openTrack('/music/a.flac');
      provider.setColorPalette(SpectrogramColorPalette.viridis);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      provider.setFrequencyRange(SpectrogramFrequencyRange.upTo20k);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await provider.openTrack('/music/b.flac');
      await provider.openTrack('/music/c.flac');
      expect(
        provider.cacheTotalBytes,
        bytes1.length + bytes2.length + bytes3.length + bytes2.length * 2,
      );

      // Remove track A with 3 cached option variants.
      provider.removeItem('/music/a.flac');
      expect(provider.cacheTotalBytes, bytes2.length * 2);

      // Notify replace when both old and new paths exist in cache.
      provider.addFiles(['/music/b.flac', '/music/c.flac', '/music/d.flac']);
      await provider.openTrack('/music/d.flac');
      final beforeReplace = provider.cacheTotalBytes;
      coordinator.notifyFileReplaced('/music/b.flac', '/music/c.flac');
      expect(provider.cacheTotalBytes, beforeReplace - bytes2.length * 2);

      // Overwrite same (pathKey, options) key with different byte length.
      final beforeOverwrite = provider.cacheTotalBytes;
      overwriteMode = true;
      await provider.regenerateCurrent();
      expect(
        provider.cacheTotalBytes,
        beforeOverwrite - bytes2.length + bytesOverwrite.length,
      );
    },
  );

  test(
    'rename during async preflight marks active render and re-opens new path',
    () async {
      final statGate = Completer<SpectrogramFileFingerprint?>();
      final coordinator = FileTaskCoordinator();
      final requestedPaths = <String>[];
      final provider = SpectrogramProvider(
        coordinator: coordinator,
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(
          onGenerate: (path, _, _) async {
            requestedPaths.add(path);
            return samplePngBytes;
          },
        ),
        fileStatResolver: (path) async {
          if (path == '/music/old.flac') {
            return statGate.future;
          }
          return const SpectrogramFileFingerprint(
            sizeBytes: 100,
            modifiedMicros: 1,
          );
        },
        probeRunner: (_, _) async =>
            'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=60.0\n',
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/old.flac']);
      final openFuture = provider.openTrack('/music/old.flac');
      await Future<void>.delayed(Duration.zero);
      expect(provider.isRendering, isTrue);

      coordinator.notifyFileRenamed('/music/old.flac', '/music/new.flac');
      statGate.complete(
        const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      );
      await openFuture;
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(provider.selectedTrack?.filePath, '/music/new.flac');
      expect(requestedPaths, ['/music/new.flac']);
    },
  );

  test(
    'rename collision invalidates destination cache and forces regeneration',
    () async {
      final coordinator = FileTaskCoordinator();
      final oldBytes = Uint8List.fromList([...samplePngBytes, 1]);
      final newBytes = Uint8List.fromList([...samplePngBytes, 2]);
      var useNewBytes = false;
      final provider = SpectrogramProvider(
        coordinator: coordinator,
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(
          onGenerate: (_, _, _) async => useNewBytes ? newBytes : oldBytes,
        ),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        probeRunner: (_, _) async =>
            'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=60.0\n',
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/a.flac', '/music/b.flac']);
      await provider.openTrack('/music/b.flac');
      expect(provider.activeResult?.pngBytes, oldBytes);

      // Rename A over selected B -> B cache must be invalidated and regenerated.
      useNewBytes = true;
      coordinator.notifyFileRenamed('/music/a.flac', '/music/b.flac');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.items.single.filePath, '/music/b.flac');
      expect(provider.activeResult?.pngBytes, newBytes);
    },
  );

  test('case-only rename updates activeResult and cached filePath', () async {
    final coordinator = FileTaskCoordinator();
    final provider = SpectrogramProvider(
      coordinator: coordinator,
      binaryService: const FakeBinaryService.found(),
      spectrogramService: _FakeSpectrogramService(),
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
    );
    addTearDown(provider.dispose);
    await provider.refreshBinaryStatus();

    provider.addFiles(['/music/track.flac']);
    await provider.openTrack('/music/track.flac');
    coordinator.notifyFileRenamed('/music/track.flac', '/music/Track.flac');
    expect(provider.items.single.filePath, '/music/Track.flac');
    expect(provider.activeResult?.filePath, '/music/Track.flac');
    expect(provider.hasCachedSpectrogram('/music/Track.flac'), isTrue);
  });

  test(
    'notifyFileReplaced refreshes when both paths are listed and destination selected',
    () async {
      final coordinator = FileTaskCoordinator();
      final service = _FakeSpectrogramService();
      final provider = SpectrogramProvider(
        coordinator: coordinator,
        binaryService: const FakeBinaryService.found(),
        spectrogramService: service,
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        probeRunner: (_, _) async =>
            'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=60.0\n',
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/src.flac', '/music/dst.flac']);
      await provider.openTrack('/music/dst.flac');
      final beforeCalls = service.callCount;

      coordinator.notifyFileReplaced('/music/src.flac', '/music/dst.flac');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(provider.items.single.filePath, '/music/dst.flac');
      expect(provider.selectedTrack?.filePath, '/music/dst.flac');
      expect(service.callCount, greaterThan(beforeCalls));
    },
  );

  test(
    'cancelActiveAnalysis clears activeResult when options no longer match',
    () async {
      final secondGate = Completer<Uint8List>();
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _FakeSpectrogramService(
          onGenerate: (_, options, _) async {
            if (options.palette == SpectrogramColorPalette.viridis) {
              return secondGate.future;
            }
            return samplePngBytes;
          },
        ),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      );
      addTearDown(provider.dispose);
      await provider.refreshBinaryStatus();

      provider.addFiles(['/music/a.flac']);
      await provider.openTrack('/music/a.flac');
      expect(provider.activeResult, isNotNull);

      provider.setColorPalette(SpectrogramColorPalette.viridis);
      await Future<void>.delayed(Duration.zero);
      provider.cancelActiveAnalysis();

      expect(provider.activeResult, isNull);
    },
  );

  test(
    'ensureTrackProbed queues items while binaries missing and probes after refresh',
    () async {
      var found = false;
      final probedPaths = <String>[];
      final provider = SpectrogramProvider(
        binaryService: FakeBinaryService(
          resolveCallback: (_, _) => found
              ? const FfmpegBinaryResolution.found(
                  FfmpegBinaryPaths(
                    ffmpegPath: 'ffmpeg',
                    ffprobePath: 'ffprobe',
                  ),
                )
              : const FfmpegBinaryResolution.error(
                  FfmpegBinaryErrorKind.missing,
                ),
        ),
        spectrogramService: _FakeSpectrogramService(),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        probeRunner: (_, args) async {
          probedPaths.add(args.last);
          return 'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=60.0\n';
        },
      );
      addTearDown(provider.dispose);

      provider.addFiles(['/music/queued.flac']);
      provider.ensureTrackProbed('/music/queued.flac');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(probedPaths, isEmpty);

      found = true;
      await provider.refreshBinaryStatus();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(probedPaths, ['/music/queued.flac']);
      expect(provider.items.single.probeInfo?.sampleRate, 44100);
    },
  );
}
