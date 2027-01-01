import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import 'constants.dart';
import 'l10n/app_localizations.dart';
import 'models/app_configs.dart';
import 'providers/audio_provider.dart';
import 'providers/ffmpeg_binary_provider.dart';
import 'providers/locale_provider.dart';
import 'providers/lyrics_provider.dart';
import 'providers/navigation_provider.dart';
import 'providers/spectrogram_provider.dart';
import 'providers/theme_provider.dart';
import 'providers/transcode_provider.dart';
import 'providers/update_provider.dart';
import 'screens/home_page.dart';
import 'services/configs_service.dart';
import 'services/cover_image_service.dart';
import 'services/file_task_coordinator.dart';
import 'services/lyrics/lyrics_repository.dart';
import 'services/metadata/metadata_repository.dart';
import 'services/update_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (AppConstants.usesCustomWindowChrome) {
    await windowManager.ensureInitialized();
  }

  final configsStore = AppConfigsStore();
  final sharedHttpClient = http.Client();
  final fileTaskCoordinator = FileTaskCoordinator();
  final ffmpegProvider = FfmpegBinaryProvider(
    hasActiveTasks: () => fileTaskCoordinator.isAnyWorkbenchBusy,
    autoRefresh: false,
  );
  final transcodeProvider = TranscodeProvider(
    coordinator: fileTaskCoordinator,
    ffmpegProvider: ffmpegProvider,
  );
  final audioProvider = AudioProvider(
    coordinator: fileTaskCoordinator,
    metadataRepository: MetadataRepository.production(
      client: sharedHttpClient,
      webpConverter: (bytes) async => CoverImageService.compressToJpeg(
        bytes,
        quality: 95,
        maxDimension: 0,
        ffmpegPath: await ffmpegProvider.ensureFfmpegPath(),
        resolveFfmpegIfMissing: false,
      ),
    ),
    ffmpegPathResolver: ffmpegProvider.ensureFfmpegPath,
  );
  final lyricsProvider = LyricsProvider(
    coordinator: fileTaskCoordinator,
    repository: LyricsRepository(client: sharedHttpClient),
  );
  final spectrogramProvider = SpectrogramProvider(
    coordinator: fileTaskCoordinator,
    ffmpegProvider: ffmpegProvider,
  );
  final localeController = LocaleController();
  final themeController = ThemeController();
  final navigationController = NavigationController();
  final updateProvider = UpdateProvider(
    service: UpdateService(),
    beforeExit: configsStore.flush,
    hasActiveTasks: () =>
        audioProvider.isBusy ||
        transcodeProvider.isBusy ||
        lyricsProvider.isBusy ||
        spectrogramProvider.isBusy ||
        ffmpegProvider.hasActiveBinaryOperation,
  );

  final settings = await configsStore.load();
  final loadedSchemaVersion =
      settings?.schemaVersion ?? AppConfigs.currentSchemaVersion;
  if (settings != null) {
    localeController.setLocale(
      settings.locale == null ? null : Locale(settings.locale!),
    );
    themeController.setThemeMode(settings.themeMode);
    themeController.setThemeHue(settings.themeHue);
    themeController.setFontFamily(settings.fontFamily);
    themeController.setFontScale(settings.fontScale);
    audioProvider.setSortCriteria(settings.sortCriteria);
    audioProvider.setSortAscending(settings.sortAscending);
    audioProvider.setPattern(settings.pattern);
    audioProvider.setFilter(settings.filter);
    audioProvider.setAllowedArtistSeparators(settings.allowedArtistSeparators);
    audioProvider.setArtistSplitDelimiters(settings.artistSplitDelimiters);
    audioProvider.setMaxArtistsInFileName(settings.maxArtistsInFileName);
    audioProvider.setArtistOverflowSuffix(settings.artistOverflowSuffix);
    audioProvider.setCoverCompressionQuality(settings.coverCompressionQuality);
    audioProvider.setCoverCompressionMaxDimension(
      settings.coverCompressionMaxDimension,
    );
    audioProvider.setCoverSidecarNaming(settings.coverSidecarNaming);
    audioProvider.setCoverSaveTarget(settings.coverSaveTarget);
    audioProvider.setMetadataEnabledSources(settings.metadataEnabledSources);
    audioProvider.setSingleFileAddMode(settings.singleFileAddMode);
    audioProvider.setDirectoryAddMode(settings.directoryAddMode);
    audioProvider.setShareFileList(settings.shareFileList);
    navigationController.setSidebarExpanded(settings.sidebarExpanded);
    transcodeProvider.setOutputFormat(settings.transcodeOutputFormat);
    transcodeProvider.setLosslessPreset(settings.transcodeLosslessPreset);
    transcodeProvider.setMp3BitRateKbps(settings.transcodeMp3BitRateKbps);
    transcodeProvider.setAllowFormatOnlyConversion(
      settings.allowFormatOnlyConversion,
    );
    transcodeProvider.setEnableDither(settings.enableTranscodeDither);
    transcodeProvider.setOutputMode(settings.transcodeOutputMode);
    transcodeProvider.setOutputDirectory(settings.transcodeOutputDirectory);
    if (settings.ffmpegPath != null ||
        settings.ffprobePath != null ||
        settings.ffmpegSourceMode != AppConstants.defaultFfmpegSourceMode) {
      unawaited(
        ffmpegProvider.setCustomBinaryPaths(
          ffmpegPath: settings.ffmpegPath,
          ffprobePath: settings.ffprobePath,
          sourceMode: settings.ffmpegSourceMode,
          validateExecutable: true,
        ),
      );
    } else {
      unawaited(ffmpegProvider.refreshBinaryStatus());
    }
    transcodeProvider.setConcurrency(settings.transcodeConcurrency);
    transcodeProvider.setSortCriteria(settings.transcodeSortCriteria);
    transcodeProvider.setSortAscending(settings.transcodeSortAscending);
    transcodeProvider.setFilter(settings.transcodeFilter);
    lyricsProvider.setSaveTarget(settings.lyricSaveTarget);
    lyricsProvider.setSidecarDirectory(settings.lyricSidecarDirectory);
    lyricsProvider.setOutputFormat(settings.lyricOutputFormat);
    lyricsProvider.setTranslationLayout(settings.lyricTranslationLayout);
    lyricsProvider.setTrackOrder(settings.lyricTrackOrder);
    lyricsProvider.setConflictPolicy(settings.lyricConflictPolicy);
    lyricsProvider.setIncludeMetadataHeaders(
      settings.lyricIncludeMetadataHeaders,
    );
    lyricsProvider.setSkipInstrumental(settings.lyricSkipInstrumental);
    lyricsProvider.setEnabledSources(settings.lyricEnabledSources);
    lyricsProvider.setFilter(settings.lyricFilter);
    lyricsProvider.setSortCriteria(settings.lyricSortCriteria);
    lyricsProvider.setSortAscending(settings.lyricSortAscending);
    updateProvider.setAutoCheckUpdates(settings.autoCheckUpdates);
    updateProvider.setLastUpdateCheckAt(settings.lastUpdateCheckAt);
    updateProvider.setSkippedUpdateVersion(settings.skippedUpdateVersion);
    spectrogramProvider.setColorPalette(settings.spectrogramColorPalette);
    spectrogramProvider.setFrequencyRange(settings.spectrogramFrequencyRange);
  } else {
    unawaited(ffmpegProvider.refreshBinaryStatus());
  }

  AppConfigs currentConfigsSnapshot() {
    return AppConfigs(
      schemaVersion: loadedSchemaVersion,
      locale: localeController.locale?.languageCode,
      themeMode: themeController.themeMode,
      themeHue: themeController.themeHue,
      fontFamily: themeController.fontFamily,
      fontScale: themeController.fontScale,
      sortCriteria: audioProvider.sortCriteria,
      sortAscending: audioProvider.sortAscending,
      pattern: audioProvider.pattern,
      filter: audioProvider.filter,
      allowedArtistSeparators: audioProvider.allowedArtistSeparators,
      artistSeparator: audioProvider.artistSeparator,
      artistSplitDelimiters: audioProvider.artistSplitDelimiters,
      maxArtistsInFileName: audioProvider.maxArtistsInFileName,
      artistOverflowSuffix: audioProvider.artistOverflowSuffix,
      coverCompressionQuality: audioProvider.coverCompressionQuality,
      coverCompressionMaxDimension: audioProvider.coverCompressionMaxDimension,
      coverSidecarNaming: audioProvider.coverSidecarNaming,
      coverSaveTarget: audioProvider.coverSaveTarget,
      metadataEnabledSources: audioProvider.metadataEnabledSources,
      singleFileAddMode: audioProvider.singleFileAddMode,
      directoryAddMode: audioProvider.directoryAddMode,
      shareFileList: audioProvider.shareFileList,
      sidebarExpanded: navigationController.sidebarExpanded,
      transcodeOutputFormat: transcodeProvider.outputFormat,
      transcodeLosslessPreset: transcodeProvider.losslessPreset,
      transcodeMp3BitRateKbps: transcodeProvider.mp3BitRateKbps,
      allowFormatOnlyConversion: transcodeProvider.allowFormatOnlyConversion,
      enableTranscodeDither: transcodeProvider.enableDither,
      transcodeOutputMode: transcodeProvider.outputMode,
      transcodeOutputDirectory: transcodeProvider.outputDirectory,
      ffmpegPath: ffmpegProvider.customFfmpegPath,
      ffprobePath: ffmpegProvider.customFfprobePath,
      ffmpegSourceMode: ffmpegProvider.sourceMode,
      transcodeConcurrency: transcodeProvider.concurrency,
      transcodeSortCriteria: transcodeProvider.sortCriteria,
      transcodeSortAscending: transcodeProvider.sortAscending,
      transcodeFilter: transcodeProvider.filter,
      lyricSaveTarget: lyricsProvider.saveTarget,
      lyricSidecarDirectory: lyricsProvider.sidecarDirectory,
      lyricOutputFormat: lyricsProvider.outputFormat,
      lyricTranslationLayout: lyricsProvider.translationLayout,
      lyricTrackOrder: lyricsProvider.trackOrder,
      lyricConflictPolicy: lyricsProvider.conflictPolicy,
      lyricIncludeMetadataHeaders: lyricsProvider.includeMetadataHeaders,
      lyricSkipInstrumental: lyricsProvider.skipInstrumental,
      lyricEnabledSources: lyricsProvider.enabledSources,
      lyricFilter: lyricsProvider.filter,
      lyricSortCriteria: lyricsProvider.sortCriteria,
      lyricSortAscending: lyricsProvider.sortAscending,
      autoCheckUpdates: updateProvider.autoCheckUpdates,
      lastUpdateCheckAt: updateProvider.lastUpdateCheckAt,
      skippedUpdateVersion: updateProvider.skippedUpdateVersion,
      spectrogramColorPalette: spectrogramProvider.colorPalette,
      spectrogramFrequencyRange: spectrogramProvider.frequencyRange,
    );
  }

  configsStore.setBaseline(currentConfigsSnapshot());

  void scheduleSave() {
    configsStore.scheduleSave(currentConfigsSnapshot());
  }

  void handleThemeChanged() {
    if (themeController.isHuePreviewing) return;
    scheduleSave();
  }

  var lastUpdatePrefs = (
    updateProvider.autoCheckUpdates,
    updateProvider.lastUpdateCheckAt,
    updateProvider.skippedUpdateVersion,
  );
  void handleUpdateChanged() {
    final next = (
      updateProvider.autoCheckUpdates,
      updateProvider.lastUpdateCheckAt,
      updateProvider.skippedUpdateVersion,
    );
    if (next == lastUpdatePrefs) return;
    lastUpdatePrefs = next;
    scheduleSave();
  }

  var lastSpectrogramPrefs = (
    spectrogramProvider.colorPalette,
    spectrogramProvider.frequencyRange,
  );
  void handleSpectrogramChanged() {
    final next = (
      spectrogramProvider.colorPalette,
      spectrogramProvider.frequencyRange,
    );
    if (next == lastSpectrogramPrefs) return;
    lastSpectrogramPrefs = next;
    scheduleSave();
  }

  var lastBinaryPaths = (
    ffmpegProvider.customFfmpegPath,
    ffmpegProvider.customFfprobePath,
    ffmpegProvider.sourceMode,
  );
  void handleFfmpegChanged() {
    final next = (
      ffmpegProvider.customFfmpegPath,
      ffmpegProvider.customFfprobePath,
      ffmpegProvider.sourceMode,
    );
    if (next == lastBinaryPaths) return;
    lastBinaryPaths = next;
    scheduleSave();
  }

  localeController.addListener(scheduleSave);
  themeController.addListener(handleThemeChanged);
  audioProvider.addListener(scheduleSave);
  audioProvider.addListener(ffmpegProvider.notifyExternalTasksChanged);
  transcodeProvider.addListener(scheduleSave);
  transcodeProvider.addListener(ffmpegProvider.notifyExternalTasksChanged);
  ffmpegProvider.addListener(handleFfmpegChanged);
  lyricsProvider.addListener(scheduleSave);
  lyricsProvider.addListener(ffmpegProvider.notifyExternalTasksChanged);
  spectrogramProvider.addListener(handleSpectrogramChanged);
  spectrogramProvider.addListener(ffmpegProvider.notifyExternalTasksChanged);
  navigationController.addListener(scheduleSave);
  updateProvider.addListener(handleUpdateChanged);

  if (AppConstants.usesCustomWindowChrome) {
    const windowOptions = WindowOptions(
      size: Size(
        AppConstants.defaultWindowWidth,
        AppConstants.defaultWindowHeight,
      ),
      minimumSize: Size(
        AppConstants.minimumWindowWidth,
        AppConstants.minimumWindowHeight,
      ),
      titleBarStyle: TitleBarStyle.hidden,
      windowButtonVisibility: false,
    );
    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: ffmpegProvider),
        ChangeNotifierProvider.value(value: audioProvider),
        ChangeNotifierProvider.value(value: transcodeProvider),
        ChangeNotifierProvider.value(value: lyricsProvider),
        ChangeNotifierProvider.value(value: spectrogramProvider),
        ChangeNotifierProvider.value(value: localeController),
        ChangeNotifierProvider.value(value: themeController),
        ChangeNotifierProvider.value(value: navigationController),
        ChangeNotifierProvider.value(value: updateProvider),
      ],
      child: const MyApp(),
    ),
  );

  unawaited(
    Future<void>.delayed(
      AppConstants.updateStartupCheckDelay,
      () => updateProvider.maybeAutoCheckOnStartup(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final locale = context.select<LocaleController, Locale?>(
      (controller) => controller.locale,
    );
    final seed = context.select<ThemeController, Color>(
      (controller) => controller.seedColorValue,
    );
    final themeMode = context.select<ThemeController, ThemeMode>(
      (controller) => controller.themeMode,
    );
    final isHuePreviewing = context.select<ThemeController, bool>(
      (controller) => controller.isHuePreviewing,
    );
    final fontFamily = context.select<ThemeController, String>(
      (controller) => controller.effectiveFontFamily,
    );
    final fontScale = context.select<ThemeController, double>(
      (controller) => controller.fontScale,
    );
    const fontFamilyFallback = [AppConstants.defaultFontFamily];
    ThemeData buildTheme(Brightness brightness) => ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: seed,
        brightness: brightness,
        dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
      ),
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
      // Material 3 still defaults plain tooltips below the target
      // (`_defaultPreferBelow == true`); prefer above explicitly so hover
      // popups do not block downward mouse movement.
      tooltipTheme: const TooltipThemeData(preferBelow: false),
    );
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
      locale: locale,
      themeAnimationDuration:
          isHuePreviewing || MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : AppConstants.defaultAnimationDuration,
      themeAnimationCurve: Curves.easeInOut,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: themeMode,
      builder: (context, child) {
        final mediaQuery = MediaQuery.of(context);
        return MediaQuery(
          data: mediaQuery.copyWith(
            textScaler: AppTextScaler.compose(mediaQuery.textScaler, fontScale),
          ),
          child: _LocalizationBridge(child: child ?? const SizedBox.shrink()),
        );
      },
      home: const HomePage(),
    );
  }
}

class _LocalizationBridge extends StatefulWidget {
  final Widget child;

  const _LocalizationBridge({required this.child});

  @override
  State<_LocalizationBridge> createState() => _LocalizationBridgeState();
}

class _LocalizationBridgeState extends State<_LocalizationBridge> {
  String? _unknownArtist;
  String? _unknownTitle;
  String? _unknownAlbum;
  String? _untitledTrack;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final l10n = AppLocalizations.of(context)!;
    if (_unknownArtist == l10n.unknownArtist &&
        _unknownTitle == l10n.unknownTitle &&
        _unknownAlbum == l10n.unknownAlbum &&
        _untitledTrack == l10n.untitledTrack) {
      return;
    }

    _unknownArtist = l10n.unknownArtist;
    _unknownTitle = l10n.unknownTitle;
    _unknownAlbum = l10n.unknownAlbum;
    _untitledTrack = l10n.untitledTrack;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<AudioProvider>().setNamingPlaceholders(
        unknownArtist: _unknownArtist!,
        unknownTitle: _unknownTitle!,
        unknownAlbum: _unknownAlbum!,
        untitledTrack: _untitledTrack!,
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
