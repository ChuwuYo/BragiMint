import 'dart:io';

import 'package:bragimint/constants.dart';
import 'package:bragimint/main.dart';
import 'package:bragimint/l10n/app_localizations.dart';
import 'package:bragimint/models/audio_file.dart';
import 'package:bragimint/models/lyric_task_item.dart';
import 'package:bragimint/providers/audio_provider.dart';
import 'package:bragimint/providers/ffmpeg_binary_provider.dart';
import 'package:bragimint/providers/locale_provider.dart';
import 'package:bragimint/providers/lyrics_provider.dart';
import 'package:bragimint/providers/navigation_provider.dart';
import 'package:bragimint/providers/spectrogram_provider.dart';
import 'package:bragimint/providers/theme_provider.dart';
import 'package:bragimint/providers/transcode_provider.dart';
import 'package:bragimint/providers/update_provider.dart';
import 'package:bragimint/screens/settings_page.dart';
import 'package:bragimint/services/cover_image_service.dart';
import 'package:bragimint/services/ffmpeg_binary_service.dart';
import 'package:bragimint/services/lyrics/lyrics_io_service.dart';
import 'package:bragimint/services/lyrics/lyrics_source.dart';
import 'package:bragimint/services/metadata/metadata_source.dart';
import 'package:bragimint/widgets/common/search_split_dialog_shell.dart';
import 'package:bragimint/widgets/lyrics/lyrics_editor_dialog.dart';
import 'package:bragimint/widgets/lyrics/lyrics_item_card.dart';
import 'package:bragimint/widgets/lyrics/lyrics_search_dialog.dart';
import 'package:bragimint/widgets/metadata/metadata_edit_dialog.dart';
import 'package:bragimint/widgets/metadata/metadata_search_panes.dart';
import 'package:bragimint/widgets/settings/ffmpeg_settings.dart';
import 'package:bragimint/widgets/settings/font_family_selector.dart';
import 'package:bragimint/widgets/settings/font_scale_selector.dart';
import 'package:bragimint/widgets/settings/theme_color_selector.dart';
import 'package:bragimint/widgets/spectrogram/spectrogram_detail_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import '../support/image_fixtures.dart';

Widget _wrapScaled({
  required Widget child,
  required Size size,
  double textScale = 1.25,
  Locale locale = const Locale('zh'),
  List<SingleChildWidget> providers = const [],
}) {
  final content = MediaQuery(
    data: MediaQueryData(
      size: size,
      textScaler: TextScaler.linear(textScale),
      disableAnimations: true,
    ),
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    ),
  );
  if (providers.isEmpty) return content;
  return MultiProvider(providers: providers, child: content);
}

class _FakeFfmpegBinaryService extends FfmpegBinaryService {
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
    return const FfmpegBinaryResolution.found(
      FfmpegBinaryPaths(
        ffmpegPath: 'C:/very/long/path/to/ffmpeg/bin/ffmpeg.exe',
        ffprobePath: 'C:/very/long/path/to/ffmpeg/bin/ffprobe.exe',
        ffmpegSource: FfmpegBinarySource.custom,
        ffprobeSource: FfmpegBinarySource.custom,
      ),
      ffmpegStatus: FfmpegToolStatus.found(
        'C:/very/long/path/to/ffmpeg/bin/ffmpeg.exe',
        FfmpegBinarySource.custom,
        version: '7.1.1',
      ),
      ffprobeStatus: FfmpegToolStatus.found(
        'C:/very/long/path/to/ffmpeg/bin/ffprobe.exe',
        FfmpegBinarySource.custom,
        version: '7.1.1',
      ),
    );
  }
}

class _NoopLyricsProvider extends LyricsProvider {
  @override
  Future<LocalLyricInspection> inspectItemLyrics(String filePath) async {
    return const LocalLyricInspection(
      syncType: LyricSyncType.line,
      hasEmbeddedLyric: true,
      embeddedText: '[00:01.00]Line',
      sidecarText: null,
      hasDecodingWarning: false,
    );
  }

  @override
  Future<List<LyricMatchResult>> searchCandidatesForItem(
    LyricTaskItem item, {
    String? customKeyword,
  }) async => const [];
}

