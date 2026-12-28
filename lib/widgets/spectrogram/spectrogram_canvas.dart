import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../constants.dart';
import '../../models/spectrogram_viewport.dart';

/// Color ramp stops matching FFmpeg's `showspectrumpic` palettes (0 dB top to
/// noise floor bottom).
List<Color> spectrogramPaletteColors(SpectrogramColorPalette palette) =>
    switch (palette) {
      SpectrogramColorPalette.magma => const [
        Color(0xFFFCFCF0),
        Color(0xFFEFB46E),
        Color(0xFFF37B60),
        Color(0xFFED4954),
        Color(0xFFB9375D),
        Color(0xFFA02F63),
        Color(0xFF4F1A60),
        Color(0xFF140E66),
        Color(0xFF000100),
      ],
      SpectrogramColorPalette.fire => const [
        Color(0xFFFBFBF3),
        Color(0xFFD09E3F),
        Color(0xFFAE691C),
        Color(0xFF7E491D),
        Color(0xFF573D24),
        Color(0xFF413529),
        Color(0xFF2C2D31),
        Color(0xFF141819),
        Color(0xFF000100),
      ],
      SpectrogramColorPalette.viridis => const [
        Color(0xFFD2E33B),
        Color(0xFF9BD147),
        Color(0xFF69C058),
        Color(0xFF3FB072),
        Color(0xFF2B9C80),
        Color(0xFF2D8587),
        Color(0xFF376A89),
        Color(0xFF493071),
        Color(0xFF000100),
      ],
      SpectrogramColorPalette.rainbow => const [
        Color(0xFFD1140E),
        Color(0xFFE85F33),
        Color(0xFFE9D80E),
        Color(0xFF2ABA0B),
        Color(0xFF0CA577),
        Color(0xFF0D91E6),
        Color(0xFF0F1182),
        Color(0xFF371091),
        Color(0xFF000100),
      ],
      SpectrogramColorPalette.intensity => const [
        Color(0xFFFEFFF3),
        Color(0xFFFFEF64),
        Color(0xFFFFA900),
        Color(0xFFF11500),
        Color(0xFFC0012C),
        Color(0xFF8D005E),
        Color(0xFF4D0070),
        Color(0xFF00004B),
        Color(0xFF000100),
      ],
    };

/// Resolved palette and typography tokens for [SpectrogramCanvasPainter].
@immutable
class SpectrogramCanvasStyle {
  const SpectrogramCanvasStyle({
    required this.frameBackground,
    required this.plotBackground,
    required this.plotBorder,
    required this.gridHorizontal,
    required this.gridVertical,
    required this.tickMark,
    required this.axisLabel,
    required this.colorBarLabel,
    required this.colorBarBorder,
    required this.crosshairLine,
    required this.axisBadgeBackground,
    required this.axisBadgeBorder,
    required this.axisBadgeForeground,
    required this.exportTitle,
    required this.exportSubtitle,
    this.fontFamily,
  });

  static int? _cachedPrimaryArgb;
  static String? _cachedFontFamily;
  static String _cachedFontFallbackKey = '';
  static ThemeData? _cachedViewportTheme;

