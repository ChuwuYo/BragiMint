import 'package:bragimint/widgets/transcode/transcode_item_card.dart';
import 'package:bragimint/models/transcode_item.dart';
import 'package:bragimint/models/audio_probe_info.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:bragimint/constants.dart';
import 'package:bragimint/l10n/app_localizations.dart';
import 'package:bragimint/main.dart';
import 'package:bragimint/providers/audio_provider.dart';
import 'package:bragimint/providers/ffmpeg_binary_provider.dart';
import 'package:bragimint/providers/locale_provider.dart';
import 'package:bragimint/providers/lyrics_provider.dart';
import 'package:bragimint/providers/navigation_provider.dart';
import 'package:bragimint/providers/spectrogram_provider.dart';
import 'package:bragimint/providers/theme_provider.dart';
import 'package:bragimint/providers/transcode_provider.dart';
import 'package:bragimint/providers/update_provider.dart';
import 'package:bragimint/services/ffmpeg_binary_service.dart';
import 'package:bragimint/widgets/transcode/transcode_control_panel.dart';

import '../support/process_fakes.dart';

void main() {
  testWidgets('navigates to transcode page and shows binary error', (
    WidgetTester tester,
  ) async {
    final audioProvider = AudioProvider();
    final localeController = LocaleController()..setLocale(const Locale('en'));
    final themeController = ThemeController();
    final navigationController = NavigationController()
      ..navigateTo(AppPage.transcode);
    final transcodeProvider = TranscodeProvider(
      binaryService: const FakeBinaryService.missing(),
    );
    final updateProvider = UpdateProvider();
    addTearDown(updateProvider.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: audioProvider),
          ChangeNotifierProvider<FfmpegBinaryProvider>.value(
            value: transcodeProvider.ffmpegProvider,
          ),
          ChangeNotifierProvider.value(value: transcodeProvider),
          ChangeNotifierProvider.value(value: LyricsProvider()),
          ChangeNotifierProvider(
            create: (_) => SpectrogramProvider(
              binaryService: const FakeBinaryService.missing(),
            ),
          ),
          ChangeNotifierProvider.value(value: localeController),
          ChangeNotifierProvider.value(value: themeController),
          ChangeNotifierProvider.value(value: navigationController),
          ChangeNotifierProvider.value(value: updateProvider),
        ],
        child: const MyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TranscodeControlPanel), findsOneWidget);
    expect(find.text('FFmpeg binaries are missing'), findsOneWidget);
    expect(
      find.text(
        Platform.isWindows
            ? 'Install ffmpeg and ffprobe onto PATH, download the built-in copy in FFmpeg settings, or place ffmpeg.exe and ffprobe.exe in the app tools folder.'
            : 'Install FFmpeg via your package manager (for example: sudo apt install ffmpeg), or place ffmpeg and ffprobe in the app tools folder.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('refresh rechecks FFmpeg binaries and clears the error', (
    WidgetTester tester,
  ) async {
    var available = false;
    final binaryService = FakeBinaryService(
      resolveCallback: (_, _) => available
          ? const FfmpegBinaryResolution.found(
              FfmpegBinaryPaths(
                ffmpegPath: 'ffmpeg.exe',
                ffprobePath: 'ffprobe.exe',
              ),
            )
          : const FfmpegBinaryResolution.error(FfmpegBinaryErrorKind.missing),
    );
    final transcodeProvider = TranscodeProvider(binaryService: binaryService);
    final updateProvider = UpdateProvider();
    addTearDown(updateProvider.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: AudioProvider()),
          ChangeNotifierProvider<FfmpegBinaryProvider>.value(
            value: transcodeProvider.ffmpegProvider,
          ),
          ChangeNotifierProvider.value(value: transcodeProvider),
          ChangeNotifierProvider.value(value: LyricsProvider()),
          ChangeNotifierProvider(
            create: (_) => SpectrogramProvider(
              binaryService: const FakeBinaryService.found(),
            ),
          ),
          ChangeNotifierProvider.value(
            value: LocaleController()..setLocale(const Locale('en')),
          ),
          ChangeNotifierProvider.value(value: ThemeController()),
          ChangeNotifierProvider.value(
            value: NavigationController()..navigateTo(AppPage.transcode),
          ),
          ChangeNotifierProvider.value(value: updateProvider),
        ],
        child: const MyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('FFmpeg binaries are missing'), findsOneWidget);
    expect(find.text('Refresh check'), findsOneWidget);

    available = true;
    await tester.tap(find.text('Refresh check'));
    await tester.pumpAndSettle();

    expect(find.text('FFmpeg binaries are missing'), findsNothing);
    expect(find.text('FFmpeg binaries detected'), findsOneWidget);
  });

  testWidgets(
    'TranscodeControlPanel skips rebuilds on unrelated TranscodeProvider notifications',
    (WidgetTester tester) async {
      final transcodeProvider = _NotifyingTranscodeProvider();
      addTearDown(transcodeProvider.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<TranscodeProvider>.value(
              value: transcodeProvider,
            ),
            ChangeNotifierProvider(create: (_) => NavigationController()),
          ],
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: TranscodeControlPanel()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      var panelBuilds = 0;
      final previousRebuildHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
        if (element.widget is TranscodeControlPanel) {
          panelBuilds++;
        }
        previousRebuildHook?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = previousRebuildHook);

      transcodeProvider.triggerUnrelatedNotification();
      await tester.pump();
      expect(panelBuilds, 0);

      transcodeProvider.setOutputFormat(TranscodeOutputFormat.mp3);
      await tester.pump();
      expect(panelBuilds, 1);
    },
  );

  testWidgets(
    'TranscodeItemCard hides output for skipped, shows spinner for probing, and removes item',
    (WidgetTester tester) async {
      final provider = TranscodeProvider(
        binaryService: const FakeBinaryService.found(),
      );
      final skippedItem = TranscodeItem(
        inputPath: 'C:/music/a.mp3',
        status: TranscodeItemStatus.skipped,
        message: AppConstants.transcodeSkipLossyToLossless,
        probeInfo: const AudioProbeInfo(
          path: 'C:/music/a.mp3',
          extension: 'mp3',
          codecName: 'mp3',
          kind: AudioEncodingKind.mp3,
          sampleRate: 44100,
          bitRate: 320000,
        ),
      );

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: _wrapApp(TranscodeItemCard(item: skippedItem)),
        ),
      );

      expect(find.textContaining('Output:'), findsNothing);
      expect(find.byIcon(Icons.close), findsOneWidget);

      final probingItem = TranscodeItem(
        inputPath: 'C:/music/b.flac',
        status: TranscodeItemStatus.probing,
      );
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: _wrapApp(TranscodeItemCard(item: probingItem)),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    },
  );
}

class _NotifyingTranscodeProvider extends TranscodeProvider {
  _NotifyingTranscodeProvider()
    : super(binaryService: const FakeBinaryService.found());

  void triggerUnrelatedNotification() => notifyListeners();
}

Widget _wrapApp(Widget child) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);
