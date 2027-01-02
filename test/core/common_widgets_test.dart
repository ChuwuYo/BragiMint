import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'package:bragimint/constants.dart';
import 'package:bragimint/l10n/app_localizations_en.dart';
import 'package:bragimint/l10n/app_localizations_zh.dart';
import 'package:bragimint/models/lyric_task_item.dart';
import 'package:bragimint/providers/audio_provider.dart';
import 'package:bragimint/providers/locale_provider.dart';
import 'package:bragimint/providers/lyrics_provider.dart';
import 'package:bragimint/providers/navigation_provider.dart';
import 'package:bragimint/providers/spectrogram_provider.dart';
import 'package:bragimint/providers/theme_provider.dart';
import 'package:bragimint/providers/transcode_provider.dart';
import 'package:bragimint/providers/update_provider.dart';
import 'package:bragimint/screens/home_page.dart';
import 'package:bragimint/services/error_message_mapper.dart';
import 'package:bragimint/services/file_task_coordinator.dart';
import 'package:bragimint/services/lyrics/lyrics_io_service.dart';
import 'package:bragimint/services/lyrics/lyrics_repository.dart';
import 'package:bragimint/widgets/common/app_dropdown_menu.dart';
import 'package:bragimint/widgets/common/bragimint_snack_bar.dart';
import 'package:bragimint/widgets/common/left_sidebar.dart';
import 'package:bragimint/widgets/common/list_state.dart';
import 'package:bragimint/widgets/common/number_setting_field.dart';
import 'package:bragimint/widgets/common/overflow_tooltip_text.dart';
import 'package:bragimint/widgets/common/setting_item_header.dart';
import 'package:bragimint/widgets/common/smart_menu_anchor.dart';

import '../support/lyrics_fakes.dart';
import '../support/process_fakes.dart';
import '../support/widget_test_harness.dart';

Future<void> _pumpOverflowText(
  WidgetTester tester,
  Widget child, {
  double? width,
  MediaQueryData? mediaQueryData,
  Locale locale = const Locale('en'),
}) {
  return tester.pumpWidget(
    wrapTestApp(
      width == null ? child : SizedBox(width: width, child: child),
      locale: locale,
      mediaQueryData: mediaQueryData,
    ),
  );
}

List<TextSpan> _textSpansOf(WidgetTester tester) {
  final spans = <TextSpan>[];
  tester.widget<RichText>(find.byType(RichText)).text.visitChildren((span) {
    if (span is TextSpan) spans.add(span);
    return true;
  });
  return spans;
}