  /// Returns a dark [ThemeData] matched to [theme]'s active seed hue and
  /// typography so the spectrogram viewport remains a cohesive dark surface
  /// regardless of the surrounding app brightness.
  static ThemeData resolveViewportTheme(ThemeData theme) {
    if (theme.brightness == Brightness.dark) return theme;
    final primaryArgb = theme.colorScheme.primary.toARGB32();
    final fontFamily = theme.textTheme.bodyMedium?.fontFamily;
    final fontFamilyFallback = theme.textTheme.bodyMedium?.fontFamilyFallback;
    final fallbackKey = fontFamilyFallback?.join('\x00') ?? '';
    final cached = _cachedViewportTheme;
    if (cached != null &&
        _cachedPrimaryArgb == primaryArgb &&
        _cachedFontFamily == fontFamily &&
        _cachedFontFallbackKey == fallbackKey) {
      return cached;
    }
    final resolved = ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: theme.colorScheme.primary,
        brightness: Brightness.dark,
        dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
      ),
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );
    _cachedPrimaryArgb = primaryArgb;
    _cachedFontFamily = fontFamily;
    _cachedFontFallbackKey = fallbackKey;
    _cachedViewportTheme = resolved;
    return resolved;
  }

  factory SpectrogramCanvasStyle.fromTheme(ThemeData theme) {
    final isLightHost = theme.brightness == Brightness.light;
    final viewportTheme = resolveViewportTheme(theme);
    final scheme = viewportTheme.colorScheme;
    return SpectrogramCanvasStyle(
      frameBackground: isLightHost
          ? scheme.surfaceContainerLow
          : scheme.surfaceContainerLowest,
      plotBackground: Colors.black,
      plotBorder: scheme.outlineVariant.withValues(alpha: 0.8),
      gridHorizontal: Colors.white.withValues(alpha: 0.13),
      gridVertical: Colors.white.withValues(alpha: 0.07),
      tickMark: scheme.outline.withValues(alpha: 0.7),
      axisLabel: scheme.onSurfaceVariant,
      colorBarLabel: scheme.onSurfaceVariant,
      colorBarBorder: scheme.outlineVariant.withValues(alpha: 0.85),
      crosshairLine: scheme.primary.withValues(alpha: 0.65),
      axisBadgeBackground: scheme.primaryContainer,
      axisBadgeBorder: scheme.primary.withValues(alpha: 0.45),
      axisBadgeForeground: scheme.onPrimaryContainer,
      exportTitle: scheme.onSurface,
      exportSubtitle: scheme.onSurfaceVariant,
      fontFamily: viewportTheme.textTheme.bodyMedium?.fontFamily,
    );
  }

  /// Warm neutral charcoal fallback used for headless rendering.
  static const SpectrogramCanvasStyle darkFallback = SpectrogramCanvasStyle(
    frameBackground: Color(0xFF141210),
    plotBackground: Colors.black,
    plotBorder: Color(0xFF4A433B),
    gridHorizontal: Color(0x21FFFFFF),
    gridVertical: Color(0x12FFFFFF),
    tickMark: Color(0xFF7D746A),
    axisLabel: Color(0xFFB4ABA0),
    colorBarLabel: Color(0xFFB4ABA0),
    colorBarBorder: Color(0xFF4A433B),
    crosshairLine: Color(0xA6D9A760),
    axisBadgeBackground: Color(0xFF3A2E1E),
    axisBadgeBorder: Color(0x73D9A760),
    axisBadgeForeground: Color(0xFFF3E2C7),
    exportTitle: Color(0xFFE8E2D9),
    exportSubtitle: Color(0xFFB4ABA0),
  );

  final Color frameBackground;
  final Color plotBackground;
  final Color plotBorder;
  final Color gridHorizontal;
  final Color gridVertical;
  final Color tickMark;
  final Color axisLabel;
  final Color colorBarLabel;
  final Color colorBarBorder;
  final Color crosshairLine;
  final Color axisBadgeBackground;
  final Color axisBadgeBorder;
  final Color axisBadgeForeground;
  final Color exportTitle;
  final Color exportSubtitle;
  final String? fontFamily;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SpectrogramCanvasStyle &&
          frameBackground == other.frameBackground &&
          plotBackground == other.plotBackground &&
          plotBorder == other.plotBorder &&
          gridHorizontal == other.gridHorizontal &&
          gridVertical == other.gridVertical &&
          tickMark == other.tickMark &&
          axisLabel == other.axisLabel &&
          colorBarLabel == other.colorBarLabel &&
          colorBarBorder == other.colorBarBorder &&
          crosshairLine == other.crosshairLine &&
          axisBadgeBackground == other.axisBadgeBackground &&
          axisBadgeBorder == other.axisBadgeBorder &&
          axisBadgeForeground == other.axisBadgeForeground &&
          exportTitle == other.exportTitle &&
          exportSubtitle == other.exportSubtitle &&
          fontFamily == other.fontFamily;

  @override
  int get hashCode => Object.hash(
    frameBackground,
    plotBackground,
    plotBorder,
    gridHorizontal,
    gridVertical,
    tickMark,
    axisLabel,
    colorBarLabel,
    colorBarBorder,
    crosshairLine,
    axisBadgeBackground,
    axisBadgeBorder,
    axisBadgeForeground,
    exportTitle,
    exportSubtitle,
    fontFamily,
  );
}

