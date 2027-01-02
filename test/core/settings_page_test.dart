import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:bragimint/constants.dart';
import 'package:bragimint/l10n/app_localizations.dart';
import 'package:bragimint/providers/audio_provider.dart';
import 'package:bragimint/providers/ffmpeg_binary_provider.dart';
import 'package:bragimint/providers/locale_provider.dart';
import 'package:bragimint/providers/lyrics_provider.dart';
import 'package:bragimint/providers/navigation_provider.dart';
import 'package:bragimint/providers/theme_provider.dart';
import 'package:bragimint/providers/transcode_provider.dart';
import 'package:bragimint/providers/update_provider.dart';
import 'package:bragimint/screens/settings_page.dart';
import 'package:bragimint/services/ffmpeg_binary_service.dart';
import 'package:bragimint/services/ffmpeg_installer_service.dart';
import 'package:bragimint/services/lyrics/lyrics_repository.dart';
import 'package:bragimint/services/lyrics/lyrics_source.dart';
import 'package:bragimint/services/update_service.dart';
import 'package:bragimint/widgets/common/category_tab_bar.dart';
import 'package:bragimint/widgets/common/selectable_card.dart';
import 'package:bragimint/widgets/common/setting_item_header.dart';
import 'package:bragimint/widgets/settings/ffmpeg_settings.dart';
import 'package:bragimint/widgets/settings/font_scale_selector.dart';
import 'package:bragimint/widgets/settings/lyrics_settings.dart';
import 'package:bragimint/widgets/settings/theme_color_selector.dart';

import '../support/lyrics_fakes.dart';
import '../support/process_fakes.dart';

Widget _buildTestApp({
  required AudioProvider audioProvider,
  required LocaleController localeController,
  required ThemeController themeController,
  required TranscodeProvider transcodeProvider,
  required LyricsProvider lyricsProvider,
  UpdateProvider? updateProvider,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: audioProvider),
      ChangeNotifierProvider<FfmpegBinaryProvider>.value(
        value: transcodeProvider.ffmpegProvider,
      ),
      ChangeNotifierProvider.value(value: localeController),
      ChangeNotifierProvider.value(value: themeController),
      ChangeNotifierProvider.value(value: transcodeProvider),
      ChangeNotifierProvider.value(value: lyricsProvider),
      ChangeNotifierProvider(create: (_) => NavigationController()),
      ChangeNotifierProvider.value(
        value:
            updateProvider ??
            UpdateProvider(
              service: UpdateService(
                channelOverride: InstallChannel.windowsInstaller,
              ),
            ),
      ),
    ],
    child: const MaterialApp(
      locale: Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SettingsPage(),
    ),
  );
}

