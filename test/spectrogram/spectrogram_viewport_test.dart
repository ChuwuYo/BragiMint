import 'dart:typed_data';

import 'package:bragimint/constants.dart';
import 'package:bragimint/models/spectrogram_models.dart';
import 'package:bragimint/models/spectrogram_viewport.dart';
import 'package:bragimint/services/spectrogram_service.dart';
import 'package:bragimint/widgets/spectrogram/spectrogram_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/image_fixtures.dart';

void main() {
  test('default spectrogram palette and range are listed first', () {
    expect(
      AppConstants.defaultSpectrogramColorPalette,
      SpectrogramColorPalette.magma,
    );
    expect(
      SpectrogramColorPalette.values.first,
      AppConstants.defaultSpectrogramColorPalette,
    );
    expect(
      SpectrogramFrequencyRange.values.first,
      AppConstants.defaultSpectrogramFrequencyRange,
    );
  });

  test('buildFrequencyTicks formats labels in kHz without 5-digit Hz', () {
    final ticks = buildFrequencyTicks(
      maxFreqHz: 22050,
      viewport: const SpectrogramViewport.full(),
    );
    expect(ticks, isNotEmpty);
    for (final tick in ticks) {
      expect(tick.label, endsWith(' kHz'));
      expect(RegExp(r'^\d{5}').hasMatch(tick.label), isFalse);
    }

    final zoomed = const SpectrogramViewport.full().zoomAt(
      targetZoom: 6.0,
      anchorU: 0.5,
      anchorV: 0.25,
    );
    final zoomedTicks = buildFrequencyTicks(maxFreqHz: 22050, viewport: zoomed);
    expect(zoomedTicks, isNotEmpty);
    for (final tick in zoomedTicks) {
      expect(tick.label, endsWith(' kHz'));
    }
  });

  test('zoomAt preserves the data point under the cursor anchor', () {
    const start = SpectrogramViewport(zoom: 2.0, uStart: 0.2, vStart: 0.1);
    const anchorU = 0.35;
    const anchorV = 0.65;
    final focusUBefore = start.uStart + anchorU * start.span;
    final focusVBefore = start.vStart + anchorV * start.span;

    final next = start.zoomAt(
      targetZoom: 4.0,
      anchorU: anchorU,
      anchorV: anchorV,
    );
    final focusUAfter = next.uStart + anchorU * next.span;
    final focusVAfter = next.vStart + anchorV * next.span;
    expect(focusUAfter, closeTo(focusUBefore, 1e-6));
    expect(focusVAfter, closeTo(focusVBefore, 1e-6));
  });

  test('panByFraction clamps viewport inside [0, 1]', () {
    const zoomed = SpectrogramViewport(zoom: 4.0, uStart: 0.1, vStart: 0.1);
    final clampedLow = zoomed.panByFraction(
      deltaFractionX: 10.0,
      deltaFractionY: 10.0,
    );
    expect(clampedLow.uStart, 0.0);
    expect(clampedLow.vStart, 0.0);

    final clampedHigh = zoomed.panByFraction(
      deltaFractionX: -10.0,
      deltaFractionY: -10.0,
    );
    expect(clampedHigh.uEnd, closeTo(1.0, 1e-6));
    expect(clampedHigh.vEnd, closeTo(1.0, 1e-6));
  });

  test(
    'buildTimeTicks formats seconds and falls back when duration unknown',
    () {
      final ticks = buildTimeTicks(
        durationSeconds: 185,
        viewport: const SpectrogramViewport.full(),
      );
      expect(ticks, isNotEmpty);
      expect(ticks.first.label, '0:00');

      final unknown = buildTimeTicks(
        durationSeconds: null,
        viewport: const SpectrogramViewport.full(),
      );
      expect(unknown.map((t) => t.label), ['0%', '25%', '50%', '75%', '100%']);
    },
  );

  test(
    'buildFrequencyTicks falls back to relative percentages when maxFreqHz unknown',
    () {
      final fullTicks = buildFrequencyTicks(
        maxFreqHz: null,
        viewport: const SpectrogramViewport.full(),
      );
      expect(fullTicks.map((t) => t.label), [
        '0%',
        '25%',
        '50%',
        '75%',
        '100%',
      ]);

      const zoomed = SpectrogramViewport(zoom: 2.0, uStart: 0.0, vStart: 0.0);
      final zoomedTicks = buildFrequencyTicks(
        maxFreqHz: null,
        viewport: zoomed,
      );
      expect(zoomedTicks.map((t) => t.label), ['50%', '75%', '100%']);

      expect(zoomed.frequencyAtNormalizedY(0.5, null), isNull);
    },
  );

  test(
    'resolveSpectrogramMaxFrequencyHz respects stop frequency and sampleRate',
    () {
      expect(
        resolveSpectrogramMaxFrequencyHz(
          options: const SpectrogramViewOptions(
            frequencyRange: SpectrogramFrequencyRange.full,
          ),
          sampleRate: 96000,
        ),
        48000,
      );
      expect(
        resolveSpectrogramMaxFrequencyHz(
          options: const SpectrogramViewOptions(
            frequencyRange: SpectrogramFrequencyRange.upTo20k,
          ),
          sampleRate: 48000,
        ),
        20000,
      );
      expect(
        resolveSpectrogramMaxFrequencyHz(
          options: const SpectrogramViewOptions(
            frequencyRange: SpectrogramFrequencyRange.full,
          ),
          sampleRate: null,
        ),
        isNull,
      );
      expect(
        resolveSpectrogramMaxFrequencyHz(
          options: const SpectrogramViewOptions(
            frequencyRange: SpectrogramFrequencyRange.upTo24k,
          ),
          sampleRate: null,
        ),
        isNull,
      );
    },
  );

  group('SpectrogramCanvasStyle viewport theme', () {
    ThemeData buildHostTheme(
      Brightness brightness,
      Color seed, {
      String? fontFamily,
    }) {
      return ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: brightness,
          dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
        ),
        fontFamily: fontFamily,
      );
    }

    test(
      'light theme resolves to a cohesive dark viewport with light labels',
      () {
        final lightTheme = buildHostTheme(
          Brightness.light,
          const Color(0xFFB39453),
          fontFamily: 'CustomTestFont',
        );
        final viewportTheme = SpectrogramCanvasStyle.resolveViewportTheme(
          lightTheme,
        );
        final style = SpectrogramCanvasStyle.fromTheme(lightTheme);

        expect(viewportTheme.brightness, Brightness.dark);
        expect(
          viewportTheme.textTheme.bodyMedium?.fontFamily,
          'CustomTestFont',
        );
        expect(style.fontFamily, 'CustomTestFont');
        expect(style.frameBackground.computeLuminance(), lessThan(0.1));
        expect(style.axisLabel.computeLuminance(), greaterThan(0.3));
      },
    );

    test(
      'dark theme returns identical instance and surfaceContainerLowest',
      () {
        final darkTheme = buildHostTheme(
          Brightness.dark,
          const Color(0xFFB39453),
        );
        final viewportTheme = SpectrogramCanvasStyle.resolveViewportTheme(
          darkTheme,
        );
        final style = SpectrogramCanvasStyle.fromTheme(darkTheme);

        expect(identical(viewportTheme, darkTheme), isTrue);
        expect(
          style.frameBackground,
          darkTheme.colorScheme.surfaceContainerLowest,
        );
      },
    );

    test('caches resolved light viewport theme until seed changes', () {
      final firstLight = buildHostTheme(
        Brightness.light,
        const Color(0xFFB39453),
      );
      final secondLight = buildHostTheme(
        Brightness.light,
        const Color(0xFFB39453),
      );
      final otherSeedLight = buildHostTheme(
        Brightness.light,
        const Color(0xFF3A7BD5),
      );

      final firstResolved = SpectrogramCanvasStyle.resolveViewportTheme(
        firstLight,
      );
      final secondResolved = SpectrogramCanvasStyle.resolveViewportTheme(
        secondLight,
      );
      final otherResolved = SpectrogramCanvasStyle.resolveViewportTheme(
        otherSeedLight,
      );

      expect(identical(firstResolved, secondResolved), isTrue);
      expect(
        otherResolved.colorScheme.primary,
        isNot(equals(firstResolved.colorScheme.primary)),
      );
    });
  });

  group('renderAnnotatedSpectrogramPng', () {
    testWidgets('renders valid annotated PNG bytes from source PNG', (
      WidgetTester tester,
    ) async {
      final output = await tester.runAsync(
        () => renderAnnotatedSpectrogramPng(
          sourcePngBytes: samplePngBytes,
          viewport: const SpectrogramViewport.full(),
          palette: SpectrogramColorPalette.magma,
          maxFreqHz: 22050,
          durationSeconds: 120,
          title: 'Track A.flac',
          subtitle: 'FLAC · 44.1 kHz · 16-bit',
          width: 320,
          height: 180,
        ),
      );
      expect(output, isNotNull);
      expect(SpectrogramService.isValidPng(output!), isTrue);

      final uncalibrated = await tester.runAsync(
        () => renderAnnotatedSpectrogramPng(
          sourcePngBytes: samplePngBytes,
          viewport: const SpectrogramViewport.full(),
          palette: SpectrogramColorPalette.magma,
          maxFreqHz: null,
          durationSeconds: null,
          title: 'Unknown Rate.flac',
          subtitle: 'FLAC',
          width: 320,
          height: 180,
        ),
      );
      expect(uncalibrated, isNotNull);
      expect(SpectrogramService.isValidPng(uncalibrated!), isTrue);
    });

    testWidgets('throws cleanly on corrupted source bytes', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        await expectLater(
          renderAnnotatedSpectrogramPng(
            sourcePngBytes: Uint8List.fromList([1, 2, 3, 4]),
            viewport: const SpectrogramViewport.full(),
            palette: SpectrogramColorPalette.magma,
            maxFreqHz: 22050,
            title: 'Corrupt.flac',
            subtitle: '',
            width: 320,
            height: 180,
          ),
          throwsA(isA<Object>()),
        );
      });
    });
  });

  group('zoomed precision and uncalibrated percentage ticks', () {
    test(
      'formatFrequencyKhz preserves quarter-kHz labels for 250 Hz steps',
      () {
        expect(formatFrequencyKhz(5750, stepHz: 250), '5.75 kHz');
        expect(formatFrequencyKhz(5500, stepHz: 250), '5.5 kHz');
        expect(formatFrequencyKhz(5000, stepHz: 250), '5 kHz');

        final zoomed = const SpectrogramViewport.full().zoomAt(
          targetZoom: 12,
          anchorU: 0.5,
          anchorV: 0.5,
        );
        final ticks = buildFrequencyTicks(
          maxFreqHz: 12000,
          viewport: zoomed,
          targetTickCount: 4,
        );
        expect(ticks, isNotEmpty);
        expect(
          ticks.any(
            (t) => t.label.endsWith('.75 kHz') || t.label.endsWith('.25 kHz'),
          ),
          isTrue,
        );
      },
    );

    test('percentage fallback ticks remain visible at high zoom', () {
      final zoomed = const SpectrogramViewport.full().zoomAt(
        targetZoom: 12,
        anchorU: 0.4,
        anchorV: 0.4,
      );
      final freqTicks = buildFrequencyTicks(maxFreqHz: null, viewport: zoomed);
      final timeTicks = buildTimeTicks(durationSeconds: null, viewport: zoomed);
      expect(freqTicks, isNotEmpty);
      expect(timeTicks, isNotEmpty);
      expect(freqTicks.every((t) => t.label.endsWith('%')), isTrue);
      expect(timeTicks.every((t) => t.label.endsWith('%')), isTrue);
    });

    test('buildTimeTicks supports sub-second clips at high zoom', () {
      final zoomed = const SpectrogramViewport.full().zoomAt(
        targetZoom: 12,
        anchorU: 0.5,
        anchorV: 0.5,
      );
      final ticks = buildTimeTicks(durationSeconds: 0.5, viewport: zoomed);
      expect(ticks, isNotEmpty);
      final labels = ticks.map((t) => t.label).toSet();
      expect(labels.length, ticks.length);
    });

    test('relativeTimeFractionAtNormalizedX maps full and zoomed views', () {
      const full = SpectrogramViewport.full();
      expect(full.relativeTimeFractionAtNormalizedX(0.25), closeTo(0.25, 1e-6));

      const zoomed = SpectrogramViewport(zoom: 2.0, uStart: 0.25, vStart: 0.0);
      expect(zoomed.relativeTimeFractionAtNormalizedX(0.5), closeTo(0.5, 1e-6));
      expect(
        zoomed.relativeTimeFractionAtNormalizedX(0.0),
        closeTo(0.25, 1e-6),
      );
    });
  });
}