/// Renders the cropped spectrogram image together with pinned dynamic kHz
/// frequency axis, time axis, dB color bar, and optional hover crosshair.
class SpectrogramCanvasPainter extends CustomPainter {
  const SpectrogramCanvasPainter({
    required this.image,
    required this.viewport,
    required this.palette,
    required this.maxFreqHz,
    this.durationSeconds,
    this.hoverPosition,
    this.exportTitle,
    this.exportSubtitle,
    this.headerHeight = 0.0,
    this.style = SpectrogramCanvasStyle.darkFallback,
  });

  static const double leftAxisWidth = 70.0;
  static const double rightColorBarWidth = 82.0;
  static const double topPadding = 16.0;
  static const double bottomAxisHeight = 34.0;
  static const double _colorBarWidth = 14.0;

  final ui.Image? image;
  final SpectrogramViewport viewport;
  final SpectrogramColorPalette palette;
  final double maxFreqHz;
  final double? durationSeconds;
  final Offset? hoverPosition;
  final String? exportTitle;
  final String? exportSubtitle;
  final double headerHeight;
  final SpectrogramCanvasStyle style;

  static Rect computePlotRect(Size size, {double headerHeight = 0.0}) {
    final left = leftAxisWidth;
    final top = headerHeight + topPadding;
    final width = math.max(
      1.0,
      size.width - leftAxisWidth - rightColorBarWidth,
    );
    final height = math.max(1.0, size.height - top - bottomAxisHeight);
    return Rect.fromLTWH(left, top, width, height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = style.frameBackground);

    if (headerHeight > 0 && exportTitle != null) {
      _paintExportHeader(canvas, size);
    }

    final plotRect = computePlotRect(size, headerHeight: headerHeight);
    canvas.drawRect(plotRect, Paint()..color = style.plotBackground);

    final currentImage = image;
    if (currentImage != null) {
      final srcRect = Rect.fromLTRB(
        viewport.uStart * currentImage.width,
        viewport.vStart * currentImage.height,
        viewport.uEnd * currentImage.width,
        viewport.vEnd * currentImage.height,
      );

      canvas.save();
      canvas.clipRect(plotRect);
      canvas.drawImageRect(
        currentImage,
        srcRect,
        plotRect,
        Paint()..filterQuality = FilterQuality.medium,
      );
      canvas.restore();
    }

    final freqTicks = buildFrequencyTicks(
      maxFreqHz: maxFreqHz,
      viewport: viewport,
      targetTickCount: math.max(4, (plotRect.height / 58).floor()),
    );
    final timeTicks = buildTimeTicks(
      durationSeconds: durationSeconds,
      viewport: viewport,
      targetTickCount: math.max(4, (plotRect.width / 110).floor()),
    );

    _paintGrid(canvas, plotRect, freqTicks, timeTicks);
    _paintBorder(canvas, plotRect);
    _paintFrequencyAxis(canvas, plotRect, freqTicks);
    _paintTimeAxis(canvas, plotRect, timeTicks);
    _paintColorBar(canvas, plotRect);

    final hover = hoverPosition;
    if (hover != null && plotRect.contains(hover)) {
      _paintCrosshairAndAxisBadges(canvas, plotRect, hover);
    }
  }

