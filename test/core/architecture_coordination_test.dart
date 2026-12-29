import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:bragimint/constants.dart';
import 'package:bragimint/models/lyric_document.dart';
import 'package:bragimint/models/lyric_task_item.dart';
import 'package:bragimint/providers/audio_provider.dart';
import 'package:bragimint/providers/lyrics_provider.dart';
import 'package:bragimint/providers/spectrogram_provider.dart';
import 'package:bragimint/providers/transcode_provider.dart';
import 'package:bragimint/services/file_service.dart';
import 'package:bragimint/services/file_task_coordinator.dart';
import 'package:bragimint/services/lyrics/lyrics_io_service.dart';
import 'package:bragimint/services/lyrics/lyrics_repository.dart';
import 'package:bragimint/services/lyrics/lyrics_source.dart';

import '../support/lyrics_fakes.dart';
import '../support/process_fakes.dart';

void main() {
  group('FileTaskCoordinator', () {
    test('serializes overlapping locks on same canonical path', () async {
      final coordinator = FileTaskCoordinator();
      final events = <String>[];
      final firstGate = Completer<void>();

      final lockPath = Platform.isWindows
          ? 'C:/Music/Track.flac'
          : '/music/sub/../Track.flac';
      final altPath = Platform.isWindows
          ? r'c:\music\track.flac'
          : '/music/Track.flac';
      final first = coordinator.withFileLock(lockPath, () async {
        events.add('first-start');
        await firstGate.future;
        events.add('first-end');
      });

      await Future<void>.delayed(Duration.zero);
      expect(coordinator.isFileLocked(altPath), isTrue);

      final second = coordinator.withFileLock(altPath, () async {
        events.add('second-start');
        events.add('second-end');
      });

      await Future<void>.delayed(Duration.zero);
      expect(events, ['first-start']);

      firstGate.complete();
      await Future.wait([first, second]);
      expect(events, [
        'first-start',
        'first-end',
        'second-start',
        'second-end',
      ]);
      expect(coordinator.isFileLocked(lockPath), isFalse);
    });

    test(
      'multi-path withFileLocks acquires in sorted order with real async overlap',
      () async {
        final coordinator = FileTaskCoordinator();
        final events = <String>[];
        final firstGate = Completer<void>();

        final first = coordinator.withFileLocks(
          ['C:/a.flac', 'C:/b.flac'],
          () async {
            events.add('ab-start');
            await firstGate.future;
            events.add('ab-end');
          },
        );
        await Future<void>.delayed(Duration.zero);
        expect(coordinator.isFileLocked('C:/a.flac'), isTrue);
        expect(coordinator.isFileLocked('C:/b.flac'), isTrue);

        final second = coordinator.withFileLocks(
          ['C:/b.flac', 'C:/a.flac'],
          () async {
            events.add('ba-start');
            events.add('ba-end');
          },
        );
        await Future<void>.delayed(Duration.zero);
        expect(events, ['ab-start']);

        firstGate.complete();
        await Future.wait([first, second]);

        expect(events, ['ab-start', 'ab-end', 'ba-start', 'ba-end']);
        expect(coordinator.isFileLocked('C:/a.flac'), isFalse);
        expect(coordinator.isFileLocked('C:/b.flac'), isFalse);
      },
    );
  });

  group('Cross-provider coordination', () {
    test(
      'rename, metadata, lyrics, and delimiter updates sync across providers',
      () async {
        final coordinator = FileTaskCoordinator();
        final initialPath = Platform.isWindows
            ? 'C:/Music/01.flac'
            : '/music/01.flac';
        final renamedPath = Platform.isWindows
            ? 'C:/Music/New Title.flac'
            : '/music/New Title.flac';
        final io = FakeLyricsIoService({
          initialPath: LyricTaskItem(
            filePath: initialPath,
            fileName: '01.flac',
            title: 'Old Title',
            artists: ['A / B'],
            rawArtists: ['A / B'],
            album: 'Old Album',
          ),
        });
        final audioProvider = AudioProvider(coordinator: coordinator);
        final lyricsProvider = LyricsProvider(
          coordinator: coordinator,
          repository: LyricsRepository(sources: const []),
          ioService: io,
        );
        final transcodeProvider = TranscodeProvider(
          coordinator: coordinator,
          binaryService: const FakeBinaryService.found(),
          probeRunner: (_, args) async =>
              '{"format":{"format_name":"flac","duration":"120.0"},'
              '"streams":[{"codec_type":"audio","codec_name":"flac",'
              '"sample_rate":"96000","bits_per_raw_sample":"24"}]}',
        );
        addTearDown(() {
          audioProvider.dispose();
          lyricsProvider.dispose();
          transcodeProvider.dispose();
        });

        await lyricsProvider.addFiles([initialPath]);
        await transcodeProvider.addFiles([initialPath]);

        // 1. Artist delimiter change re-splits loaded lyrics items live.
        audioProvider.setArtistSplitDelimiters(const ['/']);
        expect(lyricsProvider.items.single.artists, ['A', 'B']);

        // 2. Metadata change updates lyrics item metadata.
        coordinator.notifyMetadataChanged(
          filePath: Platform.isWindows
              ? r'c:\music\01.flac'
              : '/music/sub/../01.flac',
          title: 'New Title',
          artists: ['Artist X / Artist Y'],
          rawArtists: ['Artist X / Artist Y'],
          album: 'New Album',
        );
        expect(lyricsProvider.items.single.title, 'New Title');
        expect(lyricsProvider.items.single.artists, ['Artist X', 'Artist Y']);
        expect(lyricsProvider.items.single.album, 'New Album');

        // 3. Rename event updates both LyricsProvider and TranscodeProvider paths.
        coordinator.notifyFileRenamed(initialPath, renamedPath);
        expect(lyricsProvider.items.single.filePath, renamedPath);
        expect(lyricsProvider.items.single.fileName, 'New Title.flac');
        expect(transcodeProvider.items.single.inputPath, renamedPath);
        expect(transcodeProvider.items.single.probeInfo?.path, renamedPath);

        // 4. Canonical path lookup in LyricsProvider handles slash/case/dot variants.
        final saved = await lyricsProvider.saveRawLyricsToItem(
          Platform.isWindows
              ? r'c:\music\new title.flac'
              : '/music/./New Title.flac',
          '[00:01.00]Synced',
          saveTarget: LyricSaveTarget.embedded,
        );
        expect(saved, isTrue);
        expect(io.writeLog.map((e) => e.path), [renamedPath]);
      },
    );

    test(
      'pickAndScanDirectory locks provider busy state during slow directory scan',
      () async {
        final scanGate = Completer<List<String>>();
        var scanCalls = 0;
        final audioProvider = AudioProvider(
          pickDirectory: () async => 'C:/Music',
          scanDirectory: (_) {
            scanCalls++;
            return scanGate.future;
          },
        );
        addTearDown(audioProvider.dispose);

        final first = audioProvider.pickAndScanDirectory();
        await Future<void>.delayed(Duration.zero);
        expect(audioProvider.isProcessing, isTrue);

        // Overlapping scan call must be rejected while busy.
        final second = await audioProvider.pickAndScanDirectory();
        expect(second.cancelled, isTrue);
        expect(scanCalls, 1);

        scanGate.complete(const []);
        final result = await first;
        expect(result.cancelled, isFalse);
        expect(result.foundCount, 0);
        expect(audioProvider.isProcessing, isFalse);
      },
    );

    test(
      'AudioProvider delegates shared preferences to FileTaskCoordinator as single source of truth',
      () {
        final coordinator = FileTaskCoordinator()
          ..singleFileAddMode = FileAddMode.replace
          ..directoryAddMode = FileAddMode.append;
        coordinator.updateArtistSplitDelimiters(const ['/']);

        final audioProvider = AudioProvider(coordinator: coordinator);
        addTearDown(audioProvider.dispose);

        expect(audioProvider.singleFileAddMode, FileAddMode.replace);
        expect(audioProvider.directoryAddMode, FileAddMode.append);
        expect(audioProvider.artistSplitDelimiters, const ['/']);
      },
    );

    test(
      'LyricsProvider.startBatchFetch remaps path moved mid-search and writes to new path',
      () async {
        final coordinator = FileTaskCoordinator();
        final gate = Completer<void>();
        final io = FakeLyricsIoService({
          'C:/Music/old.flac': const LyricTaskItem(
            filePath: 'C:/Music/old.flac',
            fileName: 'old.flac',
            title: 'Song',
          ),
        });
        final lyricsProvider = LyricsProvider(
          coordinator: coordinator,
          repository: LyricsRepository(
            sources: [
              StubLyricsSource(
                onSearch: (query, _) async {
                  await gate.future;
                  return [
                    LyricCandidate(
                      sourceId: LyricSourceId.netease,
                      id: '1',
                      title: query.title,
                    ),
                  ];
                },
                onFetch: (_, _) async => const LyricDocument(
                  lines: [LyricLine(startMs: 1000, originalText: 'Hello')],
                ),
              ),
            ],
          ),
          ioService: io,
        );
        addTearDown(lyricsProvider.dispose);

        await lyricsProvider.addFiles(['C:/Music/old.flac']);
        final batchFuture = lyricsProvider.startBatchFetch();
        await Future<void>.delayed(Duration.zero);

        coordinator.notifyFileRenamed('C:/Music/old.flac', 'C:/Music/new.flac');
        gate.complete();

        final summary = await batchFuture;
        expect(summary.saved, 1);
        expect(io.writeLog.map((e) => e.path), ['C:/Music/new.flac']);
      },
    );

    test(
      'LyricsProvider.startBatchFetch updates status on notFound after mid-search rename',
      () async {
        final coordinator = FileTaskCoordinator();
        final gate = Completer<void>();
        final io = FakeLyricsIoService({
          'C:/Music/old.flac': const LyricTaskItem(
            filePath: 'C:/Music/old.flac',
            fileName: 'old.flac',
            title: 'Song',
          ),
        });
        final lyricsProvider = LyricsProvider(
          coordinator: coordinator,
          repository: LyricsRepository(
            sources: [
              StubLyricsSource(
                onSearch: (_, _) async {
                  await gate.future;
                  return const [];
                },
              ),
            ],
          ),
          ioService: io,
        );
        addTearDown(lyricsProvider.dispose);

        await lyricsProvider.addFiles(['C:/Music/old.flac']);
        final batchFuture = lyricsProvider.startBatchFetch();
        await Future<void>.delayed(Duration.zero);

        coordinator.notifyFileRenamed('C:/Music/old.flac', 'C:/Music/new.flac');
        gate.complete();

        final summary = await batchFuture;
        expect(summary.notFound, 1);
        expect(lyricsProvider.items.single.filePath, 'C:/Music/new.flac');
        expect(lyricsProvider.items.single.status, LyricItemStatus.notFound);
      },
    );

    test(
      'LyricsIoService.writeLyrics(both) does not mutate embedded tag when sidecar staging fails',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'BragiMint-lyrics-both-stage-',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        // Create a regular file where sidecarDirectory expects a directory.
        final blockingFile = File(p.join(tempDir.path, 'not_a_dir'));
        await blockingFile.writeAsString('block');

        var embeddedCalled = false;
        final ioService = LyricsIoService(
          embeddedWriter: (_, _) async {
            embeddedCalled = true;
          },
        );

        await expectLater(
          ioService.writeLyrics(
            audioFilePath: p.join(tempDir.path, 'track.flac'),
            formattedText: '[00:01.00]Test',
            saveTarget: LyricSaveTarget.both,
            outputFormat: LyricOutputFormat.lineLrc,
            sidecarDirectory: blockingFile.path,
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(embeddedCalled, isFalse);
      },
    );

    test(
      'LyricsProvider.batchTransferLyrics remaps path moved mid-transfer and records error on failure',
      () async {
        final coordinator = FileTaskCoordinator();
        final gate = Completer<void>();
        final io = FakeLyricsIoService({
          'C:/Music/old.flac': const LyricTaskItem(
            filePath: 'C:/Music/old.flac',
            fileName: 'old.flac',
            title: 'Song',
          ),
        });
        io.onInspect = (path, _) async {
          await gate.future;
          return const LocalLyricInspection(
            syncType: LyricSyncType.line,
            hasEmbeddedLyric: true,
            embeddedText: '[00:01.00]Hello',
          );
        };
        final lyricsProvider = LyricsProvider(
          coordinator: coordinator,
          repository: LyricsRepository(sources: const []),
          ioService: io,
        );
        addTearDown(lyricsProvider.dispose);

        await lyricsProvider.addFiles(['C:/Music/old.flac']);
        final transferFuture = lyricsProvider.batchTransferLyrics(
          LyricTransferDirection.embeddedToSidecar,
        );
        await Future<void>.delayed(Duration.zero);

        coordinator.notifyFileRenamed('C:/Music/old.flac', 'C:/Music/new.flac');
        gate.complete();

        final summary = await transferFuture;
        expect(summary.transferred, 1);
        expect(io.writeLog.map((e) => e.path), ['C:/Music/new.flac']);
        expect(lyricsProvider.items.single.filePath, 'C:/Music/new.flac');
        expect(lyricsProvider.items.single.status, LyricItemStatus.saved);

        // Also confirm error updates follow mid-transfer rename.
        final failGate = Completer<void>();
        io.onInspect = (_, _) async {
          await failGate.future;
          throw StateError('inspect failed');
        };
        final failFuture = lyricsProvider.batchTransferLyrics(
          LyricTransferDirection.embeddedToSidecar,
        );
        await Future<void>.delayed(Duration.zero);
        coordinator.notifyFileRenamed(
          'C:/Music/new.flac',
          'C:/Music/final.flac',
        );
        failGate.complete();

        final failSummary = await failFuture;
        expect(failSummary.failed, 1);
        expect(lyricsProvider.items.single.filePath, 'C:/Music/final.flac');
        expect(lyricsProvider.items.single.status, LyricItemStatus.error);
      },
    );

    test(
      'LyricsProvider.batchTransferLyrics reports cancelled when cancelled and disposed mid-transfer',
      () async {
        final coordinator = FileTaskCoordinator();
        final gate = Completer<void>();
        final io = FakeLyricsIoService({
          'C:/Music/track.flac': const LyricTaskItem(
            filePath: 'C:/Music/track.flac',
            fileName: 'track.flac',
            title: 'Song',
          ),
        });
        io.onInspect = (_, _) async {
          await gate.future;
          return const LocalLyricInspection(
            syncType: LyricSyncType.line,
            hasEmbeddedLyric: true,
            embeddedText: '[00:01.00]Hello',
          );
        };
        final lyricsProvider = LyricsProvider(
          coordinator: coordinator,
          repository: LyricsRepository(sources: const []),
          ioService: io,
        );

        await lyricsProvider.addFiles(['C:/Music/track.flac']);
        final transferFuture = lyricsProvider.batchTransferLyrics(
          LyricTransferDirection.embeddedToSidecar,
        );
        await Future<void>.delayed(Duration.zero);

        lyricsProvider.cancelBatch();
        lyricsProvider.dispose();
        gate.complete();

        final summary = await transferFuture;
        expect(summary.cancelled, isTrue);
        expect(summary.transferred, 0);
        expect(io.writeLog, isEmpty);
      },
    );
  });

  group('Shared file list', () {
    test(
      'toggling shareFileList seeds from existing workbenches and stops syncing when disabled',
      () async {
        final coordinator = FileTaskCoordinator();
        final audio = AudioProvider(coordinator: coordinator);
        final spectrogram = SpectrogramProvider(
          coordinator: coordinator,
          binaryService: const FakeBinaryService.found(),
          probeRunner: (_, _) async =>
              '{"format":{"format_name":"flac","duration":"10.0"},'
              '"streams":[{"codec_type":"audio","codec_name":"flac",'
              '"sample_rate":"44100","bits_per_raw_sample":"16"}]}',
        );
        addTearDown(() {
          audio.dispose();
          spectrogram.dispose();
        });

        spectrogram.addFiles(['/music/seed.flac']);
        expect(coordinator.sharedPaths, isEmpty);

        audio.setShareFileList(true);
        expect(coordinator.sharedPaths, ['/music/seed.flac']);

        audio.setShareFileList(false);
        expect(coordinator.sharedPaths, isEmpty);
        spectrogram.addFiles(['/music/local_only.wav']);
        expect(coordinator.sharedPaths, isEmpty);
        expect(spectrogram.items.map((e) => e.filePath), [
          '/music/seed.flac',
          '/music/local_only.wav',
        ]);
      },
    );

    test(
      'lazily syncs extension subsets without dropping unsupported shared paths',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'bragimint_shared_sync_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        final flacPath = p.join(tempDir.path, 'a.flac');
        final wavPath = p.join(tempDir.path, 'b.wav');
        final dsfPath = p.join(tempDir.path, 'c.dsf');
        await File(flacPath).writeAsBytes(const [1, 2, 3]);
        await File(wavPath).writeAsBytes(const [4, 5, 6]);
        await File(dsfPath).writeAsBytes(const [7, 8, 9]);

        final coordinator = FileTaskCoordinator();
        var lyricsLoads = 0;
        var transcodeProbes = 0;
        final io = FakeLyricsIoService({
          flacPath: LyricTaskItem(
            filePath: flacPath,
            fileName: 'a.flac',
            title: 'A',
          ),
          dsfPath: LyricTaskItem(
            filePath: dsfPath,
            fileName: 'c.dsf',
            title: 'C',
          ),
        });
        io.onInspect = (_, _) async {
          lyricsLoads++;
          return const LocalLyricInspection(
            syncType: LyricSyncType.none,
            hasEmbeddedLyric: false,
          );
        };

        final audio = AudioProvider(coordinator: coordinator);
        final lyrics = LyricsProvider(
          coordinator: coordinator,
          repository: LyricsRepository(sources: const []),
          ioService: io,
        );
        final transcode = TranscodeProvider(
          coordinator: coordinator,
          binaryService: const FakeBinaryService.found(),
          probeRunner: (_, _) async {
            transcodeProbes++;
            return '{"format":{"format_name":"flac","duration":"10.0"},'
                '"streams":[{"codec_type":"audio","codec_name":"flac",'
                '"sample_rate":"44100","bits_per_raw_sample":"16"}]}';
          },
        );
        final spectrogram = SpectrogramProvider(
          coordinator: coordinator,
          binaryService: const FakeBinaryService.found(),
          probeRunner: (_, _) async =>
              '{"format":{"format_name":"flac","duration":"10.0"},'
              '"streams":[{"codec_type":"audio","codec_name":"flac",'
              '"sample_rate":"44100","bits_per_raw_sample":"16"}]}',
        );
        addTearDown(() {
          audio.dispose();
          lyrics.dispose();
          transcode.dispose();
          spectrogram.dispose();
        });

        audio.setShareFileList(true);
        spectrogram.addFiles([flacPath, wavPath, dsfPath]);

        // Inactive workbenches must not load or probe on import.
        expect(audio.totalFilesCount, 0);
        expect(lyrics.totalFilesCount, 0);
        expect(transcode.totalFilesCount, 0);
        expect(lyricsLoads, 0);
        expect(transcodeProbes, 0);

        await audio.syncFromSharedList();
        await lyrics.syncFromSharedList();
        await transcode.syncFromSharedList();

        expect(audio.files.map((f) => f.path).toSet(), {flacPath, dsfPath});
        expect(lyrics.items.map((f) => f.filePath).toSet(), {
          flacPath,
          dsfPath,
        });
        expect(transcode.items.map((f) => f.inputPath).toSet(), {
          flacPath,
          wavPath,
        });
        expect(transcodeProbes, 2);

        // Removing a supported item on Home keeps unsupported wav in shared list.
        final flacItem = audio.files.firstWhere((f) => f.path == flacPath);
        audio.removeFile(flacItem);
        expect(coordinator.sharedPaths.toSet(), {wavPath, dsfPath});
        await transcode.syncFromSharedList();
        expect(transcode.items.map((f) => f.inputPath), [wavPath]);
      },
    );

    test(
      'replace mode and notifyFileReplaced propagate through shared list',
      () async {
        final coordinator = FileTaskCoordinator();
        final audio = AudioProvider(coordinator: coordinator);
        final spectrogram = SpectrogramProvider(
          coordinator: coordinator,
          binaryService: const FakeBinaryService.found(),
          probeRunner: (_, _) async =>
              '{"format":{"format_name":"flac","duration":"10.0"},'
              '"streams":[{"codec_type":"audio","codec_name":"flac",'
              '"sample_rate":"44100","bits_per_raw_sample":"16"}]}',
        );
        final transcode = TranscodeProvider(
          coordinator: coordinator,
          binaryService: const FakeBinaryService.found(),
          probeRunner: (_, _) async =>
              '{"format":{"format_name":"flac","duration":"10.0"},'
              '"streams":[{"codec_type":"audio","codec_name":"flac",'
              '"sample_rate":"44100","bits_per_raw_sample":"16"}]}',
        );
        addTearDown(() {
          audio.dispose();
          spectrogram.dispose();
          transcode.dispose();
        });

        audio.setShareFileList(true);
        spectrogram.addFiles(['/music/old.flac', '/music/second.wav']);
        await transcode.syncFromSharedList();
        expect(transcode.items.length, 2);

        spectrogram.addFiles(['/music/only.wav'], replace: true);
        expect(coordinator.sharedPaths, ['/music/only.wav']);
        await transcode.syncFromSharedList();
        expect(transcode.items.map((e) => e.inputPath), ['/music/only.wav']);

        coordinator.notifyFileReplaced('/music/only.wav', '/music/only.flac');
        expect(coordinator.sharedPaths, ['/music/only.flac']);
        spectrogram.syncFromSharedList();
        expect(spectrogram.items.map((e) => e.filePath), ['/music/only.flac']);
      },
    );

    test(
      'clearSharedList clears all workbenches when idle and blocks when any is busy',
      () async {
        final coordinator = FileTaskCoordinator();
        final gate = Completer<void>();
        final io = FakeLyricsIoService({
          '/music/a.flac': const LyricTaskItem(
            filePath: '/music/a.flac',
            fileName: 'a.flac',
            title: 'A',
          ),
        });
        final audio = AudioProvider(coordinator: coordinator);
        final lyrics = LyricsProvider(
          coordinator: coordinator,
          repository: LyricsRepository(
            sources: [
              StubLyricsSource(
                onSearch: (_, _) async {
                  await gate.future;
                  return const [];
                },
              ),
            ],
          ),
          ioService: io,
        );
        final spectrogram = SpectrogramProvider(
          coordinator: coordinator,
          binaryService: const FakeBinaryService.found(),
          probeRunner: (_, _) async =>
              '{"format":{"format_name":"flac","duration":"10.0"},'
              '"streams":[{"codec_type":"audio","codec_name":"flac",'
              '"sample_rate":"44100","bits_per_raw_sample":"16"}]}',
        );
        addTearDown(() {
          audio.dispose();
          lyrics.dispose();
          spectrogram.dispose();
        });

        audio.setShareFileList(true);
        spectrogram.addFiles(['/music/a.flac']);
        await lyrics.syncFromSharedList();
        expect(spectrogram.totalFilesCount, 1);
        expect(lyrics.totalFilesCount, 1);

        final batch = lyrics.startBatchFetch();
        await Future<void>.delayed(Duration.zero);
        expect(coordinator.isAnyWorkbenchBusy, isTrue);
        expect(coordinator.canClearSharedList, isFalse);
        expect(coordinator.isSharedClearBlockedByBusy, isTrue);
        expect(coordinator.clearSharedList(), isFalse);
        expect(coordinator.sharedPaths, ['/music/a.flac']);
        expect(spectrogram.totalFilesCount, 1);

        gate.complete();
        await batch;
        expect(coordinator.isAnyWorkbenchBusy, isFalse);
        expect(coordinator.canClearSharedList, isTrue);
        expect(coordinator.isSharedClearBlockedByBusy, isFalse);
        expect(coordinator.clearSharedList(), isTrue);
        expect(coordinator.sharedPaths, isEmpty);
        expect(coordinator.canClearSharedList, isFalse);
        expect(coordinator.isSharedClearBlockedByBusy, isFalse);
        expect(spectrogram.totalFilesCount, 0);
        expect(lyrics.totalFilesCount, 0);
      },
    );

    test(
      'AudioProvider.renameAll updates path in-place when shareFileList is enabled',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'bragimint_shared_rename_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        final oldPath = p.join(tempDir.path, 'old.flac');
        final newPath = p.join(tempDir.path, 'renamed.flac');
        await File(oldPath).writeAsBytes(const [1, 2, 3]);

        final coordinator = FileTaskCoordinator();
        final audio = AudioProvider(coordinator: coordinator);
        addTearDown(audio.dispose);

        audio.setShareFileList(true);
        await audio.addFiles([oldPath]);
        final file = audio.files.single;
        file.status = ProcessingStatus.success;
        file.newFileName = 'renamed.flac';

        final summary = await audio.renameAll();
        expect(summary.renamed, 1);
        expect(summary.failed, 0);
        expect(
          FileService.canonicalPathKey(audio.files.single.path),
          FileService.canonicalPathKey(newPath),
        );
        expect(
          FileService.canonicalPathKey(coordinator.sharedPaths.single),
          FileService.canonicalPathKey(newPath),
        );
      },
    );

    test(
      'AudioProvider.renameAll removes renamed files when shareFileList is disabled',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'bragimint_local_rename_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        final oldPath = p.join(tempDir.path, 'old.flac');
        await File(oldPath).writeAsBytes(const [1, 2, 3]);

        final coordinator = FileTaskCoordinator();
        final audio = AudioProvider(coordinator: coordinator);
        addTearDown(audio.dispose);

        await audio.addFiles([oldPath]);
        final file = audio.files.single;
        file.status = ProcessingStatus.success;
        file.newFileName = 'renamed.flac';

        final summary = await audio.renameAll();
        expect(summary.renamed, 1);
        expect(summary.failed, 0);
        expect(audio.files, isEmpty);
      },
    );

    test(
      'AudioProvider.renameAll resyncs concurrent external shared list mutations',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'bragimint_concurrent_rename_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        final oldPath = p.join(tempDir.path, 'old.flac');
        final newPath = p.join(tempDir.path, 'renamed.flac');
        final externalPath = p.join(tempDir.path, 'external.flac');
        await File(oldPath).writeAsBytes(const [1, 2, 3]);
        await File(externalPath).writeAsBytes(const [4, 5, 6]);

        final coordinator = FileTaskCoordinator();
        final audio = AudioProvider(coordinator: coordinator);
        final spectrogram = SpectrogramProvider(
          coordinator: coordinator,
          binaryService: const FakeBinaryService.found(),
          probeRunner: (_, _) async =>
              '{"format":{"format_name":"flac","duration":"10.0"},'
              '"streams":[{"codec_type":"audio","codec_name":"flac",'
              '"sample_rate":"44100","bits_per_raw_sample":"16"}]}',
        );
        addTearDown(() {
          audio.dispose();
          spectrogram.dispose();
        });

        audio.setShareFileList(true);
        await audio.syncFromSharedList();
        await audio.addFiles([oldPath]);
        final file = audio.files.single;
        file.status = ProcessingStatus.success;
        file.newFileName = 'renamed.flac';

        final lockGate = Completer<void>();
        final heldLock = coordinator.withFileLock(
          oldPath,
          () => lockGate.future,
        );
        await Future<void>.delayed(Duration.zero);

        final renameFuture = audio.renameAll();
        await Future<void>.delayed(Duration.zero);

        // Concurrent external mutation while renameAll awaits the file lock.
        spectrogram.addFiles([externalPath]);
        lockGate.complete();
        await heldLock;

        final summary = await renameFuture;
        expect(summary.renamed, 1);
        expect(summary.failed, 0);

        // Allow the post-finally pending syncFromSharedList() to complete.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          audio.files.map((f) => FileService.canonicalPathKey(f.path)).toSet(),
          {
            FileService.canonicalPathKey(newPath),
            FileService.canonicalPathKey(externalPath),
          },
        );
      },
    );

    test(
      'SharedFileListCursor.markSynced is monotonic and never regresses revision',
      () {
        final coordinator = FileTaskCoordinator();
        final cursor = SharedFileListCursor(
          coordinator,
          allowedExtensions: const ['flac'],
        );
        coordinator.setShareFileList(true);
        coordinator.recordSharedPathsAdded(['/music/a.flac']);
        final rev1 = coordinator.sharedListRevision;

        coordinator.recordSharedPathsAdded(['/music/b.flac']);
        final rev2 = coordinator.sharedListRevision;
        expect(rev2, greaterThan(rev1));

        cursor.markSynced(rev2);
        expect(cursor.isInSync, isTrue);
        expect(cursor.needsSync, isFalse);

        // Older outer sync finishing later must not pull revision backward.
        cursor.markSynced(rev1);
        expect(cursor.isInSync, isTrue);
        expect(cursor.needsSync, isFalse);

        cursor.markPendingSync();
        expect(cursor.consumePendingSync(), isTrue);
        expect(cursor.consumePendingSync(), isFalse);
      },
    );

    test(
      'AudioProvider.addFiles with replace preserves existing list when all paths are missing',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'bragimint_replace_missing_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        final validPath = p.join(tempDir.path, 'valid.flac');
        final missingPath = p.join(tempDir.path, 'missing.flac');
        await File(validPath).writeAsBytes(const [1, 2, 3]);

        final coordinator = FileTaskCoordinator();
        final audio = AudioProvider(coordinator: coordinator);
        addTearDown(audio.dispose);

        audio.setShareFileList(true);
        await audio.addFiles([validPath]);
        expect(audio.files.map((f) => f.path), [validPath]);
        expect(coordinator.sharedPaths, [validPath]);

        await audio.addFiles([missingPath], replace: true);
        expect(audio.files.map((f) => f.path), [validPath]);
        expect(coordinator.sharedPaths, [validPath]);
      },
    );

    test(
      'AudioProvider notifies listeners when isMutatingMetadata toggles busy state',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'bragimint_metadata_busy_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        final audioPath = p.join(tempDir.path, 'track.flac');
        final sidecarPath = p.join(tempDir.path, 'cover.jpg');
        await File(audioPath).writeAsBytes(const [1, 2, 3]);
        await File(sidecarPath).writeAsBytes(const [4, 5, 6]);

        final coordinator = FileTaskCoordinator();
        final audio = AudioProvider(coordinator: coordinator);
        addTearDown(audio.dispose);

        await audio.addFiles([audioPath]);
        final busyStates = <bool>[];
        audio.addListener(() => busyStates.add(audio.isBusy));

        final lockGate = Completer<void>();
        final heldLock = coordinator.withFileLock(
          audioPath,
          () => lockGate.future,
        );
        await Future<void>.delayed(Duration.zero);

        final mutation = audio.removeSidecarCover(
          audio.files.single,
          sidecarPath,
        );
        await Future<void>.delayed(Duration.zero);
        expect(audio.isBusy, isTrue);

        lockGate.complete();
        await heldLock;
        await mutation;
        expect(audio.isBusy, isFalse);
        expect(busyStates, containsAllInOrder([true, false]));
      },
    );

    test(
      'AudioProvider keeps temporarily unavailable shared paths eligible for retry',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'bragimint_retry_unavailable_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        final delayedPath = p.join(tempDir.path, 'delayed.flac');

        final coordinator = FileTaskCoordinator();
        final audio = AudioProvider(coordinator: coordinator);
        addTearDown(audio.dispose);

        audio.setShareFileList(true);
        coordinator.recordSharedPathsAdded([delayedPath]);

        // First sync skips the missing file without marking revision synced.
        await audio.syncFromSharedList();
        expect(audio.files, isEmpty);

        // Once the file becomes available, a later sync picks it up.
        await File(delayedPath).writeAsBytes(const [1, 2, 3]);
        await audio.syncFromSharedList();
        expect(audio.files.map((f) => f.path), [delayedPath]);
      },
    );

    test(
      'LyricsProvider preserves pending local rescan when shared sync runs first',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'bragimint_lyrics_rescan_sync_',
        );
        addTearDown(() => tempDir.delete(recursive: true));
        final sidecarDir = p.join(tempDir.path, 'lrc');
        await Directory(sidecarDir).create();
        final trackA = p.join(tempDir.path, 'a.flac');
        final trackB = p.join(tempDir.path, 'b.flac');
        await File(trackA).writeAsBytes(const [1, 2, 3]);
        await File(trackB).writeAsBytes(const [4, 5, 6]);

        final gate = Completer<void>();
        final inspectedSidecarDirs = <String, List<String?>>{};
        final io = FakeLyricsIoService({
          trackA: LyricTaskItem(
            filePath: trackA,
            fileName: 'a.flac',
            title: 'A',
          ),
          trackB: LyricTaskItem(
            filePath: trackB,
            fileName: 'b.flac',
            title: 'B',
          ),
        });
        io.onInspect = (path, dir) async {
          inspectedSidecarDirs.putIfAbsent(path, () => []).add(dir);
          return const LocalLyricInspection(
            syncType: LyricSyncType.none,
            hasEmbeddedLyric: false,
          );
        };

        final coordinator = FileTaskCoordinator();
        final lyrics = LyricsProvider(
          coordinator: coordinator,
          repository: LyricsRepository(
            sources: [
              StubLyricsSource(
                onSearch: (_, _) async {
                  await gate.future;
                  return const [];
                },
              ),
            ],
          ),
          ioService: io,
        );
        addTearDown(lyrics.dispose);

        coordinator.setShareFileList(true);
        await lyrics.addFiles([trackA]);
        inspectedSidecarDirs.clear();

        final batch = lyrics.startBatchFetch();
        await Future<void>.delayed(Duration.zero);

        // Queue both a local sidecar rescan and a pending shared sync while busy.
        lyrics.setSidecarDirectory(sidecarDir);
        coordinator.recordSharedPathsAdded([trackB]);
        await lyrics.syncFromSharedList();

        gate.complete();
        await batch;
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(lyrics.items.map((e) => e.filePath).toSet(), {trackA, trackB});
        expect(inspectedSidecarDirs[trackA], contains(sidecarDir));
        expect(inspectedSidecarDirs[trackB], contains(sidecarDir));
      },
    );

    test(
      'SpectrogramProvider flushes deferred shared sync when render fails with fileNotFound',
      () async {
        final statGate = Completer<void>();
        final coordinator = FileTaskCoordinator();
        final spectrogram = SpectrogramProvider(
          coordinator: coordinator,
          binaryService: const FakeBinaryService.found(),
          probeRunner: (_, _) async =>
              '{"format":{"format_name":"flac","duration":"10.0"},'
              '"streams":[{"codec_type":"audio","codec_name":"flac",'
              '"sample_rate":"44100","bits_per_raw_sample":"16"}]}',
          fileStatResolver: (_) async {
            await statGate.future;
            return null;
          },
        );
        addTearDown(spectrogram.dispose);

        coordinator.setShareFileList(true);
        spectrogram.addFiles(['/music/a.flac']);
        await spectrogram.refreshBinaryStatus();

        final renderFuture = spectrogram.openTrack('/music/a.flac');
        await Future<void>.delayed(Duration.zero);
        expect(spectrogram.isRendering, isTrue);

        // Add B externally and trigger syncFromSharedList while rendering.
        coordinator.recordSharedPathsAdded(['/music/b.flac']);
        spectrogram.syncFromSharedList();
        expect(spectrogram.items.map((e) => e.filePath), ['/music/a.flac']);

        // Failing with fileNotFound (pumpQueue: false) must flush pending sync.
        statGate.complete();
        await renderFuture;
        expect(spectrogram.items.map((e) => e.filePath).toSet(), {
          '/music/a.flac',
          '/music/b.flac',
        });
      },
    );
  });
}
