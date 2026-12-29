import 'dart:async';

import 'package:bragimint/constants.dart';
import 'package:bragimint/l10n/app_localizations.dart';
import 'package:bragimint/models/spectrogram_models.dart';
import 'package:bragimint/models/spectrogram_viewport.dart';
import 'package:bragimint/providers/navigation_provider.dart';
import 'package:bragimint/providers/spectrogram_provider.dart';
import 'package:bragimint/screens/spectrogram_page.dart';
import 'package:bragimint/services/file_drop_service.dart';
import 'package:bragimint/services/spectrogram_service.dart';
import 'package:bragimint/widgets/spectrogram/spectrogram_canvas.dart';
import 'package:bragimint/widgets/spectrogram/spectrogram_detail_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../support/image_fixtures.dart';
import '../support/process_fakes.dart';

class _TestSpectrogramService extends SpectrogramService {
  int callCount = 0;

  @override
  Future<Uint8List> generateSpectrogram({
    required String ffmpegExecutablePath,
    required String filePath,
    required SpectrogramViewOptions options,
    int? sampleRate,
    SpectrogramCancelToken? cancelToken,
  }) async {
    callCount++;
    return samplePngBytes;
  }
}

void main() {
  Widget wrapPage(SpectrogramProvider provider, NavigationController nav) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: provider),
        ChangeNotifierProvider.value(value: nav),
      ],
      child: const MaterialApp(
        locale: Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: SpectrogramPage()),
      ),
    );
  }

  testWidgets('empty state -> drop -> list -> detail -> keyboard nav -> back', (
    WidgetTester tester,
  ) async {
    final service = _TestSpectrogramService();
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: service,
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      expandDroppedPaths: (raw, {allowedExtensions}) async => raw,
      probeRunner: (_, _) async =>
          'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=125.0\n',
    );
    final nav = NavigationController()..navigateTo(AppPage.spectrogram);
    addTearDown(provider.dispose);
    addTearDown(nav.dispose);

    await tester.pumpWidget(wrapPage(provider, nav));
    await tester.pumpAndSettle();

    expect(find.text('Drop or add audio files to inspect'), findsOneWidget);

    FileDropService.instance.emitDroppedPaths([
      '/music/first.flac',
      '/music/second.flac',
    ]);
    await tester.pumpAndSettle();

    expect(find.text('first.flac'), findsOneWidget);
    expect(find.text('second.flac'), findsOneWidget);
    expect(service.callCount, 0);

    await tester.tap(find.text('first.flac'));
    await tester.pumpAndSettle();

    expect(provider.isDetailMode, isTrue);
    expect(service.callCount, 1);
    expect(find.text('1 / 2'), findsOneWidget);

    // ArrowRight switches to second track.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(service.callCount, 2);

    // Escape returns to list and displays Cached badges.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(provider.isDetailMode, isFalse);
    expect(find.text('Cached'), findsNWidgets(2));
  });

  testWidgets('missing FFmpeg renders shared binary banner', (
    WidgetTester tester,
  ) async {
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.missing(),
      spectrogramService: _TestSpectrogramService(),
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
    );
    final nav = NavigationController()..navigateTo(AppPage.spectrogram);
    addTearDown(provider.dispose);
    addTearDown(nav.dispose);

    await tester.pumpWidget(wrapPage(provider, nav));
    await tester.pumpAndSettle();

    expect(find.text('FFmpeg binaries are missing'), findsOneWidget);
    expect(find.text('Refresh check'), findsOneWidget);
  });

  testWidgets('detail view supports ArrowLeft and zoom keyboard shortcuts', (
    WidgetTester tester,
  ) async {
    final service = _TestSpectrogramService();
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: service,
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
    );
    final nav = NavigationController()..navigateTo(AppPage.spectrogram);
    addTearDown(provider.dispose);
    addTearDown(nav.dispose);

    provider.addFiles(['/music/one.flac', '/music/two.flac']);
    await tester.pumpWidget(wrapPage(provider, nav));
    await tester.pumpAndSettle();

    await tester.tap(find.text('two.flac'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    // ArrowLeft switches back to first track.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);

    // Shift + = zooms in (+), minus zooms out, 0 resets.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(find.text('125%'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.minus);
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.numpadAdd);
    await tester.pumpAndSettle();
    expect(find.text('125%'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('preserves list scroll offset across detail round-trip', (
    WidgetTester tester,
  ) async {
    final service = _TestSpectrogramService();
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: service,
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
    );
    final nav = NavigationController()..navigateTo(AppPage.spectrogram);
    addTearDown(provider.dispose);
    addTearDown(nav.dispose);

    provider.addFiles(
      List.generate(
        30,
        (i) => '/music/track_${i.toString().padLeft(2, '0')}.flac',
      ),
    );
    await tester.pumpWidget(wrapPage(provider, nav));
    await tester.pumpAndSettle();

    final scrollView = find.byType(CustomScrollView);
    await tester.drag(scrollView, const Offset(0, -600));
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: scrollView, matching: find.byType(Scrollable)),
    );
    final offsetBefore = scrollable.position.pixels;
    expect(offsetBefore, greaterThan(0));

    final visibleItem = find.text('track_10.flac');
    await tester.ensureVisible(visibleItem);
    await tester.pumpAndSettle();
    final offsetAtTap = scrollable.position.pixels;
    await tester.tap(visibleItem);
    await tester.pumpAndSettle();
    expect(provider.isDetailMode, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(provider.isDetailMode, isFalse);
    expect(scrollable.position.pixels, closeTo(offsetAtTap, 1.0));
  });

  testWidgets('leaving page mid-render cancels cleanly with no framework error', (
    WidgetTester tester,
  ) async {
    final gate = Completer<Uint8List>();
    SpectrogramCancelToken? activeToken;
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: _CompleterSpectrogramService(
        onStart: (token) {
          activeToken = token;
          return gate.future;
        },
      ),
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      probeRunner: (_, _) async =>
          'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=125.0\n',
    );
    final nav = NavigationController()..navigateTo(AppPage.spectrogram);
    addTearDown(provider.dispose);
    addTearDown(nav.dispose);

    provider.addFiles(['/music/slow.flac']);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: provider),
          ChangeNotifierProvider.value(value: nav),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                Consumer<SpectrogramProvider>(
                  builder: (_, p, _) => Text(p.isRendering ? 'busy' : 'idle'),
                ),
                Expanded(
                  child: Consumer<NavigationController>(
                    builder: (_, n, _) => AnimatedSwitcher(
                      duration: const Duration(milliseconds: 100),
                      child: n.currentPage == AppPage.spectrogram
                          ? const SpectrogramPage(key: ValueKey('spec'))
                          : const SizedBox.shrink(key: ValueKey('other')),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('slow.flac'));
    await tester.pump(const Duration(milliseconds: 20));
    expect(provider.isRendering, isTrue);

    // Navigate away immediately while rendering.
    nav.navigateTo(AppPage.home);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(activeToken?.isCancelled, isTrue);
    expect(provider.isRendering, isFalse);
    expect(provider.isDetailMode, isFalse);

    // Returning shows the track list rather than a blank detail canvas.
    nav.navigateTo(AppPage.spectrogram);
    await tester.pumpAndSettle();
    expect(find.text('slow.flac'), findsOneWidget);

    gate.complete(samplePngBytes);
    await tester.pumpAndSettle();
  });

  testWidgets('FileDropService drag state toggles overlay cleanly', (
    WidgetTester tester,
  ) async {
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: _TestSpectrogramService(),
      expandDroppedPaths: (raw, {allowedExtensions}) async => raw,
    );
    final nav = NavigationController()..navigateTo(AppPage.spectrogram);
    addTearDown(provider.dispose);
    addTearDown(nav.dispose);

    await tester.pumpWidget(wrapPage(provider, nav));
    await tester.pumpAndSettle();

    FileDropService.instance.setDragging(true);
    await tester.pumpAndSettle();
    expect(find.text('Drop audio files or folders to add'), findsOneWidget);

    FileDropService.instance.setDragging(false);
    await tester.pumpAndSettle();
    expect(find.text('Drop audio files or folders to add'), findsNothing);
  });

  testWidgets(
    'detail view fills space under AnimatedSwitcher loose constraints',
    (WidgetTester tester) async {
      final service = _TestSpectrogramService();
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: service,
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        probeRunner: (_, _) async =>
            'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=125.0\n',
      );
      final nav = NavigationController()..navigateTo(AppPage.spectrogram);
      addTearDown(provider.dispose);
      addTearDown(nav.dispose);

      provider.addFiles(['/music/song.flac']);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: provider),
            ChangeNotifierProvider.value(value: nav),
          ],
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: AnimatedSwitcher(
                duration: Duration(milliseconds: 100),
                child: SpectrogramPage(key: ValueKey('spec')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('song.flac'));
      await tester.pumpAndSettle();

      final size = tester.getSize(find.byType(SpectrogramDetailView));
      expect(size.width, greaterThan(400));
      expect(size.height, greaterThan(300));
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      expect(provider.isDetailMode, isFalse);
      expect(find.text('song.flac'), findsOneWidget);
    },
  );

  testWidgets('mouse wheel zoom updates SpectrogramCanvas zoom readout', (
    WidgetTester tester,
  ) async {
    final service = _TestSpectrogramService();
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: service,
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      probeRunner: (_, _) async =>
          'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=180.0\n',
    );
    final nav = NavigationController()..navigateTo(AppPage.spectrogram);
    addTearDown(provider.dispose);
    addTearDown(nav.dispose);

    provider.addFiles(['/music/wheel.flac']);
    await tester.pumpWidget(wrapPage(provider, nav));
    await tester.pumpAndSettle();

    await tester.tap(find.text('wheel.flac'));
    await tester.pumpAndSettle();
    expect(find.byType(SpectrogramCanvas), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    final center = tester.getCenter(find.byType(SpectrogramCanvas));
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -120)));
    await tester.pumpAndSettle();
    expect(find.text('120%'), findsOneWidget);
  });

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets(
      'hover readout chip appears and clears in ${brightness.name} theme',
      (WidgetTester tester) async {
        final service = _TestSpectrogramService();
        final provider = SpectrogramProvider(
          binaryService: const FakeBinaryService.found(),
          spectrogramService: service,
          fileStatResolver: (_) async => const SpectrogramFileFingerprint(
            sizeBytes: 100,
            modifiedMicros: 1,
          ),
          probeRunner: (_, _) async =>
              'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=180.0\n',
        );
        final nav = NavigationController()..navigateTo(AppPage.spectrogram);
        addTearDown(provider.dispose);
        addTearDown(nav.dispose);

        provider.addFiles(['/music/hover.flac']);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: provider),
              ChangeNotifierProvider.value(value: nav),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              theme: ThemeData(
                useMaterial3: true,
                colorScheme: ColorScheme.fromSeed(
                  seedColor: const Color(0xFFB39453),
                  brightness: brightness,
                ),
              ),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(body: SpectrogramPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('hover.flac'));
        await tester.pumpAndSettle();

        final canvasFinder = find.byType(SpectrogramCanvas);
        expect(
          Theme.of(tester.element(canvasFinder)).brightness,
          Brightness.dark,
        );
        final canvasReadoutFinder = find.descendant(
          of: canvasFinder,
          matching: find.textContaining('kHz'),
        );
        expect(canvasReadoutFinder, findsNothing);

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        addTearDown(gesture.removePointer);
        await gesture.addPointer(location: Offset.zero);
        await gesture.moveTo(tester.getCenter(canvasFinder));
        await tester.pumpAndSettle();

        expect(canvasReadoutFinder, findsOneWidget);

        await gesture.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        expect(canvasReadoutFinder, findsNothing);
      },
    );
  }

  testWidgets('export skips save when user switches track while annotating PNG', (
    WidgetTester tester,
  ) async {
    final annotateCompleter = Completer<Uint8List?>();
    var saveCalls = 0;
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: _TestSpectrogramService(),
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
            saveCalls++;
            return '/exports/$fileName';
          },
    );
    final nav = NavigationController()..navigateTo(AppPage.spectrogram);
    addTearDown(provider.dispose);
    addTearDown(nav.dispose);

    provider.addFiles(['/music/a.flac', '/music/b.flac']);
    await provider.openTrack('/music/a.flac');

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: provider),
          ChangeNotifierProvider.value(value: nav),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SpectrogramDetailView(
              annotatePngOverride:
                  ({
                    required Uint8List sourcePngBytes,
                    required viewport,
                    required palette,
                    required maxFreqHz,
                    durationSeconds,
                    required title,
                    required subtitle,
                    style = SpectrogramCanvasStyle.darkFallback,
                  }) => annotateCompleter.future,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Export PNG'));
    await tester.pump();

    await provider.openTrack('/music/b.flac');
    await tester.pumpAndSettle();

    annotateCompleter.complete(samplePngBytes);
    await tester.pumpAndSettle();

    expect(saveCalls, 0);
    expect(find.text('Spectrogram saved as PNG'), findsNothing);
  });

  testWidgets('export saves annotated PNG and shows success SnackBar', (
    WidgetTester tester,
  ) async {
    String? savedName;
    Uint8List? savedBytes;
    final annotatedBytes = Uint8List.fromList([...samplePngBytes, 7, 8]);
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: _TestSpectrogramService(),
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
            savedName = fileName;
            savedBytes = bytes;
            return '/exports/$fileName';
          },
    );
    final nav = NavigationController()..navigateTo(AppPage.spectrogram);
    addTearDown(provider.dispose);
    addTearDown(nav.dispose);

    provider.addFiles(['/music/export_me.flac']);
    await provider.openTrack('/music/export_me.flac');

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: provider),
          ChangeNotifierProvider.value(value: nav),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SpectrogramDetailView(
              annotatePngOverride:
                  ({
                    required Uint8List sourcePngBytes,
                    required viewport,
                    required palette,
                    required maxFreqHz,
                    durationSeconds,
                    required title,
                    required subtitle,
                    style = SpectrogramCanvasStyle.darkFallback,
                  }) async => annotatedBytes,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Export PNG'));
    await tester.pumpAndSettle();

    expect(savedName, 'export_me_spectrogram.png');
    expect(savedBytes, annotatedBytes);
    expect(find.text('Spectrogram saved as PNG'), findsOneWidget);
  });

  testWidgets(
    'SpectrogramCanvas clears previous image when new PNG is corrupt',
    (WidgetTester tester) async {
      Widget buildCanvas(Uint8List bytes) {
        return MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 240,
              child: SpectrogramCanvas(
                pngBytes: bytes,
                viewport: const SpectrogramViewport.full(),
                onViewportChanged: (_) {},
                palette: SpectrogramColorPalette.magma,
                maxFreqHz: 22050,
              ),
            ),
          ),
        );
      }

      SpectrogramCanvasPainter currentPainter() {
        final paint = tester.widget<CustomPaint>(
          find.descendant(
            of: find.byType(SpectrogramCanvas),
            matching: find.byType(CustomPaint),
          ),
        );
        return paint.painter! as SpectrogramCanvasPainter;
      }

      await tester.pumpWidget(buildCanvas(samplePngBytes));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(currentPainter().image, isNotNull);

      await tester.pumpWidget(buildCanvas(Uint8List.fromList([1, 2, 3])));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(currentPainter().image, isNull);
    },
  );

  testWidgets('offstage list disables TickerMode and ExcludeFocus in detail', (
    WidgetTester tester,
  ) async {
    final provider = SpectrogramProvider(
      binaryService: const FakeBinaryService.found(),
      spectrogramService: _TestSpectrogramService(),
      fileStatResolver: (_) async =>
          const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
      probeRunner: (_, _) async =>
          'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=120.0\n',
    );
    final nav = NavigationController()..navigateTo(AppPage.spectrogram);
    addTearDown(provider.dispose);
    addTearDown(nav.dispose);

    provider.addFiles(['/music/a.flac']);
    await tester.pumpWidget(wrapPage(provider, nav));
    await tester.pumpAndSettle();

    final listTickerFinder = find.descendant(
      of: find.byType(Offstage, skipOffstage: false),
      matching: find.byType(TickerMode, skipOffstage: false),
      skipOffstage: false,
    );
    final listExcludeFocusFinder = find.descendant(
      of: find.byType(Offstage, skipOffstage: false),
      matching: find.byType(ExcludeFocus, skipOffstage: false),
      skipOffstage: false,
    );

    expect(tester.widget<TickerMode>(listTickerFinder.first).enabled, isTrue);
    expect(
      tester.widget<ExcludeFocus>(listExcludeFocusFinder.first).excluding,
      isFalse,
    );

    await provider.openTrack('/music/a.flac');
    await tester.pumpAndSettle();

    expect(tester.widget<TickerMode>(listTickerFinder.first).enabled, isFalse);
    expect(
      tester.widget<ExcludeFocus>(listExcludeFocusFinder.first).excluding,
      isTrue,
    );
  });

  testWidgets(
    'SpectrogramCanvas hover readout shows percent when uncalibrated',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 500,
              height: 300,
              child: SpectrogramCanvas(
                pngBytes: samplePngBytes,
                viewport: const SpectrogramViewport.full(),
                onViewportChanged: (_) {},
                palette: SpectrogramColorPalette.magma,
                maxFreqHz: null,
                durationSeconds: null,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final plotRect = SpectrogramCanvasPainter.computePlotRect(
        const Size(500, 300),
      );
      final hoverPoint = Offset(
        plotRect.left + plotRect.width * 0.25,
        plotRect.top + plotRect.height * 0.5,
      );
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer(location: hoverPoint);
      await gesture.moveTo(hoverPoint);
      await tester.pump();

      expect(find.text('50%'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(find.textContaining('kHz'), findsNothing);
    },
  );

  testWidgets('SpectrogramCanvas accumulates small pinch scale deltas', (
    WidgetTester tester,
  ) async {
    var viewport = const SpectrogramViewport.full();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 500,
            height: 300,
            child: StatefulBuilder(
              builder: (context, setState) => SpectrogramCanvas(
                pngBytes: samplePngBytes,
                viewport: viewport,
                onViewportChanged: (next) => setState(() => viewport = next),
                palette: SpectrogramColorPalette.magma,
                maxFreqHz: 22050,
                durationSeconds: 120,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final canvas = tester.widget<GestureDetector>(
      find.descendant(
        of: find.byType(SpectrogramCanvas),
        matching: find.byType(GestureDetector),
      ),
    );
    const focal = Offset(250, 150);
    canvas.onScaleStart?.call(
      ScaleStartDetails(focalPoint: focal, localFocalPoint: focal),
    );
    var scale = 1.0;
    for (var i = 0; i < 20; i++) {
      scale *= 1.004;
      canvas.onScaleUpdate?.call(
        ScaleUpdateDetails(
          focalPoint: focal,
          localFocalPoint: focal,
          scale: scale,
        ),
      );
      await tester.pump();
    }
    canvas.onScaleEnd?.call(ScaleEndDetails());
    await tester.pump();

    expect(viewport.zoom, greaterThan(1.05));
  });

  testWidgets(
    'returning to SpectrogramPage mid-exit does not cancel the new render',
    (WidgetTester tester) async {
      final gate = Completer<Uint8List>();
      SpectrogramCancelToken? activeToken;
      final provider = SpectrogramProvider(
        binaryService: const FakeBinaryService.found(),
        spectrogramService: _CompleterSpectrogramService(
          onStart: (token) {
            activeToken = token;
            return gate.future;
          },
        ),
        fileStatResolver: (_) async =>
            const SpectrogramFileFingerprint(sizeBytes: 100, modifiedMicros: 1),
        probeRunner: (_, _) async =>
            'codec_name=flac\nsample_rate=44100\nbits_per_raw_sample=16\nchannels=2\nduration=125.0\n',
      );
      final nav = NavigationController()..navigateTo(AppPage.spectrogram);
      addTearDown(provider.dispose);
      addTearDown(nav.dispose);

      provider.addFiles(['/music/slow.flac']);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: provider),
            ChangeNotifierProvider.value(value: nav),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Consumer<NavigationController>(
                builder: (_, n, _) => AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: n.currentPage == AppPage.spectrogram
                      ? const SpectrogramPage(key: ValueKey('spec'))
                      : const SizedBox.expand(key: ValueKey('other')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Leave Spectrogram, then return while the outgoing page is still exiting.
      nav.navigateTo(AppPage.home);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      nav.navigateTo(AppPage.spectrogram);
      await tester.pump();
      unawaited(provider.openTrack('/music/slow.flac'));
      await tester.pump(const Duration(milliseconds: 20));
      expect(activeToken, isNotNull);
      expect(activeToken!.isCancelled, isFalse);

      // Let the old exit transition finish and dispose the outgoing page.
      await tester.pump(const Duration(milliseconds: 250));
      expect(activeToken!.isCancelled, isFalse);
      expect(provider.isRendering, isTrue);

      gate.complete(samplePngBytes);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(provider.isRendering, isFalse);
      expect(provider.activeResult, isNotNull);
    },
  );
}

class _CompleterSpectrogramService extends SpectrogramService {
  _CompleterSpectrogramService({required this.onStart});

  final Future<Uint8List> Function(SpectrogramCancelToken? token) onStart;

  @override
  Future<Uint8List> generateSpectrogram({
    required String ffmpegExecutablePath,
    required String filePath,
    required SpectrogramViewOptions options,
    int? sampleRate,
    SpectrogramCancelToken? cancelToken,
  }) => onStart(cancelToken);
}