  void _paintExportHeader(Canvas canvas, Size size) {
    final titlePainter = TextPainter(
      text: TextSpan(
        text: exportTitle,
        style: TextStyle(
          color: style.exportTitle,
          fontSize: 16,
          fontWeight: FontWeight.w600,
          fontFamily: style.fontFamily,
        ),
      ),
      maxLines: 1,
      ellipsis: '...',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(10.0, size.width - leftAxisWidth - 24));
    titlePainter.paint(canvas, const Offset(leftAxisWidth, 12));

    if (exportSubtitle != null && exportSubtitle!.isNotEmpty) {
      final subPainter = TextPainter(
        text: TextSpan(
          text: exportSubtitle,
          style: TextStyle(
            color: style.exportSubtitle,
            fontSize: 12,
            fontFamily: style.fontFamily,
          ),
        ),
        maxLines: 1,
        ellipsis: '...',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: math.max(10.0, size.width - leftAxisWidth - 24));
      subPainter.paint(canvas, const Offset(leftAxisWidth, 34));
    }
  }

  void _paintGrid(
    Canvas canvas,
    Rect plotRect,
    List<SpectrogramAxisTick> freqTicks,
    List<SpectrogramAxisTick> timeTicks,
  ) {
    final hPaint = Paint()
      ..color = style.gridHorizontal
      ..strokeWidth = 1.0;
    for (final tick in freqTicks) {
      final y = plotRect.top + tick.fraction * plotRect.height;
      if (y <= plotRect.top + 1 || y >= plotRect.bottom - 1) continue;
      canvas.drawLine(
        Offset(plotRect.left, y),
        Offset(plotRect.right, y),
        hPaint,
      );
    }

    final vPaint = Paint()
      ..color = style.gridVertical
      ..strokeWidth = 1.0;
    for (final tick in timeTicks) {
      final x = plotRect.left + tick.fraction * plotRect.width;
      if (x <= plotRect.left + 1 || x >= plotRect.right - 1) continue;
      canvas.drawLine(
        Offset(x, plotRect.top),
        Offset(x, plotRect.bottom),
        vPaint,
      );
    }
  }

  void _paintBorder(Canvas canvas, Rect plotRect) {
    final borderPaint = Paint()
      ..color = style.plotBorder
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawRect(plotRect, borderPaint);
  }