void main() {
  testWidgets('SettingsPage switches categories and edits custom artist settings', (
    tester,
  ) async {
    final audioProvider = AudioProvider();
    final localeController = LocaleController();
    final themeController = ThemeController();
    final transcodeProvider = TranscodeProvider(
      binaryService: const FakeBinaryService.found(),
    );
    final lyricsProvider = LyricsProvider();

    await tester.pumpWidget(
      _buildTestApp(
        audioProvider: audioProvider,
        localeController: localeController,
        themeController: themeController,
        transcodeProvider: transcodeProvider,
        lyricsProvider: lyricsProvider,
      ),
    );
    await tester.pumpAndSettle();

    // Starts on General category with language selector, file import mode, and updates.
    expect(find.text('语言'), findsOneWidget);
    expect(find.text('文件导入方式'), findsOneWidget);
    expect(find.text('软件更新'), findsOneWidget);
    expect(find.text('主题模式'), findsNothing);

    // Language selector updates LocaleController and uses active styling.
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(localeController.locale, const Locale('en'));

    // File add mode cards pass isActive: isSelected.
    final appendCard = tester.widget<SelectableCard>(
      find
          .ancestor(
            of: find.text('追加到列表').first,
            matching: find.byType(SelectableCard),
          )
          .first,
    );
    expect(appendCard.isSelected, isTrue);
    expect(appendCard.isActive, isTrue);

    // Cross-workbench shared file list switch defaults off and toggles state.
    expect(find.text('跨工作台共享文件列表'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byType(Switch).first,
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == '跨工作台共享文件列表',
        ),
      ),
      findsOneWidget,
    );
    expect(audioProvider.shareFileList, isFalse);
    final shareSwitch = find.byType(Switch).first;
    await tester.tap(shareSwitch);
    await tester.pumpAndSettle();
    expect(audioProvider.shareFileList, isTrue);

    // Switch to Appearance category and verify ThemeMode isActive + live hue slider sync while focused.
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();
    expect(find.text('主题模式'), findsOneWidget);
    final systemCard = tester.widget<SelectableCard>(
      find
          .ancestor(of: find.text('自动'), matching: find.byType(SelectableCard))
          .first,
    );
    expect(systemCard.isSelected, isTrue);
    expect(systemCard.isActive, isTrue);

    // Focus hue TextField then drag slider — numeric input must update live.
    final hueField = find.byType(TextField);
    await tester.tap(hueField);
    await tester.pump();
    final slider = find.descendant(
      of: find.byType(ThemeColorSelector),
      matching: find.byType(Slider),
    );
    final sliderCenter = tester.getCenter(slider);
    final gesture = await tester.startGesture(sliderCenter);
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    final liveText = tester.widget<TextField>(hueField).controller?.text;
    final sliderHue = tester.widget<Slider>(slider).value.round().toString();
    expect(liveText, isNot('80'));
    expect(liveText, sliderHue);
    await gesture.up();
    await tester.pumpAndSettle();

    // FontScaleSelector is rendered and commits changes via Apply.
    final fontScaleSlider = find.descendant(
      of: find.byType(FontScaleSelector),
      matching: find.byType(Slider),
    );
    expect(fontScaleSlider, findsOneWidget);
    await tester.ensureVisible(fontScaleSlider);
    await tester.pumpAndSettle();
    final rect = tester.getRect(fontScaleSlider);
    await tester.tapAt(Offset(rect.right - 24, rect.center.dy));
    await tester.pumpAndSettle();
    final applyButton = find.descendant(
      of: find.byType(FontScaleSelector),
      matching: find.widgetWithText(FilledButton, '应用'),
    );
    await tester.ensureVisible(applyButton);
    await tester.pumpAndSettle();
    await tester.tap(applyButton);
    await tester.pumpAndSettle();
    expect(themeController.fontScale, AppConstants.fontScaleMax);

    // Switch to Tags & Rename settings category.
    await tester.tap(find.text('标签与重命名'));
    await tester.pumpAndSettle();
    expect(find.text('艺术家识别分隔符'), findsOneWidget);
    expect(find.text('文件名艺术家上限'), findsOneWidget);
    expect(find.text('主题模式'), findsNothing);

    // Add a custom delimiter.
    await tester.enterText(find.byType(TextField), 'feat.');
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();

    expect(audioProvider.artistSplitDelimiters, contains('feat.'));
    expect(find.text('feat.'), findsOneWidget);
    expect(find.text('恢复默认'), findsOneWidget);

    // Reset back to defaults.
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(audioProvider.artistSplitDelimiters, isNot(contains('feat.')));

    // Unsaved delimiter draft survives switching categories and returning.
    await tester.enterText(find.byType(TextField), ' & ');
    await tester.ensureVisible(find.text('外观'));
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();
    expect(find.text('主题模式'), findsOneWidget);

    await tester.tap(find.text('标签与重命名'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      ' & ',
    );

    // Verify localized max artists preview and switch overflow suffix.
    expect(find.text('示例：艺术家A_艺术家B…'), findsOneWidget);
    await tester.ensureVisible(find.text('等'));
    await tester.tap(find.text('等'));
    await tester.pumpAndSettle();
    expect(audioProvider.artistOverflowSuffix, '等');
    expect(find.text('示例：艺术家A_艺术家B等'), findsOneWidget);

    // Switch to unlimited hides overflow suffix choices and updates preview.
    await tester.ensureVisible(find.text('不限制'));
    await tester.tap(find.text('不限制'));
    await tester.pumpAndSettle();
    expect(audioProvider.maxArtistsInFileName, 0);
    expect(find.text('超出时的替代符号'), findsNothing);
    expect(find.text('示例：艺术家A_艺术家B_艺术家C'), findsOneWidget);

    // Edit cover quick-compression defaults under Tags & rename.
    await tester.ensureVisible(find.text('90%'));
    await tester.tap(find.text('90%'));
    await tester.pumpAndSettle();
    expect(audioProvider.coverCompressionQuality, 90);

    await tester.ensureVisible(find.text('原尺寸'));
    await tester.tap(find.text('原尺寸'));
    await tester.pumpAndSettle();
    expect(audioProvider.coverCompressionMaxDimension, 0);

    // Switch to Transcode settings category.
    await tester.ensureVisible(find.text('转码设置'));
    await tester.tap(find.text('转码设置'));
    await tester.pumpAndSettle();
    expect(find.text('启用三角概率密度抖动'), findsOneWidget);
    expect(find.text('FFmpeg 与 FFprobe 工具链'), findsNothing);
    expect(find.byType(SettingItemHeader), findsNWidgets(2));

    // Switch to FFmpeg toolchain settings category.
    await tester.ensureVisible(find.text('FFmpeg 工具链'));
    await tester.tap(find.text('FFmpeg 工具链'));
    await tester.pumpAndSettle();
    expect(find.text('FFmpeg 与 FFprobe 工具链'), findsOneWidget);

    // Switch to Lyrics settings category.
    await tester.ensureVisible(find.text('歌词设置'));
    await tester.tap(find.text('歌词设置'));
    await tester.pumpAndSettle();
    expect(find.text('保存方式'), findsOneWidget);
    expect(find.text('外挂歌词保存路径'), findsOneWidget);
    expect(find.text('导出格式'), findsOneWidget);
    expect(find.text('翻译排版'), findsOneWidget);
    expect(find.text('在线歌词源'), findsOneWidget);
    expect(find.text('免责声明与开源致谢'), findsOneWidget);

    // Original lyric track card is locked (onTap == null, isActive == false).
    final originalTrackCard = tester.widget<SelectableCard>(
      find
          .ancestor(of: find.text('原文'), matching: find.byType(SelectableCard))
          .first,
    );
    expect(originalTrackCard.onTap, isNull);
    expect(originalTrackCard.isActive, isFalse);

    // Enabled optional track (Translation) has isActive == true.
    final translationTrackCard = tester.widget<SelectableCard>(
      find
          .ancestor(of: find.text('译文'), matching: find.byType(SelectableCard))
          .first,
    );
    expect(translationTrackCard.onTap, isNotNull);
    expect(translationTrackCard.isActive, isTrue);

    // CategoryTabBar remains pinned at top when scrolling down lyrics settings.
    final tabTopBefore = tester.getTopLeft(
      find.byType(CategoryTabBar<SettingsCategory>),
    );
    await tester.ensureVisible(find.text('免责声明与开源致谢'));
    final tabTopAfter = tester.getTopLeft(
      find.byType(CategoryTabBar<SettingsCategory>),
    );
    expect(tabTopAfter, tabTopBefore);

    // Disabling a source shows the disabled section label and priority rank badges.
    expect(find.text('1'), findsAtLeastNWidgets(1));
    final switches = find.byType(Switch);
    await tester.ensureVisible(switches.last);
    await tester.tap(switches.last);
    await tester.pumpAndSettle();
    expect(find.text('已停用音源'), findsOneWidget);
    expect(find.text('1'), findsAtLeastNWidgets(1));

    await tester.ensureVisible(find.text('免责声明与开源致谢'));
    final disclaimerRow = find.ancestor(
      of: find.text('免责声明与开源致谢'),
      matching: find.byType(SettingItemHeader),
    );
    await tester.tap(
      find.descendant(
        of: disclaimerRow,
        matching: find.byIcon(Icons.info_outline),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('AMLL-TTML-DB'), findsAtLeastNWidgets(1));
    expect(find.textContaining('LRCLIB'), findsAtLeastNWidgets(1));
    expect(find.textContaining('LDDC'), findsOneWidget);

    await tester.ensureVisible(find.text('外挂文件'));
    await tester.tap(find.text('外挂文件'));
    await tester.pumpAndSettle();
    expect(lyricsProvider.saveTarget, LyricSaveTarget.sidecar);
    expect(find.text('外挂歌词保存路径'), findsOneWidget);
    expect(find.text('与音频同文件夹'), findsOneWidget);
    expect(find.text('自定义文件夹'), findsOneWidget);

    await tester.ensureVisible(find.text('同行 / 分隔'));
    await tester.tap(find.text('同行 / 分隔'));
    await tester.pumpAndSettle();
    expect(
      lyricsProvider.translationLayout,
      LyricTranslationLayout.slashInline,
    );
  });

  testWidgets(
    'CategoryTabBar shows scroll arrows and supports wheel scroll on overflow',
    (tester) async {
      var selected = 0;
      final items = List.generate(
        6,
        (index) => CategoryTabItem<int>(
          value: index,
          icon: Icons.tune,
          label: 'Category $index',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 260,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    return CategoryTabBar<int>(
                      items: items,
                      selectedValue: selected,
                      onChanged: (value) => setState(() => selected = value),
                      scrollLeftTooltip: 'Left',
                      scrollRightTooltip: 'Right',
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Overflows to the right initially: right arrow shown, left arrow hidden.
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
      expect(find.byIcon(Icons.chevron_left), findsNothing);

      // Click right chevron to scroll horizontally.
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.chevron_left), findsOneWidget);

      // Mouse wheel scroll works without error and shifts scroll offset.
      final center = tester.getCenter(find.byType(CategoryTabBar<int>));
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(center));
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.chevron_left), findsOneWidget);
    },
  );

  testWidgets(
    'CategoryTabBar slight overflow reaches end in one click with stable viewport',
    (tester) async {
      final items = List.generate(
        5,
        (index) => CategoryTabItem<int>(
          value: index,
          icon: Icons.tune,
          label: 'Tab $index',
        ),
      );

      Future<void> pumpWithWidth(double width) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: CategoryTabBar<int>(
                    items: items,
                    selectedValue: 0,
                    onChanged: (_) {},
                    scrollLeftTooltip: 'Left',
                    scrollRightTooltip: 'Right',
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpWithWidth(1000);
      final totalWidth = tester
          .getSize(find.byType(Row).last)
          .width; // inner content row inside SingleChildScrollView
      // Compute width so maxScrollExtent is ~100px (< categoryTabScrollStep).
      final tabBarContentRow = find.descendant(
        of: find.byType(SingleChildScrollView),
        matching: find.byType(Row),
      );
      final fullRowWidth = tester.getSize(tabBarContentRow.first).width;
      final testWidth = fullRowWidth > 120 ? fullRowWidth - 100 : totalWidth;
      await pumpWithWidth(testWidth);

      final scrollView = tester.widget<SingleChildScrollView>(
        find.byType(SingleChildScrollView),
      );
      final controller = scrollView.controller!;
      final initialViewport = controller.position.viewportDimension;
      final initialMaxExtent = controller.position.maxScrollExtent;

      expect(initialMaxExtent, greaterThan(0));
      expect(initialMaxExtent, lessThan(AppConstants.categoryTabScrollStep));
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
      expect(find.byIcon(Icons.chevron_left), findsNothing);

      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();

      expect(controller.position.viewportDimension, initialViewport);
      expect(controller.position.maxScrollExtent, initialMaxExtent);
      expect(controller.position.pixels, closeTo(initialMaxExtent, 0.5));
      expect(find.byIcon(Icons.chevron_right), findsNothing);
      expect(find.byIcon(Icons.chevron_left), findsOneWidget);

      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pumpAndSettle();

      expect(controller.position.viewportDimension, initialViewport);
      expect(controller.position.maxScrollExtent, initialMaxExtent);
      expect(controller.position.pixels, closeTo(0.0, 0.5));
      expect(find.byIcon(Icons.chevron_left), findsNothing);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    },
  );

  testWidgets(
    'CategoryTabBar snaps short trailing overflow to the end in one click',
    (tester) async {
      final items = List.generate(
        5,
        (index) => CategoryTabItem<int>(
          value: index,
          icon: Icons.tune,
          label: 'Tab $index',
        ),
      );

      Future<void> pumpWithWidth(double width) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: CategoryTabBar<int>(
                    items: items,
                    selectedValue: 0,
                    onChanged: (_) {},
                    scrollLeftTooltip: 'Left',
                    scrollRightTooltip: 'Right',
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpWithWidth(1000);
      final tabBarContentRow = find.descendant(
        of: find.byType(SingleChildScrollView),
        matching: find.byType(Row),
      );
      final fullRowWidth = tester.getSize(tabBarContentRow.first).width;
      // Overflow by ~230px: step is 200px, remaining 30px < 32 + 24 snap threshold.
      await pumpWithWidth(fullRowWidth - 230);

      final controller = tester
          .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
          .controller!;
      final maxExtent = controller.position.maxScrollExtent;
      expect(maxExtent, greaterThan(AppConstants.categoryTabScrollStep));

      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();

      expect(controller.position.pixels, closeTo(maxExtent, 0.5));
      expect(find.byIcon(Icons.chevron_right), findsNothing);
      expect(find.byIcon(Icons.chevron_left), findsOneWidget);
    },
  );

  testWidgets(
    'CategoryTabBar accumulates rapid scroll clicks on long overflow',
    (tester) async {
      final items = List.generate(
        10,
        (index) => CategoryTabItem<int>(
          value: index,
          icon: Icons.tune,
          label: 'Category Item $index',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: CategoryTabBar<int>(
                  items: items,
                  selectedValue: 0,
                  onChanged: (_) {},
                  scrollLeftTooltip: 'Left',
                  scrollRightTooltip: 'Right',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final controller = tester
          .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
          .controller!;
      expect(
        controller.position.maxScrollExtent,
        greaterThan(AppConstants.categoryTabScrollStep * 2 + 100),
      );

      final rightButton = find.byIcon(Icons.chevron_right);
      await tester.tap(rightButton);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(rightButton);
      await tester.pumpAndSettle();

      expect(
        controller.position.pixels,
        closeTo(AppConstants.categoryTabScrollStep * 2, 0.5),
      );
    },
  );

  testWidgets(
    'CategoryTabBar disables overscroll/scrollbars, clamps physics, and stays flush left when fitting',
    (tester) async {
      final items = List.generate(
        2,
        (index) => CategoryTabItem<int>(
          value: index,
          icon: Icons.tune,
          label: 'Tab $index',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 600,
                child: CategoryTabBar<int>(
                  items: items,
                  selectedValue: 0,
                  onChanged: (_) {},
                  scrollLeftTooltip: 'Left',
                  scrollRightTooltip: 'Right',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.chevron_left), findsNothing);
      expect(find.byIcon(Icons.chevron_right), findsNothing);

      final scrollView = tester.widget<SingleChildScrollView>(
        find.byType(SingleChildScrollView),
      );
      expect(scrollView.physics, isA<ClampingScrollPhysics>());

      final scrollConfig = tester.widget<ScrollConfiguration>(
        find
            .ancestor(
              of: find.byType(SingleChildScrollView),
              matching: find.byType(ScrollConfiguration),
            )
            .first,
      );
      final behaviorContext = tester.element(
        find.byType(SingleChildScrollView),
      );
      expect(
        scrollConfig.behavior.buildScrollbar(
          behaviorContext,
          const SizedBox(),
          const ScrollableDetails.horizontal(),
        ),
        isA<SizedBox>(),
      );
      expect(
        scrollConfig.behavior.buildOverscrollIndicator(
          behaviorContext,
          const SizedBox(),
          const ScrollableDetails.horizontal(),
        ),
        isA<SizedBox>(),
      );

      final barLeft = tester.getTopLeft(find.byType(CategoryTabBar<int>)).dx;
      final firstCardLeft = tester
          .getTopLeft(find.byType(SelectableCard).first)
          .dx;
      expect(firstCardLeft, closeTo(barLeft, 0.5));
    },
  );

  testWidgets(
    'CategoryTabBar updates scroll arrows when viewport shrinks via ScrollMetricsNotification',
    (tester) async {
      final items = List.generate(
        4,
        (index) => CategoryTabItem<int>(
          value: index,
          icon: Icons.tune,
          label: 'Tab $index',
        ),
      );
      final widthNotifier = ValueNotifier<double>(800);
      addTearDown(widthNotifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<double>(
              valueListenable: widthNotifier,
              builder: (_, width, _) => SizedBox(
                width: width,
                child: CategoryTabBar<int>(
                  items: items,
                  selectedValue: 0,
                  onChanged: (_) {},
                  scrollLeftTooltip: 'Left',
                  scrollRightTooltip: 'Right',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.chevron_right), findsNothing);

      widthNotifier.value = 260;
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    },
  );

  testWidgets(
    'FfmpegSettings distinguishes app tools folder from per-row containing folder and button labels',
    (tester) async {
      final openedPaths = <String>[];
      final recordedModes = <FfmpegSourceMode>[];
      var openBinaryFolderCalls = 0;
      var removeCalls = 0;
      Future<void> pumpWithResolution(
        FfmpegBinaryResolution resolution, {
        Future<bool> Function()? onRemoveBundledBinaries,
      }) async {
        final binaryService = _FfmpegSettingsTestBinaryService(
          resolution: resolution,
          onOpenContainingFolder: (path) async {
            openedPaths.add(path);
            return true;
          },
          onOpenBinaryFolder: () async {
            openBinaryFolderCalls++;
            return true;
          },
          onResolveWithMode: (mode) async {
            recordedModes.add(mode);
            return resolution;
          },
          onRemoveBundledBinaries: onRemoveBundledBinaries,
        );
        final provider = FfmpegBinaryProvider(
          binaryService: binaryService,
          installerService: _OneClickTestInstallerService(),
          autoRefresh: false,
        );
        await provider.refreshBinaryStatus();

        await tester.pumpWidget(
          ChangeNotifierProvider<FfmpegBinaryProvider>.value(
            value: provider,
            child: const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: Locale('zh'),
              home: Scaffold(
                body: SingleChildScrollView(child: FfmpegSettings()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      // Healthy system PATH state (no bundled copy): source selector, download button, two per-row buttons.
      await pumpWithResolution(
        const FfmpegBinaryResolution.found(
          FfmpegBinaryPaths(
            ffmpegPath: r'E:\ffmpeg\bin\ffmpeg.exe',
            ffprobePath: r'E:\ffmpeg\bin\ffprobe.exe',
            ffmpegSource: FfmpegBinarySource.systemPath,
            ffprobeSource: FfmpegBinarySource.systemPath,
          ),
        ),
      );
      expect(find.text('自动（内置优先）'), findsOneWidget);
      expect(find.text('系统 PATH'), findsNWidgets(3));
      expect(find.text('下载内置 FFmpeg'), findsOneWidget);
      expect(find.text('重新下载 / 更新内置 FFmpeg'), findsNothing);
      expect(find.text('移除内置 FFmpeg'), findsNothing);
      expect(find.text('打开应用工具目录'), findsOneWidget);
      final openContainingButtons = find.byTooltip('打开所在文件夹');
      expect(openContainingButtons, findsNWidgets(2));

      await tester.tap(openContainingButtons.first);
      await tester.pumpAndSettle();
      await tester.tap(openContainingButtons.last);
      await tester.pumpAndSettle();
      expect(openedPaths, [
        r'E:\ffmpeg\bin\ffmpeg.exe',
        r'E:\ffmpeg\bin\ffprobe.exe',
      ]);

      await tester.tap(find.text('打开应用工具目录'));
      await tester.pumpAndSettle();
      expect(openBinaryFolderCalls, 1);
      expect(openedPaths.length, 2);
      expect(find.text('已打开应用工具目录'), findsOneWidget);

      // System PATH state with bundled copy on disk: tapping "系统 PATH" chip selects systemPath and keeps update/remove controls.
      recordedModes.clear();
      await pumpWithResolution(
        const FfmpegBinaryResolution.found(
          FfmpegBinaryPaths(
            ffmpegPath: r'E:\ffmpeg\bin\ffmpeg.exe',
            ffprobePath: r'E:\ffmpeg\bin\ffprobe.exe',
            ffmpegSource: FfmpegBinarySource.systemPath,
            ffprobeSource: FfmpegBinarySource.systemPath,
          ),
          hasBundledBinaries: true,
        ),
      );
      await tester.tap(find.widgetWithText(SelectableCard, '系统 PATH'));
      await tester.pumpAndSettle();
      expect(recordedModes.last, FfmpegSourceMode.systemPath);
      expect(find.text('重新下载 / 更新内置 FFmpeg'), findsOneWidget);
      expect(find.text('移除内置 FFmpeg'), findsOneWidget);

      // Healthy bundled state: shows "应用工具目录" source labels, update button, and remove button.
      await pumpWithResolution(
        const FfmpegBinaryResolution.found(
          FfmpegBinaryPaths(
            ffmpegPath: r'C:\app\tools\ffmpeg.exe',
            ffprobePath: r'C:\app\tools\ffprobe.exe',
            ffmpegSource: FfmpegBinarySource.bundled,
            ffprobeSource: FfmpegBinarySource.bundled,
          ),
          hasBundledBinaries: true,
        ),
        onRemoveBundledBinaries: () async {
          removeCalls++;
          return true;
        },
      );
      expect(find.text('应用工具目录'), findsNWidgets(2));
      expect(find.text('重新下载 / 更新内置 FFmpeg'), findsOneWidget);
      expect(find.text('移除内置 FFmpeg'), findsOneWidget);

      await tester.tap(find.text('移除内置 FFmpeg'));
      await tester.pumpAndSettle();
      expect(removeCalls, 1);
      expect(find.text('已移除内置 FFmpeg'), findsOneWidget);

      // Missing state: primary FilledButton, no remove button, no per-row folder buttons.
      await pumpWithResolution(
        const FfmpegBinaryResolution.error(FfmpegBinaryErrorKind.missing),
      );
      expect(find.text('一键下载并安装内置 FFmpeg'), findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(find.text('移除内置 FFmpeg'), findsNothing);
      expect(find.byTooltip('打开所在文件夹'), findsNothing);

      // System PATH missing required capability: highlights download button as FilledButton.
      await pumpWithResolution(
        const FfmpegBinaryResolution.found(
          FfmpegBinaryPaths(
            ffmpegPath: r'E:\ffmpeg\bin\ffmpeg.exe',
            ffprobePath: r'E:\ffmpeg\bin\ffprobe.exe',
            ffmpegSource: FfmpegBinarySource.systemPath,
            ffprobeSource: FfmpegBinarySource.systemPath,
          ),
          ffmpegStatus: FfmpegToolStatus.found(
            r'E:\ffmpeg\bin\ffmpeg.exe',
            FfmpegBinarySource.systemPath,
            capabilities: FfmpegCapabilities(
              hasShowSpectrumPic: false,
              hasLibMp3Lame: true,
            ),
          ),
        ),
      );
      expect(find.text('下载内置 FFmpeg'), findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(find.text('移除内置 FFmpeg'), findsNothing);
    },
  );

  testWidgets(
    'FfmpegSettings shows path Tooltip only when the path is truncated',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 900);
      addTearDown(tester.view.reset);
      const longPath = r'C:\very\long\directory\path\to\ffmpeg\bin\ffmpeg.exe';
      final provider = FfmpegBinaryProvider(
        binaryService: _FfmpegSettingsTestBinaryService(
          resolution: const FfmpegBinaryResolution.found(
            FfmpegBinaryPaths(
              ffmpegPath: longPath,
              ffprobePath: r'C:\ffmpeg\bin\ffprobe.exe',
              ffmpegSource: FfmpegBinarySource.systemPath,
              ffprobeSource: FfmpegBinarySource.systemPath,
            ),
          ),
          onOpenContainingFolder: (_) async => true,
        ),
        installerService: _OneClickTestInstallerService(),
        autoRefresh: false,
      );
      await provider.refreshBinaryStatus();

      Future<void> pumpWithWidth(double width) async {
        await tester.pumpWidget(
          ChangeNotifierProvider<FfmpegBinaryProvider>.value(
            value: provider,
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('zh'),
              home: Scaffold(
                body: SizedBox(
                  width: width,
                  child: const SingleChildScrollView(child: FfmpegSettings()),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpWithWidth(540);
      expect(find.byTooltip(longPath), findsOneWidget);
      await pumpWithWidth(1400);
      expect(find.byTooltip(longPath), findsNothing);
    },
  );

  testWidgets(
    'FfmpegSettings shows toast on cancel without persistent callout and dismisses terminal callouts',
    (tester) async {
      final gate = Completer<void>();
      var shouldFail = false;
      var installed = false;
      final provider = FfmpegBinaryProvider(
        binaryService: _FfmpegSettingsTestBinaryService(
          resolution: const FfmpegBinaryResolution.error(
            FfmpegBinaryErrorKind.missing,
          ),
          onResolve: () async => installed
              ? const FfmpegBinaryResolution.found(
                  FfmpegBinaryPaths(
                    ffmpegPath: r'C:\app\tools\ffmpeg.exe',
                    ffprobePath: r'C:\app\tools\ffprobe.exe',
                    ffmpegSource: FfmpegBinarySource.bundled,
                    ffprobeSource: FfmpegBinarySource.bundled,
                  ),
                )
              : const FfmpegBinaryResolution.error(
                  FfmpegBinaryErrorKind.missing,
                ),
          onOpenContainingFolder: (_) async => true,
        ),
        installerService: _ControllableTestInstallerService(
          onInstall: (cancelToken, onStage, onProgress) async {
            onStage?.call(FfmpegInstallStage.downloading);
            if (!gate.isCompleted) {
              await gate.future;
            }
            if (cancelToken?.isCancelled ?? false) {
              throw const FfmpegInstallException(
                FfmpegInstallErrorKind.cancelled,
              );
            }
            if (shouldFail) {
              throw const FfmpegInstallException(
                FfmpegInstallErrorKind.network,
              );
            }
            installed = true;
            return const FfmpegBinaryPaths(
              ffmpegPath: r'C:\app\tools\ffmpeg.exe',
              ffprobePath: r'C:\app\tools\ffprobe.exe',
              ffmpegSource: FfmpegBinarySource.bundled,
              ffprobeSource: FfmpegBinarySource.bundled,
            );
          },
        ),
        autoRefresh: false,
      );
      await provider.refreshBinaryStatus();

      await tester.pumpWidget(
        ChangeNotifierProvider<FfmpegBinaryProvider>.value(
          value: provider,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('zh'),
            home: Scaffold(
              body: SingleChildScrollView(child: FfmpegSettings()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Cancel shows auto-dismissing floating toast, no persistent callout.
      await tester.tap(find.text('一键下载并安装内置 FFmpeg'));
      await tester.pump();
      expect(find.text('取消'), findsOneWidget);

      await tester.tap(find.text('取消'));
      gate.complete();
      await tester.pump();
      expect(find.text('已取消 FFmpeg 下载'), findsOneWidget);

      await tester.pump(
        AppConstants.snackBarDefaultDuration +
            const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('已取消 FFmpeg 下载'), findsNothing);

      // Error callout is dismissible.
      shouldFail = true;
      await tester.tap(find.text('一键下载并安装内置 FFmpeg'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('关闭'), findsOneWidget);

      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(provider.installState, FfmpegInstallState.idle);
      expect(find.byTooltip('关闭'), findsNothing);

      // Installed callout stays visible and dismissible while button switches to update.
      shouldFail = false;
      await tester.tap(find.text('一键下载并安装内置 FFmpeg'));
      await tester.pumpAndSettle();
      expect(find.text('重新下载 / 更新内置 FFmpeg'), findsOneWidget);
      expect(find.text('FFmpeg 已安装并通过校验'), findsOneWidget);
      expect(find.byTooltip('关闭'), findsOneWidget);

      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(provider.installState, FfmpegInstallState.idle);
      expect(find.text('FFmpeg 已安装并通过校验'), findsNothing);
    },
  );

  testWidgets(
    'FfmpegSettings passes preferChinaMirror based on active locale',
    (tester) async {
      final recordedPreferChina = <bool>[];

      Future<void> triggerInstall(Locale locale, String buttonLabel) async {
        final provider = FfmpegBinaryProvider(
          binaryService: _FfmpegSettingsTestBinaryService(
            resolution: const FfmpegBinaryResolution.error(
              FfmpegBinaryErrorKind.missing,
            ),
            onOpenContainingFolder: (_) async => true,
          ),
          installerService: _ControllableTestInstallerService(
            onPreferChinaMirror: recordedPreferChina.add,
            onInstall: (_, _, _) async => const FfmpegBinaryPaths(
              ffmpegPath: r'C:\app\tools\ffmpeg.exe',
              ffprobePath: r'C:\app\tools\ffprobe.exe',
              ffmpegSource: FfmpegBinarySource.bundled,
              ffprobeSource: FfmpegBinarySource.bundled,
            ),
          ),
          autoRefresh: false,
        );
        await provider.refreshBinaryStatus();

        await tester.pumpWidget(
          ChangeNotifierProvider<FfmpegBinaryProvider>.value(
            value: provider,
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: locale,
              home: const Scaffold(
                body: SingleChildScrollView(child: FfmpegSettings()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(buttonLabel));
        await tester.pumpAndSettle();
      }

      await triggerInstall(const Locale('zh'), '一键下载并安装内置 FFmpeg');
      await triggerInstall(
        const Locale('en'),
        'Download & install built-in FFmpeg',
      );
      expect(recordedPreferChina, [true, false]);
    },
  );

  testWidgets(
    'LyricsSettings renders API code badge for apiError separately from HTTP status badge',
    (tester) async {
      final lyricsProvider = LyricsProvider(
        repository: LyricsRepository(
          sources: [
            StubLyricsSource(
              id: LyricSourceId.netease,
              issue: LyricSourceHelpers.apiError(
                'NetEase search API error -460: Cheating',
                code: -460,
              ),
            ),
            StubLyricsSource(
              id: LyricSourceId.qianqian,
              issue: LyricSourceHelpers.apiError(
                'Qianqian API error (state=false)',
              ),
            ),
            StubLyricsSource(
              id: LyricSourceId.qq,
              issue: const LyricSourceIssue(
                state: LyricSourceHealthState.httpError,
                statusCode: 503,
                message: 'QQ Music search HTTP 503',
              ),
            ),
            StubLyricsSource(
              id: LyricSourceId.migu,
              issue: LyricSourceHelpers.apiError(
                'Migu long error',
                code:
                    'UPSTREAM_RATE_LIMIT_EXCEEDED_PLEASE_RETRY_LATER_0123456789\nDETAIL',
              ),
            ),
            StubLyricsSource(
              id: LyricSourceId.kuwo,
              issue: const LyricSourceIssue(
                state: LyricSourceHealthState.apiError,
                apiCode: '   ',
                message: 'Kuwo blank apiCode',
              ),
            ),
          ],
        ),
        ioService: FakeLyricsIoService(),
      );
      addTearDown(lyricsProvider.dispose);
      lyricsProvider.setEnabledSources(const [
        LyricSourceId.netease,
        LyricSourceId.qianqian,
        LyricSourceId.qq,
        LyricSourceId.migu,
        LyricSourceId.kuwo,
      ]);
      await lyricsProvider.checkSourcesHealth();

      await tester.pumpWidget(
        ChangeNotifierProvider<LyricsProvider>.value(
          value: lyricsProvider,
          child: const MaterialApp(
            locale: Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SizedBox(
                width: 520,
                child: SingleChildScrollView(child: LyricsSettings()),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('API -460'), findsOneWidget);
      expect(find.text('HTTP -460'), findsNothing);
      expect(find.text('接口异常'), findsNWidgets(2));
      expect(find.text('HTTP 503'), findsOneWidget);
      expect(
        find.text(
          'API UPSTREAM_RATE_LIMIT_EXCEEDED_PLEASE_RETRY_LATER_0123456789 DETAIL',
        ),
        findsOneWidget,
      );
      expect(tester.getSize(find.text('咪咕音乐')).width, greaterThan(0));

      await tester.pumpWidget(
        ChangeNotifierProvider<LyricsProvider>.value(
          value: lyricsProvider,
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SizedBox(
                width: 520,
                child: SingleChildScrollView(child: LyricsSettings()),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('API error'), findsNWidgets(2));
    },
  );
}

class _ControllableTestInstallerService extends FfmpegInstallerService {
  _ControllableTestInstallerService({
    required this.onInstall,
    this.onPreferChinaMirror,
  });

  final Future<FfmpegBinaryPaths> Function(
    CancelToken? cancelToken,
    void Function(FfmpegInstallStage stage)? onStage,
    void Function(int received, int total)? onProgress,
  )
  onInstall;
  final void Function(bool preferChinaMirror)? onPreferChinaMirror;

  @override
  bool get supportsOneClickInstall => true;

  @override
  Future<FfmpegBinaryPaths> installWindowsBuild({
    CancelToken? cancelToken,
    bool preferChinaMirror = false,
    void Function(FfmpegInstallStage stage)? onStage,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    void Function()? onCommitting,
  }) {
    onPreferChinaMirror?.call(preferChinaMirror);
    return onInstall(cancelToken, onStage, onProgress);
  }
}

class _FfmpegSettingsTestBinaryService extends FfmpegBinaryService {
  _FfmpegSettingsTestBinaryService({
    required this.resolution,
    required this.onOpenContainingFolder,
    this.onOpenBinaryFolder,
    this.onResolve,
    this.onResolveWithMode,
    this.onRemoveBundledBinaries,
  });

  final FfmpegBinaryResolution resolution;
  final Future<bool> Function(String path) onOpenContainingFolder;
  final Future<bool> Function()? onOpenBinaryFolder;
  final Future<FfmpegBinaryResolution> Function()? onResolve;
  final Future<FfmpegBinaryResolution> Function(FfmpegSourceMode mode)?
  onResolveWithMode;
  final Future<bool> Function()? onRemoveBundledBinaries;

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
  }) async =>
      onResolveWithMode?.call(sourceMode) ?? onResolve?.call() ?? resolution;

  @override
  Future<bool> openContainingFolder(
    String binaryPath, {
    Future<bool> Function(String targetPath, {bool selectFile})?
    openInFileManager,
  }) => onOpenContainingFolder(binaryPath);

  @override
  Future<bool> openBinaryFolder() async => onOpenBinaryFolder?.call() ?? false;

  @override
  Future<bool> removeBundledBinaries() async =>
      onRemoveBundledBinaries?.call() ?? false;
}

class _OneClickTestInstallerService extends FfmpegInstallerService {
  @override
  bool get supportsOneClickInstall => true;
}