void main() {
  AudioFile makeAudioFile() => AudioFile(
    path: '/music/test_track.flac',
    extension: 'flac',
    size: 1024,
    modified: DateTime(2025),
    status: ProcessingStatus.success,
  );

  MetadataMatchResult makeMatchResult() => const MetadataMatchResult(
    candidate: MetadataCandidate(
      sourceId: MetadataSourceId.netease,
      id: '1',
      title: 'Test Song Title',
      artists: ['Artist A'],
      album: 'Test Album',
    ),
    score: 0.95,
  );

  LyricTaskItem makeLyricItem() => const LyricTaskItem(
    filePath: '/music/very_long_song_title_with_extra_subtitle_info.flac',
    fileName: 'very_long_song_title_with_extra_subtitle_info.flac',
    title: '这是一首非常非常长的歌曲标题用来测试窄屏和大字号时的换行表现',
    artists: ['歌手甲', '歌手乙'],
    album: '测试专辑',
    localSyncType: LyricSyncType.verbatim,
    hasEmbeddedLyric: true,
    sidecarPath: '/music/test.lrc',
    status: LyricItemStatus.saved,
  );

  testWidgets(
    'MetadataSearchPreviewPane stacks cover vertically at narrow width and toggles cover',
    (tester) async {
      final audioProvider = AudioProvider();
      addTearDown(audioProvider.dispose);
      final cover = CoverImageService.inspectBytes(samplePngBytes)!;
      var unchecked = true;

      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: audioProvider,
          child: _wrapScaled(
            size: const Size(320, 800),
            child: StatefulBuilder(
              builder: (context, setState) => SizedBox(
                width: 240,
                child: MetadataSearchPreviewPane(
                  file: makeAudioFile(),
                  selected: makeMatchResult(),
                  cover: cover,
                  coverState: MetadataCoverLoadState.loaded,
                  coverSaveTarget: CoverSaveTarget.embedded,
                  isSaving: false,
                  userUncheckedCover: unchecked,
                  effectiveApplyTitle: true,
                  effectiveApplyArtist: true,
                  effectiveApplyAlbum: true,
                  onRetryCover: () {},
                  onToggleCover: (value) =>
                      setState(() => unchecked = value == false),
                  onCoverSaveTargetChanged: (_) {},
                  onToggleTitle: (_) {},
                  onToggleArtist: (_) {},
                  onToggleAlbum: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final imageTop = tester.getTopLeft(find.byType(Image)).dy;
      final checkboxTop = tester.getTopLeft(find.text('同时写入封面')).dy;
      expect(checkboxTop, greaterThan(imageTop));

      await tester.tap(find.text('同时写入封面'));
      await tester.pump();
      expect(unchecked, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SearchSplitDialogShell switches between horizontal Row and vertical Column',
    (tester) async {
      final controller = TextEditingController(text: 'query');
      addTearDown(controller.dispose);

      Widget buildShell(double width) => _wrapScaled(
        size: Size(width, 700),
        child: SizedBox(
          width: width,
          height: 600,
          child: SearchSplitDialogShell(
            title: '搜索',
            closeTooltip: '关闭',
            onClose: () {},
            maxWidth: 860,
            maxHeight: 700,
            keywordController: controller,
            keywordHint: '关键词',
            searchActionLabel: '搜索',
            isBusy: false,
            isSearching: false,
            isKeywordEmpty: false,
            onSearch: () {},
            resultsPane: const Center(child: Text('RESULTS_PANE')),
            previewPane: const Center(child: Text('PREVIEW_PANE')),
            footer: const Text('FOOTER'),
          ),
        ),
      );

      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildShell(900));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final wideResults = tester.getCenter(find.text('RESULTS_PANE'));
      final widePreview = tester.getCenter(find.text('PREVIEW_PANE'));
      expect(widePreview.dx, greaterThan(wideResults.dx));

      tester.view.physicalSize = const Size(500, 700);
      await tester.pumpWidget(buildShell(500));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final narrowResults = tester.getCenter(find.text('RESULTS_PANE'));
      final narrowPreview = tester.getCenter(find.text('PREVIEW_PANE'));
      expect(narrowPreview.dy, greaterThan(narrowResults.dy));
    },
  );

  testWidgets(
    'MetadataEditDialog adapts to single column and wraps footer at narrow width with 1.25x text',
    (tester) async {
      final audioProvider = AudioProvider();
      addTearDown(audioProvider.dispose);

      tester.view.physicalSize = const Size(480, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: audioProvider,
          child: _wrapScaled(
            size: const Size(480, 760),
            child: MetadataEditDialog(file: makeAudioFile()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'LyricsSearchDialog and LyricsEditorDialog render without overflow at narrow width with 1.25x text',
    (tester) async {
      final lyricsProvider = _NoopLyricsProvider();
      addTearDown(lyricsProvider.dispose);
      final item = makeLyricItem();

      tester.view.physicalSize = const Size(420, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ChangeNotifierProvider<LyricsProvider>.value(
          value: lyricsProvider,
          child: _wrapScaled(
            size: const Size(420, 720),
            child: LyricsSearchDialog(item: item),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        ChangeNotifierProvider<LyricsProvider>.value(
          value: lyricsProvider,
          child: _wrapScaled(
            size: const Size(420, 720),
            child: LyricsEditorDialog(item: item),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'LyricsItemCard wraps title and badges without overflow at narrow width with 1.25x text',
    (tester) async {
      final lyricsProvider = _NoopLyricsProvider();
      addTearDown(lyricsProvider.dispose);

      tester.view.physicalSize = const Size(360, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ChangeNotifierProvider<LyricsProvider>.value(
          value: lyricsProvider,
          child: _wrapScaled(
            size: const Size(360, 600),
            child: SizedBox(
              width: 340,
              child: LyricsItemCard(item: makeLyricItem()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SpectrogramDetailView renders compact header without overflow below 640px',
    (tester) async {
      final ffmpegProvider = FfmpegBinaryProvider(
        binaryService: _FakeFfmpegBinaryService(),
        autoRefresh: false,
      );
      final spectrogramProvider = SpectrogramProvider(
        ffmpegProvider: ffmpegProvider,
      );
      addTearDown(spectrogramProvider.dispose);
      addTearDown(ffmpegProvider.dispose);

      const trackPath = '/music/long_symphony_track_movement_one.flac';
      spectrogramProvider.addFiles([trackPath]);
      spectrogramProvider.openTrack(trackPath);

      tester.view.physicalSize = const Size(520, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: ffmpegProvider),
            ChangeNotifierProvider.value(value: spectrogramProvider),
          ],
          child: _wrapScaled(
            size: const Size(520, 700),
            child: const SpectrogramDetailView(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Settings widgets (FfmpegSettings, ThemeColorSelector, FontFamilySelector, SettingsPage) render without overflow at narrow width with 1.25x text',
    (tester) async {
      final ffmpegProvider = FfmpegBinaryProvider(
        binaryService: _FakeFfmpegBinaryService(),
        autoRefresh: false,
      );
      await ffmpegProvider.refreshBinaryStatus();
      final themeController = ThemeController()
        ..setFontFamily('Custom Sans')
        ..setFontScale(1.1);
      final localeController = LocaleController();
      final audioProvider = AudioProvider();
      final transcodeProvider = TranscodeProvider(
        ffmpegProvider: ffmpegProvider,
      );
      final lyricsProvider = _NoopLyricsProvider();
      final navController = NavigationController();
      final updateProvider = UpdateProvider();

      addTearDown(() {
        updateProvider.dispose();
        navController.dispose();
        lyricsProvider.dispose();
        transcodeProvider.dispose();
        audioProvider.dispose();
        localeController.dispose();
        themeController.dispose();
        ffmpegProvider.dispose();
      });

      tester.view.physicalSize = const Size(380, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settingsProviders = <SingleChildWidget>[
        ChangeNotifierProvider.value(value: ffmpegProvider),
        ChangeNotifierProvider.value(value: themeController),
        ChangeNotifierProvider.value(value: localeController),
        ChangeNotifierProvider.value(value: audioProvider),
        ChangeNotifierProvider.value(value: transcodeProvider),
        ChangeNotifierProvider<LyricsProvider>.value(value: lyricsProvider),
        ChangeNotifierProvider.value(value: navController),
        ChangeNotifierProvider.value(value: updateProvider),
      ];

      await tester.pumpWidget(
        _wrapScaled(
          size: const Size(380, 800),
          providers: settingsProviders,
          child: const SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FfmpegSettings(),
                SizedBox(height: 16),
                ThemeColorSelector(),
                SizedBox(height: 16),
                FontFamilySelector(),
                SizedBox(height: 16),
                FontScaleSelector(),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        _wrapScaled(
          size: const Size(380, 800),
          providers: settingsProviders,
          child: const SettingsPage(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('外观'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MyApp applies ThemeController.fontScale via MediaQuery.textScaler',
    (tester) async {
      final ffmpegProvider = FfmpegBinaryProvider(
        binaryService: _FakeFfmpegBinaryService(),
        autoRefresh: false,
      );
      final themeController = ThemeController();
      final localeController = LocaleController();
      final audioProvider = AudioProvider();
      final transcodeProvider = TranscodeProvider(
        ffmpegProvider: ffmpegProvider,
      );
      final lyricsProvider = _NoopLyricsProvider();
      final spectrogramProvider = SpectrogramProvider(
        ffmpegProvider: ffmpegProvider,
      );
      final navController = NavigationController();
      final updateProvider = UpdateProvider();

      addTearDown(() {
        updateProvider.dispose();
        navController.dispose();
        spectrogramProvider.dispose();
        lyricsProvider.dispose();
        transcodeProvider.dispose();
        audioProvider.dispose();
        localeController.dispose();
        themeController.dispose();
        ffmpegProvider.dispose();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: ffmpegProvider),
            ChangeNotifierProvider.value(value: themeController),
            ChangeNotifierProvider.value(value: localeController),
            ChangeNotifierProvider.value(value: audioProvider),
            ChangeNotifierProvider.value(value: transcodeProvider),
            ChangeNotifierProvider<LyricsProvider>.value(value: lyricsProvider),
            ChangeNotifierProvider.value(value: spectrogramProvider),
            ChangeNotifierProvider.value(value: navController),
            ChangeNotifierProvider.value(value: updateProvider),
          ],
          child: const MyApp(),
        ),
      );
      await tester.pumpAndSettle();

      double currentScaled() {
        final ctx = tester.element(find.byType(Navigator));
        return MediaQuery.textScalerOf(ctx).scale(10);
      }

      expect(currentScaled(), 10.0);

      themeController.setFontScale(1.2);
      await tester.pumpAndSettle();

      expect(currentScaled(), 12.0);
    },
  );
}