  void _paintFrequencyAxis(
    Canvas canvas,
    Rect plotRect,
    List<SpectrogramAxisTick> ticks,
  ) {
    final tickPaint = Paint()
      ..color = style.tickMark
      ..strokeWidth = 1.0;
    for (final tick in ticks) {
      final y = plotRect.top + tick.fraction * plotRect.height;
      canvas.drawLine(
        Offset(plotRect.left - 5, y),
        Offset(plotRect.left, y),
        tickPaint,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: tick.label,
          style: TextStyle(
            color: style.axisLabel,
            fontSize: 11,
            fontFamily: style.fontFamily,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dy = (y - tp.height / 2).clamp(
        plotRect.top - 4,
        plotRect.bottom - tp.height + 6,
      );
      tp.paint(canvas, Offset(plotRect.left - 9 - tp.width, dy));
    }
  }

  void _paintTimeAxis(
    Canvas canvas,
    Rect plotRect,
    List<SpectrogramAxisTick> ticks,
  ) {
    final tickPaint = Paint()
      ..color = style.tickMark
      ..strokeWidth = 1.0;
    for (final tick in ticks) {
      final x = plotRect.left + tick.fraction * plotRect.width;
      canvas.drawLine(
        Offset(x, plotRect.bottom),
        Offset(x, plotRect.bottom + 5),
        tickPaint,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: tick.label,
          style: TextStyle(
            color: style.axisLabel,
            fontSize: 11,
            fontFamily: style.fontFamily,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (x - tp.width / 2)
          .clamp(
            plotRect.left,
            math.max(plotRect.left, plotRect.right - tp.width),
          )
          .toDouble();
      tp.paint(canvas, Offset(dx, plotRect.bottom + 8));
    }
  }

  void _paintColorBar(Canvas canvas, Rect plotRect) {
    final barRect = Rect.fromLTWH(
      plotRect.right + 12,
      plotRect.top,
      _colorBarWidth,
      plotRect.height,
    );
    final colors = spectrogramPaletteColors(palette);
    final gradientPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: colors,
      ).createShader(barRect);
    canvas.drawRect(barRect, gradientPaint);
    canvas.drawRect(
      barRect,
      Paint()
        ..color = style.colorBarBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    const dbSteps = [0, -20, -40, -60, -80, -100, -120];
    final maxDb = AppConstants.spectrogramDynamicRangeDb;
    final tickPaint = Paint()
      ..color = style.tickMark
      ..strokeWidth = 1.0;
    for (final db in dbSteps) {
      final fraction = (-db / maxDb).clamp(0.0, 1.0);
      final y = barRect.top + fraction * barRect.height;
      canvas.drawLine(
        Offset(barRect.right, y),
        Offset(barRect.right + 4, y),
        tickPaint,
      );
      final label = db == 0 || db == -maxDb ? '$db dB' : '$db';
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: style.colorBarLabel,
            fontSize: 10.5,
            fontFamily: style.fontFamily,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dy = (y - tp.height / 2).clamp(
        barRect.top - 3,
        barRect.bottom - tp.height + 5,
      );
      tp.paint(canvas, Offset(barRect.right + 7, dy));
    }
  }

  void _paintCrosshairAndAxisBadges(
    Canvas canvas,
    Rect plotRect,
    Offset hover,
  ) {
    final linePaint = Paint()
      ..color = style.crosshairLine
      ..strokeWidth = 1.0;
    canvas.drawLine(
      Offset(plotRect.left, hover.dy),
      Offset(plotRect.right, hover.dy),
      linePaint,
    );
    canvas.drawLine(
      Offset(hover.dx, plotRect.top),
      Offset(hover.dx, plotRect.bottom),
      linePaint,
    );

    final localU = (hover.dx - plotRect.left) / plotRect.width;
    final localV = (hover.dy - plotRect.top) / plotRect.height;
    final freqHz = viewport.frequencyAtNormalizedY(localV, maxFreqHz);
    final timeSec = viewport.timeAtNormalizedX(localU, durationSeconds);

    final freqLabel = formatHoverFrequencyKhz(freqHz);
    final timeLabel = timeSec == null ? null : formatHoverTime(timeSec);

    // Highlighted Y-axis badge
    _paintAxisBadge(
      canvas,
      text: freqLabel,
      centerRight: Offset(plotRect.left - 4, hover.dy),
      alignRight: true,
    );

    // Highlighted X-axis badge
    if (timeLabel != null) {
      _paintAxisBadge(
        canvas,
        text: timeLabel,
        centerRight: Offset(hover.dx, plotRect.bottom + 17),
        alignRight: false,
        clampMinX: plotRect.left,
        clampMaxX: plotRect.right,
      );
    }
  }

  void _paintAxisBadge(
    Canvas canvas, {
    required String text,
    required Offset centerRight,
    required bool alignRight,
    double? clampMinX,
    double? clampMaxX,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: style.axisBadgeForeground,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          fontFamily: style.fontFamily,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    const hPad = 4.0;
    const vPad = 2.0;
    final w = tp.width + hPad * 2;
    final h = tp.height + vPad * 2;
    var left = alignRight ? centerRight.dx - w : centerRight.dx - w / 2;
    if (alignRight) {
      left = math.max(2.0, left);
    }
    if (clampMinX != null && clampMaxX != null) {
      left = left.clamp(clampMinX, math.max(clampMinX, clampMaxX - w));
    }
    final top = centerRight.dy - h / 2;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, w, h),
      const Radius.circular(AppConstants.borderRadiusSmall),
    );
    canvas.drawRRect(rrect, Paint()..color = style.axisBadgeBackground);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = style.axisBadgeBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    tp.paint(canvas, Offset(left + hPad, top + vPad));
  }

  @override
  bool shouldRepaint(covariant SpectrogramCanvasPainter oldDelegate) {
    return oldDelegate.image != image ||
        oldDelegate.viewport != viewport ||
        oldDelegate.palette != palette ||
        oldDelegate.maxFreqHz != maxFreqHz ||
        oldDelegate.durationSeconds != durationSeconds ||
        oldDelegate.hoverPosition != hoverPosition ||
        oldDelegate.exportTitle != exportTitle ||
        oldDelegate.exportSubtitle != exportSubtitle ||
        oldDelegate.headerHeight != headerHeight ||
        oldDelegate.style != style;
  }
}

/// Interactive spectrogram widget with pinned axes, hover crosshair,
/// cursor-anchored wheel zoom, drag-to-pan, and double-click zoom.
class SpectrogramCanvas extends StatefulWidget {
  const SpectrogramCanvas({
    super.key,
    required this.pngBytes,
    required this.viewport,
    required this.onViewportChanged,
    required this.palette,
    required this.maxFreqHz,
    this.durationSeconds,
    this.onRequestFocus,
    this.semanticLabel,
    this.style,
  });

  final Uint8List pngBytes;
  final SpectrogramViewport viewport;
  final ValueChanged<SpectrogramViewport> onViewportChanged;
  final SpectrogramColorPalette palette;
  final double maxFreqHz;
  final double? durationSeconds;
  final VoidCallback? onRequestFocus;
  final String? semanticLabel;
  final SpectrogramCanvasStyle? style;

  @override
  State<SpectrogramCanvas> createState() => _SpectrogramCanvasState();
}

class _SpectrogramCanvasState extends State<SpectrogramCanvas> {
  ui.Image? _image;
  int _decodeGeneration = 0;
  Offset? _hoverPosition;
  Offset? _doubleTapPosition;
  Offset? _lastFocalPoint;
  double _lastScale = 1.0;
  bool _isDragging = false;
  Size _lastSize = Size.zero;

  @override
  void initState() {
    super.initState();
    _decodePng(widget.pngBytes);
  }

  @override
  void didUpdateWidget(covariant SpectrogramCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.pngBytes, widget.pngBytes)) {
      _decodePng(widget.pngBytes);
    }
  }

  @override
  void dispose() {
    _decodeGeneration++;
    _image?.dispose();
    _image = null;
    super.dispose();
  }

  Future<void> _decodePng(Uint8List bytes) async {
    final generation = ++_decodeGeneration;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted || generation != _decodeGeneration) {
        frame.image.dispose();
        return;
      }
      final previous = _image;
      setState(() => _image = frame.image);
      previous?.dispose();
    } on Object {
      // Keep the previous decoded frame if decoding fails unexpectedly.
    }
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _lastSize.isEmpty) return;
    final plotRect = SpectrogramCanvasPainter.computePlotRect(_lastSize);
    if (!plotRect.contains(event.localPosition)) return;

    final dy = event.scrollDelta.dy;
    final dx = event.scrollDelta.dx;
    final shiftPressed = HardwareKeyboard.instance.isShiftPressed;

    if (shiftPressed || (dx.abs() > dy.abs() && dx.abs() > 0)) {
      final panDeltaX = -(shiftPressed && dy != 0 ? dy : dx) / plotRect.width;
      widget.onViewportChanged(
        widget.viewport.panByFraction(
          deltaFractionX: panDeltaX,
          deltaFractionY: 0,
        ),
      );
      return;
    }

    if (dy == 0) return;
    final anchorU = (event.localPosition.dx - plotRect.left) / plotRect.width;
    final anchorV = (event.localPosition.dy - plotRect.top) / plotRect.height;
    final factor = dy < 0 ? 1.2 : 1.0 / 1.2;
    widget.onViewportChanged(
      widget.viewport.zoomAt(
        targetZoom: widget.viewport.zoom * factor,
        anchorU: anchorU,
        anchorV: anchorV,
      ),
    );
  }

  void _handleDoubleTap() {
    if (_lastSize.isEmpty) return;
    if (widget.viewport.isZoomed) {
      widget.onViewportChanged(const SpectrogramViewport.full());
      return;
    }
    final plotRect = SpectrogramCanvasPainter.computePlotRect(_lastSize);
    final pos = _doubleTapPosition ?? plotRect.center;
    final anchorU = ((pos.dx - plotRect.left) / plotRect.width).clamp(0.0, 1.0);
    final anchorV = ((pos.dy - plotRect.top) / plotRect.height).clamp(0.0, 1.0);
    widget.onViewportChanged(
      widget.viewport.zoomAt(
        targetZoom: AppConstants.spectrogramDoubleTapZoom,
        anchorU: anchorU,
        anchorV: anchorV,
      ),
    );
  }

  void _handleScaleStart(ScaleStartDetails details) {
    widget.onRequestFocus?.call();
    _lastFocalPoint = details.localFocalPoint;
    _lastScale = 1.0;
    if (!_isDragging && widget.viewport.isZoomed) {
      setState(() => _isDragging = true);
    }
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    if (_lastSize.isEmpty) return;
    final plotRect = SpectrogramCanvasPainter.computePlotRect(_lastSize);
    final prevFocal = _lastFocalPoint ?? details.localFocalPoint;
    final delta = details.localFocalPoint - prevFocal;
    _lastFocalPoint = details.localFocalPoint;

    var nextViewport = widget.viewport;
    final scaleDelta = details.scale / _lastScale;
    _lastScale = details.scale;

    if ((scaleDelta - 1.0).abs() > 0.005) {
      final anchorU =
          ((details.localFocalPoint.dx - plotRect.left) / plotRect.width).clamp(
            0.0,
            1.0,
          );
      final anchorV =
          ((details.localFocalPoint.dy - plotRect.top) / plotRect.height).clamp(
            0.0,
            1.0,
          );
      nextViewport = nextViewport.zoomAt(
        targetZoom: nextViewport.zoom * scaleDelta,
        anchorU: anchorU,
        anchorV: anchorV,
      );
    }

    if (delta.dx != 0 || delta.dy != 0) {
      nextViewport = nextViewport.panByFraction(
        deltaFractionX: delta.dx / plotRect.width,
        deltaFractionY: delta.dy / plotRect.height,
      );
    }

    if (nextViewport != widget.viewport) {
      widget.onViewportChanged(nextViewport);
    }
    if (mounted) {
      setState(() => _hoverPosition = details.localFocalPoint);
    }
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    _lastFocalPoint = null;
    _lastScale = 1.0;
    if (_isDragging && mounted) {
      setState(() => _isDragging = false);
    }
  }

  MouseCursor _resolveCursor() {
    if (_isDragging) return SystemMouseCursors.grabbing;
    final hover = _hoverPosition;
    if (hover == null || _lastSize.isEmpty) return MouseCursor.defer;
    final plotRect = SpectrogramCanvasPainter.computePlotRect(_lastSize);
    if (!plotRect.contains(hover)) return MouseCursor.defer;
    return widget.viewport.isZoomed
        ? SystemMouseCursors.grab
        : SystemMouseCursors.precise;
  }

  @override
  Widget build(BuildContext context) {
    final hostTheme = Theme.of(context);
    final viewportTheme = SpectrogramCanvasStyle.resolveViewportTheme(
      hostTheme,
    );
    final style = widget.style ?? SpectrogramCanvasStyle.fromTheme(hostTheme);
    final image = _image;
    final content = Semantics(
      label: widget.semanticLabel,
      image: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          _lastSize = Size(constraints.maxWidth, constraints.maxHeight);
          final plotRect = SpectrogramCanvasPainter.computePlotRect(_lastSize);
          final hover = _hoverPosition;
          final showReadout = hover != null && plotRect.contains(hover);
          String? freqLabel;
          String? timeLabel;
          var alignLeft = false;
          if (showReadout) {
            final localU = (hover.dx - plotRect.left) / plotRect.width;
            final localV = (hover.dy - plotRect.top) / plotRect.height;
            final freqHz = widget.viewport.frequencyAtNormalizedY(
              localV,
              widget.maxFreqHz,
            );
            final timeSec = widget.viewport.timeAtNormalizedX(
              localU,
              widget.durationSeconds,
            );
            freqLabel = formatHoverFrequencyKhz(freqHz);
            timeLabel = timeSec == null ? null : formatHoverTime(timeSec);
            alignLeft =
                hover.dx > plotRect.right - 180 && hover.dy < plotRect.top + 64;
          }

          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerSignal: _handlePointerSignal,
            child: MouseRegion(
              cursor: _resolveCursor(),
              onHover: (event) =>
                  setState(() => _hoverPosition = event.localPosition),
              onExit: (_) => setState(() => _hoverPosition = null),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (_) => widget.onRequestFocus?.call(),
                onDoubleTapDown: (details) =>
                    _doubleTapPosition = details.localPosition,
                onDoubleTap: _handleDoubleTap,
                onScaleStart: _handleScaleStart,
                onScaleUpdate: _handleScaleUpdate,
                onScaleEnd: _handleScaleEnd,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      child: CustomPaint(
                        size: _lastSize,
                        painter: SpectrogramCanvasPainter(
                          image: image,
                          viewport: widget.viewport,
                          palette: widget.palette,
                          maxFreqHz: widget.maxFreqHz,
                          durationSeconds: widget.durationSeconds,
                          hoverPosition: _hoverPosition,
                          style: style,
                        ),
                      ),
                    ),
                    if (showReadout && freqLabel != null)
                      Positioned(
                        top: plotRect.top + AppConstants.spacingSmall,
                        left: alignLeft
                            ? plotRect.left + AppConstants.spacingSmall
                            : null,
                        right: alignLeft
                            ? null
                            : _lastSize.width -
                                  plotRect.right +
                                  AppConstants.spacingSmall,
                        child: IgnorePointer(
                          child: _HoverReadoutChip(
                            freqLabel: freqLabel,
                            timeLabel: timeLabel,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (hostTheme.brightness == Brightness.light) {
      return Theme(data: viewportTheme, child: content);
    }
    return content;
  }
}

class _HoverReadoutChip extends StatelessWidget {
  const _HoverReadoutChip({required this.freqLabel, this.timeLabel});

  final String freqLabel;
  final String? timeLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final labelStyle = theme.textTheme.labelMedium?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(AppConstants.borderRadiusMedium),
        border: Border.all(
          color: scheme.outlineVariant.withValues(
            alpha: AppConstants.floatingPanelBorderAlpha,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: scheme.shadow.withValues(alpha: isDark ? 0.35 : 0.14),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppConstants.spacingMediumSmall,
          vertical: AppConstants.spacingExtraSmall + 2,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              freqLabel,
              style: labelStyle?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (timeLabel != null) ...[
              Container(
                width: 1,
                height: 12,
                margin: const EdgeInsets.symmetric(
                  horizontal: AppConstants.spacingSmall,
                ),
                color: scheme.outlineVariant,
              ),
              Text(
                timeLabel!,
                style: labelStyle?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Renders an annotated spectrogram PNG with title, specs, kHz frequency axis,
/// time axis, and dB color bar matching the current [viewport].
Future<Uint8List?> renderAnnotatedSpectrogramPng({
  required Uint8List sourcePngBytes,
  required SpectrogramViewport viewport,
  required SpectrogramColorPalette palette,
  required double maxFreqHz,
  double? durationSeconds,
  required String title,
  required String subtitle,
  int width = 1920,
  int height = 1000,
  SpectrogramCanvasStyle style = SpectrogramCanvasStyle.darkFallback,
}) async {
  ui.Image? sourceImage;
  ui.Image? rendered;
  ui.Picture? picture;
  try {
    final codec = await ui.instantiateImageCodec(sourcePngBytes);
    final frame = await codec.getNextFrame();
    codec.dispose();
    sourceImage = frame.image;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final painter = SpectrogramCanvasPainter(
      image: sourceImage,
      viewport: viewport,
      palette: palette,
      maxFreqHz: maxFreqHz,
      durationSeconds: durationSeconds,
      exportTitle: title,
      exportSubtitle: subtitle,
      headerHeight: 56.0,
      style: style,
    );
    painter.paint(canvas, Size(width.toDouble(), height.toDouble()));
    picture = recorder.endRecording();
    rendered = await picture.toImage(width, height);
    final byteData = await rendered.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  } finally {
    picture?.dispose();
    rendered?.dispose();
    sourceImage?.dispose();
  }
}
