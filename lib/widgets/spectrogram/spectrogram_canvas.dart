import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../constants.dart';
import '../../models/spectrogram_viewport.dart';
import 'spectrogram_canvas_painter.dart';

export 'spectrogram_canvas_painter.dart';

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
  final double? maxFreqHz;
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
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      if (!mounted || generation != _decodeGeneration) {
        frame.image.dispose();
        return;
      }
      final previous = _image;
      setState(() => _image = frame.image);
      previous?.dispose();
    } on Object {
      if (!mounted || generation != _decodeGeneration) return;
      final previous = _image;
      if (previous != null) {
        setState(() => _image = null);
        previous.dispose();
      }
    } finally {
      codec?.dispose();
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
    if (details.scale > 0) {
      final scaleDelta = details.scale / _lastScale;
      if ((scaleDelta - 1.0).abs() > 0.005) {
        _lastScale = details.scale;
        final anchorU =
            ((details.localFocalPoint.dx - plotRect.left) / plotRect.width)
                .clamp(0.0, 1.0);
        final anchorV =
            ((details.localFocalPoint.dy - plotRect.top) / plotRect.height)
                .clamp(0.0, 1.0);
        nextViewport = nextViewport.zoomAt(
          targetZoom: nextViewport.zoom * scaleDelta,
          anchorU: anchorU,
          anchorV: anchorV,
        );
      }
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
            freqLabel = freqHz != null
                ? formatHoverFrequencyKhz(freqHz)
                : formatHoverRelativePercent(
                    widget.viewport.relativeFrequencyFractionAtNormalizedY(
                      localV,
                    ),
                  );
            timeLabel = timeSec != null
                ? formatHoverTime(timeSec)
                : formatHoverRelativePercent(
                    widget.viewport.relativeTimeFractionAtNormalizedX(localU),
                  );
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
