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
import 'package:bragimint/services/metadata/metadata_source.dart';
import 'package:bragimint/services/system_font_service.dart';
import 'package:bragimint/widgets/common/left_sidebar.dart';
import 'package:bragimint/widgets/common/search_split_dialog_shell.dart';
import 'package:bragimint/widgets/common/title_bar.dart';
import 'package:bragimint/widgets/lyrics/lyrics_editor_dialog.dart';
import 'package:bragimint/widgets/lyrics/lyrics_item_card.dart';
import 'package:bragimint/widgets/lyrics/lyrics_search_dialog.dart';
import 'package:bragimint/widgets/metadata/metadata_cover_section.dart';
import 'package:bragimint/widgets/metadata/metadata_edit_dialog.dart';
import 'package:bragimint/widgets/metadata/metadata_search_panes.dart';
import 'package:bragimint/widgets/metadata/overflow_text_field.dart';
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
  double textScale = 1.25,
  Locale locale = const Locale('zh'),
  List<SingleChildWidget> providers = const [],
}) {
  final content = MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, appChild) {
      final mediaQuery = MediaQuery.of(context);
      return MediaQuery(
        data: mediaQuery.copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: true,
        ),
        child: appChild!,
      );
    },
    home: Scaffold(body: child),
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

class _FakeSystemFontService extends SystemFontService {
  const _FakeSystemFontService();

  @override
  Future<List<String>> loadFamilies() async => const [
    'Custom Sans',
    'Noto Sans CJK SC',
  ];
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
  Future<void> searchCandidatesForItem(
    LyricTaskItem item, {
    String? customKeyword,
    required LyricSearchSnapshotCallback onSnapshot,
  }) async {
    onSnapshot(
      LyricSearchSnapshot(
        candidates: const [],
        activeSources: const [],
        loadingSources: const <LyricSourceId>{},
        fetchedSources: const <LyricSourceId>{},
        failedSources: const <LyricSourceId>{},
      ),
    );
  }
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