void main() {
  tearDown(BragiMintSnackBar.dismissCurrent);

  testWidgets('OverflowTooltipText omits Tooltip when text fits completely', (
    tester,
  ) async {
    await _pumpOverflowText(
      tester,
      const OverflowTooltipText(text: 'short path'),
      width: 600,
    );
    expect(find.byType(Tooltip), findsNothing);
    expect(find.text('short path'), findsOneWidget);
  });

  testWidgets(
    'OverflowTooltipText attaches Tooltip with full text when truncated',
    (tester) async {
      const longText = r'C:\very\long\directory\path\to\ffmpeg\bin\ffmpeg.exe';
      await _pumpOverflowText(
        tester,
        const OverflowTooltipText(text: longText),
        width: 120,
      );
      expect(find.byType(Tooltip), findsOneWidget);
      expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, longText);
    },
  );

  testWidgets(
    'OverflowTooltipText reacts to width changes without stale Tooltip',
    (tester) async {
      final width = ValueNotifier<double>(600);
      addTearDown(width.dispose);
      const label = r'C:\tools\ffmpeg\bin\ffmpeg.exe';
      await _pumpOverflowText(
        tester,
        ValueListenableBuilder<double>(
          valueListenable: width,
          builder: (context, value, _) => SizedBox(
            width: value,
            child: const OverflowTooltipText(text: label),
          ),
        ),
      );
      expect(find.byType(Tooltip), findsNothing);
      width.value = 100;
      await tester.pump();
      expect(find.byType(Tooltip), findsOneWidget);
      expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, label);
      width.value = 600;
      await tester.pump();
      expect(find.byType(Tooltip), findsNothing);
    },
  );

  testWidgets('OverflowTooltipText accounts for MediaQuery textScaler', (
    tester,
  ) async {
    const label = 'short path';
    await _pumpOverflowText(
      tester,
      const OverflowTooltipText(text: label),
      width: 200,
      mediaQueryData: const MediaQueryData(
        size: Size(800, 600),
        textScaler: TextScaler.linear(1),
      ),
    );
    expect(find.byType(Tooltip), findsNothing);
    await _pumpOverflowText(
      tester,
      const OverflowTooltipText(text: label),
      width: 200,
      mediaQueryData: const MediaQueryData(
        size: Size(800, 600),
        textScaler: TextScaler.linear(2),
      ),
    );
    expect(find.byType(Tooltip), findsOneWidget);
    expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, label);
  });

  testWidgets('OverflowTooltipText measures with ambient DefaultTextStyle', (
    tester,
  ) async {
    const label = 'MMMMMMMMM';
    await _pumpOverflowText(
      tester,
      const DefaultTextStyle(
        style: TextStyle(fontSize: 24),
        child: OverflowTooltipText(text: label),
      ),
      width: 180,
    );
    expect(find.byType(Tooltip), findsOneWidget);
    expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, label);
  });

  testWidgets(
    'OverflowTooltipText builds Tooltip message from textSpan plain text',
    (tester) async {
      const label = 'Rename to: Artist - New Title.mp3';
      await _pumpOverflowText(
        tester,
        const OverflowTooltipText(
          textSpan: TextSpan(
            children: [
              TextSpan(text: 'Rename to: '),
              TextSpan(
                text: 'Artist - New Title.mp3',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
        width: 100,
      );
      expect(find.byType(Tooltip), findsOneWidget);
      expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, label);
    },
  );

  test('OverflowTooltipText rejects both text and textSpan', () {
    expect(
      () => OverflowTooltipText(
        text: 'a',
        textSpan: const TextSpan(text: 'b'),
      ),
      throwsAssertionError,
    );
  });

  testWidgets(
    'OverflowTooltipText rejects WidgetSpan children instead of mis-measuring',
    (tester) async {
      await _pumpOverflowText(
        tester,
        const OverflowTooltipText(
          textSpan: TextSpan(
            children: [WidgetSpan(child: SizedBox(width: 10, height: 10))],
          ),
        ),
      );
      expect(tester.takeException(), isA<ArgumentError>());
    },
  );

  testWidgets('OverflowTooltipText applies boldText accessibility override', (
    tester,
  ) async {
    await _pumpOverflowText(
      tester,
      const OverflowTooltipText(text: 'short label'),
      width: 600,
      mediaQueryData: const MediaQueryData(size: Size(800, 600)),
    );
    expect(
      _textSpansOf(
        tester,
      ).any((span) => span.style?.fontWeight == FontWeight.bold),
      isFalse,
    );

    await _pumpOverflowText(
      tester,
      const OverflowTooltipText(text: 'short label'),
      width: 600,
      mediaQueryData: const MediaQueryData(
        size: Size(800, 600),
        boldText: true,
      ),
    );
    expect(
      _textSpansOf(
        tester,
      ).any((span) => span.style?.fontWeight == FontWeight.bold),
      isTrue,
    );
  });

  testWidgets(
    'OverflowTooltipText measures with MediaQuery spacing overrides',
    (tester) async {
      MediaQueryData overrides({
        double? letterSpacing,
        double? wordSpacing,
        double? lineHeightScaleFactor,
      }) => const MediaQueryData(size: Size(800, 600)).applyTextStyleOverrides(
        lineHeightScaleFactorOverride: lineHeightScaleFactor,
        letterSpacingOverride: letterSpacing,
        wordSpacingOverride: wordSpacing,
        paragraphSpacingOverride: null,
      );

      const tightLabel = 'aaaaaaaa';
      await _pumpOverflowText(
        tester,
        const OverflowTooltipText(text: tightLabel),
        width: 120,
        mediaQueryData: overrides(),
      );
      expect(find.byType(Tooltip), findsNothing);

      await _pumpOverflowText(
        tester,
        const OverflowTooltipText(text: tightLabel),
        width: 120,
        mediaQueryData: overrides(letterSpacing: 4),
      );
      expect(find.byType(Tooltip), findsOneWidget);
      expect(
        _textSpansOf(tester).any((span) => span.style?.letterSpacing == 4),
        isTrue,
      );

      const spacedLabel = 'aa aa aa';
      await _pumpOverflowText(
        tester,
        const OverflowTooltipText(text: spacedLabel),
        width: 120,
        mediaQueryData: overrides(),
      );
      expect(find.byType(Tooltip), findsNothing);

      await _pumpOverflowText(
        tester,
        const OverflowTooltipText(text: spacedLabel),
        width: 120,
        mediaQueryData: overrides(wordSpacing: 10),
      );
      expect(find.byType(Tooltip), findsOneWidget);
      expect(
        _textSpansOf(tester).any((span) => span.style?.wordSpacing == 10),
        isTrue,
      );

      await _pumpOverflowText(
        tester,
        const OverflowTooltipText(text: spacedLabel),
        width: 120,
        mediaQueryData: overrides(lineHeightScaleFactor: 1.8),
      );
      expect(
        _textSpansOf(tester).any((span) => span.style?.height == 1.8),
        isTrue,
      );
    },
  );

  testWidgets('OverflowTooltipText inherits DefaultTextStyle textAlign', (
    tester,
  ) async {
    await _pumpOverflowText(
      tester,
      const DefaultTextStyle(
        style: TextStyle(fontSize: 14),
        textAlign: TextAlign.center,
        child: OverflowTooltipText(text: 'short label'),
      ),
      width: 600,
    );
    expect(
      tester.widget<RichText>(find.byType(RichText)).textAlign,
      TextAlign.center,
    );
  });

  testWidgets('OverflowTooltipText handles empty text without Tooltip', (
    tester,
  ) async {
    await _pumpOverflowText(
      tester,
      const OverflowTooltipText(text: ''),
      width: 120,
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(Tooltip), findsNothing);
    expect(find.byType(RichText), findsOneWidget);
  });

  testWidgets('OverflowTooltipText handles unbounded width without Tooltip', (
    tester,
  ) async {
    await _pumpOverflowText(
      tester,
      const Row(children: [OverflowTooltipText(text: 'short label')]),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(Tooltip), findsNothing);
    expect(find.text('short label'), findsOneWidget);
  });

  testWidgets(
    'OverflowTooltipText respects maxLines when detecting truncation',
    (tester) async {
      const label = 'abcdefgh ijklmnop';
      await _pumpOverflowText(
        tester,
        const OverflowTooltipText(text: label),
        width: 120,
      );
      expect(find.byType(Tooltip), findsOneWidget);
      expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, label);
      await _pumpOverflowText(
        tester,
        const OverflowTooltipText(text: label, maxLines: 2),
        width: 120,
      );
      expect(find.byType(Tooltip), findsNothing);
    },
  );

  testWidgets('OverflowTooltipText applies effective style to textSpan', (
    tester,
  ) async {
    const label = 'MMMMMMMMM';
    await _pumpOverflowText(
      tester,
      const OverflowTooltipText(
        style: TextStyle(fontSize: 14),
        textSpan: TextSpan(text: label),
      ),
      width: 180,
    );
    expect(find.byType(Tooltip), findsNothing);
    await _pumpOverflowText(
      tester,
      const OverflowTooltipText(
        style: TextStyle(fontSize: 24),
        textSpan: TextSpan(text: label),
      ),
      width: 180,
    );
    expect(find.byType(Tooltip), findsOneWidget);
    expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, label);
  });

  testWidgets(
    'SettingItemHeader help tooltip stays below under app theme preferring above',
    (tester) async {
      await tester.pumpWidget(
        wrapTestApp(
          const SettingItemHeader(title: 'Setting', helpText: 'Help text'),
          theme: ThemeData(
            tooltipTheme: const TooltipThemeData(preferBelow: false),
          ),
        ),
      );
      expect(tester.widget<Tooltip>(find.byType(Tooltip)).preferBelow, isTrue);
    },
  );

  testWidgets(
    'BragiMintSnackBar renders above open Dialog, handles rapid calls, and dismisses via close icon',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (dialogContext) => Dialog(
                      child: ElevatedButton(
                        onPressed: () {
                          // Two rapid same-frame calls must not trip OverlayEntry asserts.
                          BragiMintSnackBar.showFloating(
                            dialogContext,
                            message: 'First toast',
                          );
                          BragiMintSnackBar.showFloating(
                            dialogContext,
                            message: 'Second toast',
                            adaptiveHorizontalMargin: true,
                          );
                        },
                        child: const Text('Trigger'),
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Trigger'));
      await tester.pumpAndSettle();

      expect(find.text('First toast'), findsNothing);
      expect(find.text('Second toast'), findsOneWidget);

      // Tap close button on the overlay toast (must be clickable above the dialog barrier).
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.text('Second toast'), findsNothing);
    },
  );

  testWidgets('LeftSidebar disables clear list on Settings page', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final nav = NavigationController();
    final audio = AudioProvider();
    final transcode = TranscodeProvider(
      binaryService: const FakeBinaryService.found(),
    );
    final lyrics = LyricsProvider();
    final locale = LocaleController();
    final theme = ThemeController();
    final update = UpdateProvider();
    Directory? tempDir;
    addTearDown(() async {
      nav.dispose();
      audio.dispose();
      transcode.dispose();
      lyrics.dispose();
      locale.dispose();
      theme.dispose();
      update.dispose();
      if (tempDir != null && await tempDir!.exists()) {
        await tempDir!.delete(recursive: true);
      }
    });

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('bragimint_sidebar_');
      final filePath = p.join(tempDir!.path, 'track.mp3');
      await File(filePath).writeAsBytes(const [0, 1, 2, 3]);
      await audio.addFiles([filePath]);
    });
    expect(audio.totalFilesCount, 1);

    nav.navigateTo(AppPage.settings);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: nav),
          ChangeNotifierProvider.value(value: audio),
          ChangeNotifierProvider.value(value: transcode),
          ChangeNotifierProvider.value(value: lyrics),
          ChangeNotifierProvider(
            create: (_) => SpectrogramProvider(
              binaryService: const FakeBinaryService.found(),
            ),
          ),
          ChangeNotifierProvider.value(value: locale),
          ChangeNotifierProvider.value(value: theme),
          ChangeNotifierProvider.value(value: update),
        ],
        child: wrapTestApp(const LeftSidebar(), locale: const Locale('zh')),
      ),
    );
    await tester.pumpAndSettle();

    // Tapping clear list on Settings must NOT clear Home files.
    await tester.tap(find.byIcon(Icons.delete_sweep_outlined));
    await tester.pumpAndSettle();
    expect(audio.totalFilesCount, 1);
  });

  testWidgets(
    'LeftSidebar clears shared list across workbenches when idle and blocks when busy',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final coordinator = FileTaskCoordinator();
      final gate = Completer<void>();
      final nav = NavigationController();
      final audio = AudioProvider(coordinator: coordinator);
      final transcode = TranscodeProvider(
        coordinator: coordinator,
        binaryService: const FakeBinaryService.found(),
      );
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
        ioService: FakeLyricsIoService({
          '/music/shared.flac': const LyricTaskItem(
            filePath: '/music/shared.flac',
            fileName: 'shared.flac',
            title: 'Shared',
          ),
        }),
      );
      final spectrogram = SpectrogramProvider(
        coordinator: coordinator,
        binaryService: const FakeBinaryService.found(),
        probeRunner: (_, _) async =>
            '{"format":{"format_name":"flac","duration":"10.0"},'
            '"streams":[{"codec_type":"audio","codec_name":"flac",'
            '"sample_rate":"44100","bits_per_raw_sample":"16"}]}',
      );
      final locale = LocaleController();
      final theme = ThemeController();
      final update = UpdateProvider();
      addTearDown(() {
        nav.dispose();
        audio.dispose();
        transcode.dispose();
        lyrics.dispose();
        spectrogram.dispose();
        locale.dispose();
        theme.dispose();
        update.dispose();
      });

      audio.setShareFileList(true);
      spectrogram.addFiles(['/music/shared.flac']);
      await lyrics.syncFromSharedList();
      nav.setSidebarExpanded(true);
      nav.navigateTo(AppPage.home);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: nav),
            ChangeNotifierProvider.value(value: audio),
            ChangeNotifierProvider.value(value: transcode),
            ChangeNotifierProvider.value(value: lyrics),
            ChangeNotifierProvider.value(value: spectrogram),
            ChangeNotifierProvider.value(value: locale),
            ChangeNotifierProvider.value(value: theme),
            ChangeNotifierProvider.value(value: update),
          ],
          child: wrapTestApp(const LeftSidebar(), locale: const Locale('zh')),
        ),
      );
      await tester.pumpAndSettle();

      final l10n = AppLocalizationsZh();
      final clearButton = find.ancestor(
        of: find.byIcon(Icons.delete_sweep_outlined),
        matching: find.byType(TextButton),
      );

      // While a workbench is busy, shared clear is disabled with busy tooltip.
      final batch = lyrics.startBatchFetch();
      await tester.pump();
      expect(coordinator.isAnyWorkbenchBusy, isTrue);
      expect(tester.widget<TextButton>(clearButton).onPressed, isNull);
      expect(find.byTooltip(l10n.clearListBusyTooltip), findsOneWidget);
      await tester.tap(clearButton);
      await tester.pump();
      expect(coordinator.sharedPaths, ['/music/shared.flac']);
      expect(spectrogram.totalFilesCount, 1);

      // Collapsed sidebar also disables clear and shows the busy tooltip.
      nav.setSidebarExpanded(false);
      await tester.pumpAndSettle();
      final collapsedClearButton = find.ancestor(
        of: find.byIcon(Icons.delete_sweep_outlined),
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(collapsedClearButton).onPressed, isNull);
      expect(find.byTooltip(l10n.clearListBusyTooltip), findsOneWidget);
      nav.setSidebarExpanded(true);
      await tester.pumpAndSettle();

      // Once idle, shared clear re-enables and clears all workbenches.
      gate.complete();
      await batch;
      await tester.pumpAndSettle();
      expect(coordinator.isAnyWorkbenchBusy, isFalse);
      expect(tester.widget<TextButton>(clearButton).onPressed, isNotNull);
      expect(find.byTooltip(l10n.clearListBusyTooltip), findsNothing);
      await tester.tap(clearButton);
      await tester.pumpAndSettle();
      expect(coordinator.sharedPaths, isEmpty);
      expect(spectrogram.totalFilesCount, 0);
      expect(lyrics.totalFilesCount, 0);

      // On Settings page, shared clear stays disabled even when shared paths exist.
      spectrogram.addFiles(['/music/shared2.flac']);
      nav.navigateTo(AppPage.settings);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.delete_sweep_outlined));
      await tester.pumpAndSettle();
      expect(coordinator.sharedPaths, ['/music/shared2.flac']);
    },
  );

  testWidgets(
    'HomePage lazily syncs active workbench when switching tabs with shareFileList enabled',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const windowManagerChannel = MethodChannel('window_manager');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        windowManagerChannel,
        (call) async => call.method == 'isMaximized' ? false : null,
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          windowManagerChannel,
          null,
        );
      });

      late final Directory tempDir;
      late final String flacPath;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp(
          'bragimint_home_lazy_sync_',
        );
        flacPath = p.join(tempDir.path, 'track.flac');
        await File(flacPath).writeAsBytes(const [1, 2, 3]);
      });
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final coordinator = FileTaskCoordinator();
      final nav = NavigationController();
      final audio = AudioProvider(coordinator: coordinator);
      var transcodeProbes = 0;
      var lyricsLoads = 0;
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
      final lyricsIo = FakeLyricsIoService({
        flacPath: LyricTaskItem(
          filePath: flacPath,
          fileName: 'track.flac',
          title: 'Track',
        ),
      });
      lyricsIo.onInspect = (_, _) async {
        lyricsLoads++;
        return const LocalLyricInspection(
          syncType: LyricSyncType.none,
          hasEmbeddedLyric: false,
        );
      };
      final lyrics = LyricsProvider(
        coordinator: coordinator,
        repository: LyricsRepository(sources: const []),
        ioService: lyricsIo,
      );
      final spectrogram = SpectrogramProvider(
        coordinator: coordinator,
        binaryService: const FakeBinaryService.found(),
        probeRunner: (_, _) async =>
            '{"format":{"format_name":"flac","duration":"10.0"},'
            '"streams":[{"codec_type":"audio","codec_name":"flac",'
            '"sample_rate":"44100","bits_per_raw_sample":"16"}]}',
      );
      final locale = LocaleController();
      final theme = ThemeController();
      final update = UpdateProvider();
      addTearDown(() {
        nav.dispose();
        audio.dispose();
        transcode.dispose();
        lyrics.dispose();
        spectrogram.dispose();
        locale.dispose();
        theme.dispose();
        update.dispose();
      });

      audio.setShareFileList(true);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: nav),
            ChangeNotifierProvider.value(value: audio),
            ChangeNotifierProvider.value(value: transcode),
            ChangeNotifierProvider.value(value: lyrics),
            ChangeNotifierProvider.value(value: spectrogram),
            ChangeNotifierProvider.value(value: locale),
            ChangeNotifierProvider.value(value: theme),
            ChangeNotifierProvider.value(value: update),
          ],
          child: wrapTestApp(
            const HomePage(),
            locale: const Locale('zh'),
            scaffold: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      spectrogram.addFiles([flacPath]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(transcode.totalFilesCount, 0);
      expect(lyrics.totalFilesCount, 0);
      expect(transcodeProbes, 0);
      expect(lyricsLoads, 0);

      nav.navigateTo(AppPage.transcode);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(transcode.totalFilesCount, 1);
      expect(transcodeProbes, 1);
      expect(lyrics.totalFilesCount, 0);
      expect(lyricsLoads, 0);

      nav.navigateTo(AppPage.lyrics);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(lyrics.totalFilesCount, 1);
      expect(lyrics.items.single.filePath, flacPath);
      expect(lyrics.items.single.title, 'Track');
    },
  );

  testWidgets(
    'NumberSettingField commits edited value on focus loss and syncs external value',
    (tester) async {
      var submitted = <String>[];
      var currentVal = 2;

      late StateSetter rebuildHost;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                rebuildHost = setState;
                return Column(
                  children: [
                    NumberSettingField(
                      label: 'Concurrency',
                      value: currentVal,
                      errorText: 'Invalid',
                      onSubmit: (text) {
                        submitted.add(text);
                        final parsed = int.tryParse(text);
                        if (parsed == null || parsed < 1 || parsed > 8) {
                          return false;
                        }
                        currentVal = parsed;
                        return true;
                      },
                    ),
                    const TextField(key: Key('other')),
                  ],
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byType(TextField).first);
      await tester.enterText(find.byType(TextField).first, '4');
      // Move focus away without pressing Enter -> must auto-commit!
      await tester.tap(find.byKey(const Key('other')));
      await tester.pumpAndSettle();

      expect(submitted, ['4']);
      expect(currentVal, 4);

      // External value update syncs text when unfocused.
      rebuildHost(() => currentVal = 6);
      await tester.pump();
      expect(find.text('6'), findsOneWidget);
    },
  );

  testWidgets(
    'AppDropdownMenu keeps inner DropdownMenu state across selection updates',
    (WidgetTester tester) async {
      var selection = 'a';
      late StateSetter rebuild;

      await tester.pumpWidget(
        wrapTestApp(
          StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return AppDropdownMenu<String>(
                key: const ValueKey('outer-key'),
                label: const Text('Format'),
                initialSelection: selection,
                entries: const [
                  DropdownMenuEntry(value: 'a', label: 'Alpha'),
                  DropdownMenuEntry(value: 'b', label: 'Beta'),
                ],
                onSelected: (v) {
                  if (v != null) setState(() => selection = v);
                },
              );
            },
          ),
        ),
      );

      final elementBefore = tester.element(find.byType(DropdownMenu<String>));

      rebuild(() => selection = 'b');
      await tester.pump();

      final elementAfter = tester.element(find.byType(DropdownMenu<String>));
      expect(identical(elementBefore, elementAfter), isTrue);
    },
  );

  testWidgets(
    'LeftSidebar preserves sidebarExpanded when forcedCollapsed, has collapsed tooltips, and expands without overflow',
    (WidgetTester tester) async {
      final nav = NavigationController()..setSidebarExpanded(true);
      final audio = AudioProvider();
      final transcode = TranscodeProvider(
        binaryService: const FakeBinaryService.found(),
      );
      final lyrics = LyricsProvider();
      final locale = LocaleController()..setLocale(const Locale('en'));
      final theme = ThemeController();
      final update = UpdateProvider();
      addTearDown(update.dispose);

      Future<void> pumpSidebarAtWidth(double width) async {
        await tester.binding.setSurfaceSize(Size(width, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: nav),
              ChangeNotifierProvider.value(value: audio),
              ChangeNotifierProvider.value(value: transcode),
              ChangeNotifierProvider.value(value: lyrics),
              ChangeNotifierProvider(
                create: (_) => SpectrogramProvider(
                  binaryService: const FakeBinaryService.found(),
                ),
              ),
              ChangeNotifierProvider.value(value: locale),
              ChangeNotifierProvider.value(value: theme),
              ChangeNotifierProvider.value(value: update),
            ],
            child: wrapTestApp(
              const Row(
                children: [
                  LeftSidebar(),
                  Expanded(child: SizedBox()),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
      }

      // Narrow window forces collapse without overwriting user preference.
      await pumpSidebarAtWidth(900);
      final toggleBtn = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.menu),
          matching: find.byType(IconButton),
        ),
      );
      expect(toggleBtn.onPressed, isNull);
      expect(toggleBtn.tooltip, 'Window too narrow — resize to expand');
      expect(nav.sidebarExpanded, isTrue);

      // Collapsed icons all expose tooltips.
      for (final button in tester.widgetList<IconButton>(
        find.byType(IconButton),
      )) {
        expect(button.tooltip, isNotNull);
        expect(button.tooltip!.isNotEmpty, isTrue);
      }

      // Expanding on wide window animates cleanly with zero overflow frames.
      nav.setSidebarExpanded(false);
      await pumpSidebarAtWidth(1200);
      await tester.pumpAndSettle();

      nav.setSidebarExpanded(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('SmartMenuAnchor scales menu width with MediaQuery textScaler', (
    WidgetTester tester,
  ) async {
    const labels = ['Sort by name'];

    await tester.pumpWidget(
      wrapTestApp(
        const SmartMenuAnchor(
          icon: Icon(Icons.more_horiz),
          tooltip: 'Tools',
          widthEstimationLabels: labels,
          menuChildren: [MenuItemButton(child: Text('Item'))],
        ),
        textScaler: TextScaler.noScaling,
      ),
    );
    final baseWidth = tester
        .widget<MenuAnchor>(find.byType(MenuAnchor))
        .style!
        .minimumSize!
        .resolve({})!
        .width;

    await tester.pumpWidget(
      wrapTestApp(
        const SmartMenuAnchor(
          icon: Icon(Icons.more_horiz),
          tooltip: 'Tools',
          widthEstimationLabels: labels,
          menuChildren: [MenuItemButton(child: Text('Item'))],
        ),
        textScaler: const TextScaler.linear(1.5),
      ),
    );
    final scaledWidth = tester
        .widget<MenuAnchor>(find.byType(MenuAnchor))
        .style!
        .minimumSize!
        .resolve({})!
        .width;

    expect(scaledWidth, greaterThan(baseWidth));
  });

  testWidgets('ListPageScaffold allows scrolling in empty state', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      wrapTestApp(
        ListPageScaffold(
          listState: ListState.empty,
          controlPanel: const SizedBox(height: 200),
          empty: const SizedBox(height: 120, child: Text('Empty')),
          noMatch: const Text('No match'),
          itemCount: 0,
          itemBuilder: (_, _) => const SizedBox(),
          floatingPanel: const SizedBox(height: 56, width: 160),
        ),
      ),
    );

    final scrollView = tester.widget<CustomScrollView>(
      find.byType(CustomScrollView),
    );
    expect(scrollView.physics, isNot(isA<NeverScrollableScrollPhysics>()));
  });

  testWidgets('ListStateSliver switches between empty, noMatch, and ready', (
    WidgetTester tester,
  ) async {
    Widget buildFor(ListState state) => wrapTestApp(
      CustomScrollView(
        slivers: [
          ListStateSliver(
            state: state,
            empty: const Text('Empty'),
            noMatch: const Text('No match'),
            itemCount: 2,
            itemBuilder: (_, index) => Text('Item $index'),
          ),
        ],
      ),
    );

    await tester.pumpWidget(buildFor(ListState.empty));
    expect(find.text('Empty'), findsOneWidget);
    expect(find.text('No match'), findsNothing);

    await tester.pumpWidget(buildFor(ListState.noMatch));
    expect(find.text('No match'), findsOneWidget);
    expect(find.text('Empty'), findsNothing);

    await tester.pumpWidget(buildFor(ListState.ready));
    expect(find.text('Item 0'), findsOneWidget);
    expect(find.text('Item 1'), findsOneWidget);
  });

  test('ErrorMessageMapper localizes technical errors cleanly in zh and en', () {
    final zh = AppLocalizationsZh();
    final en = AppLocalizationsEn();

    expect(
      ErrorMessageMapper.format(
        const PathAccessException('/restricted', OSError('Access denied', 5)),
        zh,
      ),
      zh.errorPermissionDenied,
    );
    expect(
      ErrorMessageMapper.format(
        const SocketException('Failed host lookup'),
        zh,
      ),
      zh.errorNetworkFailed,
    );
    expect(
      ErrorMessageMapper.format(
        const CertificateException('Invalid certificate'),
        zh,
      ),
      zh.errorNetworkFailed,
    );
    expect(
      ErrorMessageMapper.formatMessage(
        'TlsException: TLS handshake failed',
        en,
      ),
      en.errorNetworkFailed,
    );
    expect(
      ErrorMessageMapper.formatMessage(
        'CertificateException: Invalid certificate',
        en,
      ),
      en.errorNetworkFailed,
    );
    expect(
      ErrorMessageMapper.format(TimeoutException('timed out'), en),
      en.errorTimeout,
    );
    expect(
      ErrorMessageMapper.formatMessage(
        'ProcessException: ffprobe.exe -v error ... exited with code 1',
        zh,
      ),
      zh.errorAudioProcessFailed,
    );
    expect(
      ErrorMessageMapper.formatMessage(
        'metadataWriteFailed:PathAccessException: Access is denied',
        zh,
      ),
      '${zh.metadataWriteFailed}: ${zh.errorPermissionDenied}',
    );
    expect(
      ErrorMessageMapper.formatMessage(
        AppConstants.transcodeSkipOutputDirectoryMissing,
        en,
      ),
      en.transcodeOutputDirectoryMissing,
    );
    expect(
      ErrorMessageMapper.formatMessage(
        'FormatException: Invalid ffprobe output',
        zh,
      ),
      zh.errorInvalidFormat,
    );
    expect(
      ErrorMessageMapper.formatMessage(
        'FileSystemException: Cannot open file, path = "D:\\ffmpeg\\song.mp3"',
        zh,
      ),
      zh.errorOperationFailed,
    );
    expect(
      ErrorMessageMapper.formatMessage(
        '[aac @ 0x1234] Some obscure ffmpeg stderr line',
        zh,
        fallback: zh.errorAudioProcessFailed,
      ),
      zh.errorAudioProcessFailed,
    );
    expect(
      ErrorMessageMapper.format(Exception('internal failure'), zh),
      zh.errorOperationFailed,
    );
    // Exact errno matching: errno = 32 must not match errno = 3.
    expect(
      ErrorMessageMapper.formatMessage(
        'OS Error: Broken pipe, errno = 32',
        en,
        fallback: en.errorOperationFailed,
      ),
      en.errorOperationFailed,
    );
    // Unrecognized non-Exception objects must return fallback instead of raw toString().
    expect(ErrorMessageMapper.format(Object(), en), en.errorOperationFailed);
    // Platform-aware errno 13: EACCES on POSIX, ERROR_INVALID_DATA on Windows.
    final errno13Mapped = ErrorMessageMapper.format(
      const FileSystemException('err', '', OSError('err', 13)),
      en,
    );
    expect(
      errno13Mapped,
      Platform.isWindows ? en.errorOperationFailed : en.errorPermissionDenied,
    );
    // Platform-aware errno 3: ERROR_PATH_NOT_FOUND on Windows, ESRCH on POSIX.
    final errno3Mapped = ErrorMessageMapper.format(
      const FileSystemException('err', '', OSError('err', 3)),
      en,
    );
    expect(
      errno3Mapped,
      Platform.isWindows ? en.errorFileNotFound : en.errorOperationFailed,
    );
    // Platform-aware errno 5: ERROR_ACCESS_DENIED on Windows, EIO on POSIX.
    final errno5Mapped = ErrorMessageMapper.format(
      const FileSystemException('err', '', OSError('err', 5)),
      en,
    );
    expect(
      errno5Mapped,
      Platform.isWindows ? en.errorPermissionDenied : en.errorOperationFailed,
    );
  });

  testWidgets('LeftSidebar briefly highlights clear button when enabled', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final nav = NavigationController();
    final audio = AudioProvider();
    Directory? tempDir;
    addTearDown(() async {
      nav.dispose();
      audio.dispose();
      if (tempDir != null && await tempDir!.exists()) {
        await tempDir!.delete(recursive: true);
      }
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: nav),
          ChangeNotifierProvider.value(value: audio),
          ChangeNotifierProvider(
            create: (_) => TranscodeProvider(
              binaryService: const FakeBinaryService.found(),
            ),
          ),
          ChangeNotifierProvider(create: (_) => LyricsProvider()),
          ChangeNotifierProvider(
            create: (_) => SpectrogramProvider(
              binaryService: const FakeBinaryService.found(),
            ),
          ),
          ChangeNotifierProvider(create: (_) => LocaleController()),
          ChangeNotifierProvider(create: (_) => ThemeController()),
          ChangeNotifierProvider(create: (_) => UpdateProvider()),
        ],
        child: wrapTestApp(const LeftSidebar(), locale: const Locale('zh')),
      ),
    );
    await tester.pumpAndSettle();

    const highlightKey = Key('clear-list-highlight');
    final clearButton = find.ancestor(
      of: find.byIcon(Icons.delete_sweep_outlined),
      matching: find.byType(TextButton),
    );
    expect(tester.widget<TextButton>(clearButton).onPressed, isNull);
    expect(find.byKey(highlightKey), findsNothing);

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('bragimint_clear_');
      final filePath = p.join(tempDir!.path, 'track.mp3');
      await File(filePath).writeAsBytes(const [0, 1, 2, 3]);
      await audio.addFiles([filePath]);
    });
    await tester.pump();
    expect(tester.widget<TextButton>(clearButton).onPressed, isNotNull);
    expect(find.byKey(highlightKey), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.byKey(highlightKey), findsNothing);
    expect(tester.widget<TextButton>(clearButton).onPressed, isNotNull);
  });
}