      Widget buildPreview(double width) => ChangeNotifierProvider.value(
        value: audioProvider,
        child: _wrapScaled(
          child: StatefulBuilder(
            builder: (context, setState) => SizedBox(
              width: width,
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
      );

      await tester.pumpWidget(buildPreview(240));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final imageBottom = tester.getBottomLeft(find.byType(Image)).dy;
      final checkboxTop = tester.getTopLeft(find.text('同时写入封面')).dy;
      expect(checkboxTop, greaterThanOrEqualTo(imageBottom));

      await tester.tap(find.text('同时写入封面'));
      await tester.pump();
      expect(unchecked, isFalse);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(520, 800);
      await tester.pumpWidget(buildPreview(400));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final wideImageRight = tester.getTopRight(find.byType(Image)).dx;
      final wideCheckboxLeft = tester.getTopLeft(find.text('同时写入封面')).dx;
      expect(wideCheckboxLeft, greaterThanOrEqualTo(wideImageRight));
    },
  );

  testWidgets(
    'SearchSplitDialogShell switches between horizontal Row and vertical Column',
    (tester) async {
      final controller = TextEditingController(text: 'query');
      addTearDown(controller.dispose);

      Widget buildShell(double width) => _wrapScaled(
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
          child: _wrapScaled(child: MetadataEditDialog(file: makeAudioFile())),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final dialogCtx = tester.element(find.byType(MetadataEditDialog));
      expect(MediaQuery.textScalerOf(dialogCtx).scale(10), 12.5);
      final titleTop = tester.getTopLeft(find.text('标题')).dy;
      final artistTop = tester.getTopLeft(find.text('曲目艺术家')).dy;
      expect(artistTop, greaterThan(titleTop));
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
          child: _wrapScaled(child: LyricsSearchDialog(item: item)),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(TextField), findsWidgets);

      await tester.pumpWidget(
        ChangeNotifierProvider<LyricsProvider>.value(
          value: lyricsProvider,
          child: _wrapScaled(child: LyricsEditorDialog(item: item)),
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
            child: SizedBox(
              width: 340,
              child: LyricsItemCard(item: makeLyricItem()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byType(LyricsItemCard)).width, 340);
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
          child: _wrapScaled(child: const SpectrogramDetailView()),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      final titleTop = tester
          .getTopLeft(find.text('long_symphony_track_movement_one.flac'))
          .dy;
      final backBottom = tester.getBottomLeft(find.byIcon(Icons.arrow_back)).dy;
      expect(titleTop, greaterThanOrEqualTo(0));
      expect(backBottom, greaterThan(0));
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
      final fontNameTop = tester.getTopLeft(find.text('Custom Sans')).dy;
      final restoreTop = tester
          .getTopLeft(
            find.descendant(
              of: find.byType(FontFamilySelector),
              matching: find.text('恢复默认'),
            ),
          )
          .dy;
      expect(restoreTop, greaterThan(fontNameTop));

      await tester.pumpWidget(
        _wrapScaled(providers: settingsProviders, child: const SettingsPage()),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('外观'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MyApp composes ThemeController.fontScale over inherited MediaQuery.textScaler',
    (tester) async {
      final ffmpegProvider = FfmpegBinaryProvider(
        binaryService: _FakeFfmpegBinaryService(),
        autoRefresh: false,
      );
      final themeController = ThemeController(
        fontService: const _FakeSystemFontService(),
      );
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
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.25)),
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: ffmpegProvider),
              ChangeNotifierProvider.value(value: themeController),
              ChangeNotifierProvider.value(value: localeController),
              ChangeNotifierProvider.value(value: audioProvider),
              ChangeNotifierProvider.value(value: transcodeProvider),
              ChangeNotifierProvider<LyricsProvider>.value(
                value: lyricsProvider,
              ),
              ChangeNotifierProvider.value(value: spectrogramProvider),
              ChangeNotifierProvider.value(value: navController),
              ChangeNotifierProvider.value(value: updateProvider),
            ],
            child: const MyApp(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      double currentScaled() {
        final ctx = tester.element(find.byType(Navigator));
        return MediaQuery.textScalerOf(ctx).scale(10);
      }

      expect(currentScaled(), 12.5);

      themeController.setFontScale(1.2);
      await tester.pumpAndSettle();

      expect(currentScaled(), 15.0);
    },
  );

  testWidgets('MyApp theme prefers plain tooltips above the target', (
    tester,
  ) async {
    final ffmpegProvider = FfmpegBinaryProvider(
      binaryService: _FakeFfmpegBinaryService(),
      autoRefresh: false,
    );
    final themeController = ThemeController(
      fontService: const _FakeSystemFontService(),
    );
    final localeController = LocaleController();
    final audioProvider = AudioProvider();
    final transcodeProvider = TranscodeProvider(ffmpegProvider: ffmpegProvider);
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

    final context = tester.element(find.byType(Navigator));
    expect(Theme.of(context).tooltipTheme.preferBelow, isFalse);
  });

  testWidgets(
    'FontPickerDialog, PopoutEditorDialog, LeftSidebar, SearchSplitDialogShell, MetadataCoverSection, and BragiMintTitleBar handle tight constraints at 1.25x text',
    (tester) async {
      final controller = TextEditingController(text: 'long text value');
      final themeController = ThemeController(
        fontService: const _FakeSystemFontService(),
      );
      final localeController = LocaleController();
      final navController = NavigationController();
      final audioProvider = AudioProvider();
      final ffmpegProvider = FfmpegBinaryProvider(
        binaryService: _FakeFfmpegBinaryService(),
        autoRefresh: false,
      );
      final transcodeProvider = TranscodeProvider(
        ffmpegProvider: ffmpegProvider,
      );
      final lyricsProvider = _NoopLyricsProvider();
      final spectrogramProvider = SpectrogramProvider(
        ffmpegProvider: ffmpegProvider,
      );
      final updateProvider = UpdateProvider();

      addTearDown(() {
        controller.dispose();
        updateProvider.dispose();
        spectrogramProvider.dispose();
        lyricsProvider.dispose();
        transcodeProvider.dispose();
        ffmpegProvider.dispose();
        audioProvider.dispose();
        navController.dispose();
        localeController.dispose();
        themeController.dispose();
      });

      // Short SearchSplitDialogShell
      tester.view.physicalSize = const Size(520, 420);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapScaled(
          child: SearchSplitDialogShell(
            title: '搜索',
            closeTooltip: '关闭',
            onClose: () {},
            maxWidth: 860,
            maxHeight: 400,
            keywordController: controller,
            keywordHint: '关键词',
            searchActionLabel: '搜索',
            isBusy: false,
            isSearching: false,
            isKeywordEmpty: false,
            onSearch: () {},
            resultsPane: const Center(child: Text('RESULTS')),
            previewPane: const Center(child: Text('PREVIEW')),
            footer: const Text('FOOTER'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // OverflowTextField popout dialog at short height
      await tester.pumpWidget(
        _wrapScaled(
          child: Center(
            child: SizedBox(
              width: 240,
              child: OverflowTextField(
                controller: controller,
                label: '标题',
                enablePopout: true,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final expandButton = find.descendant(
        of: find.byType(OverflowTextField),
        matching: find.byType(IconButton),
      );
      expect(expandButton, findsOneWidget);
      await tester.tap(expandButton);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // Narrow FontPickerDialog
      tester.view.physicalSize = const Size(360, 600);
      await tester.pumpWidget(
        _wrapScaled(
          providers: [ChangeNotifierProvider.value(value: themeController)],
          child: const FontFamilySelector(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aa'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Noto Sans CJK SC'), findsOneWidget);

      // Short LeftSidebar
      tester.view.physicalSize = const Size(1100, 360);
      await tester.pumpWidget(
        _wrapScaled(
          providers: [
            ChangeNotifierProvider.value(value: themeController),
            ChangeNotifierProvider.value(value: localeController),
            ChangeNotifierProvider.value(value: navController),
            ChangeNotifierProvider.value(value: audioProvider),
            ChangeNotifierProvider.value(value: transcodeProvider),
            ChangeNotifierProvider<LyricsProvider>.value(value: lyricsProvider),
            ChangeNotifierProvider.value(value: spectrogramProvider),
            ChangeNotifierProvider.value(value: updateProvider),
          ],
          child: const Row(
            children: [
              LeftSidebar(),
              Expanded(child: SizedBox()),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Very narrow MetadataCoverSection empty state + BragiMintTitleBar
      tester.view.physicalSize = const Size(320, 600);
      await tester.pumpWidget(
        _wrapScaled(
          child: Column(
            children: [
              const BragiMintTitleBar(title: 'BragiMint 长标题测试'),
              Expanded(
                child: SingleChildScrollView(
                  child: SizedBox(
                    width: 120,
                    child: MetadataCoverSection(
                      activeCarrier: CoverCarrier.embedded,
                      onCarrierChanged: (_) {},
                      embeddedHasCover: false,
                      sidecarHasCover: false,
                      sidecarFileName: null,
                      sidecarTargetFileName: 'cover.jpg',
                      isSidecarFolderShared: false,
                      cover: null,
                      isLoading: false,
                      isBusy: false,
                      isCompressing: false,
                      isCompressionExpanded: false,
                      hasPendingChanges: false,
                      draftState: CoverDraftState.original,
                      lastCompressionResult: null,
                      compressionQuality: 85,
                      compressionMaxDimension: 1000,
                      onQualityChanged: (_) {},
                      onMaxDimensionChanged: (_) {},
                      onToggleCompression: () {},
                      onReplace: () {},
                      onCompress: () {},
                      onExport: () {},
                      onRemove: () {},
                      onRestore: () {},
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final titleBarRect = tester.getRect(find.byType(BragiMintTitleBar));
      final gestureRect = tester.getRect(
        find.descendant(
          of: find.byType(BragiMintTitleBar),
          matching: find.byType(GestureDetector),
        ),
      );
      expect(
        titleBarRect.height,
        greaterThanOrEqualTo(AppConstants.titleBarHeight),
      );
      expect(gestureRect.height, titleBarRect.height);
    },
  );
}
